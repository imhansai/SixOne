//
//  HistoryDragTests.swift
//  SixOneTests

import AppKit
import Foundation
import Testing
@testable import SixOne

@Suite("历史列表拖拽")
@MainActor
struct HistoryDragTests {
    @Test("内部拖拽类型用来源条目 UUID 标识")
    func pasteboardItemCarriesSourceID() throws {
        let id = UUID()
        let item = NSPasteboardItem()
        item.setString(id.uuidString, forType: HistoryDragPasteboard.itemID)
        let decoded = try #require(item.string(forType: HistoryDragPasteboard.itemID))
        #expect(UUID(uuidString: decoded) == id)
    }

    @Test("落点分类：应用内落点为排序，取消为未落点，且只回调一次")
    func sessionOutcomeClassification() {
        var outcomes: [HistoryDragEndOutcome] = []
        let reordered = HistoryDragSession(itemID: UUID())
        reordered.onEnd = { outcomes.append($0) }
        reordered.markDroppedLocally()
        reordered.finish()
        reordered.finish()

        let cancelled = HistoryDragSession(itemID: UUID())
        cancelled.onEnd = { outcomes.append($0) }
        cancelled.finish()

        #expect(outcomes == [.reordered, .cancelled])
    }
}
