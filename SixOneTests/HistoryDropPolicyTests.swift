//
//  HistoryDropPolicyTests.swift
//  SixOneTests

import CoreGraphics
import Foundation
import Testing
@testable import SixOne

@Suite("置顶拖拽落点")
struct HistoryDropPolicyTests {
    private let a = UUID()
    private let b = UUID()
    private let c = UUID()
    private let d = UUID()

    @Test("指针位置按行中线换算插入位")
    func insertionIndexFollowsRowMidpoints() {
        let rects = [
            CGRect(x: 0, y: 0, width: 100, height: 40),
            CGRect(x: 0, y: 40, width: 100, height: 40),
            CGRect(x: 0, y: 80, width: 100, height: 40),
        ]
        #expect(HistoryDropPolicy.insertionIndex(pointerY: -5, rowRects: rects) == 0)
        #expect(HistoryDropPolicy.insertionIndex(pointerY: 19, rowRects: rects) == 0)
        #expect(HistoryDropPolicy.insertionIndex(pointerY: 20, rowRects: rects) == 1)
        #expect(HistoryDropPolicy.insertionIndex(pointerY: 59, rowRects: rects) == 1)
        #expect(HistoryDropPolicy.insertionIndex(pointerY: 60, rowRects: rects) == 2)
        #expect(HistoryDropPolicy.insertionIndex(pointerY: 100, rowRects: rects) == 3)
        #expect(HistoryDropPolicy.insertionIndex(pointerY: 0, rowRects: []) == 0)
    }

    @Test("置顶段内按锚点前/后移动")
    func resolvesAnchorWithinPinnedPrefix() {
        let ids = [a, b, c, d]

        // B 移到 A 前。
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: b, insertionIndex: 0
        ) == HistoryDropTarget(insertionIndex: 0, sourceID: b, anchorID: a, placement: .before))

        // B 移到 C 后。
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: b, insertionIndex: 3
        ) == HistoryDropTarget(insertionIndex: 3, sourceID: b, anchorID: c, placement: .after))

        // A 移到 B 后。
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: a, insertionIndex: 2
        ) == HistoryDropTarget(insertionIndex: 2, sourceID: a, anchorID: b, placement: .after))

        // C 移到 A 后。
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: c, insertionIndex: 1
        ) == HistoryDropTarget(insertionIndex: 1, sourceID: c, anchorID: a, placement: .after))
    }

    @Test("原位、未置顶区与非法来源都不接受")
    func rejectsNoOpAndInvalidSources() {
        let ids = [a, b, c, d]
        // 自身前后两个槽位都是原位。
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: a, insertionIndex: 0
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: a, insertionIndex: 1
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: a, insertionIndex: 2
        ) == HistoryDropTarget(insertionIndex: 2, sourceID: a, anchorID: b, placement: .after))
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: a, insertionIndex: 3
        ) == HistoryDropTarget(insertionIndex: 3, sourceID: a, anchorID: c, placement: .after))
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: b, insertionIndex: 1
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: b, insertionIndex: 2
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: c, insertionIndex: 2
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: c, insertionIndex: 3
        ) == nil)

        // 未置顶行不能作为源，未置顶区不接受落点。
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: d, insertionIndex: 0
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: a, insertionIndex: 4
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: ids, pinnedRowCount: 3, sourceID: UUID(), insertionIndex: 0
        ) == nil)
    }

    @Test("单条置顶、置顶段在末尾与筛选子集")
    func handlesEdgesAndFilteredSubsets() {
        #expect(HistoryDropPolicy.target(
            visibleIDs: [a], pinnedRowCount: 1, sourceID: a, insertionIndex: 0
        ) == nil)
        #expect(HistoryDropPolicy.target(
            visibleIDs: [a], pinnedRowCount: 1, sourceID: a, insertionIndex: 1
        ) == nil)

        // 全是置顶行时末尾槽位合法。
        #expect(HistoryDropPolicy.target(
            visibleIDs: [a, b], pinnedRowCount: 2, sourceID: a, insertionIndex: 2
        ) == HistoryDropTarget(insertionIndex: 2, sourceID: a, anchorID: b, placement: .after))

        // 筛选态只按可见置顶行相邻移动；未置顶结果排在后面。
        #expect(HistoryDropPolicy.target(
            visibleIDs: [b, a, d], pinnedRowCount: 2, sourceID: a, insertionIndex: 0
        ) == HistoryDropTarget(insertionIndex: 0, sourceID: a, anchorID: b, placement: .before))
        #expect(HistoryDropPolicy.target(
            visibleIDs: [b, a, d], pinnedRowCount: 2, sourceID: a, insertionIndex: 3
        ) == nil)
    }
}
