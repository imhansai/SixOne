//
//  FileGroupRowView.swift
//  SixOne
//  组内单行：缩略图/文件图标、名称与大小、复制反馈与右键菜单。
//

import AppKit
import Observation
import SwiftUI

/// 行内异步状态，按组内原始下标复用（筛选/单元格复用时保留）。
@Observable
final class FileGroupRowState {
    var thumbnail: NSImage?
    var isDirectory = false
    var size: Int64?
    var isCopied = false
    @ObservationIgnored private let feedback = TransientFeedback()
    private var loadedPath: String?

    private struct FileMetadata: Sendable {
        let isDirectory: Bool
        let size: Int64?
        let version: Double
    }

    func load(file: GroupFileEntry, cache: FileGroupThumbnailCache, displayScale: CGFloat) async {
        let path = file.url?.path ?? file.path
        if loadedPath != path {
            loadedPath = path
            feedback.cancel()
            thumbnail = nil
            isCopied = false
        }
        let metadata = await Self.readMetadata(at: path)
        guard !Task.isCancelled, loadedPath == path else { return }
        isDirectory = metadata.isDirectory
        size = metadata.size
        guard let url = file.url, !metadata.isDirectory else {
            thumbnail = nil
            return
        }
        let image = await cache.thumbnail(
            for: url,
            pointSize: ClipboardLayout.groupRowThumbnailSize,
            scale: displayScale,
            version: metadata.version
        )
        guard !Task.isCancelled else { return }
        thumbnail = image
    }

    /// 读取放后台；修改时间 + 大小进缓存键。
    private nonisolated static func readMetadata(at path: String) async -> FileMetadata {
        await withCheckedContinuation { (continuation: CheckedContinuation<FileMetadata, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let values = try? URL(fileURLWithPath: path).resourceValues(
                    forKeys: [.fileSizeKey, .isDirectoryKey, .contentModificationDateKey]
                )
                let size = values?.fileSize.map(Int64.init)
                let version = (values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
                    + Double(values?.fileSize ?? 0)
                continuation.resume(returning: FileMetadata(
                    isDirectory: values?.isDirectory ?? false,
                    size: size,
                    version: version
                ))
            }
        }
    }

    func markCopied() {
        withAnimation(PanelAnimation.copyFeedback) {
            isCopied = true
        }
        feedback.schedule(after: PanelTiming.copiedFeedback) { [weak self] in
            guard let self else { return }
            withAnimation(PanelAnimation.copyFeedback) {
                self.isCopied = false
            }
        }
    }
}

/// 组内一行，视觉对齐 ClipboardRowView；首末行留白折进行高。
struct FileGroupRow: View {
    let file: GroupFileEntry
    let state: FileGroupRowState
    let rowID: UUID
    let clickTracker: RowClickTracker
    /// 快速粘贴编号。
    var shortcutNumber: Int? = nil
    let isSelected: Bool
    let isListActive: Bool
    let sourceAppBundleIdentifier: String?
    let thumbnailCache: FileGroupThumbnailCache
    let displayScale: CGFloat
    /// 拖拽中的源行只占高度，内容透明。
    var isDragPlaceholder = false
    var listTopPadding: CGFloat = 0
    var listBottomPadding: CGFloat = 0
    let onSelect: (Int) -> Void
    let onPreview: (Int) -> Void
    let onCommand: (GroupFileCommand, Int) -> Void
    let onShare: (Int, NSView) -> Void

    @Environment(PanelContext.self) private var context

    private var index: Int { file.index }
    private var url: URL? { file.url }
    private var name: String { file.name }
    private var currentPath: String { url?.path ?? file.path }

    var body: some View {
        ListRowShell(
            rowID: rowID,
            isSelected: isSelected,
            isListActive: isListActive,
            listTopPadding: listTopPadding,
            listBottomPadding: listBottomPadding,
            shortcutNumber: shortcutNumber,
            isCopied: state.isCopied,
            isDragPlaceholder: isDragPlaceholder,
            title: name,
            titleTooltipDetail: titleTooltipDetail,
            accessibilityDetail: accessibilityDetail,
            subtitle: AnyView(Text(detailText)),
            onCopy: copyFile,
            onSelect: { _ in onSelect(index) },
            onActivate: { _, _ in onCommand(.paste, index) },
            makeMenu: { host in menu(for: host) },
            clickTracker: clickTracker
        ) {
            leadingIcon
        }
        // 内容变化时重跑；迟到的缩略图由取消丢弃。
        .task(id: file) {
            await state.load(file: file, cache: thumbnailCache, displayScale: displayScale)
        }
        // 复制反馈由控制器统一发回，按钮、菜单与 ⌘C 都会闪对勾。
        .onChange(of: context.previewState.groupCopyFeedbackRevision) { _, _ in
            guard context.previewState.groupCopyFeedbackIndex == index else { return }
            state.markCopied()
        }
    }

    private func menu(for host: RowInteractionHost.HostView) -> NSMenu {
        onSelect(index)
        return FileGroupMenuBuilder.makeMenu(
            target: host,
            isReachable: url != nil,
            onPreview: { onPreview(index) },
            onPaste: { onCommand(.paste, index) },
            onCopy: { copyFile() },
            onShare: { onShare(index, $0) },
            onOpen: { onCommand(.open, index) },
            onReveal: { onCommand(.reveal, index) }
        )
    }

    private func copyFile() {
        onCommand(.copy, index)
    }

    private var leadingIcon: some View {
        RowFileIcon(thumbnail: state.thumbnail, path: currentPath)
            .rowSourceBadge(sourceAppBundleIdentifier)
    }

    private var detailText: String {
        guard url != nil else { return "—" }
        if state.isDirectory { return Localizer.string("Folder") }
        guard let size = state.size else { return "" }
        return ByteCountFormatting.string(fromByteCount: size)
    }

    private var accessibilityDetail: String {
        if url == nil {
            return String(format: Localizer.string("File no longer exists: %@"), name)
        }
        return detailText
    }

    private var titleTooltipDetail: String {
        if let url { return url.path }
        return String(format: Localizer.string("File no longer exists: %@"), name)
    }
}
