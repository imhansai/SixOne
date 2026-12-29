//  ClipboardRowView.swift
//  SixOne

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 行视图

private struct SearchExcerptRequest: Hashable {
    let rowID: UUID
    let query: String
}

private struct SearchExcerptState: Equatable {
    let rowID: UUID
    let query: String
    let text: String
}

/// 单行内容（HistoryRow 轻量快照）：选中态与复制反馈都按值注入。
struct ClipboardRowView: View {
    let row: HistoryRow
    /// 按住 ⌘ 时的快速粘贴编号；不显示时为空。
    var shortcutNumber: Int? = nil
    let isSelected: Bool
    let isListActive: Bool
    /// 复制反馈由表格按行值传入，避免每行都观察全局反馈。
    var isCopied = false
    /// 拖拽中作为占位空槽：保留行高，内容透明，只显示跟随指针的拖拽影像。
    var isDragPlaceholder = false
    /// 首末行额外让出的列表留白，算在行内并随内容滚动。
    var listTopPadding: CGFloat = 0
    var listBottomPadding: CGFloat = 0
    /// 单击选中，参数是按下时的条目 id（抬起时视图可能已被复用）。
    let onSelect: (UUID) -> Void
    /// 双击激活：连击起点的条目 id，以及按住 ⇧ 的纯文本意图。
    let onActivate: (UUID, Bool) -> Void
    let onCopy: () -> Void
    let menuProvider: (RowInteractionHost.HostView) -> NSMenu?
    var clickTracker: RowClickTracker?
    /// 当前已生效的搜索词；空串为浏览态。
    var searchQuery: String = ""

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(PanelContext.self) private var context
    @State private var searchExcerpt: SearchExcerptState?

    var body: some View {
        ListRowShell(
            rowID: row.id,
            isSelected: isSelected,
            isListActive: isListActive,
            listTopPadding: listTopPadding,
            listBottomPadding: listBottomPadding,
            shortcutNumber: shortcutNumber,
            isCopied: isCopied,
            isDragPlaceholder: isDragPlaceholder,
            title: displayedTitle,
            titleTooltipDetail: titleTooltipDetail,
            searchQuery: searchQuery,
            accessibilityDetail: accessibilityDetail,
            subtitle: AnyView(subtitleContent),
            onCopy: onCopy,
            onSelect: onSelect,
            onActivate: onActivate,
            makeMenu: menuProvider,
            clickTracker: clickTracker
        ) {
            leadingIcon
        }
        // 旧尺寸缩略图在行第一次出现时按当前尺寸重算；只处理已有缩略图的条目。
        .task(id: row.id) {
            guard row.thumbnailData != nil,
                  row.thumbnailVersion != ClipboardItem.currentThumbnailVersion else { return }
            context.itemActions?.panelDidRequestThumbnailRefresh(id: row.id)
        }
        .task(id: SearchExcerptRequest(rowID: row.id, query: searchQuery)) {
            await loadSearchExcerpt()
        }
    }

    private var titleMatchesSearch: Bool {
        !searchQuery.isEmpty && SearchHighlight.hasMatch(of: searchQuery, in: titleText)
    }

    private var displayedTitle: String {
        if searchQuery.isEmpty || titleMatchesSearch { return titleText }
        if let searchExcerpt,
           searchExcerpt.rowID == row.id,
           searchExcerpt.query == searchQuery {
            return searchExcerpt.text
        }
        return titleText
    }

    private func loadSearchExcerpt() async {
        let query = searchQuery
        guard !query.isEmpty, !titleMatchesSearch else {
            if searchExcerpt != nil { searchExcerpt = nil }
            return
        }
        if searchExcerpt?.rowID != row.id || searchExcerpt?.query != query {
            searchExcerpt = nil
        }
        guard let text = await context.store.matchExcerpt(for: row.id, query: query),
              !Task.isCancelled,
              searchQuery == query else { return }
        searchExcerpt = SearchExcerptState(rowID: row.id, query: query, text: text)
    }

    private var titleTooltipDetail: String? {
        let filePathDetail: String? = {
            guard row.kind == .file || row.kind == .image,
                  let path = row.filePath,
                  !path.isEmpty else { return nil }
            return path
        }()
        // 别名替换标题后，tooltip 改为交代原标题/路径；文件组保留整组身份。
        if AliasNormalizer.displayable(row.alias) != nil {
            if case .fileGroup = rowType { return fallbackTitle }
            return filePathDetail ?? row.title
        }
        return filePathDetail
    }

    private enum RowType {
        case text
        case image(contentType: String)
        case singleFile(isFolder: Bool)
        case fileGroup(count: Int, firstName: String)
        case link
        case color
    }

    private var rowType: RowType {
        switch row.kind {
        case .text:
            return .text
        case .image:
            return .image(contentType: row.contentType?.uppercased() ?? "")
        case .file:
            if row.fileCount > 1 {
                let name = row.filePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                return .fileGroup(count: row.fileCount, firstName: name)
            }
            let isFolder = row.filePath.map { context.caches.query.fileKind(atPath: $0) == .folder } ?? false
            return .singleFile(isFolder: isFolder)
        case .link:
            return .link
        case .color:
            return .color
        }
    }

    /// 行标题：别名优先；文件组按当前语言现算（快照会锁住旧文案），其余优先用快照。
    private var titleText: String {
        if let alias = AliasNormalizer.displayable(row.alias) { return alias }
        if case .fileGroup = rowType { return fallbackTitle }
        if let title = row.title, !title.isEmpty {
            return title
        }
        return fallbackTitle
    }

    private var fallbackTitle: String {
        switch rowType {
        case .text:
            return Localizer.string("Text")
        case .image(let contentType):
            return contentType.isEmpty
                ? Localizer.string("Image")
                : String(format: Localizer.string("%@ image"), contentType)
        case .singleFile(let isFolder):
            return Localizer.string(isFolder ? "Folder" : "File")
        case .fileGroup(let count, let firstName):
            return Localizer.groupTitle(firstName: firstName, count: count)
        case .link:
            return Localizer.string("Link")
        case .color:
            return Localizer.string("Color")
        }
    }

    private var copyTime: String {
        context.caches.time.copyTime(
            for: row.id,
            lastActivityAt: row.lastActivityAt,
            locale: locale
        )
    }

    private var subtitleText: LocalizedStringKey {
        "\(typeLabelKey) · copied at \(copyTime)"
    }

    private var isActiveSelection: Bool { isSelected && isListActive }

    /// 「全部」视图里行尾补一个很轻的分组标记；分组视图里每行都一样，不重复显示。
    private var subtitleContent: some View {
        HStack(spacing: 4) {
            Text(subtitleText)
                .layoutPriority(1)
            if row.isPinned {
                Text(verbatim: "·")
                    .opacity(0.7)
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(
                        isActiveSelection
                            ? Color.white.opacity(0.9)
                            : PanelSelectionAppearance.active
                    )
                    .accessibilityHidden(true)
            }
            if let markerName {
                Text(verbatim: "·")
                    .opacity(0.7)
                Image(systemName: "folder")
                    .font(.system(size: 9.5, weight: .medium))
                    .accessibilityHidden(true)
                Text(verbatim: markerName)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .appTooltip(markerName)
            }
        }
    }

    private var collectionName: String? {
        guard let collectionID = row.collectionID else { return nil }
        return context.collections?.groupNamesByID[collectionID]
    }

    private var markerName: String? {
        RowCollectionMarker.name(
            for: row,
            isGroupFiltered: context.store.isGroupFiltering,
            groupNames: context.collections?.groupNamesByID ?? [:]
        )
    }

    private var accessibilityDetail: String {
        var resource = typeLabelKey
        resource.locale = RuntimeLanguage.shared.locale
        let typeAndTime = "\(String(localized: resource)), \(copyTime)"
        // 别名替换标题后补上原标题；文件组用当前语言现算，避免旧快照。
        let base: String
        if AliasNormalizer.displayable(row.alias) != nil {
            let originalTitle: String? = {
                if case .fileGroup = rowType { return fallbackTitle }
                return row.title
            }()
            if let originalTitle, !originalTitle.isEmpty {
                base = "\(originalTitle), \(typeAndTime)"
            } else {
                base = typeAndTime
            }
        } else {
            base = typeAndTime
        }
        let pinned = row.isPinned
            ? base + ", " + Localizer.string("Pinned")
            : base
        return RowAccessibility.detail(pinned, groupName: collectionName)
    }

    private var typeLabelKey: LocalizedStringResource {
        switch rowType {
        case .text:
            return "Text"
        case .image(let contentType):
            return contentType.isEmpty ? "Image" : "\(contentType) image"
        case .singleFile(let isFolder):
            return isFolder ? "Folder" : "File"
        case .fileGroup(let count, _):
            return "\(String(count)) items"
        case .link:
            return "Link"
        case .color:
            return "Color"
        }
    }

    @ViewBuilder
    private var leadingIcon: some View {
        switch row.kind {
        case .image:
            Group {
                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: RowIconMetrics.thumbnail, height: RowIconMetrics.thumbnail)
                } else {
                    systemIcon("photo")
                }
            }
            .rowSourceBadge(row.sourceAppBundleIdentifier)
        case .file:
            RowFileIcon(thumbnail: thumbnail, path: row.filePath)
                .rowSourceBadge(row.sourceAppBundleIdentifier)
                .overlay(alignment: .bottomLeading) { fileCountBadge }
        case .text:
            textFileIcon
                .rowSourceBadge(row.sourceAppBundleIdentifier)
        case .link:
            linkIcon
                .rowSourceBadge(row.sourceAppBundleIdentifier)
        case .color:
            Group {
                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        )
                } else {
                    systemIcon("paintpalette")
                }
            }
            .rowSourceBadge(row.sourceAppBundleIdentifier)
        }
    }

    @ViewBuilder
    private var textFileIcon: some View {
        if let icon = context.caches.preview.image(
            for: "type-plain-text",
            loader: { NSWorkspace.shared.icon(for: .plainText) }
        ) {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 38, height: 38)
        } else {
            systemIcon("doc.text")
        }
    }

    /// 链接没有缩略图，用纸片卡片对齐其他文档图标的体积。
    private var linkIcon: some View {
        Image(systemName: "link")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Color.secondary)
            .frame(width: 38, height: 38)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
    }

    private var thumbnail: NSImage? {
        guard let data = row.thumbnailData else { return nil }
        return context.caches.preview.image(for: "thumb-\(row.id.uuidString)") {
            NSImage(data: data)
        }
    }

    private func systemIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 24, weight: .light))
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
    }

    @ViewBuilder
    private var fileCountBadge: some View {
        if row.fileCount > 1 {
            Text("\(row.fileCount)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(Capsule().fill(Color.accentColor))
                .overlay(
                    Capsule().strokeBorder(
                        colorScheme == .dark ? Color.black.opacity(0.35) : Color.white.opacity(0.9),
                        lineWidth: 1
                    )
                )
                .offset(x: -2, y: 2)
        }
    }
}

