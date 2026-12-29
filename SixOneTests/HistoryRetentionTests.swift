//  HistoryRetentionTests.swift
//  SixOneTests

import Foundation
import Testing
@testable import SixOne

/// 按保留时长裁剪：启动与改档位都会跑，边界与去重索引都须钉住。
@Suite("按保留时长裁剪")
@MainActor
struct HistoryRetentionTests {
    @Test("保留期内的条目不动")
    func keepsItemsWithinRetention() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth)
        harness.pasteboard.simulateCopy(text: "fresh")
        await harness.pollAndWait()

        await harness.manager.performMaintenance()

        #expect(harness.itemsNewestFirst().map(\.text) == ["fresh"])
        #expect(!harness.recorder.events.contains(.trimmed))
    }

    @Test("超出保留期的条目被删除，并释放去重索引")
    func trimsExpiredItemsAndReleasesIndex() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth)
        harness.pasteboard.simulateCopy(text: "old")
        await harness.pollAndWait()
        harness.pasteboard.simulateCopy(text: "recent")
        await harness.pollAndWait()

        let old = try #require(harness.itemsNewestFirst().first { $0.text == "old" })
        old.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
        try harness.context.save()

        await harness.manager.performMaintenance()

        #expect(harness.itemsNewestFirst().map(\.text) == ["recent"])
        #expect(harness.recorder.events.last == .trimmed)

        harness.pasteboard.simulateCopy(text: "old")
        await harness.pollAndWait()
        #expect(harness.itemsNewestFirst().count == 2)
        #expect(harness.recorder.events.last == .inserted(id: harness.itemsNewestFirst()[0].id))
    }

    @Test("无限档位一条都不删")
    func unlimitedRetentionKeepsEverything() async throws {
        let harness = try ClipboardHarness(retention: .unlimited)
        harness.pasteboard.simulateCopy(text: "ancient")
        await harness.pollAndWait()
        let item = try #require(harness.itemsNewestFirst().first)
        item.lastActivityAt = Date().addingTimeInterval(-400 * 24 * 3600)
        try harness.context.save()

        await harness.manager.performMaintenance()

        #expect(harness.itemsNewestFirst().count == 1)
        #expect(!harness.recorder.events.contains(.trimmed))
    }

    @Test("过期条目超过一批时全部裁掉，且只广播一次")
    func trimsInBatches() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth) { context in
            let expiredAt = Date().addingTimeInterval(-40 * 24 * 3600)
            for index in 0..<1100 {
                let item = ClipboardItem(kind: .text, text: "old \(index)")
                item.lastActivityAt = expiredAt
                context.insert(item)
            }
            try context.save()
        }

        // 等启动裁剪本身落定，避免用事件轮询去猜它是否还在跑。
        await harness.manager.waitForPendingMaintenance()
        #expect(harness.itemsNewestFirst().isEmpty)
        #expect(harness.recorder.events == [.trimmed])

        await harness.manager.performMaintenance()
        #expect(harness.recorder.events == [.trimmed], "空库再裁剪不应重复广播")
    }

    @Test("面板可见时维护挂起，收起后补跑")
    func defersWhilePanelVisible() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth)
        await harness.manager.waitForPendingMaintenance()

        let expired = ClipboardItem(kind: .text, text: "old")
        expired.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
        harness.context.insert(expired)
        try harness.context.save()

        harness.manager.canRunMaintenance = { false }
        await harness.manager.performMaintenance()
        #expect(harness.itemsNewestFirst().map(\.text) == ["old"])

        harness.manager.canRunMaintenance = { true }
        harness.manager.runDeferredMaintenanceIfNeeded()
        #expect(await Wait.until { harness.recorder.events.contains(.trimmed) })
        #expect(harness.itemsNewestFirst().isEmpty)
    }

    @Test("置顶条目即使过期也不裁剪")
    func keepsPinnedEvenWhenExpired() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth)
        harness.pasteboard.simulateCopy(text: "pinned")
        await harness.pollAndWait()
        harness.pasteboard.simulateCopy(text: "expired")
        await harness.pollAndWait()

        let pinned = try #require(harness.itemsNewestFirst().first { $0.text == "pinned" })
        pinned.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
        pinned.pinnedAt = Date()
        let expired = try #require(harness.itemsNewestFirst().first { $0.text == "expired" })
        expired.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
        try harness.context.save()

        await harness.manager.performMaintenance()

        #expect(harness.itemsNewestFirst().map(\.text) == ["pinned"])
        #expect(harness.recorder.events.contains(.trimmed))
    }

    @Test("已分组条目即使过期也不裁剪")
    func keepsGroupedEvenWhenExpired() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth)
        harness.pasteboard.simulateCopy(text: "grouped")
        await harness.pollAndWait()
        harness.pasteboard.simulateCopy(text: "expired")
        await harness.pollAndWait()

        let grouped = try #require(harness.itemsNewestFirst().first { $0.text == "grouped" })
        grouped.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
        grouped.collectionID = UUID()
        let expired = try #require(harness.itemsNewestFirst().first { $0.text == "expired" })
        expired.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
        try harness.context.save()

        await harness.manager.performMaintenance()

        #expect(harness.itemsNewestFirst().map(\.text) == ["grouped"])
        #expect(harness.recorder.events.contains(.trimmed))
    }

    @Test("清空历史保留置顶与已分组条目")
    func clearAllKeepsPinnedAndGrouped() async throws {
        let harness = try ClipboardHarness(retention: .unlimited)
        harness.pasteboard.simulateCopy(text: "pinned")
        await harness.pollAndWait()
        harness.pasteboard.simulateCopy(text: "grouped")
        await harness.pollAndWait()
        harness.pasteboard.simulateCopy(text: "plain")
        await harness.pollAndWait()

        let pinned = try #require(harness.itemsNewestFirst().first { $0.text == "pinned" })
        pinned.pinnedAt = Date()
        let grouped = try #require(harness.itemsNewestFirst().first { $0.text == "grouped" })
        grouped.collectionID = UUID()
        try harness.context.save()

        await harness.manager.clearAll()

        #expect(Set(harness.itemsNewestFirst().map(\.text)) == Set(["pinned", "grouped"]))
        #expect(harness.recorder.events.last == .cleared)
    }

    @Test("启动时就按当前保留时长裁一次")
    func trimsOnLaunch() async throws {
        let harness = try ClipboardHarness(retention: .oneMonth) { context in
            let expired = ClipboardItem(kind: .text, text: "left over")
            expired.lastActivityAt = Date().addingTimeInterval(-40 * 24 * 3600)
            context.insert(expired)
            try context.save()
        }

        await harness.manager.waitForPendingMaintenance()
        #expect(harness.itemsNewestFirst().isEmpty)
        #expect(harness.recorder.events == [.trimmed])
    }
}
