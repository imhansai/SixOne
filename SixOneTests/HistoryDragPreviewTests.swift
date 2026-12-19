//
//  HistoryDragPreviewTests.swift
//  SixOneTests

import Foundation
import Testing
@testable import SixOne

@Suite("置顶拖拽实时预览")
@MainActor
struct HistoryDragPreviewTests {
    private let a = HistoryRow.stub(title: "A", isPinned: true)
    private let b = HistoryRow.stub(title: "B", isPinned: true)
    private let c = HistoryRow.stub(title: "C", isPinned: true)
    private let d = HistoryRow.stub(title: "D", isPinned: true)
    private let plain = HistoryRow.stub(title: "plain")

    private func makePreview(source: HistoryRow, pinned: Int = 3) -> HistoryDragPreview? {
        HistoryDragPreview(rows: [a, b, c, plain], pinnedRowCount: pinned, sourceID: source.id)
    }

    @Test("只有可见置顶行能进入预览")
    func rejectsUnpinnedAndMissingSource() {
        #expect(makePreview(source: a) != nil)
        #expect(makePreview(source: plain) == nil)
        #expect(HistoryDragPreview(rows: [a, b], pinnedRowCount: 2, sourceID: UUID()) == nil)
    }

    @Test("实时预览按当前显示顺序逐格让位")
    func movesSourceThroughCurrentDisplayOrder() throws {
        var preview = try #require(makePreview(source: a))
        #expect(preview.rows.map(\.id) == [a, b, c, plain].map(\.id))

        // 指针越过 B 中线：A 移到 B 后。
        let first = try #require(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 2
        ))
        let firstMove = preview.move(first)
        #expect(firstMove?.from == 0)
        #expect(firstMove?.to == 1)
        #expect(preview.rows.map(\.id) == [b, a, c, plain].map(\.id))

        // 继续向下越过 C 中线：A 移到 C 后。
        let second = try #require(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 3
        ))
        let secondMove = preview.move(second)
        #expect(secondMove?.from == 1)
        #expect(secondMove?.to == 2)
        #expect(preview.rows.map(\.id) == [b, c, a, plain].map(\.id))

        // 向上越过 B 中线：A 回到 B 后。
        let back = try #require(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 1
        ))
        let backMove = preview.move(back)
        #expect(backMove?.from == 2)
        #expect(backMove?.to == 1)
        #expect(preview.rows.map(\.id) == [b, a, c, plain].map(\.id))

        // 指针停在空槽上：不产生移动。
        #expect(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 1
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 2
        ) == nil)
    }

    @Test("落库锚点取预览里的相邻置顶行；未移动不落库")
    func commitTargetFollowsPreviewNeighbors() throws {
        var preview = try #require(makePreview(source: a))
        #expect(preview.commitTarget() == nil)
        #expect(!preview.hasOrderChange)

        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 3
        ))
        _ = preview.move(move)
        #expect(preview.rows.map(\.id) == [b, c, a, plain].map(\.id))
        #expect(preview.commitTarget() == HistoryDropTarget(
            insertionIndex: 2,
            sourceID: a.id,
            anchorID: c.id,
            placement: .after
        ))

        // B 移到最前：落库锚点为 A 之前。
        var toFront = try #require(makePreview(source: b))
        let frontMove = try #require(HistoryDropPolicy.target(
            visibleIDs: toFront.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: b.id,
            insertionIndex: 0
        ))
        _ = toFront.move(frontMove)
        #expect(toFront.rows.map(\.id) == [b, a, c, plain].map(\.id))
        #expect(toFront.commitTarget() == HistoryDropTarget(
            insertionIndex: 0,
            sourceID: b.id,
            anchorID: a.id,
            placement: .before
        ))
    }

    @Test("取消预览：源行动画移回原位，顺序恢复")
    func restoreReturnsSourceToOriginalSlot() throws {
        var preview = try #require(makePreview(source: a))
        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 3
        ))
        _ = preview.move(move)
        #expect(preview.rows.map(\.id) == [b, c, a, plain].map(\.id))

        let restore = preview.restore()
        #expect(restore?.from == 2)
        #expect(restore?.to == 0)
        #expect(preview.rows.map(\.id) == [a, b, c, plain].map(\.id))
        #expect(preview.restore() == nil)
    }

    @Test("规范行内容刷新时按预览顺序合并；结构变化放弃预览")
    func mergeRefreshesContentAndRejectsStructuralChange() throws {
        var preview = try #require(makePreview(source: a))
        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: preview.rows.map(\.id),
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 2
        ))
        _ = preview.move(move)
        #expect(preview.rows.map(\.id) == [b, a, c, plain].map(\.id))

        let updatedA = HistoryRow.stub(
            title: "A 新标题",
            id: a.id,
            lastActivityAt: a.lastActivityAt,
            isPinned: true
        )
        let updatedPlain = HistoryRow.stub(
            title: "plain 新标题",
            id: plain.id,
            lastActivityAt: plain.lastActivityAt
        )
        let merged = preview.merge([updatedA, b, c, updatedPlain])
        #expect(merged.merged)
        #expect(merged.changedPreviewIndices == [1, 3])
        #expect(preview.rows.map(\.id) == [b, a, c, plain].map(\.id))
        #expect(preview.rows[1].title == "A 新标题")
        #expect(preview.originalRows[0].title == "A 新标题")

        let structural = preview.merge([updatedA, b, c, HistoryRow.stub(title: "新行")])
        #expect(!structural.merged)
    }
}
