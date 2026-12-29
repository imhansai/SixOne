//  HistoryListRefreshTests.swift
//  SixOneTests

import Foundation
import SwiftData
import Testing
@testable import SixOne

/// 刷新策略：顶部立刻重载，深处保留窗口、回顶再补；Harness 自带总线，可并行。
@Suite("历史列表刷新策略")
@MainActor
struct HistoryListRefreshTests {
    @Test("查询词归一化后一致才算已生效")
    func matchesNormalizedQuery() async throws {
        let harness = try Harness(itemCount: 3)

        #expect(harness.store.matchesQuery(""))
        #expect(harness.store.matchesQuery("  \n "))
        #expect(!harness.store.matchesQuery("任意词"))

        harness.store.setSearchQuery("复制")
        #expect(harness.store.isSearching)
        #expect(harness.store.matchesQuery("复制"))
        #expect(!harness.store.matchesQuery("复制 "))
    }

    @Test("分组数据变化后重载窗口")
    func reloadsAfterCollectionsChanged() async throws {
        let harness = try Harness(itemCount: 3)
        await harness.store.loadLatestAndWait()
        let revision = harness.store.dataRevision

        harness.events.post(.collectionsChanged)

        #expect(await Wait.until { harness.store.dataRevision != revision })
    }

    @Test("停在顶部时收到新拷贝立刻重载")
    func refreshesAtTop() async throws {
        let harness = try Harness(itemCount: 250)
        await harness.store.loadLatestAndWait()
        harness.store.noteTopVisibleIndex(0)
        let revision = harness.store.dataRevision

        try harness.copy("新条目")
        await settle(harness.store)

        #expect(harness.store.dataRevision != revision)
    }

    @Test("滚到深处收到新拷贝不动窗口，回到顶部才重载")
    func defersRefreshWhileDeep() async throws {
        let harness = try Harness(itemCount: 250)
        await harness.store.loadLatestAndWait()
        harness.store.noteTopVisibleIndex(50)
        let anchoredTop = harness.store.rows.first?.id
        let revision = harness.store.dataRevision

        try harness.copy("新条目")
        await settle(harness.store)

        #expect(harness.store.rows.first?.id == anchoredTop)
        #expect(harness.store.dataRevision == revision)

        harness.store.noteTopVisibleIndex(0)
        await harness.store.waitForPendingLoad()
        #expect(harness.store.dataRevision != revision)
        #expect(harness.store.rows.first?.id != anchoredTop)
    }

    @Test("收起期间的拷贝直接在收起时落定，不必等回到顶部")
    func refreshesWhileHidden() async throws {
        let harness = try Harness(itemCount: 250)
        await harness.store.loadLatestAndWait()
        harness.store.noteTopVisibleIndex(120)
        let revision = harness.store.dataRevision
        let anchoredTop = harness.store.rows.first?.id

        harness.store.setListVisible(false)
        let newID = try harness.copy("收起期间的新条目")
        await settle(harness.store)

        #expect(harness.store.dataRevision != revision, "收起期间的数据变化被攒住了")
        #expect(harness.store.rows.first?.id == newID, "窗口没有换成最新一窗")
        #expect(harness.store.rows.first?.id != anchoredTop)
    }

    @Test("收起期间的新复制记为「唤出回顶部」，看着的时候来的不算")
    func tracksNewContentWhileHidden() async throws {
        let harness = try Harness(itemCount: 250)
        await harness.store.loadLatestAndWait()
        harness.store.noteTopVisibleIndex(120)

        try harness.copy("看着的时候来的")
        await settle(harness.store)
        #expect(!harness.store.takeNewContentWhileHidden())

        harness.store.setListVisible(false)
        try harness.copy("收起的时候来的")
        await settle(harness.store)

        #expect(harness.store.takeNewContentWhileHidden())
        #expect(!harness.store.takeNewContentWhileHidden(), "标记只能取一次")
    }

    @Test("收起期间的面板内触达置顶不算新内容，深浏览的位置照旧恢复")
    func ignoresTouchWhileHidden() async throws {
        let harness = try Harness(itemCount: 3)
        await harness.store.loadLatestAndWait()
        harness.store.setListVisible(false)

        harness.events.post(.touched(id: harness.itemIDs[0]))
        // 事件处理延后一跳；等条目真的置顶，才能确认它已被消费。
        #expect(await Wait.until { harness.store.rows.first?.id == harness.itemIDs[0] })

        #expect(!harness.store.takeNewContentWhileHidden())
    }

    @Test("收起期间外部复制命中已有条目（去重置顶）也算新内容")
    func tracksExternalTouchWhileHidden() async throws {
        let harness = try Harness(itemCount: 3)
        await harness.store.loadLatestAndWait()
        harness.store.setListVisible(false)

        harness.events.post(.touched(id: harness.itemIDs[0], isExternal: true))
        #expect(await Wait.until { harness.store.rows.first?.id == harness.itemIDs[0] })

        #expect(harness.store.takeNewContentWhileHidden())
    }

    @Test("收起期间新内容到达：复位钩子接管后按无条件整窗加载，不按旧搜索词重查")
    func hiddenNewContentResetHookTakesOver() async {
        let old = HistoryRow.stub(title: "旧")
        let fresh = HistoryRow.stub(title: "新")
        let repository = FakeHistoryRepository(rowsByQuery: ["词": [old]])
        await repository.setRows([fresh, old], for: "")
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)
        let searchState = SearchState()
        let session = PanelSearchSession(
            store: store,
            searchState: searchState,
            navigationState: NavigationState()
        )
        var calls = 0
        store.onNewContentWhileHidden = {
            calls += 1
            return session.resetToHistoryList()
        }
        searchState.text = "词"
        session.syncToStore()
        await store.waitForPendingLoad()
        store.setListVisible(false)

        events.post(.inserted(id: fresh.id))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(calls == 1)
        #expect(searchState.text == "")
        #expect(store.query == "")
        #expect(store.rows.map(\.id) == [fresh.id, old.id])
        #expect(store.hasNewContentWhileHidden)
        let queries = await repository.requestedQueries
        #expect(queries == ["词", ""], "接管后不该再按旧词重查一次")
    }

    @Test("复位钩子拒绝接管时保留原有搜索刷新")
    func hiddenNewContentResetHookDeclined() async {
        let row = HistoryRow.stub(title: "命中")
        let repository = FakeHistoryRepository(rowsByQuery: ["词": [row]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)
        store.setSearchQuery("词")
        await store.waitForPendingLoad()
        store.setListVisible(false)
        var calls = 0
        store.onNewContentWhileHidden = {
            calls += 1
            return false
        }

        events.post(.inserted(id: UUID()))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(calls == 1)
        #expect(store.query == "词")
        #expect(store.hasNewContentWhileHidden)
        let queries = await repository.requestedQueries
        #expect(queries == ["词", "词"])
    }

    @Test("面板可见时新内容不触发收起期复位钩子")
    func visibleNewContentSkipsResetHook() async {
        let first = HistoryRow.stub(title: "A")
        let fresh = HistoryRow.stub(title: "B")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first, fresh]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)
        await store.loadLatestAndWait()
        var calls = 0
        store.onNewContentWhileHidden = {
            calls += 1
            return true
        }

        events.post(.inserted(id: fresh.id))
        await store.waitForPendingEvents()

        #expect(calls == 0)
        #expect(store.rows.map(\.id) == [fresh.id, first.id])
    }

    @Test("窗口外的旧条目被触达后重载并置顶")
    func refreshesWhenTouchedItemOutsideWindow() async throws {
        let harness = try Harness(itemCount: 1005)
        await harness.store.loadLatestAndWait()
        let outsideID = harness.itemIDs[0]
        #expect(!harness.store.rows.contains { $0.id == outsideID }, "前置现场不对：旧条目不该在窗口里")

        try harness.touch(outsideID)
        await settle(harness.store)

        #expect(harness.store.rows.first?.id == outsideID, "触达后旧条目没有置顶到最新一窗")
    }

    @Test("收起时把已经攒下的刷新补上")
    func flushesPendingRefreshOnHide() async throws {
        let harness = try Harness(itemCount: 250)
        await harness.store.loadLatestAndWait()
        harness.store.noteTopVisibleIndex(120)
        let revision = harness.store.dataRevision

        let newID = try harness.copy("深处攒下的新条目")
        await settle(harness.store)
        #expect(harness.store.dataRevision == revision, "看着深处时不该动窗口")

        harness.store.setListVisible(false)
        await settle(harness.store)
        #expect(harness.store.dataRevision != revision, "收起没有补上攒下的刷新")
        #expect(harness.store.rows.first?.id == newID)
    }

    @Test("停在下方清空历史也立刻变空，不必滚回顶部")
    func clearsImmediatelyWhileDeep() async throws {
        let harness = try Harness(itemCount: 250)
        await harness.store.loadLatestAndWait()
        harness.store.noteTopVisibleIndex(120)
        #expect(!harness.store.rows.isEmpty)

        try harness.clearAll()
        await settle(harness.store)

        #expect(harness.store.rows.isEmpty)
        #expect(!harness.store.hasOlder)

        try harness.copy("清空后的第一条")
        await settle(harness.store)
        #expect(harness.store.rows.count == 1)
    }

    @Test("清空后失效条目不再被当成还在，预览与选中据此收尾")
    func itemExistenceProbe() async throws {
        let harness = try Harness(itemCount: 3)
        let firstID = harness.itemIDs[0]

        #expect(await harness.store.itemExists(id: firstID))
        #expect(!(await harness.store.itemExists(id: UUID())))

        try harness.clearAll()
        await settle(harness.store)

        #expect(!(await harness.store.itemExists(id: firstID)))
    }

    @Test("读库失败：保留旧行，但把失败标出来")
    func reportsReadFailure() async throws {
        let repository = FakeHistoryRepository(rowsByQuery: ["": [.stub(title: "第一条")]])
        let store = HistoryListStore(repository: repository, events: ClipboardHistoryEventBus())

        await store.loadLatestAndWait()
        #expect(!store.didFailToLoad)
        #expect(store.rows.count == 1)

        // 须标出失败，否则界面会误报空历史。
        await repository.startFailing()
        await store.loadLatestAndWait()

        #expect(store.didFailToLoad)
        #expect(store.rows.count == 1, "读失败时应保留上一批行")

        await repository.stopFailing()
        await store.loadLatestAndWait()

        #expect(!store.didFailToLoad)
    }

    @Test("连续触达按发布顺序处理：后触达的条目最终在顶部")
    func serializesTouchEvents() async {
        let first = HistoryRow.stub(title: "A")
        let second = HistoryRow.stub(title: "B")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first, second]])
        await repository.setRowDelay(.milliseconds(200), for: first.id)
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        await store.loadLatestAndWait()
        #expect(store.rows.map(\.id) == [first.id, second.id])

        events.post(.touched(id: first.id))
        events.post(.touched(id: second.id))

        // 两个单行刷新都返回后再断言：旧实现并发跑，先返回的 B 会被后返回的 A 顶下去。
        #expect(await repository.waitUntilRowsReturned(2))
        #expect(store.rows.map(\.id) == [second.id, first.id])
    }

    @Test("别名变化原位刷新行，不改顺序")
    func refreshesRowInPlaceForAlias() async {
        let first = HistoryRow.stub(title: "A")
        let second = HistoryRow.stub(title: "B")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first, second]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        await store.loadLatestAndWait()
        let aliased = HistoryRow.stub(title: first.title ?? "", id: first.id, alias: "别名")
        await repository.setRows([aliased, second], for: "")
        events.post(.rowUpdated(id: first.id))

        #expect(await repository.waitUntilRowsReturned(1))
        #expect(store.rows.map(\.id) == [first.id, second.id])
        #expect(store.rows.first?.alias == "别名")
    }

    @Test("搜索态下别名仍匹配：原位刷新，不整窗重查")
    func refreshesRowInPlaceForAliasWhileSearching() async {
        let row = HistoryRow.stub(title: "A")
        let repository = FakeHistoryRepository(rowsByQuery: ["词": [row]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        store.setSearchQuery("词")
        await store.waitForPendingLoad()
        let queriesBefore = await repository.requestedQueries.count
        let aliased = HistoryRow.stub(title: "A", id: row.id, alias: "别名")
        await repository.setRows([aliased], for: "词")

        events.post(.rowUpdated(id: row.id))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(await repository.requestedQueries.count == queriesBefore, "仍匹配时不该整窗重查")
        #expect(await repository.waitUntilRowsReturned(1))
        #expect(store.rows.first?.alias == "别名")
    }

    @Test("搜索态下别名导致不再匹配：整窗重查")
    func reloadsWindowWhenAliasLeavesResults() async {
        let row = HistoryRow.stub(title: "A")
        let repository = FakeHistoryRepository(rowsByQuery: ["词": [row]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        store.setSearchQuery("词")
        await store.waitForPendingLoad()
        let queriesBefore = await repository.requestedQueries.count

        await repository.setRows([], for: "词")
        events.post(.rowUpdated(id: row.id))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(await repository.requestedQueries.count == queriesBefore + 1)
        #expect(store.rows.isEmpty)
    }

    @Test("搜索态下窗口外条目因别名进入结果：整窗重查")
    func reloadsWindowWhenAliasJoinsResults() async {
        let visible = HistoryRow.stub(title: "A")
        let edited = HistoryRow.stub(title: "B")
        let repository = FakeHistoryRepository(rowsByQuery: ["词": [visible]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        store.setSearchQuery("词")
        await store.waitForPendingLoad()
        let queriesBefore = await repository.requestedQueries.count

        await repository.setRows([visible, edited], for: "词")
        events.post(.rowUpdated(id: edited.id))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(await repository.requestedQueries.count == queriesBefore + 1)
        #expect(store.rows.map(\.id) == [visible.id, edited.id])
    }

    @Test("新增条目增量插入，不重取整窗")
    func insertsNewRowIncrementally() async {
        let first = HistoryRow.stub(title: "A")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        await store.loadLatestAndWait()
        let queriesBefore = await repository.requestedQueries.count

        let inserted = HistoryRow.stub(title: "B")
        await repository.setRows([inserted, first], for: "")
        events.post(.inserted(id: inserted.id))

        #expect(await Wait.until { store.rows.first?.id == inserted.id })
        #expect(store.rows.map(\.id) == [inserted.id, first.id])
        #expect(await repository.requestedQueries.count == queriesBefore, "新增不应触发整窗重载")
    }

    @Test("删除与在途整窗加载并发：迟到的旧结果不能把行加回来")
    func deletedRowIsNotRestoredByInFlightLoad() async {
        let first = HistoryRow.stub(title: "A")
        let second = HistoryRow.stub(title: "B")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first, second]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)

        await store.loadLatestAndWait()
        #expect(store.rows.map(\.id) == [first.id, second.id])

        // 让下一次整窗加载慢返回，再在它落定前删掉 A。
        await repository.setQueryDelay(.milliseconds(300), for: "")
        events.post(.trimmed)
        events.post(.deleted(id: first.id))

        #expect(await repository.waitUntilReturnedCount(2))
        #expect(store.rows.map(\.id) == [second.id])
    }

    @Test("删除中间行后从更旧条目补位，窗口保持满额")
    func backfillsAfterDeletingMiddleRow() async throws {
        let harness = try Harness(itemCount: 1005)
        await harness.store.loadLatestAndWait()
        #expect(harness.store.rows.count == harness.store.windowLimit)
        #expect(harness.store.rows.last?.id == harness.itemIDs[5])

        try harness.delete(harness.itemIDs[500])
        await settle(harness.store)

        #expect(harness.store.rows.count == harness.store.windowLimit, "删除后窗口缩水了")
        #expect(harness.store.hasOlder)
        #expect(harness.store.rows.last?.id == harness.itemIDs[4], "没有补进更旧的条目")
    }

    @Test("删除窗口最后一行也补位，列表不缩短")
    func backfillsAfterDeletingLastVisibleRow() async throws {
        let harness = try Harness(itemCount: 1005)
        await harness.store.loadLatestAndWait()
        let last = try #require(harness.store.rows.last)
        #expect(last.id == harness.itemIDs[5])

        try harness.delete(last.id)
        await settle(harness.store)

        #expect(harness.store.rows.count == harness.store.windowLimit)
        #expect(harness.store.rows.last?.id == harness.itemIDs[4])
        #expect(harness.store.hasOlder)
    }

    @Test("库里没有更旧条目时删除后不再补位")
    func shrinksWhenNoOlderRows() async throws {
        let harness = try Harness(itemCount: 1000)
        await harness.store.loadLatestAndWait()
        #expect(!harness.store.hasOlder)

        try harness.delete(harness.itemIDs[500])
        await settle(harness.store)

        #expect(harness.store.rows.count == harness.store.windowLimit - 1)
        #expect(!harness.store.hasOlder)
    }

    @Test("补位到库底后 hasOlder 归零，列表停在真实条数")
    func clearsOlderFlagWhenBackfillExhaustsLibrary() async throws {
        let harness = try Harness(itemCount: 1001)
        await harness.store.loadLatestAndWait()
        #expect(harness.store.hasOlder)

        try harness.delete(harness.itemIDs[500])
        await settle(harness.store)

        #expect(harness.store.rows.count == harness.store.windowLimit)
        #expect(harness.store.rows.last?.id == harness.itemIDs[0])
        #expect(!harness.store.hasOlder)
    }

    @Test("连续删除逐次补位，窗口始终满额")
    func keepsWindowFullAcrossConsecutiveDeletions() async throws {
        let harness = try Harness(itemCount: 1003)
        await harness.store.loadLatestAndWait()
        #expect(harness.store.rows.last?.id == harness.itemIDs[3])

        for step in 1...3 {
            let target = try #require(harness.store.rows.last)
            try harness.delete(target.id)
            await settle(harness.store)
            #expect(
                harness.store.rows.count == harness.store.windowLimit,
                "第 \(step) 次删除后窗口缩水了"
            )
        }

        #expect(harness.store.rows.last?.id == harness.itemIDs[0])
        #expect(!harness.store.hasOlder)
    }

    @Test("搜索态删除同样从命中结果补位")
    func backfillsWhileSearching() async throws {
        let harness = try Harness(itemCount: 1005)
        harness.store.setSearchQuery("条目")
        await harness.store.waitForPendingLoad()
        #expect(harness.store.hasOlder)
        let last = try #require(harness.store.rows.last)

        try harness.delete(last.id)
        await settle(harness.store)

        #expect(harness.store.rows.count == harness.store.windowLimit)
        #expect(harness.store.rows.last?.id == harness.itemIDs[4])
    }

    @Test("换词加载未落定时删除：不拿旧行补新词")
    func deletionDuringQuerySwitchWaitsForNewWindow() async {
        let first = HistoryRow.stub(title: "旧一")
        let second = HistoryRow.stub(title: "旧二")
        let matches = [HistoryRow.stub(title: "新一"), HistoryRow.stub(title: "新二")]
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first, second], "词": matches])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)
        await store.loadLatestAndWait()
        await repository.setQueryDelay(.milliseconds(100), for: "词")

        store.setSearchQuery("词")
        events.post(.deleted(id: first.id))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(store.rows.map(\.title) == ["新一", "新二"], "旧窗口混进了新词结果")
    }

    @Test("换词加载未落定时触达：不作用在旧结果上")
    func touchDuringQuerySwitchWaitsForNewWindow() async {
        let old = HistoryRow.stub(title: "旧一")
        let match = HistoryRow.stub(title: "新一")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [old], "词": [match]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)
        await store.loadLatestAndWait()
        await repository.setQueryDelay(.milliseconds(100), for: "词")

        store.setSearchQuery("词")
        events.post(.touched(id: old.id))
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()

        #expect(store.rows.map(\.title) == ["新一"], "旧搜索结果混进了新查询")
    }

    @Test("置顶条目排在窗口最前，新捕获插在置顶段之后")
    func pinnedRowsStayAboveUnpinned() async throws {
        let harness = try Harness(itemCount: 3)
        try harness.pin(harness.itemIDs[1], notify: false)
        await harness.store.loadLatestAndWait()

        #expect(harness.store.rows.map(\.id) == [
            harness.itemIDs[1], harness.itemIDs[2], harness.itemIDs[0],
        ])
        #expect(harness.store.pinnedRowCount == 1)

        let newID = try harness.copy("新条目")
        await settle(harness.store)

        #expect(harness.store.rows.map(\.id) == [
            harness.itemIDs[1], newID, harness.itemIDs[2], harness.itemIDs[0],
        ])
        #expect(harness.store.pinnedRowCount == 1)
    }

    @Test("触达置顶条目原位刷新，不改变置顶段顺序")
    func touchingPinnedRowKeepsPinOrder() async throws {
        let harness = try Harness(itemCount: 3)
        try harness.pin(harness.itemIDs[0], at: Date(timeIntervalSince1970: 100), notify: false)
        try harness.pin(harness.itemIDs[1], at: Date(timeIntervalSince1970: 200), notify: false)
        await harness.store.loadLatestAndWait()
        #expect(harness.store.rows.map(\.id) == [
            harness.itemIDs[1], harness.itemIDs[0], harness.itemIDs[2],
        ])

        try harness.touch(harness.itemIDs[0])
        await settle(harness.store)

        #expect(harness.store.rows.map(\.id) == [
            harness.itemIDs[1], harness.itemIDs[0], harness.itemIDs[2],
        ], "触达置顶条目不应改变置顶段顺序")
        #expect(harness.store.pinnedRowCount == 2)
    }

    @Test("删除置顶条目只移除该行，不从未置顶补位")
    func deletingPinnedRowDoesNotBackfill() async throws {
        let harness = try Harness(itemCount: 3)
        try harness.pin(harness.itemIDs[1], notify: false)
        await harness.store.loadLatestAndWait()

        try harness.delete(harness.itemIDs[1])
        await settle(harness.store)

        #expect(harness.store.rows.map(\.id) == [harness.itemIDs[2], harness.itemIDs[0]])
        #expect(harness.store.pinnedRowCount == 0)
    }

    @Test("删除未置顶补位时，置顶行不占用窗口名额")
    func backfillIgnoresPinnedRows() async throws {
        let harness = try Harness(itemCount: 1005)
        try harness.pin(harness.itemIDs[1004], notify: false)
        await harness.store.loadLatestAndWait()
        #expect(harness.store.rows.count == harness.store.windowLimit + 1)
        #expect(harness.store.pinnedRowCount == 1)

        try harness.delete(harness.itemIDs[500])
        await settle(harness.store)

        #expect(
            harness.store.rows.count == harness.store.windowLimit + 1,
            "删除后置顶段之外的窗口缩水了"
        )
        #expect(harness.store.rows.last?.id == harness.itemIDs[3], "没有补进更旧的条目")
    }

    @Test("置顶状态变化触发整窗重载，置顶段边界更新")
    func reloadsAfterPinChanged() async {
        let first = HistoryRow.stub(title: "A")
        let second = HistoryRow.stub(title: "B")
        let repository = FakeHistoryRepository(rowsByQuery: ["": [first, second]])
        let events = ClipboardHistoryEventBus()
        let store = HistoryListStore(repository: repository, events: events)
        await store.loadLatestAndWait()
        let queriesBefore = await repository.requestedQueries.count

        await repository.setRows([
            HistoryRow.stub(title: "A", id: first.id, isPinned: true),
            second,
        ], for: "")
        events.post(.pinChanged(id: first.id))
        await settle(store)

        #expect(await repository.requestedQueries.count == queriesBefore + 1)
        #expect(store.rows.map(\.id) == [first.id, second.id])
        #expect(store.pinnedRowCount == 1)
    }

    @Test("调整置顶顺序后整窗重载，列表按新顺序展示")
    func reordersPinnedRowsAfterSwap() async throws {
        let harness = try Harness(itemCount: 3)
        let writer = ClipboardHistoryWriter(
            container: harness.container,
            events: harness.events
        )
        #expect(writer.setPinned(id: harness.itemIDs[0], isPinned: true))
        #expect(writer.setPinned(id: harness.itemIDs[1], isPinned: true))
        await settle(harness.store)
        #expect(harness.store.rows.prefix(2).map(\.id) == [
            harness.itemIDs[1], harness.itemIDs[0],
        ])
        #expect(harness.store.pinnedRowCount == 2)

        #expect(writer.swapPinnedOrder(id: harness.itemIDs[0], with: harness.itemIDs[1]))
        await settle(harness.store)
        #expect(harness.store.rows.prefix(2).map(\.id) == [
            harness.itemIDs[0], harness.itemIDs[1],
        ])
    }

    /// 等事件链及其挂起的加载落定；固定轮询或 sleep 都等不准。
    private func settle(_ store: HistoryListStore) async {
        await store.waitForPendingEvents()
        await store.waitForPendingLoad()
    }

    /// 内存库 + 列表数据源；容器由本结构持有，避免中途释放。
    private struct Harness {
        let container: ModelContainer
        let context: ModelContext
        let events: ClipboardHistoryEventBus
        let store: HistoryListStore
        let itemIDs: [UUID]

        init(itemCount: Int) throws {
            let schema = Schema([ClipboardItem.self])
            container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
            )
            context = container.mainContext
            let events = ClipboardHistoryEventBus()
            self.events = events
            var ids: [UUID] = []
            for index in 0..<itemCount {
                let item = ClipboardItem(kind: .text, text: "条目 \(index)")
                context.insert(item)
                ids.append(item.id)
            }
            try context.save()
            itemIDs = ids
            store = HistoryListStore(
                repository: SwiftDataHistoryRepository(container: container),
                events: events
            )
        }

        @discardableResult
        func copy(_ text: String) throws -> UUID {
            let item = ClipboardItem(kind: .text, text: text)
            context.insert(item)
            try context.save()
            events.post(.inserted(id: item.id))
            return item.id
        }

        func delete(_ id: UUID) throws {
            let descriptor = FetchDescriptor<ClipboardItem>(
                predicate: #Predicate { $0.id == id }
            )
            guard let item = try context.fetch(descriptor).first else { return }
            context.delete(item)
            try context.save()
            events.post(.deleted(id: id))
        }

        func touch(_ id: UUID) throws {
            let descriptor = FetchDescriptor<ClipboardItem>(
                predicate: #Predicate { $0.id == id }
            )
            guard let item = try context.fetch(descriptor).first else { return }
            item.recencyID = OrderedUUID.make()
            item.lastActivityAt = Date()
            try context.save()
            events.post(.touched(id: id))
        }

        func pin(_ id: UUID, at date: Date = Date(), notify: Bool = true) throws {
            let descriptor = FetchDescriptor<ClipboardItem>(
                predicate: #Predicate { $0.id == id }
            )
            guard let item = try context.fetch(descriptor).first else { return }
            item.pinnedAt = date
            try context.save()
            if notify { events.post(.pinChanged(id: id)) }
        }

        func clearAll() throws {
            for item in try context.fetch(FetchDescriptor<ClipboardItem>()) {
                context.delete(item)
            }
            try context.save()
            events.post(.cleared)
        }
    }
}
