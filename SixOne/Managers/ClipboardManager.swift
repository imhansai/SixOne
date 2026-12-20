//
//  ClipboardManager.swift
//  SixOne
//
//  剪贴板历史门面：串起轮询捕获、历史读写、粘贴板回写、文件访问与缩略图。
//  具体职责在 `Clipboard*` 协作者里，这里只保留对外接口与定时维护。
//

import AppKit
import os
import SwiftData

final class ClipboardManager {
    private let writer: ClipboardHistoryWriter
    private let fileAccess: ClipboardFileAccess
    private let pasteboardWriter: ClipboardPasteboardWriter
    private let pasteContentBuilder: ClipboardPasteContentBuilder
    private let thumbnails: ClipboardThumbnailScheduler
    private let capturePipeline: ClipboardCapturePipeline
    private let imageLoader: ClipboardImageLoader
    private let maintenance: HistoryMaintenance
    private let settings: SettingsStore
    private var maintenanceTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private let logger = AppLog.logger("ClipboardManager")

    /// 面板可见时维护挂起，收起后补跑；无面板的测试默认允许。
    var canRunMaintenance: () -> Bool = { true }
    private var isMaintenanceDeferred = false

    let events: ClipboardHistoryEventBus

    /// 写库失败出口；只传原因，不携带剪贴板内容。
    var onPersistenceFailure: ((String) -> Void)? {
        get { writer.onPersistenceFailure }
        set { writer.onPersistenceFailure = newValue }
    }

    /// pasteboard / frontmostApplication 可注入隔离测试；pollInterval 为 nil 时不自动轮询。
    init(
        container: ModelContainer,
        settings: SettingsStore,
        events: ClipboardHistoryEventBus,
        previewCache: ClipboardPreviewCache,
        pasteboard: PasteboardAccessing? = nil,
        frontmostApplication: (() -> SourceApplication?)? = nil,
        pollInterval: TimeInterval? = 0.5
    ) {
        self.events = events

        let writer = ClipboardHistoryWriter(container: container, events: events)
        let fileAccess = ClipboardFileAccess(writer: writer)
        let pasteboard = pasteboard ?? SystemPasteboard()
        let pasteboardWriter = ClipboardPasteboardWriter(
            pasteboard: pasteboard,
            writer: writer,
            fileAccess: fileAccess
        )
        let pasteContentBuilder = ClipboardPasteContentBuilder(
            writer: writer,
            fileAccess: fileAccess
        )
        let thumbnails = ClipboardThumbnailScheduler(
            writer: writer,
            events: events,
            previewCache: previewCache
        )
        let capturePipeline = ClipboardCapturePipeline(
            pasteboard: pasteboard,
            frontmostApplication: frontmostApplication ?? {
                NSWorkspace.shared.frontmostApplication.map(SourceApplication.init)
            },
            isIgnoredSource: { [weak settings] source in
                guard let settings, let bundleIdentifier = source?.bundleIdentifier else { return false }
                return settings.ignoredApps.contains { $0.bundleIdentifier == bundleIdentifier }
            },
            recordsUniversalClipboard: { [weak settings] in
                settings?.recordsUniversalClipboard ?? false
            },
            writer: writer,
            pollInterval: pollInterval
        )

        self.writer = writer
        self.fileAccess = fileAccess
        self.pasteboardWriter = pasteboardWriter
        self.pasteContentBuilder = pasteContentBuilder
        self.thumbnails = thumbnails
        self.capturePipeline = capturePipeline
        self.imageLoader = ClipboardImageLoader(container: container)
        self.maintenance = HistoryMaintenance(container: container)
        self.settings = settings

        writer.onStored = { [weak self] item, entry in
            self?.thumbnails.schedule(for: item, entry: entry)
        }
        pasteboardWriter.syncChangeCount = { [weak self] in
            self?.capturePipeline.syncLastChangeCount()
        }

        if pollInterval != nil {
            startMaintenanceSweep()
            startApplicationActivationMonitor()
        }
        // 启动维护延后一轮：装配阶段不在主线程删大批过期条目。
        maintenanceTask = Task { [weak self] in await self?.performMaintenance() }
        // 后台清掉上次运行的导出临时文件（含剪贴板内容副本）。
        let logger = self.logger
        Task.detached(priority: .utility) {
            ClipboardFileAccess.removeStaleTemporaryExports(logger: logger)
        }
        // 图片去重 key 升级后，旧条目在后台分批重算。
        Task.detached(priority: .utility) {
            await ClipboardContentKeyRepair(container: container).runIfNeeded()
        }
    }

    isolated deinit {
        maintenanceTimer?.invalidate()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
    }

    // MARK: - 监控

    /// 剪贴板已变化但还没被轮询认领：复制后马上唤出面板时，事件还在流水线里。
    var hasUnpolledPasteboardChange: Bool { capturePipeline.hasUnpolledPasteboardChange }

    func pollPasteboard() {
        capturePipeline.pollPasteboard()
    }

    /// 唤出面板时先认领变化，归属给唤出前的应用。
    func pollPasteboard(attributingTo source: SourceApplication?) {
        capturePipeline.pollPasteboard(attributingTo: source)
    }

    /// 面板可见或本地编辑期间暂停捕获，避免内部复制进入历史。
    func setPasteboardCaptureSuspended(_ suspended: Bool) {
        capturePipeline.setCaptureSuspended(suspended)
    }

    /// 应用切换：先把待认领的变化归给离开的应用；测试直接驱动。
    func noteApplicationActivation(_ application: SourceApplication?) {
        capturePipeline.noteActiveApplication(application)
    }

    func waitForPendingCapture() async {
        await capturePipeline.waitForPendingCapture()
    }

    /// 兜底间隔：应用常几周不重启，没有它保留期与存储预算在无新复制时不生效。
    private static let maintenanceSweepInterval: TimeInterval = 60 * 60

    private func startMaintenanceSweep() {
        let timer = Timer(
            timeInterval: Self.maintenanceSweepInterval,
            repeats: true
        ) { [weak self] _ in
            Task { await self?.performMaintenance() }
        }
        // 允许系统合并唤醒，维护不需要精确到秒。
        timer.tolerance = Self.maintenanceSweepInterval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        maintenanceTimer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { await self?.performMaintenance() }
        }
    }

    /// 切换瞬间用离开的应用认领待处理变化，避免轮询读到新前台。
    private func startApplicationActivationMonitor() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // 通知对象不能跨隔离；先取出可发送的来源值。
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication
            let source = application.map {
                SourceApplication(bundleIdentifier: $0.bundleIdentifier, name: $0.localizedName)
            }
            MainActor.assumeIsolated {
                self?.noteApplicationActivation(source)
            }
        }
    }

    // MARK: - 持久化维护

    private var isMaintaining = false
    private var maintenanceTask: Task<Void, Never>?

    /// 同一时刻只跑一轮维护。
    func performMaintenance() async {
        guard canRunMaintenance() else {
            isMaintenanceDeferred = true
            return
        }
        guard !isMaintaining else {
            isMaintenanceDeferred = true
            return
        }
        isMaintaining = true
        defer {
            isMaintaining = false
            if isMaintenanceDeferred { runDeferredMaintenanceIfNeeded() }
        }

        let retention = await maintenance.trimToRetention(interval: settings.historyRetention.interval)
        let budget = await maintenance.trimToExternalStorageBudget(limit: settings.storageLimit.bytes)
        if let reason = retention.failureReason ?? budget.failureReason {
            onPersistenceFailure?(reason)
        }
        if retention.deletedCount + budget.deletedCount > 0 {
            events.post(.trimmed)
        }
    }

    /// 补跑挂起的维护；面板可见时会再次挂起。
    func runDeferredMaintenanceIfNeeded() {
        guard isMaintenanceDeferred else { return }
        isMaintenanceDeferred = false
        Task { await performMaintenance() }
    }

    /// 等启动维护落定；测试判断最终状态时用。
    func waitForPendingMaintenance() async {
        await maintenanceTask?.value
    }

    func clearAll() async {
        let result = await maintenance.clearAll()
        if let reason = result.failureReason {
            onPersistenceFailure?(reason)
        }
        if result.deletedCount > 0 {
            events.post(.cleared)
        }
    }

    @discardableResult
    func delete(id: UUID) -> Bool {
        writer.delete(id: id)
    }

    // MARK: - 复制回粘贴板

    func copy(id: UUID) {
        pasteboardWriter.copy(id: id)
    }

    func copy(_ item: ClipboardItem) {
        pasteboardWriter.copy(item)
    }

    /// 只写纯文本（颜色写十六进制色值），并触达置顶。
    func copyAsPlainText(id: UUID) {
        pasteboardWriter.copyAsPlainText(id: id)
    }

    /// 只把关联的第 index 个文件写回剪贴板；解析不到时返回 false。
    @discardableResult
    func copy(_ item: ClipboardItem, fileAt index: Int) -> Bool {
        pasteboardWriter.copy(item, fileAt: index)
    }

    func copyAsPlainText(_ item: ClipboardItem) {
        pasteboardWriter.copyAsPlainText(item)
    }

    func copyPlainText(_ text: String) {
        pasteboardWriter.copyPlainText(text)
    }

    /// 行拖拽负载：不写回剪贴板也不触达；调用方负责在会话结束时释放文件作用域。
    func dragContent(id: UUID) -> ClipboardPasteContent? {
        guard let full = writer.fetchFullItem(id: id) else { return nil }
        return pasteContentBuilder.content(for: full)
    }

    /// 组内单文件拖拽负载：只解析该文件并持有作用域。
    func dragContent(id: UUID, fileAt index: Int) -> ClipboardPasteContent? {
        guard let full = writer.fetchFullItem(id: id),
              let scoped = fileAccess.startScopedShareURL(for: full, fileAt: index)
        else { return nil }
        return ClipboardPasteContent(
            payload: .fileURLs([scoped.url]),
            scopedURLs: [scoped]
        )
    }

    /// 拖出到外部应用成功：按一次使用触达，不写回剪贴板，也不算外部新复制。
    @discardableResult
    func recordExternalUse(id: UUID) -> Bool {
        guard let item = writer.fetchFullItem(id: id) else { return false }
        return writer.recordTouch(item)
    }

    func update(_ item: ClipboardItem) {
        pasteboardWriter.update(item)
    }

    /// 设置/清除别名；只动元数据，不改变排序。
    @discardableResult
    func setAlias(id: UUID, alias: String?) -> Bool {
        writer.setAlias(id: id, alias: alias)
    }

    /// 置顶状态；条目不存在返回 nil。
    func isPinned(id: UUID) -> Bool? {
        writer.fetchLightItem(id: id).map { $0.pinnedAt != nil }
    }

    /// 只改置顶元数据，不触达置顶。
    @discardableResult
    func setPinned(id: UUID, isPinned: Bool) -> Bool {
        writer.setPinned(id: id, isPinned: isPinned)
    }

    /// 与相邻置顶条目交换位置。
    @discardableResult
    func swapPinnedOrder(id: UUID, with neighborID: UUID) -> Bool {
        writer.swapPinnedOrder(id: id, with: neighborID)
    }

    /// 把置顶条目移到锚点邻居前/后。
    @discardableResult
    func movePinned(id: UUID, relativeTo anchorID: UUID, placement: PinnedPlacement) -> Bool {
        writer.movePinned(id: id, relativeTo: anchorID, placement: placement)
    }

    /// 新建用户分组；名称归一化与重名校验在写入层完成。
    @discardableResult
    func createCollection(named name: String) -> Result<UUID, CollectionMutationFailure> {
        writer.createCollection(named: name)
    }

    /// 把条目移到指定分组；nil 表示未分组。
    @discardableResult
    func assignCollection(itemID: UUID, collectionID: UUID?) -> Bool {
        writer.assignCollection(itemID: itemID, collectionID: collectionID)
    }

    /// 重命名分组；只改分组元数据。
    @discardableResult
    func renameCollection(
        id: UUID,
        named name: String
    ) -> Result<Void, CollectionMutationFailure> {
        writer.renameCollection(id: id, named: name)
    }

    /// 删除分组；成员回到未分组，条目本身保留。
    @discardableResult
    func deleteCollection(id: UUID) -> Bool {
        writer.deleteCollection(id: id)
    }

    /// 编辑保存：写入新正文并触达；链接不留 RTF，正文清空则删除条目。
    func updateEditedText(id: UUID, text: String, richText: Data?) {
        guard let item = writer.fetchFullItem(id: id) else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            writer.delete(id: id)
            return
        }
        item.text = text
        item.attributedTextData = item.kind == .link ? nil : richText
        pasteboardWriter.update(item)
    }

    // MARK: - 文件访问

    /// 逐项解析关联文件的有效路径（与 `allFilePaths` 对应，失败为 nil），优先 bookmark。
    func resolvedFileURLs(for item: ClipboardItem) -> [URL?] {
        fileAccess.resolvedFileURLs(for: item)
    }

    func resolvedFileURL(for item: ClipboardItem) -> URL? {
        fileAccess.resolvedFileURL(for: item)
    }

    /// 逐个解析并 start，调用方按 `needsStop` 释放。
    func scopedFileURLs(for item: ClipboardItem) -> [ScopedFileURL?] {
        fileAccess.scopedFileURLs(for: item)
    }

    /// 单文件（含图片）：解析并 start，过期 bookmark 顺手回写。
    func startScopedFileURL(for item: ClipboardItem) -> ScopedFileURL? {
        fileAccess.startScopedFileURL(for: item)
    }

    func startScopedShareURL(for item: ClipboardItem) -> ScopedFileURL? {
        fileAccess.startScopedShareURL(for: item)
    }

    func startScopedShareURLs(for item: ClipboardItem) -> [ScopedFileURL] {
        fileAccess.startScopedShareURLs(for: item)
    }

    func startScopedShareURL(for item: ClipboardItem, fileAt index: Int) -> ScopedFileURL? {
        fileAccess.startScopedShareURL(for: item, fileAt: index)
    }

    /// 交给其他应用的文件 URL：图片优先源文件，否则把位图落成临时文件。
    /// allowTemporaryCopy 为 false 时只解析真实存在的文件，菜单据此决定是否可用。
    func fileURL(for item: ClipboardItem, allowTemporaryCopy: Bool = true) -> URL? {
        fileAccess.fileURL(for: item, allowTemporaryCopy: allowTemporaryCopy)
    }

    func openTarget(
        for item: ClipboardItem,
        scopedSourceURL: URL?,
        preferredFileURL: URL?
    ) -> URL? {
        fileAccess.openTarget(
            for: item,
            scopedSourceURL: scopedSourceURL,
            preferredFileURL: preferredFileURL
        )
    }

    func openWithEnumerationURL(for item: ClipboardItem, scopedSourceURL: URL?) -> URL? {
        fileAccess.openWithEnumerationURL(for: item, scopedSourceURL: scopedSourceURL)
    }

    func openWithURL(for item: ClipboardItem) -> URL? {
        fileAccess.openWithURL(for: item)
    }

    func revealURLs(for item: ClipboardItem) -> [URL] {
        fileAccess.revealURLs(for: item)
    }

    /// 回写后台探测到的过期 bookmark；空结果不落库。
    func refreshSecurityScopeBookmarks(id: UUID, _ refreshes: [RefreshedBookmark]) {
        writer.refreshSecurityScopeBookmarks(id: id, refreshes)
    }

    // MARK: - 取数

    func fetchFullItem(id: UUID) -> ClipboardItem? {
        writer.fetchFullItem(id: id)
    }

    /// 按 id 取轻量条目：本次取数不读大字段。
    func fetchLightItem(id: UUID) -> ClipboardItem? {
        writer.fetchLightItem(id: id)
    }

    /// 行在清空搜索后窗口里的名次，最多数到 `limit`；读库失败返回 nil。
    func historyRank(ofRowWith recencyID: UUID, filter: HistoryFilter, upTo limit: Int) -> Int? {
        writer.historyRank(ofRowWith: recencyID, filter: filter, upTo: limit)
    }

    func hasInlineImage(id: UUID) -> Bool {
        writer.hasInlineImage(id: id)
    }

    /// 只做存在性探测，不把正文读进内存。
    func hasText(id: UUID) -> Bool {
        writer.hasText(id: id)
    }

    /// 预览用：后台读取完整位图，避免主线程加载大字段。
    func loadImageData(id: UUID) async -> Data? {
        await imageLoader.imageData(id: id)
    }

    // MARK: - 缩略图

    func waitForPendingThumbnails() async {
        await thumbnails.waitForPendingThumbnails()
    }

    /// 旧尺寸缩略图按当前尺寸重算；由列表在显示旧版本时触发。
    func refreshThumbnail(id: UUID) {
        guard let item = writer.fetchFullItem(id: id) else { return }
        thumbnails.refresh(for: item)
    }

    /// 缩略图来源：图片用剪贴板位图（源文件可能在他应用沙盒里，读不到），文件按路径取图。
    nonisolated static func thumbnailSource(
        for entry: PasteboardEntryParser.Entry,
        bookmark: Data?
    ) -> ClipboardThumbnailService.Source? {
        ClipboardThumbnailScheduler.thumbnailSource(for: entry, bookmark: bookmark)
    }
}
