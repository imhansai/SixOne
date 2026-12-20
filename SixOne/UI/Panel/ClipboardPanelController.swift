//
//  ClipboardPanelController.swift
//  SixOne
//  面板控制器：面板级动作、菜单命令与键盘执行；窗口生命周期在 `PanelWindowLifecycle`。

import AppKit
import SwiftUI

/// 拖拽落定后的副作用计划。
nonisolated struct PanelDragEndEffects: Equatable {
    let recordsExternalUse: Bool
    let hidesPanel: Bool
    let rechecksFocus: Bool

    static func forOutcome(_ outcome: HistoryDragEndOutcome) -> PanelDragEndEffects {
        switch outcome {
        case .reordered, .cancelled:
            return PanelDragEndEffects(
                recordsExternalUse: false,
                hidesPanel: false,
                rechecksFocus: true
            )
        case .droppedExternally:
            return PanelDragEndEffects(
                recordsExternalUse: true,
                hidesPanel: true,
                rechecksFocus: false
            )
        }
    }
}

/// 剪贴板面板控制：面板级动作、菜单命令与键盘 action。
final class ClipboardPanelController: NSObject, NSWindowDelegate, PanelActionHandler, PanelKeyHandling, NSMenuItemValidation {
    private let panel: ClipboardPanel
    private let context: PanelContext
    /// 状态对象由 `PanelContext` 持有；这里直接引用，避免每次取值。
    private let manager: ClipboardManager
    private let store: HistoryListStore
    private let panelState: PanelState
    private let confirmationState: ConfirmationState
    private let searchState: SearchState
    private let moreActionsState: MoreActionsState
    private let filterState: FilterState
    private let previewState: PreviewState
    private let navigationState: NavigationState
    private let copyState: CopyState
    private let noticeState: NoticeState
    private let shareState: ShareState
    private let dragState: DragState
    private let quickPasteHintState: QuickPasteHintState
    private let searchSession: PanelSearchSession

    var onOpenSettings: (() -> Void)?

    private var hostingController: NSViewController?

    /// 窗口显示/收起、定位、会话恢复与焦点判定。
    private lazy var lifecycle = PanelWindowLifecycle(
        panel: panel,
        manager: manager,
        store: store,
        panelState: panelState,
        confirmationState: confirmationState,
        searchState: searchState,
        moreActionsState: moreActionsState,
        filterState: filterState,
        previewState: previewState,
        navigationState: navigationState,
        noticeState: noticeState,
        shareState: shareState,
        dragState: dragState,
        quickPasteHintState: quickPasteHintState,
        cursor: cursor,
        sharing: sharing,
    )

    private lazy var itemActions = PanelItemActions(
        manager: manager,
        store: store,
        panel: panel,
        previewState: previewState,
        navigationState: navigationState,
        copyState: copyState,
        noticeState: noticeState,
        confirmationState: confirmationState,
        cursor: cursor,
        previewLauncher: previewLauncher,
        pasteFlow: pasteFlow,
        sharing: sharing,
        handOff: { [weak self] in
            self?.lifecycle.hide(restoresPreviousApplication: false)
        }
    )

    private lazy var editingSession = PanelEditingSession(
        panel: panel,
        previewState: previewState,
        confirmationState: confirmationState,
        moreActionsState: moreActionsState,
        hide: { [weak self] in self?.lifecycle.hide() }
    )

    private lazy var keyExecutor = PanelKeyActionExecutor(
        panel: panel,
        itemActions: itemActions,
        editingSession: editingSession,
        cursor: cursor,
        previewState: previewState,
        previewLauncher: previewLauncher,
        pasteFlow: pasteFlow,
        focusZones: focusZones,
        searchState: searchState,
        filterState: filterState,
        hide: { [weak self] in self?.lifecycle.hide() },
        fullItem: { [weak self] id in self?.manager.fetchFullItem(id: id) }
    )

    var positionProvider: (() -> NSRect?)? {
        get { lifecycle.positionProvider }
        set { lifecycle.positionProvider = newValue }
    }

    /// 收起那一拍摘掉设置窗口的 key/main 候选，收完恢复（未建窗口时无需做事）。
    var setSettingsKeyAndMainSuspended: ((_ suspended: Bool) -> Void)? {
        get { lifecycle.setSettingsKeyAndMainSuspended }
        set { lifecycle.setSettingsKeyAndMainSuspended = newValue }
    }

    /// 面板显示/收起；主菜单据此切换模式。
    var onPanelVisibilityChange: ((Bool) -> Void)? {
        get { lifecycle.onVisibilityChange }
        set { lifecycle.onVisibilityChange = newValue }
    }

    var isPanelVisible: Bool { panelState.isVisible }
    private lazy var previewLauncher = PreviewLauncher(
        manager: manager,
        previewState: previewState,
        noticeState: noticeState
    )
    private lazy var sharing = PanelSharing(
        manager: manager,
        shareState: shareState,
        noticeState: noticeState
    )
    /// 粘贴进别的应用：校验 → 写回 → 收起 → 投递 ⌘V。
    private lazy var pasteFlow = PanelPasteFlow(
        manager: manager,
        noticeState: noticeState,
        requestReveal: { [weak self] id in
            self?.navigationState.requestRevealAfterStoreChange(id: id)
        },
        previousApplication: { [weak self] in self?.lifecycle.previousApplicationForPaste },
        hide: { [weak self] in self?.hide() }
    )
    private lazy var cursor = PanelSelectionCursor(
        store: store,
        navigationState: navigationState,
        previewState: previewState,
        previewLauncher: previewLauncher
    )
    private lazy var keyContext = PanelKeyContextProvider(
        panel: panel,
        searchState: searchState,
        moreActionsState: moreActionsState,
        filterState: filterState,
        confirmationState: confirmationState,
        previewState: previewState,
        selectedItemID: { [weak self] in self?.cursor.selectedItemID },
        visibleRowCount: { [weak self] in
            guard let range = self?.quickPasteVisibleRange else { return 0 }
            return min(range.count, QuickPaste.rowLimit)
        }
    )
    private lazy var menuCommands = MenuKeyEquivalentIndex(menu: NSApp.mainMenu)
    private lazy var focusZones = PanelFocusZones(
        panel: panel,
        searchState: searchState,
        moreActionsState: moreActionsState,
        filterState: filterState,
        navigationState: navigationState,
        cursor: cursor,
        isFullKeyboardAccessEnabled: { NSApplication.shared.isFullKeyboardAccessEnabled }
    )

    init(context: PanelContext) {
        self.context = context
        self.manager = context.manager
        self.store = context.store
        self.panelState = context.panelState
        self.confirmationState = context.confirmationState
        self.searchState = context.searchState
        self.moreActionsState = context.moreActionsState
        self.filterState = context.filterState
        self.previewState = context.previewState
        self.navigationState = context.navigationState
        self.copyState = context.copyState
        self.noticeState = context.noticeState
        self.shareState = context.shareState
        self.dragState = context.dragState
        self.quickPasteHintState = context.quickPasteHintState
        self.searchSession = context.searchSession
        self.panel = PanelWindowFactory.makePanel()

        super.init()

        context.actions = self
        panel.delegate = self
        panel.keyHandler = self

        manager.onPersistenceFailure = { [weak self] reason in
            self?.noticeState.message = String(
                format: Localizer.string("Could not save clipboard history (%@). Your clipboard still works, but this change may not be kept."),
                reason
            )
        }

        self.hostingController = PanelWindowFactory.install(
            rootView: AnyView(makeRootView()),
            into: panel
        )

        // 沿用之前的时机：控制器构造时就装好焦点/激活监听。
        _ = lifecycle
    }

    private func makeRootView() -> some View {
        ClipboardListView(context: context)
            .environment(context)
            .environment(\.locale, RuntimeLanguage.shared.locale)
    }

    // MARK: - 面板级动作（PanelActionHandler）

    func panelDidActivate(id: UUID, asPlainText: Bool) {
        itemActions.activate(id: id, asPlainText: asPlainText)
    }

    func panelDidRequestDelete(id: UUID) {
        itemActions.requestDelete(id: id)
    }

    func panelDidPasteAsPlainText(id: UUID) {
        itemActions.pasteAsPlainText(id: id)
    }

    func panelDidRequestOpen(id: UUID) {
        itemActions.requestOpen(id: id)
    }

    func panelDidRequestReveal(id: UUID) {
        itemActions.revealItem(id: id)
    }

    func panelDidRequestOpenInShottr(id: UUID) {
        itemActions.openInShottr(id: id)
    }

    var canRequestSettings: Bool { onOpenSettings != nil }

    func panelDidRequestSettings() {
        onOpenSettings?()
    }

    func panelDidHandOffToExternalApp() {
        hide(restoresPreviousApplication: false)
    }

    func panelDidRequestShare(id: UUID, anchorView: NSView) {
        itemActions.requestShare(id: id, anchorView: anchorView)
    }

    func panelDidRequestFocusContent() {
        previewState.releaseGroupFilterFocus()
        panel.makeFirstResponder(panel.contentView)
    }

    func panelDidRequestHistoryFilter(_ filter: HistoryFilter) {
        searchSession.filterDidChange(filter)
    }

    func panelDidRequestClearHistoryFilters() {
        searchSession.filterDidChange(.none)
    }

    func panelDidRequestCreateCollection() {
        createCollection(assigningItemID: nil)
    }

    func panelDidRequestNewCollection(assigningItemID: UUID) {
        createCollection(assigningItemID: assigningItemID)
    }

    func panelDidRequestTogglePin(id: UUID) {
        itemActions.togglePin(id: id)
    }

    func panelDidRequestMovePinned(id: UUID, direction: PinMoveDirection) {
        itemActions.movePinned(id: id, direction: direction)
    }

    @discardableResult
    func panelDidRequestMovePinned(id: UUID, relativeTo anchorID: UUID, placement: PinnedPlacement) -> Bool {
        itemActions.movePinned(id: id, relativeTo: anchorID, placement: placement)
    }

    func panelDidBeginItemDrag(id: UUID) {
        dragState.activeItemID = id
    }

    func panelDidEndItemDrag(outcome: HistoryDragEndOutcome) {
        let draggedID = dragState.activeItemID
        dragState.clear()
        let effects = PanelDragEndEffects.forOutcome(outcome)
        if effects.recordsExternalUse, let draggedID {
            manager.recordExternalUse(id: draggedID)
        }
        if effects.hidesPanel {
            lifecycle.hide(restoresPreviousApplication: false)
        }
        if effects.rechecksFocus {
            lifecycle.recheckFocusAfterDrag()
        }
    }

    func panelDidRequestAssignCollection(itemID: UUID, collectionID: UUID?) {
        let currentCollectionID = manager.fetchLightItem(id: itemID)?.collectionID
        guard currentCollectionID != collectionID else { return }
        guard manager.assignCollection(itemID: itemID, collectionID: collectionID) else {
            noticeState.message = Localizer.string("Could not move item to group.")
            context.collections?.reload()
            return
        }
        // 分组视图里行会移出/出现，已经看得到结果；全部视图没有可见变化，补一条短提示。
        guard !store.isGroupFiltering else { return }
        let name = collectionID.flatMap { context.collections?.group(id: $0)?.name }
        noticeState.showMovedToCollection(named: name)
    }

    func panelDidRequestRenameCollection(id: UUID) {
        guard let group = context.collections?.group(id: id) else { return }
        renameCollection(group)
    }

    func panelDidRequestDeleteCollection(id: UUID) {
        guard let group = context.collections?.group(id: id) else { return }
        deleteCollection(group)
    }

    private func renameCollection(_ group: CollectionRow) {
        CollectionEditor.present(
            on: panel,
            mode: .rename(currentName: group.name),
            existingNames: (context.collections?.groups ?? [])
                .filter { $0.id != group.id }
                .map(\.name)
        ) { [weak self] name in
            guard let self else { return }
            switch self.manager.renameCollection(id: group.id, named: name) {
            case .success:
                break
            case .failure(let failure):
                self.showCollectionFailure(
                    failure,
                    fallback: Localizer.string("Could not rename group.")
                )
            }
        }
    }

    private func deleteCollection(_ group: CollectionRow) {
        ConfirmationAlert.present(
            on: panel,
            title: Localizer.string("Delete Group?"),
            message: Localizer.string(
                "Items will remain in clipboard history and become ungrouped."
            ),
            actionTitle: Localizer.string("Delete"),
            onAction: { [weak self] in
                guard let self else { return }
                guard self.manager.deleteCollection(id: group.id) else {
                    self.noticeState.message = Localizer.string("Could not delete group.")
                    self.context.collections?.reload()
                    return
                }
                if self.store.filter.collections.contains(group.id) {
                    self.searchSession.filterDidChange(
                        self.store.filter.toggled(collectionID: group.id)
                    )
                }
            },
            onCancel: {}
        )
    }

    private func createCollection(assigningItemID: UUID?) {
        CollectionEditor.present(
            on: panel,
            mode: .create,
            existingNames: (context.collections?.groups ?? []).map(\.name)
        ) { [weak self] name in
            guard let self else { return }
            switch self.manager.createCollection(named: name) {
            case .success(let id):
                guard let assigningItemID else { return }
                guard self.manager.assignCollection(
                    itemID: assigningItemID,
                    collectionID: id
                ) else {
                    self.noticeState.message = Localizer.string("Could not move item to group.")
                    self.context.collections?.reload()
                    return
                }
            case .failure(let failure):
                self.showCollectionFailure(
                    failure,
                    fallback: Localizer.string("Could not create group.")
                )
            }
        }
    }

    private func showCollectionFailure(
        _ failure: CollectionMutationFailure,
        fallback: String
    ) {
        switch failure {
        case .emptyName:
            noticeState.message = Localizer.string("Group name cannot be empty.")
        case .duplicateName:
            noticeState.message = Localizer.string(
                "A group with this name already exists."
            )
        case .notFound, .persistence:
            noticeState.message = fallback
        }
    }

    func panelDidRequestGroupFileShare(at index: Int, anchorView: NSView) {
        itemActions.requestGroupFileShare(at: index, anchorView: anchorView)
    }

    func panelDidRequestShareGroup(anchorView: NSView?) {
        itemActions.requestShareGroup(anchorView: anchorView)
    }

    func panelDidInvokeGroupFileCommand(_ command: GroupFileCommand, index: Int) {
        itemActions.invokeGroupFileCommand(command, index: index)
    }

    func panelDidRequestEscape() {
        editingSession.handleEscape()
    }

    func panelDidRequestCancelEditing() {
        editingSession.requestCancelEditing()
    }

    func panelDidRequestCopy(id: UUID) {
        itemActions.copyItem(id: id)
    }

    func panelDidRequestCopyAsPlainText(id: UUID) {
        itemActions.copyItemAsPlainText(id: id)
    }

    func panelDidRequestCopyText(_ text: String) {
        itemActions.copyText(text)
    }

    func panelDidRequestSaveEditedText(id: UUID, text: String, richText: Data?) {
        itemActions.saveEditedText(id: id, text: text, richText: richText)
    }

    func panelDidRequestThumbnailRefresh(id: UUID) {
        itemActions.refreshThumbnail(id: id)
    }

    func panelDidRequestEditAlias(id: UUID, currentAlias: String?) {
        itemActions.requestEditAlias(id: id, currentAlias: currentAlias)
    }

    /// 搜索命中回到历史：清空搜索，待窗口落定后把条目放回视口里的同一行位置。
    func panelDidRequestShowInHistory(id: UUID) {
        guard store.isSearching else { return }
        let row = store.rows.first { $0.id == id }
        let rowsAbove = row?.isPinned == true
            ? 0
            : store.rows.firstIndex { $0.id == id }
                .map { max(0, $0 - navigationState.fullyVisibleFirstIndex) } ?? 0
        searchSession.clearForLocation(id: id, rowsAbove: rowsAbove)
        focusZones.focusList(selectingFirstRow: false)
    }

    func panelDidRequestSearchCancel() {
        // Esc 先关筛选层，再清搜索词，避免一次按键连消两层。
        if filterState.isPresented {
            filterState.dismiss()
            return
        }
        if searchState.text.isEmpty {
            searchState.resignFocus()
        } else {
            searchSession.clear()
        }
    }

    func panelDidRequestSearchMoveDown() {
        guard !store.rows.isEmpty else { return }
        // 防抖尚未落库时先立即应用当前词，避免导航到旧结果。
        store.setSearchQuery(searchState.text)
        focusZones.focusList()
    }

    func panelDidRequestSearchTab(backwards: Bool) {
        focusZones.cycle(backwards: backwards)
    }

    func toggle(anchor: PanelAnchor) {
        lifecycle.toggle(anchor: anchor)
    }

    func show(anchor: PanelAnchor) {
        lifecycle.show(anchor: anchor)
    }

    func handleCloseWindow() {
        if previewState.isEditing {
            editingSession.requestCancelEditing()
        } else {
            hide()
        }
    }

    @discardableResult
    func hide(restoresPreviousApplication: Bool = true) -> Bool {
        lifecycle.hide(restoresPreviousApplication: restoresPreviousApplication)
    }

    func handleQuitAttempt() -> Bool {
        editingSession.handleQuitAttempt()
    }

    func handleEscape() {
        if filterState.isPresented {
            filterState.dismiss()
            return
        }
        editingSession.handleEscape()
    }

    // MARK: - 菜单命令

    /// 只有 Open / Share / Reveal 需要文件能力；校验只读缓存，解析在后台。
    private func commandAvailability(for command: PanelMenuCommand) -> PanelCommandAvailability {
        let item = itemActions.currentItem
        let capabilities: FileCapabilities
        if command == .open || command == .share || command == .reveal, let item {
            capabilities = context.fileCapabilities.capabilities(for: item, manager: manager)
        } else {
            capabilities = .none
        }
        let focusedGroupFileIndex: Int? = {
            guard previewState.mode.isGroupPreview else { return nil }
            return previewState.focusedGroupFileIndex
        }()
        return PanelCommandAvailability(
            isPanelKeyWindow: panel.isKeyWindow,
            isTextEditing: isTextEditing,
            hasSelection: item != nil,
            selectionKind: item?.kind,
            isPreviewing: previewState.mode.isPreviewing,
            focusedGroupFileIndex: focusedGroupFileIndex,
            canOpenExternally: capabilities.canOpen,
            hasRevealableFile: capabilities.canReveal,
            hasHistory: !store.rows.isEmpty,
            isEditing: previewState.isEditing
        )
    }

    @objc func copy(_ sender: Any?) {
        itemActions.copySelectedItem()
    }

    @objc func paste(_ sender: Any?) {
        itemActions.pasteSelectedItem()
    }

    @objc func copyAsPlainText(_ sender: Any?) {
        itemActions.copyAsPlainTextForCurrentItem()
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        itemActions.pasteAsPlainTextForCurrentItem()
    }

    @objc func delete(_ sender: Any?) {
        itemActions.deleteSelectedItem()
    }

    @objc func previewSelectedItem(_ sender: Any?) {
        itemActions.previewCurrentItem()
    }

    /// ⌘S：保存当前正文，但保持编辑态；「完成」才退出编辑。
    @objc func saveEditing(_ sender: Any?) {
        previewState.requestSave()
    }

    @objc func openSelectedItem(_ sender: Any?) {
        itemActions.openCurrentItem()
    }

    @objc func revealSelectedItem(_ sender: Any?) {
        itemActions.revealCurrentItem()
    }

    @objc func shareSelectedItem(_ sender: Any?) {
        itemActions.shareCurrentItem()
    }

    @objc func clearHistory(_ sender: Any?) {
        itemActions.requestClearHistory()
    }

    func panelDidRequestClearHistory() {
        itemActions.requestClearHistory()
    }

    func panelDidDismissFilterPopover() {
        guard panel.isVisible else { return }
        // 系统 popover 会短暂成为 key；点面板内部关掉它时要把 key 收回面板，
        // 点面板外面才交给焦点判定决定是否收起。
        if panel.frame.contains(NSEvent.mouseLocation) {
            panel.makeKey()
            return
        }
        lifecycle.recheckFocusAfterFilterPopover()
    }

    @objc func focusSearch(_ sender: Any?) {
        focusZones.focusSearch()
    }

    /// 查找栏的 field editor 不实现 `performTextFinderAction:`，命令会落到这里转交文本视图。
    @objc func performTextFinderAction(_ sender: Any?) {
        guard let sender = sender as? NSMenuItem else { return }
        // 文件组列表的 Find… 该聚焦组内筛选框，而不是被内容盖住的外层搜索。
        if sender.tag == NSTextFinder.Action.showFindInterface.rawValue,
           previewState.mode.isGroupOverview {
            searchState.resignFocus()
            previewState.focusGroupFilter()
            return
        }
        if let textView = editingSession.previewSurface.previewTextView() {
            textView.performTextFinderAction(sender)
            return
        }
        if sender.tag == NSTextFinder.Action.showFindInterface.rawValue {
            focusZones.focusSearch()
        }
    }

    /// 组总览取组内列表，其余取历史列表。
    private var quickPasteVisibleRange: ClosedRange<Int>? {
        previewState.isGroupOverview ? previewState.groupVisibleRowRange : navigationState.fullyVisibleRange
    }

    // MARK: - 菜单校验

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let command = PanelMenuCommandTable.command(for: menuItem.action) {
            if command == .preview {
                menuItem.title = previewState.mode.isPreviewing
                    ? Localizer.string("Close Preview")
                    : Localizer.string("Preview")
            }
            return commandAvailability(for: command).isEnabled(command)
        }
        switch menuItem.action {
        case #selector(ClipboardPanelController.performTextFinderAction(_:)):
            if menuItem.tag == NSTextFinder.Action.showFindInterface.rawValue {
                return panel.isKeyWindow
            }
            return editingSession.previewSurface.previewTextView() != nil
        default:
            return false
        }
    }

    // MARK: - 键盘：窗口 pre-dispatch + 标准 action

    /// 只处理 PanelKeyRouter 认下的键，其余返回 false 交回 AppKit。
    func handlePreDispatchKey(_ event: NSEvent) -> Bool {
        guard panel.isVisible else { return false }
        let press = PanelKeyPress(event)
        let context = keyContext.context()

        // 按了非 ⌘+数字 的键：编号提示立刻收起，避免 ⌘C 等组合闪一下。
        if press.quickPasteOffset == nil {
            quickPasteHintState.cancel()
        }

        guard case .panel(let action) = PanelKeyRouter.route(press, context: context) else {
            return false
        }
        return keyExecutor.apply(action)
    }

    /// 只认 ⌘ / ⌘⇧；预览、编辑、菜单弹出时编号不出现。
    func handleModifierFlagsChanged(_ event: NSEvent) {
        let context = keyContext.context()
        guard panel.isKeyWindow,
              !context.isModalPresented,
              !context.isIMEComposing,
              context.canQuickPasteVisibleRow else {
            quickPasteHintState.cancel()
            return
        }
        quickPasteHintState.handleModifiers(event.modifierFlags)
    }

    /// 先走原生菜单 key equivalent；菜单栏不可用时再走菜单索引 fallback。
    func handleCommandKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }

        let command = menuCommands.command(for: event)

        // 预览或文本输入中，⌥⌘F 不该把焦点塞给被盖住的搜索框。
        if let command,
           PanelMenuCommandTable.command(for: command.action) == .focusSearch,
           previewState.mode.isPreviewing || isTextEditing {
            return false
        }

        if NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
            return true
        }

        return command?.performValidated() ?? false
    }

    /// 富文本编辑、搜索框、查找栏或组筛选框聚焦；命令归文本响应链。
    private var isTextEditing: Bool {
        previewState.isEditing
            || searchState.isFocused
            || editingSession.previewSurface.isFindBarVisible
            || editingSession.previewSurface.isFocusedOnGroupFilter
    }

    func shouldUseDefaultKeyDown(for event: NSEvent) -> Bool {
        moreActionsState.isFocused && event.keyCode == PanelKeyCode.space
    }

    /// 预览中、输入法组合或有模态时，Tab 交给系统。
    var shouldCycleFocusWithTab: Bool {
        guard previewState.mode == .historyList else { return false }
        guard !confirmationState.isPresenting, panel.attachedSheet == nil else { return false }
        return !isIMEComposing
    }

    func cycleFocus(backwards: Bool) {
        focusZones.cycle(backwards: backwards)
    }

    private var isIMEComposing: Bool {
        (panel.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    // MARK: - 标准 action（interpretKeyEvents 的落点）

    @objc func moveUp(_ sender: Any?) {
        if previewState.mode.isGroupOverview,
           previewState.moveGroupSelection(by: -1, visibleIndices: previewState.visibleGroupFileIndices) {
            return
        }
        if previewState.mode.isPreviewing {
            cursor.stepPreview(direction: -1)
            return
        }
        if let first = store.rows.first, cursor.selectedItemID == first.id {
            focusZones.focusSearch()
            return
        }
        cursor.move(direction: -1)
    }

    @objc func moveDown(_ sender: Any?) {
        if previewState.mode.isGroupOverview,
           previewState.moveGroupSelection(by: 1, visibleIndices: previewState.visibleGroupFileIndices) {
            return
        }
        if previewState.mode.isPreviewing {
            cursor.stepPreview(direction: 1)
            return
        }
        cursor.move(direction: 1)
    }

    /// 空实现避免标准 action 落到响应链末尾时响系统提示音；←/→ 交给内容自己处理。
    @objc func moveLeft(_ sender: Any?) {}
    @objc func moveRight(_ sender: Any?) {}

    @objc func moveToBeginningOfDocument(_ sender: Any?) {
        if previewState.mode.isPreviewing {
            cursor.jumpPreview(to: 0)
        } else {
            cursor.jumpToBeginning()
        }
    }

    @objc func moveToEndOfDocument(_ sender: Any?) {
        if previewState.mode.isPreviewing {
            cursor.jumpPreviewToOldest()
        } else {
            cursor.jumpToOldest()
        }
    }

    @objc func insertNewline(_ sender: Any?) {
        itemActions.pasteSelectedItem()
    }

    @objc func insertTab(_ sender: Any?) {
        panel.selectNextKeyView(nil)
    }

    @objc func insertBacktab(_ sender: Any?) {
        panel.selectPreviousKeyView(nil)
    }

    @objc func deleteBackward(_ sender: Any?) {
        itemActions.deleteSelectedItem()
    }

    /// 外接键盘的 Delete（⌦），与 Backspace 相同。
    @objc func deleteForward(_ sender: Any?) {
        itemActions.deleteSelectedItem()
    }

}
