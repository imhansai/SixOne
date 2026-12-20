//
//  ClipboardPasteContent.swift
//  SixOne
//  条目 → 粘贴板载荷；复制与拖拽共用，文件作用域由调用方释放。
//

import AppKit

@MainActor
final class ClipboardPasteContent {
    let payload: PasteboardPayload
    private(set) var scopedURLs: [ScopedFileURL]
    private var didStopAccess = false

    init(payload: PasteboardPayload, scopedURLs: [ScopedFileURL] = []) {
        self.payload = payload
        self.scopedURLs = scopedURLs
    }

    /// 是否有可交给外部应用的实质内容。
    var hasExternalContent: Bool {
        switch payload {
        case .clear:
            return false
        case let .text(text, rtf):
            return !text.isEmpty || rtf?.isEmpty == false
        case let .image(data, _):
            return !data.isEmpty
        case let .url(urlString):
            return !urlString.isEmpty
        case let .color(_, archive):
            return !archive.isEmpty
        case let .fileURLs(urls):
            // 解析不到的文件只保留原始路径给复制兜底；拖拽不可用时不带出去。
            return urls.contains { FileManager.default.isReadableFile(atPath: $0.path) }
        }
    }

    func stopAccess() {
        guard !didStopAccess else { return }
        didStopAccess = true
        let scoped = scopedURLs
        scopedURLs = []
        scoped.forEach { $0.stopAccessIfNeeded() }
    }

    isolated deinit {
        stopAccess()
    }
}

/// 构造各类型的粘贴板载荷；不触达历史也不写粘贴板。
@MainActor
final class ClipboardPasteContentBuilder {
    private let writer: ClipboardHistoryWriter
    private let fileAccess: ClipboardFileAccess

    init(writer: ClipboardHistoryWriter, fileAccess: ClipboardFileAccess) {
        self.writer = writer
        self.fileAccess = fileAccess
    }

    func content(for item: ClipboardItem) -> ClipboardPasteContent {
        switch item.kind {
        case .text:
            var attrData = item.attributedTextData
            var text = item.text
            // 列表查询排除了大字段，必要时按 id 补齐。
            if attrData == nil || text == nil, let full = writer.fetchFullItem(id: item.id) {
                attrData = full.attributedTextData ?? attrData
                text = full.text ?? text
            }
            return ClipboardPasteContent(payload: .text(text ?? "", rtf: attrData))
        case .image:
            var data = item.imageData
            if data == nil, let full = writer.fetchFullItem(id: item.id) {
                data = full.imageData
            }
            let type = PasteboardFormat.pasteboardType(forContentType: item.contentType)
            return ClipboardPasteContent(payload: data.map { .image($0, type: type) } ?? .clear)
        case .file:
            let paths = item.allFilePaths
            guard !paths.isEmpty else {
                return ClipboardPasteContent(payload: .clear)
            }
            // 写回/拖拽期间持有访问权，NSURL 才能带出文件沙盒扩展。
            let scoped: [ScopedFileURL?] = item.fileCount > 1
                ? fileAccess.scopedFileURLs(for: item)
                : [fileAccess.startScopedFileURL(for: item)]
            let urls = paths.enumerated().map { index, path in
                (index < scoped.count ? scoped[index]?.url : nil) ?? URL(fileURLWithPath: path)
            }
            return ClipboardPasteContent(
                payload: .fileURLs(urls),
                scopedURLs: scoped.compactMap { $0 }
            )
        case .link:
            var text = item.text
            if text == nil, let full = writer.fetchFullItem(id: item.id) {
                text = full.text
            }
            // 编辑后可能已不是合法 URL，按纯文本写回。
            if let text, ClipboardItem.linkURL(from: text) != nil {
                return ClipboardPasteContent(payload: .url(text))
            }
            return ClipboardPasteContent(payload: text.map { .text($0, rtf: nil) } ?? .clear)
        case .color:
            var data = item.colorData
            if data == nil, let full = writer.fetchFullItem(id: item.id) {
                data = full.colorData
            }
            return ClipboardPasteContent(
                payload: data.map { .color(text: plainText(of: item), archive: $0) } ?? .clear
            )
        }
    }

    /// 纯文本形态：正文优先，颜色用十六进制色值。
    func plainText(of item: ClipboardItem) -> String? {
        var text = item.text
        var colorData = item.colorData
        if text == nil || (item.kind == .color && colorData == nil),
           let full = writer.fetchFullItem(id: item.id) {
            text = full.text ?? text
            colorData = full.colorData ?? colorData
        }
        if let text, !text.isEmpty { return text }
        return colorData.flatMap(PasteboardFormat.hexString(ofColorData:))
    }
}
