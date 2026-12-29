//  HistoryListStore.swift
//  SixOne
//  列表的数据源与刷新策略；读库在后台，主线程只换数组并通知视图。

import Foundation
import Observation
import os

/// 历史列表数据源：只取最近一窗行（浏览/搜索共用上限），更早的靠搜索回溯。
@Observable
final class HistoryListStore {
    private let repository: ClipboardHistoryRepository
    private let eventBus: ClipboardHistoryEventBus
    private var eventObservation: ClipboardHistoryEventBus.Observation?
    private let logger = AppLog.logger("HistoryList")
    let windowLimit = 1000
    private(set) var rows: [HistoryRow] = []
    /// `rows` 前段置顶行数；置顶段恒在未置顶窗口之前。
    private(set) var pinnedRowCount = 0
    private(set) var hasOlder = false
    private(set) var isLoading = false
    /// 最近一次加载是否失败；失败时保留旧 rows，文案由视图层给。
    private(set) var didFailToLoad = false
    private(set) var dataRevision = 0
    private var topVisibleIndex = 0
    private var needsTopRefresh = false
    /// 列表是否在屏幕上；收起后不再攒刷新，避免唤出时与 ⌘↑ 抢时序。
    private var isListVisible = true
    /// 收起期间来过新的复制；唤出时据此放弃旧滚动锚点，停到新的顶部。
    private var receivedNewContentWhileHidden = false
    /// 收起期间新内容到达时的复位钩子；返回 true 表示已启动整窗加载，跳过常规处理。
    @ObservationIgnored var onNewContentWhileHidden: (() -> Bool)?
    /// 排着或正在跑的事件处理数。
    @ObservationIgnored private var pendingEventWork = 0
    private(set) var query = ""
    /// 当前全部筛选条件；与 `query` 一起构成后台查询条件。
    private(set) var filter = HistoryFilter.none
    /// 有分组筛选；行内分组标记据此隐藏。
    var isGroupFiltering: Bool { !filter.collections.isEmpty }
    /// `rows` 对应的查询词；换词加载落定前沿用旧值。
    private var rowsQuery = ""
    private var rowsFilter = HistoryFilter.none
    var isSearching: Bool { !query.isEmpty }
    var isFiltering: Bool { filter.isActive }
    /// 当前完整查询条件；后台读与事件校验共用。
    var activeQuery: HistoryQuery {
        HistoryQuery(text: query, filter: filter)
    }

    /// `rows` 对应的完整查询，删除待接替时用。
    var rowsActiveQuery: HistoryQuery {
        HistoryQuery(text: rowsQuery, filter: rowsFilter)
    }

    /// `rows` 是否已对应当前完整查询。
    private var rowsMatchActiveQuery: Bool {
        rowsQuery == query && rowsFilter == filter
    }
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    /// 搜索摘要缓存；换查询词即清空。
    @ObservationIgnored private var excerptCache: [UUID: String] = [:]
    @ObservationIgnored private var excerptCacheQuery: String?
    /// 行窗口载入时的自然日。
    private var rowsLoadedOnDay = Calendar.current.startOfDay(for: Date())

    /// 日期筛选已跨日，窗口需重载。
    var hasStaleDateFilter: Bool {
        !filter.dateRanges.isEmpty
            && rowsLoadedOnDay < Calendar.current.startOfDay(for: Date())
    }

    init(repository: ClipboardHistoryRepository, events: ClipboardHistoryEventBus) {
        self.repository = repository
        self.eventBus = events
        // 推迟一轮主线程处理避免读到写库中间状态；串成任务链保证事件按发布顺序落定。
        eventObservation = events.observe { [weak self] event in
            guard let self else { return }
            self.pendingEventWork += 1
            let previous = self.eventTask
            self.eventTask = Task { [weak self] in
                await previous?.value
                guard let self else { return }
                await self.handle(event)
                self.pendingEventWork -= 1
            }
        }
    }

    isolated deinit {
        if let eventObservation {
            eventBus.removeObserver(eventObservation)
        }
    }

    // MARK: - 窗口加载

    func setSearchQuery(_ raw: String) {
        setQuery(HistoryQuery(
            text: Self.normalizedQuery(raw),
            filter: filter
        ))
    }

    /// 搜索词与筛选一次落定，只发一次查询。
    func setQuery(_ newQuery: HistoryQuery) {
        guard newQuery != activeQuery else { return }
        if newQuery.text != query {
            excerptCache.removeAll()
            excerptCacheQuery = nil
        }
        query = newQuery.text
        filter = newQuery.filter
        startWindowLoad()
    }

    func setFilter(_ newFilter: HistoryFilter) {
        setQuery(HistoryQuery(text: query, filter: newFilter))
    }

    /// 搜索词归一化：只把换行类字符转为空格，与 searchText 快照一致。
    static func normalizedQuery(_ raw: String) -> String {
        ClipboardItem.normalizedSearchText(raw) ?? ""
    }

    func matchesQuery(_ raw: String) -> Bool {
        Self.normalizedQuery(raw) == query
    }

    /// 完整条件是否已生效；搜索词调用方需先归一化。
    func matches(_ candidate: HistoryQuery) -> Bool {
        candidate.text == query && candidate.filter == filter
    }

    /// 重置并加载最近一窗；已在加载中则跳过。
    func loadLatest() {
        guard !isLoading else { return }
        startWindowLoad()
    }

    func loadLatestAndWait() async {
        startWindowLoad()
        await waitForPendingLoad()
    }

    private func startWindowLoad() {
        generation &+= 1
        let generation = self.generation
        let activeQuery = self.activeQuery
        isLoading = true
        needsTopRefresh = false
        // 不把 hasOlder 置回 false：随新结果一起更新，免得视口挤动。
        loadTask = Task { [weak self] in
            guard let self else { return }
            let window = await self.fetchWindow(query: activeQuery)
            guard generation == self.generation else { return }
            self.isLoading = false
            guard let window else {
                self.didFailToLoad = true
                return
            }
            self.didFailToLoad = false
            self.rows = window.pinned + window.unpinned
            self.pinnedRowCount = window.pinned.count
            self.rowsQuery = activeQuery.text
            self.rowsFilter = activeQuery.filter
            self.rowsLoadedOnDay = Calendar.current.startOfDay(for: Date())
            self.hasOlder = window.hasOlder
            self.dataRevision &+= 1
        }
    }

    func waitForPendingLoad() async {
        await loadTask?.value
    }

    /// 等已发布的事件链处理完；测试判断最终状态时用。
    func waitForPendingEvents() async {
        await eventTask?.value
    }

    /// 收到过尚未消费的收起期新复制。
    var hasNewContentWhileHidden: Bool { receivedNewContentWhileHidden }

    /// 还有事件排队或处理中。
    var hasPendingEvents: Bool { pendingEventWork > 0 }

    /// 读取当前搜索词下的正文摘要，按行与词缓存。
    func matchExcerpt(for id: UUID, query: String) async -> String? {
        guard !query.isEmpty else { return nil }
        if excerptCacheQuery != query {
            excerptCache.removeAll(keepingCapacity: true)
            excerptCacheQuery = query
        }
        if let cached = excerptCache[id] { return cached }
        do {
            guard let excerpt = try await repository.matchExcerpt(id: id, query: query) else {
                return nil
            }
            if excerptCacheQuery == query { excerptCache[id] = excerpt }
            return excerpt
        } catch {
            logger.error("读取搜索摘要失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// 记录视口顶行；深处攒下的刷新回到顶部再执行。
    func noteTopVisibleIndex(_ index: Int) {
        topVisibleIndex = max(0, index)
        if rows.isEmpty {
            loadLatest()
            return
        }
        if needsTopRefresh, topVisibleIndex == 0 {
            loadLatest()
        }
    }

    func setListVisible(_ visible: Bool) {
        guard isListVisible != visible else { return }
        isListVisible = visible
        // 收起时补上攒下的刷新，不必等回到顶部。
        if !visible, needsTopRefresh { loadLatest() }
    }

    /// 取走「收起期间有新复制」标记；唤出恢复会话时只认一次。
    func takeNewContentWhileHidden() -> Bool {
        defer { receivedNewContentWhileHidden = false }
        return receivedNewContentWhileHidden
    }

    private func fetchWindow(query: HistoryQuery) async -> HistoryWindow? {
        do {
            return try await repository.window(query: query, limit: windowLimit)
        } catch {
            logger.error("读取历史失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - 触达置顶

    private func fetchRow(id: UUID) async -> HistoryRow? {
        do {
            return try await repository.row(id: id)
        } catch {
            logger.error("读取条目快照失败（\(id.uuidString, privacy: .public)）：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// 新条目增量插到窗口头部；搜索与初始窗口仍走整窗重载。
    private func insertRowAtTop(id: UUID) async {
        guard !rows.contains(where: { $0.id == id }) else {
            await moveRowToTop(id: id)
            return
        }
        guard let row = await fetchRow(id: id) else {
            startWindowLoad()
            return
        }
        // await 期间可能已换查询，或新窗口已包含该行。
        guard rowsMatchActiveQuery, !rows.contains(where: { $0.id == id }) else { return }
        guard rowMatchesActiveFilter(row) else { return }
        if row.isPinned {
            rows.insert(row, at: 0)
            pinnedRowCount += 1
        } else {
            rows.insert(row, at: min(pinnedRowCount, rows.count))
            let unpinnedOverflow = rows.count - pinnedRowCount - windowLimit
            if unpinnedOverflow > 0 {
                rows.removeLast(unpinnedOverflow)
                hasOlder = true
            }
        }
        dataRevision &+= 1
        invalidatePendingLoad()
    }

    private func moveRowToTop(id: UUID) async {
        guard !rows.isEmpty, rows.contains(where: { $0.id == id }) else { return }
        guard let refreshed = await fetchRow(id: id) else { return }
        guard rowsMatchActiveQuery else { return }
        guard rowMatchesActiveFilter(refreshed) else {
            // 触达会刷新时间与来源，可能不再命中筛选：移出窗口并补位。
            await deleteRowAndBackfill(id: id)
            return
        }
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        if refreshed.isPinned {
            // 置顶顺序由 pinnedAt 决定，触达只刷新内容，不改位置。
            rows[index] = refreshed
        } else {
            var updated = rows
            updated.remove(at: index)
            updated.insert(refreshed, at: min(pinnedRowCount, updated.count))
            rows = updated
        }
        dataRevision &+= 1
        invalidatePendingLoad()
    }

    private func reloadRow(id: UUID) async {
        guard rows.contains(where: { $0.id == id }) else { return }
        guard let refreshed = await fetchRow(id: id) else { return }
        guard rowsMatchActiveQuery,
              let index = rows.firstIndex(where: { $0.id == id })
        else { return }
        rows[index] = refreshed
        dataRevision &+= 1
        invalidatePendingLoad()
    }

    /// 删一行并按需补位；与删除同一次赋值，列表不会闪缩。
    private func deleteRowAndBackfill(id: UUID) async {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        guard rowsMatchActiveQuery else {
            // 换词/换分组后的新窗口未落定：交给整窗加载，避免用旧行补新窗口。
            startWindowLoad()
            return
        }
        var updated = rows
        updated.remove(at: index)

        if index < pinnedRowCount {
            // 删置顶行不影响未置顶窗口。
            pinnedRowCount -= 1
            rows = updated
            dataRevision &+= 1
            invalidatePendingLoad()
            return
        }

        let unpinnedCount = updated.count - pinnedRowCount
        if unpinnedCount == 0, hasOlder {
            // 未置顶窗口删空但库里还有更旧的：整窗重取。
            startWindowLoad()
            return
        }
        if hasOlder, unpinnedCount < windowLimit, let cursor = updated.last?.recencyID {
            let needed = windowLimit - unpinnedCount
            let generation = self.generation
            let revision = dataRevision
            let activeQuery = self.activeQuery
            let fetched: [HistoryRow]?
            do {
                fetched = try await repository.rows(
                    after: cursor,
                    query: activeQuery,
                    limit: needed + 1
                )
            } catch {
                logger.error("补位读取失败：\(error.localizedDescription, privacy: .public)")
                fetched = nil
            }
            guard generation == self.generation else { return }
            guard revision == dataRevision else {
                // await 期间整窗加载已落定：以新窗口为准，重取一窗。
                startWindowLoad()
                return
            }
            if let fetched {
                updated.append(contentsOf: fetched.prefix(needed))
                hasOlder = fetched.count > needed
            }
        }
        rows = updated
        dataRevision &+= 1
        invalidatePendingLoad()
    }

    /// 本地已改 rows：作废更早发出的整窗加载，避免旧快照盖回改动。
    private func invalidatePendingLoad() {
        generation &+= 1
        isLoading = false
    }

    /// 条目是否还在库里；读库出错按「还在」处理。
    func itemExists(id: UUID) async -> Bool {
        do {
            return try await repository.itemExists(id: id)
        } catch {
            return true
        }
    }

    // MARK: - 数据变化响应

    private func handle(_ event: ClipboardHistoryEvent) async {
        switch event {
        case .inserted(let id):
            // 只有真新增内容才作数；面板内复制/粘贴发的是 touched，深浏览的连续性不受影响。
            if !isListVisible, noteNewContentWhileHidden() { return }
            if isSearching || isFiltering {
                // 搜索态或筛选态无法确认新条目是否命中，整窗重取最稳。
                startWindowLoad()
            } else if isListVisible, topVisibleIndex > ClipboardLayout.viewportRowCount {
                // 用户在深浏览：不在背后换窗口，回顶部再补。
                needsTopRefresh = true
            } else if rows.isEmpty || isLoading || !rowsMatchActiveQuery {
                // 初始窗口还没落定：重取一窗，避免只插入一行就丢掉了其余行。
                startWindowLoad()
            } else {
                await insertRowAtTop(id: id)
            }
        case .trimmed:
            refreshAfterContentChange()
        case .cleared:
            // 清空历史：立即清空并将视口锚点归零，否则后续拷贝会被误判为滚到深处。
            topVisibleIndex = 0
            rows = []
            pinnedRowCount = 0
            hasOlder = false
            isLoading = false
            dataRevision &+= 1
            startWindowLoad()
        case .touched(let id, let isExternal):
            // 外部复制命中已有条目（去重置顶）同样算有新复制；面板内复制/粘贴不算。
            if isExternal, !isListVisible, noteNewContentWhileHidden() { return }
            if isSearching {
                startWindowLoad()
            } else if !rowsMatchActiveQuery {
                startWindowLoad()
            } else if rows.contains(where: { $0.id == id }) {
                await moveRowToTop(id: id)
            } else if !isFiltering {
                // 被触达的条目不在当前 1000 行窗口里：它已置顶，必须重载才能看到。
                startWindowLoad()
            } else {
                // 筛选态：窗口外条目可能命中筛选；取一次快照确认，命中才重取。
                if let row = await fetchRow(id: id), rowMatchesActiveFilter(row) {
                    startWindowLoad()
                }
            }
        case .thumbnailUpdated(let id):
            if !rowsMatchActiveQuery {
                startWindowLoad()
                return
            }
            await reloadRow(id: id)
        case .rowUpdated(let id):
            if !rowsMatchActiveQuery {
                startWindowLoad()
                return
            }
            guard isSearching || isFiltering else {
                await reloadRow(id: id)
                return
            }
            let wasPresent = rows.contains { $0.id == id }
            let stillMatches: Bool
            do {
                stillMatches = try await repository.rowMatches(
                    id: id,
                    query: activeQuery
                )
            } catch {
                logger.error("校验搜索结果失败：\(error.localizedDescription, privacy: .public)")
                startWindowLoad()
                return
            }
            if wasPresent == stillMatches {
                if wasPresent { await reloadRow(id: id) }
            } else {
                // 命中集合变了：需要补位或按排序插入，整窗重查最稳。
                startWindowLoad()
            }
        case .pinChanged:
            // 置顶段边界变化，整窗重取。
            startWindowLoad()
        case .deleted(let id):
            await deleteRowAndBackfill(id: id)
        case .collectionsChanged:
            // 分组元数据变化可能批量改了条目归属；重载一窗最稳。
            startWindowLoad()
        }
    }

    /// 记下收起期新内容并交给复位钩子；返回 true 表示钩子已接管刷新。
    private func noteNewContentWhileHidden() -> Bool {
        receivedNewContentWhileHidden = true
        return onNewContentWhileHidden?() ?? false
    }

    /// 行快照是否命中当前筛选；搜索条件由仓库判定。
    private func rowMatchesActiveFilter(_ row: HistoryRow) -> Bool {
        filter.matches(
            kind: row.kind,
            collectionID: row.collectionID,
            sourceAppBundleIdentifier: row.sourceAppBundleIdentifier,
            lastActivityAt: row.lastActivityAt
        )
    }

    /// 最近窗口里的来源 App，面板唤出时预热；读取失败返回 nil 保留旧候选。
    func sourceApplications() async -> [String]? {
        do {
            return try await repository.sourceApplications(limit: windowLimit)
        } catch {
            logger.error("读取来源列表失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// 停在顶部或列表不可见时立即重载；只有用户正看着深处才攒刷新。
    private func refreshAfterContentChange() {
        if topVisibleIndex <= ClipboardLayout.viewportRowCount || !isListVisible {
            startWindowLoad()
        } else {
            needsTopRefresh = true
        }
    }
}
