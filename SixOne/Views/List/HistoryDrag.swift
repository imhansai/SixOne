//
//  HistoryDrag.swift
//  SixOne
//  历史列表拖拽会话：内部拖拽类型与一次拖拽的生命周期收口。
//

import AppKit

/// 应用内拖拽的私有类型；值是来源条目的 UUID 字符串。
nonisolated enum HistoryDragPasteboard {
    static let itemID = NSPasteboard.PasteboardType("com.sixone.history-item")
}

/// 一次拖拽的落定方式。
enum HistoryDragEndOutcome: Equatable {
    case reordered
    case cancelled
}

/// 拖拽源：持有一次会话的落点标记，在系统回调结束时交还结果。
@MainActor
final class HistoryDragSession: NSObject, NSDraggingSource {
    let itemID: UUID
    private(set) var didDropLocally = false
    var onEnd: ((HistoryDragEndOutcome) -> Void)?
    private var hasEnded = false

    init(itemID: UUID) {
        self.itemID = itemID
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
        finish()
    }

    /// 会话结束只收口一次；落点分类以应用内落点标记为准。
    func finish() {
        guard !hasEnded else { return }
        hasEnded = true
        let outcome: HistoryDragEndOutcome = didDropLocally ? .reordered : .cancelled
        onEnd?(outcome)
        onEnd = nil
    }
}
