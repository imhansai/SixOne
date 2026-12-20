//
//  ClipboardPasteboardWriter.swift
//  SixOne
//
//  条目回写粘贴板：保持各类型原有的写回形态，并在写回后触达置顶。
//

import AppKit

final class ClipboardPasteboardWriter {
    private let pasteboard: PasteboardAccessing
    private let writer: ClipboardHistoryWriter
    private let fileAccess: ClipboardFileAccess
    private let contentBuilder: ClipboardPasteContentBuilder

    /// 内部写回后同步捕获管道的 changeCount；装配后设置，避免轮询把内部拷贝当成新复制。
    var syncChangeCount: () -> Void = {}

    init(
        pasteboard: PasteboardAccessing,
        writer: ClipboardHistoryWriter,
        fileAccess: ClipboardFileAccess
    ) {
        self.pasteboard = pasteboard
        self.writer = writer
        self.fileAccess = fileAccess
        self.contentBuilder = ClipboardPasteContentBuilder(writer: writer, fileAccess: fileAccess)
    }

    // MARK: - 复制回粘贴板

    func copy(id: UUID) {
        guard let full = writer.fetchFullItem(id: id) else { return }
        copy(full)
    }

    func copy(_ item: ClipboardItem) {
        writeToPasteboard(item)
        syncChangeCount()
        writer.recordTouch(item)
    }

    /// 只写纯文本（颜色写十六进制色值），并触达置顶。
    func copyAsPlainText(id: UUID) {
        guard let full = writer.fetchFullItem(id: id) else { return }
        copyAsPlainText(full)
    }

    /// 只把关联的第 index 个文件写回剪贴板；解析不到时返回 false。
    @discardableResult
    func copy(_ item: ClipboardItem, fileAt index: Int) -> Bool {
        guard let scoped = fileAccess.startScopedShareURL(for: item, fileAt: index) else { return false }
        defer { scoped.stopAccessIfNeeded() }
        pasteboard.write(.fileURLs([scoped.url]))
        syncChangeCount()
        writer.recordTouch(item)
        return true
    }

    func copyAsPlainText(_ item: ClipboardItem) {
        pasteboard.write(.text(contentBuilder.plainText(of: item) ?? "", rtf: nil))
        syncChangeCount()
        writer.recordTouch(item)
    }

    func copyPlainText(_ text: String) {
        pasteboard.write(.text(text, rtf: nil))
        syncChangeCount()
    }

    func update(_ item: ClipboardItem) {
        // 内容变了，去重快照必须跟着变，否则再次复制命不中去重。
        item.refreshContentKey()
        writeToPasteboard(item)
        syncChangeCount()
        writer.recordTouch(item)
    }

    // MARK: - 写回形态

    private func writeToPasteboard(_ item: ClipboardItem) {
        let content = contentBuilder.content(for: item)
        defer { content.stopAccess() }
        pasteboard.write(content.payload)
    }
}
