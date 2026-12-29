//  HistoryDrag.swift
//  SixOne
//  历史列表拖拽：内部类型、负载转换、拖拽项装配与会话收口。

import AppKit

/// 应用内拖拽类型，值为来源条目 UUID。
nonisolated enum HistoryDragPasteboard {
    static let itemID = NSPasteboard.PasteboardType("com.sixone.history-item")

    /// 落点层注册的全部类型；文件 URL 拖拽项不带内部类型。
    static let draggedTypes: [NSPasteboard.PasteboardType] = [
        itemID,
        .fileURL,
        .string,
        .URL,
        .rtf,
        .png,
        .tiff,
        PasteboardFormat.icnsPasteboardType,
        .color,
    ]
}

enum HistoryDragEndOutcome: Equatable {
    case reordered
    case droppedExternally
    case cancelled
}

/// 拖拽源：持有落点标记与文件作用域，结束时回调结果。
@MainActor
final class HistoryDragSession: NSObject, NSDraggingSource {
    let itemID: UUID
    private let content: ClipboardPasteContent?
    /// 落点在来源面板窗口内时不算外部接受（例如拖到同窗口的搜索框）。
    private let isInsideSourceWindow: (NSPoint) -> Bool
    private(set) var didDropLocally = false
    var onEnd: ((HistoryDragEndOutcome) -> Void)?
    private var hasEnded = false

    init(
        itemID: UUID,
        content: ClipboardPasteContent? = nil,
        isInsideSourceWindow: @escaping (NSPoint) -> Bool = { _ in false }
    ) {
        self.itemID = itemID
        self.content = content
        self.isInsideSourceWindow = isInsideSourceWindow
    }

    func markDroppedLocally() {
        didDropLocally = true
    }

    nonisolated func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : .copy
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        finish(operation: operation, endedAt: screenPoint)
    }

    /// 结束只收口一次；应用内落点优先，其次看释放点在面板外且系统 operation 非空。
    func finish(operation: NSDragOperation = [], endedAt screenPoint: NSPoint? = nil) {
        guard !hasEnded else { return }
        hasEnded = true
        content?.stopAccess()
        let droppedInsideOwnWindow = screenPoint.map(isInsideSourceWindow) ?? false
        let outcome: HistoryDragEndOutcome
        if didDropLocally {
            outcome = .reordered
        } else if !operation.isEmpty, !droppedInsideOwnWindow {
            outcome = .droppedExternally
        } else {
            outcome = .cancelled
        }
        onEnd?(outcome)
        onEnd = nil
    }

    /// 拆除收口：只释放作用域，不触发回调。
    func cancelWithoutCallback() {
        guard !hasEnded else { return }
        hasEnded = true
        content?.stopAccess()
        onEnd = nil
    }
}

/// 应用内落点识别来源：优先拖拽会话，其次内部类型。
@MainActor
enum HistoryDragSourceMatcher {
    static func matches(
        sourceID: UUID,
        draggingSource: Any?,
        pasteboard: NSPasteboard
    ) -> Bool {
        if let session = draggingSource as? HistoryDragSession, session.itemID == sourceID {
            return true
        }
        return pasteboard.string(forType: HistoryDragPasteboard.itemID) == sourceID.uuidString
    }
}

/// 把粘贴板载荷转成拖拽项；文件组一项一个原始 NSURL。
@MainActor
enum HistoryDragPasteboardBuilder {
    static func writers(
        itemID: UUID,
        content: ClipboardPasteContent?
    ) -> [any NSPasteboardWriting] {
        guard let content, content.hasExternalContent else {
            return [internalItem(itemID: itemID)]
        }
        switch content.payload {
        case .clear:
            return [internalItem(itemID: itemID)]
        case let .text(text, rtf):
            let item = internalItem(itemID: itemID)
            if let rtf {
                item.setData(rtf, forType: .rtf)
            }
            item.setString(text, forType: .string)
            return [item]
        case let .image(data, type):
            let item = internalItem(itemID: itemID)
            item.setData(data, forType: type)
            return [item]
        case let .url(urlString):
            let item = internalItem(itemID: itemID)
            item.setString(urlString, forType: .URL)
            item.setString(urlString, forType: .string)
            return [item]
        case let .color(text, archive):
            let item = internalItem(itemID: itemID)
            item.setPropertyList(archive, forType: .color)
            if let text {
                item.setString(text, forType: .string)
            }
            return [item]
        case let .fileURLs(urls):
            guard !urls.isEmpty else {
                return [internalItem(itemID: itemID)]
            }
            // 原始 NSURL 才带文件沙盒扩展；内部排序靠拖拽会话识别。
            return urls.map { $0 as NSURL }
        }
    }

    private static func internalItem(itemID: UUID) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(itemID.uuidString, forType: HistoryDragPasteboard.itemID)
        return item
    }
}

@MainActor
enum HistoryDragItemFactory {
    static func rowImage(row: Int, in tableView: NSTableView) -> NSImage? {
        let rect = tableView.rect(ofRow: row)
        guard !rect.isEmpty,
              let rep = tableView.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        tableView.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }

    static func items(
        writers: [any NSPasteboardWriting],
        rowRect: NSRect,
        rowImage: NSImage
    ) -> [NSDraggingItem] {
        let placeholder = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in false }
        return writers.enumerated().map { index, writer in
            let item = NSDraggingItem(pasteboardWriter: writer)
            if index == 0 {
                item.setDraggingFrame(rowRect, contents: rowImage)
            } else {
                item.setDraggingFrame(
                    NSRect(origin: rowRect.origin, size: NSSize(width: 1, height: 1)),
                    contents: placeholder
                )
            }
            return item
        }
    }
}
