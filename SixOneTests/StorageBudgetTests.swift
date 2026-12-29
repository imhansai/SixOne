//  StorageBudgetTests.swift
//  SixOneTests
//  外部存储预算：只删能真正释放磁盘的未置顶且未分组条目，且永远保留最新一条可裁剪条目。

import Foundation
import SwiftData
import Testing
@testable import SixOne

@Suite("外部存储预算")
@MainActor
struct StorageBudgetTests {
    @Test("外部存储目录由库文件名推导")
    func externalDirectoryPath() {
        let url = ExternalStorageDirectory.url(
            forStoreAt: URL(fileURLWithPath: "/tmp/sixone/SixOne.store")
        )
        #expect(url.path == "/tmp/sixone/.SixOne_SUPPORT/_EXTERNAL_DATA")
    }

    @Test("未超预算：不删条目")
    func keepsEverythingUnderBudget() async throws {
        let fixture = try BudgetFixture(imageCount: 20, textCount: 0, byteBudget: 20_000)

        let result = await fixture.trim()

        #expect(result.deletedCount == 0)
        #expect(fixture.remainingCount == 20)
    }

    @Test("超预算：从最旧的外部存储条目开始删，最新一条永远保留")
    func trimsOldestFirstAndKeepsNewest() async throws {
        let fixture = try BudgetFixture(imageCount: 200, textCount: 0, byteBudget: 10_000)

        let result = await fixture.trim()

        // 每条 100 字节：删两批 50 条后正好落到预算内。
        #expect(result.deletedCount == 100)
        #expect(fixture.remainingCount == 100)
        #expect(fixture.contains(id: fixture.newestID))
    }

    @Test("只删外部存储条目：纯文本历史不受影响")
    func leavesTextOnlyRowsAlone() async throws {
        let fixture = try BudgetFixture(imageCount: 10, textCount: 10, byteBudget: 0)

        _ = await fixture.trim()

        #expect(fixture.imageCount == 0)
        #expect(fixture.textCount == 10)
    }

    @Test("最新一条本身超预算：不删它，只清掉更旧的")
    func neverDeletesNewestEvenWhenOverBudget() async throws {
        let fixture = try BudgetFixture(imageCount: 5, textCount: 0, byteBudget: 0)

        _ = await fixture.trim()

        #expect(fixture.remainingCount == 1)
        #expect(fixture.contains(id: fixture.newestID))
    }

    @Test("设为无限时不裁剪")
    func unlimitedBudgetKeepsEverything() async throws {
        let fixture = try BudgetFixture(imageCount: 5, textCount: 0, byteBudget: nil)

        let result = await fixture.trim()

        #expect(result.deletedCount == 0)
        #expect(fixture.remainingCount == 5)
    }

    @Test("置顶条目不参与外部存储预算裁剪")
    func keepsPinnedRowsOutOfBudgetTrim() async throws {
        let fixture = try BudgetFixture(
            imageCount: 5,
            textCount: 0,
            byteBudget: 0,
            pinnedIndex: 0
        )

        let result = await fixture.trim()
        let pinnedID = try #require(fixture.pinnedID)

        #expect(result.deletedCount == 3)
        #expect(fixture.remainingCount == 2)
        #expect(fixture.contains(id: pinnedID))
        #expect(fixture.contains(id: fixture.newestID))
    }

    @Test("最新条目恰好置顶时，仍保留最新一条未置顶条目")
    func keepsNewestUnpinnedWhenNewestIsPinned() async throws {
        let fixture = try BudgetFixture(
            imageCount: 5,
            textCount: 0,
            byteBudget: 200,
            pinnedIndex: 4
        )

        let result = await fixture.trim()
        let pinnedID = try #require(fixture.pinnedID)

        #expect(result.deletedCount == 3)
        #expect(fixture.remainingCount == 2)
        #expect(fixture.contains(id: pinnedID))
        #expect(
            fixture.contains(id: fixture.newestEligibleID),
            "最新未置顶条目被误删了"
        )
    }

    @Test("已分组条目不参与外部存储预算裁剪")
    func keepsGroupedRowsOutOfBudgetTrim() async throws {
        let fixture = try BudgetFixture(
            imageCount: 5,
            textCount: 0,
            byteBudget: 0,
            groupedIndex: 0
        )

        let result = await fixture.trim()
        let groupedID = try #require(fixture.groupedID)

        #expect(result.deletedCount == 3)
        #expect(fixture.remainingCount == 2)
        #expect(fixture.contains(id: groupedID))
        #expect(fixture.contains(id: fixture.newestEligibleID))
    }

    @Test("最新条目恰好已分组时，仍保留最新一条未置顶且未分组条目")
    func keepsNewestEligibleWhenNewestIsGrouped() async throws {
        let fixture = try BudgetFixture(
            imageCount: 5,
            textCount: 0,
            byteBudget: 200,
            groupedIndex: 4
        )

        let result = await fixture.trim()
        let groupedID = try #require(fixture.groupedID)

        #expect(result.deletedCount == 3)
        #expect(fixture.remainingCount == 2)
        #expect(fixture.contains(id: groupedID))
        #expect(
            fixture.contains(id: fixture.newestEligibleID),
            "最新未置顶且未分组条目被误删了"
        )
    }
}

@MainActor
private struct BudgetFixture {
    let container: ModelContainer
    let context: ModelContext
    let maintenance: HistoryMaintenance
    let newestID: UUID
    let newestEligibleID: UUID
    let pinnedID: UUID?
    let groupedID: UUID?
    let byteBudget: Int64?

    init(
        imageCount: Int,
        textCount: Int,
        byteBudget: Int64?,
        pinnedIndex: Int? = nil,
        groupedIndex: Int? = nil
    ) throws {
        let schema = Schema([ClipboardItem.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext

        var newestID = UUID()
        var newestEligibleID = UUID()
        var pinnedID: UUID?
        var groupedID: UUID?
        for index in 0..<imageCount {
            let item = ClipboardItem(kind: .image, imageData: Data([UInt8(index % 256)]))
            if index == pinnedIndex {
                item.pinnedAt = Date()
                pinnedID = item.id
            } else if index == groupedIndex {
                item.collectionID = UUID()
                groupedID = item.id
            } else {
                newestEligibleID = item.id
            }
            context.insert(item)
            newestID = item.id
        }
        for index in 0..<textCount {
            let item = ClipboardItem(kind: .text, text: "text \(index)")
            context.insert(item)
            newestID = item.id
        }
        try context.save()

        self.container = container
        self.context = context
        self.newestID = newestID
        self.newestEligibleID = newestEligibleID
        self.pinnedID = pinnedID
        self.groupedID = groupedID
        self.byteBudget = byteBudget
        self.maintenance = HistoryMaintenance(
            container: container,
            externalByteCount: { [container] in
                // 每条外部存储条目按 100 字节计，便于断言批次行为。
                let context = ModelContext(container)
                let count = (try? context.fetchCount(FetchDescriptor<ClipboardItem>(
                    predicate: #Predicate { $0.imageData != nil || $0.attributedTextData != nil }
                ))) ?? 0
                return Int64(count) * 100
            }
        )
    }

    func trim() async -> MaintenanceResult {
        await maintenance.trimToExternalStorageBudget(limit: byteBudget)
    }

    var remainingCount: Int {
        (try? context.fetchCount(FetchDescriptor<ClipboardItem>())) ?? 0
    }

    var imageCount: Int {
        (try? context.fetchCount(FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.imageData != nil }
        ))) ?? 0
    }

    var textCount: Int {
        (try? context.fetchCount(FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.kindRaw == "text" }
        ))) ?? 0
    }

    func contains(id: UUID) -> Bool {
        ((try? context.fetchCount(FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.id == id }
        ))) ?? 0) > 0
    }
}
