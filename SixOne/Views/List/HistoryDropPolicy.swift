//
//  HistoryDropPolicy.swift
//  SixOne
//  拖拽落点映射：可见行插入位 → 置顶区内的锚点移动；纯值判定，便于单测。
//

import CoreGraphics
import Foundation

/// 一次合法的置顶拖拽落点。
struct HistoryDropTarget: Equatable {
    /// 可见行插入位。
    let insertionIndex: Int
    let sourceID: UUID
    let anchorID: UUID
    let placement: PinnedPlacement
}

nonisolated enum HistoryDropPolicy {
    /// 指针 Y 换算成可见行插入位：按行中线判定，行外不夹紧。
    static func insertionIndex(pointerY: CGFloat, rowRects: [CGRect]) -> Int {
        for (index, rect) in rowRects.enumerated() where pointerY < rect.midY {
            return index
        }
        return rowRects.count
    }

    /// 只允许置顶行在可见置顶段内移动；原位或未置顶区返回 nil。
    static func target(
        visibleIDs: [UUID],
        pinnedRowCount: Int,
        sourceID: UUID,
        insertionIndex: Int
    ) -> HistoryDropTarget? {
        let pinnedCount = min(max(0, pinnedRowCount), visibleIDs.count)
        let pinnedIDs = Array(visibleIDs[..<pinnedCount])
        guard let sourceIndex = pinnedIDs.firstIndex(of: sourceID),
              (0...pinnedCount).contains(insertionIndex) else { return nil }
        let reduced = pinnedIDs.filter { $0 != sourceID }
        let insertionAmongReduced = insertionIndex <= sourceIndex
            ? insertionIndex
            : insertionIndex - 1
        guard insertionAmongReduced != sourceIndex else { return nil }
        if insertionAmongReduced == 0 {
            guard let first = reduced.first else { return nil }
            return HistoryDropTarget(
                insertionIndex: insertionIndex,
                sourceID: sourceID,
                anchorID: first,
                placement: .before
            )
        }
        return HistoryDropTarget(
            insertionIndex: insertionIndex,
            sourceID: sourceID,
            anchorID: reduced[insertionAmongReduced - 1],
            placement: .after
        )
    }
}

/// 拖拽中的实时预览顺序：只移动源行，其余行由列表按新位置让位。
struct HistoryDragPreview: Equatable {
    let sourceID: UUID
    let pinnedRowCount: Int
    private(set) var originalRows: [HistoryRow]
    private(set) var rows: [HistoryRow]

    init?(rows: [HistoryRow], pinnedRowCount: Int, sourceID: UUID) {
        let pinned = min(max(0, pinnedRowCount), rows.count)
        guard let index = rows.firstIndex(where: { $0.id == sourceID }), index < pinned else { return nil }
        self.sourceID = sourceID
        self.pinnedRowCount = pinned
        self.originalRows = rows
        self.rows = rows
    }

    /// 按当前预览顺序的落点移动源行；原位返回 nil。
    mutating func move(_ target: HistoryDropTarget) -> (from: Int, to: Int)? {
        guard target.sourceID == sourceID,
              let from = rows.firstIndex(where: { $0.id == sourceID }) else { return nil }
        var next = rows
        let moving = next.remove(at: from)
        guard let anchorIndex = next.firstIndex(where: { $0.id == target.anchorID }) else { return nil }
        let to = target.placement == .before ? anchorIndex : anchorIndex + 1
        next.insert(moving, at: to)
        guard next.map(\.id) != rows.map(\.id) else { return nil }
        rows = next
        return (from, to)
    }

    /// 当前可见置顶段是否已偏离原始顺序。
    var hasOrderChange: Bool {
        rows.prefix(pinnedRowCount).map(\.id) != originalRows.prefix(pinnedRowCount).map(\.id)
    }

    /// 落库锚点：当前预览中源行的相邻可见置顶行。
    func commitTarget() -> HistoryDropTarget? {
        guard hasOrderChange,
              pinnedRowCount > 1,
              let sourceIndex = rows.firstIndex(where: { $0.id == sourceID }) else { return nil }
        if sourceIndex == 0 {
            return HistoryDropTarget(
                insertionIndex: 0,
                sourceID: sourceID,
                anchorID: rows[1].id,
                placement: .before
            )
        }
        return HistoryDropTarget(
            insertionIndex: sourceIndex,
            sourceID: sourceID,
            anchorID: rows[sourceIndex - 1].id,
            placement: .after
        )
    }

    /// 取消拖拽时恢复原始顺序；返回源行需要移回的动画起止位。
    mutating func restore() -> (from: Int, to: Int)? {
        guard hasOrderChange else {
            rows = originalRows
            return nil
        }
        guard let from = rows.firstIndex(where: { $0.id == sourceID }),
              let to = originalRows.firstIndex(where: { $0.id == sourceID }) else {
            rows = originalRows
            return nil
        }
        rows = originalRows
        return from == to ? nil : (from, to)
    }

    /// 规范行内容变化时按预览顺序合并；ID 集合变化返回失败，由调用方放弃预览。
    mutating func merge(_ newRows: [HistoryRow]) -> (changedPreviewIndices: [Int], merged: Bool) {
        let byID = Dictionary(uniqueKeysWithValues: newRows.map { ($0.id, $0) })
        guard newRows.count == rows.count,
              rows.allSatisfy({ byID[$0.id] != nil }),
              originalRows.allSatisfy({ byID[$0.id] != nil }) else {
            return ([], false)
        }
        var changed: [Int] = []
        for (index, row) in rows.enumerated() {
            if let replacement = byID[row.id], replacement != row {
                changed.append(index)
            }
        }
        rows = rows.map { byID[$0.id] ?? $0 }
        originalRows = originalRows.map { byID[$0.id] ?? $0 }
        return (changed, true)
    }
}
