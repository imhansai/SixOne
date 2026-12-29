//  HistoryListTableView.swift
//  SixOne
//  历史记录列表的容器与行宿主：虚拟化、单元格复用、环境注入、选中镜像与滚动命令。

import AppKit
import SwiftUI

/// 列表滚动几何：把「行 + 上下留白」最小限度地滚进视口，两端由文档边界钳住。
enum HistoryListScrollGeometry {
    static func targetOriginY(
        paddedRow: CGRect,
        visible: CGRect,
        documentHeight: CGFloat
    ) -> CGFloat {
        let maxY = max(0, documentHeight - visible.height)
        if paddedRow.minY < visible.minY {
            return min(max(0, paddedRow.minY), maxY)
        }
        if paddedRow.maxY > visible.maxY {
            return min(maxY, max(0, paddedRow.maxY - visible.height))
        }
        return visible.minY
    }

    /// 把行放到视口顶部；跨窗口定位靠它保住来源窗口里上方的行数。
    static func topAlignedOriginY(
        paddedRow: CGRect,
        visible: CGRect,
        documentHeight: CGFloat
    ) -> CGFloat {
        let maxY = max(0, documentHeight - visible.height)
        return min(max(0, paddedRow.minY), maxY)
    }
}

struct HistoryListTableView: NSViewRepresentable {
    let context: PanelContext
    let rows: [HistoryRow]
    /// 行数据版本，用于触发比对；必须与 `rows` 同源，否则表格会停在旧顺序。
    let dataRevision: Int
    let locale: Locale
    let selectedItemID: UUID?
    /// 正在显示复制反馈的条目；行视图按值接收，不各自观察全局状态。
    var copiedItemID: UUID? = nil
    var isSelectionActive = false
    /// 让 SwiftUI 在选中没变、只多了滚动命令时也更新一轮。
    let scrollRevision: Int
    /// 确认弹窗压着时停掉用户滚动（程序化滚动不受影响）。
    var isScrollBlocked = false
    /// 按住 ⌘ 时的快速粘贴编号范围；nil 表示不显示编号。
    var quickPasteRange: ClosedRange<Int>? = nil

    let onSelect: (UUID) -> Void
    let onActivate: (UUID, Bool) -> Void
    let onCopy: (UUID) -> Void
    let menuProvider: (HistoryRow, RowInteractionHost.HostView) -> NSMenu?
    var onVisibleRowRangeChanged: ((ClosedRange<Int>) -> Void)?
    var onScrollerLayoutChanged: ((Bool) -> Void)?
    var beep: () -> Void = { NSSound.beep() }
    /// `rows` 前段置顶行数；拖拽只允许在置顶段内移动。
    var pinnedRowCount = 0
    var onDragSelect: (UUID) -> Void = { _ in }
    var onMovePinned: (UUID, UUID, PinnedPlacement) -> Bool = { _, _, _ in false }
    var onDragBegan: (UUID) -> Void = { _ in }
    var onDragEnded: (HistoryDragEndOutcome) -> Void = { _ in }
    /// 行拖拽负载；nil 只带内部类型。
    var onDragContent: (UUID) -> ClipboardPasteContent? = { _ in nil }
    /// 当前结果对应的搜索词，用于行标题高亮居中。
    var searchQuery: String = ""

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onVisibleRowRangeChanged: onVisibleRowRangeChanged,
            onScrollerLayoutChanged: onScrollerLayoutChanged
        )
    }

    func makeNSView(context: Context) -> NSScrollView {
        let (scrollView, tableView) = ListTableScaffold.make(
            columnIdentifier: Coordinator.columnIdentifier
        )
        scrollView.isScrollBlocked = isScrollBlocked
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator

        context.coordinator.tableView = tableView
        context.coordinator.apply(self)
        context.coordinator.observe(scrollView)
        DispatchQueue.main.async { [weak scrollView] in
            guard let scrollView else { return }
            context.coordinator.performInitialLayout(in: scrollView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let tableView = scrollView.documentView as? NSTableView,
              let listScrollView = scrollView as? ListScrollView else { return }
        listScrollView.isScrollBlocked = isScrollBlocked
        // 更新期间由 reload/滚动触发的发布排到下一轮，避免写回 body 正在读的状态。
        context.coordinator.isInViewUpdate = true
        defer { context.coordinator.isInViewUpdate = false }

        let coordinator = context.coordinator
        coordinator.onVisibleRowRangeChanged = onVisibleRowRangeChanged
        coordinator.onScrollerLayoutChanged = onScrollerLayoutChanged
        coordinator.apply(self)

        if coordinator.needsScrollerLayoutPublish(for: scrollView) {
            DispatchQueue.main.async { [weak scrollView] in
                guard let scrollView else { return }
                coordinator.publishScrollerLayout(for: scrollView)
            }
        }

        if coordinator.syncRows(with: self, in: tableView) {
            coordinator.pinDocumentHeight(tableView, in: scrollView)
            // 过滤后行数变短不会产生边界通知，排一轮重算可见范围。
            DispatchQueue.main.async {
                context.coordinator.publishVisibleRowRange()
            }
        }

        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0
            animation.allowsImplicitAnimation = false
            coordinator.syncSelectionAppearance(in: tableView)
            coordinator.syncCopyFeedback(in: tableView)
            coordinator.syncQuickPasteHints(in: tableView, range: quickPasteRange)
            coordinator.syncSelection(in: tableView)
            coordinator.handle(
                self.context.navigationState.takePendingScrollCommands(),
                in: tableView,
                of: listScrollView
            )
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.cancelDragForTeardown()
        coordinator.removeObservers()
    }

    final class Coordinator: ListTableCoordinator {
        static let columnIdentifier = NSUserInterfaceItemIdentifier("SixOneHistoryRow")
        static let cellIdentifier = NSUserInterfaceItemIdentifier("SixOneHistoryRowCell")
        static let rowViewIdentifier = NSUserInterfaceItemIdentifier("SixOneHistoryRowView")

        private var rows: [HistoryRow] = []
        private var makeRow: ((HistoryRow, Int, CGFloat, CGFloat) -> AnyView)?
        private var selectedItemID: UUID?
        private var copiedItemID: UUID?
        private var isSelectionActive = false
        private var quickPasteRange: ClosedRange<Int>?
        private var pinnedRowCount = 0
        private var dragSelect: (UUID) -> Void = { _ in }
        private var movePinned: (UUID, UUID, PinnedPlacement) -> Bool = { _, _, _ in false }
        private var dragBegan: (UUID) -> Void = { _ in }
        private var dragEnded: (HistoryDragEndOutcome) -> Void = { _ in }
        private var dragContent: (UUID) -> ClipboardPasteContent? = { _ in nil }
        private var draggingRowID: UUID?
        private var dragPreview: HistoryDragPreview?
        private var dragSession: HistoryDragSession?
        private var dropTargetView: HistoryDropTargetView?

        private var reloadedDataRevision: Int?
        private var reloadedLocale: Locale?
        private var reloadedSearchQuery: String?
        private var reloadedRowCount = -1
        private var selectionMirror = SelectionMirror<UUID>()
        private struct RenderedSelection: Equatable {
            var id: UUID?
            var isActive: Bool
        }
        private var renderedSelection = RenderedSelection(id: nil, isActive: false)
        private var renderedCopyFeedbackID: UUID?
        private var beep: () -> Void = { NSSound.beep() }

        override init(
            onVisibleRowRangeChanged: ((ClosedRange<Int>) -> Void)?,
            onScrollerLayoutChanged: ((Bool) -> Void)?
        ) {
            super.init(
                onVisibleRowRangeChanged: onVisibleRowRangeChanged,
                onScrollerLayoutChanged: onScrollerLayoutChanged
            )
            observesScrollerStyle = true
        }

        // MARK: - 行数据

        /// 拖拽预览期间显示预览顺序，否则显示规范行。
        private var displayRows: [HistoryRow] { dragPreview?.rows ?? rows }

        var displayedRowIDs: [UUID] { displayRows.map(\.id) }

        override var rowCount: Int { displayRows.count }
        override var rowViewIdentifier: NSUserInterfaceItemIdentifier { Self.rowViewIdentifier }
        override var cellIdentifier: NSUserInterfaceItemIdentifier { Self.cellIdentifier }

        override func topPadding(row: Int) -> CGFloat {
            row == 0 ? ClipboardLayout.verticalPadding : 0
        }

        override func bottomPadding(row: Int) -> CGFloat {
            row == displayRows.count - 1 ? ClipboardLayout.verticalPadding : 0
        }

        override func makeRowContent(at index: Int, topPadding: CGFloat, bottomPadding: CGFloat) -> AnyView {
            let display = displayRows
            guard display.indices.contains(index), let makeRow else { return AnyView(Color.clear) }
            return makeRow(display[index], index, topPadding, bottomPadding)
        }

        /// 收下本轮落点与回调，拼好行视图并逐行注入环境。
        func apply(_ parent: HistoryListTableView) {
            selectedItemID = parent.selectedItemID
            copiedItemID = parent.copiedItemID
            isSelectionActive = parent.isSelectionActive
            quickPasteRange = parent.quickPasteRange
            beep = parent.beep
            pinnedRowCount = parent.pinnedRowCount
            dragSelect = parent.onDragSelect
            movePinned = parent.onMovePinned
            dragBegan = parent.onDragBegan
            dragEnded = parent.onDragEnded
            dragContent = parent.onDragContent
            rowClickTracker.onSelect = parent.onSelect
            rowClickTracker.onActivate = parent.onActivate
            let tracker = rowClickTracker
            let selectedID = parent.selectedItemID
            let copiedID = parent.copiedItemID
            let selectionActive = parent.isSelectionActive
            let quickPasteRange = parent.quickPasteRange
            let searchQuery = parent.searchQuery
            makeRow = { [weak self, context = parent.context, locale = parent.locale] row, index, topPadding, bottomPadding in
                AnyView(
                    ClipboardRowView(
                        row: row,
                        shortcutNumber: QuickPaste.shortcutNumber(forRow: index, in: quickPasteRange),
                        isSelected: row.id == selectedID,
                        isListActive: selectionActive,
                        isCopied: row.id == copiedID,
                        isDragPlaceholder: self?.draggingRowID == row.id,
                        listTopPadding: topPadding,
                        listBottomPadding: bottomPadding,
                        onSelect: { parent.onSelect($0) },
                        // 激活目标由行宿主按连击序列起点给 id，不是当前行。
                        onActivate: { parent.onActivate($0, $1) },
                        onCopy: { parent.onCopy(row.id) },
                        menuProvider: { anchor in parent.menuProvider(row, anchor) },
                        clickTracker: tracker,
                        searchQuery: searchQuery
                    )
                    .environment(context)
                    .environment(\.locale, locale)
                )
            }
        }

        /// 把本轮行数据同步进表格，返回是否整表重建；同 id 只原位刷新内容。
        @discardableResult
        func syncRows(with parent: HistoryListTableView, in tableView: NSTableView) -> Bool {
            let localeChanged = reloadedLocale != parent.locale
            let queryChanged = reloadedSearchQuery != parent.searchQuery
            let countChanged = reloadedRowCount != parent.rows.count
            guard localeChanged || queryChanged || countChanged
                || reloadedDataRevision != parent.dataRevision else {
                return false
            }

            let newRows = parent.rows
            var abandonedPreview = false
            if var preview = dragPreview {
                let merged = preview.merge(newRows)
                if merged.merged {
                    rows = newRows
                    dragPreview = preview
                    reloadedDataRevision = parent.dataRevision
                    reloadedRowCount = newRows.count
                    reloadedLocale = parent.locale
                    reloadedSearchQuery = parent.searchQuery
                    if localeChanged {
                        selectionMirror.reset()
                        tableView.reloadData()
                        renderedSelection = RenderedSelection(id: selectedItemID, isActive: isSelectionActive)
                        renderedCopyFeedbackID = copiedItemID
                        return true
                    }
                    if queryChanged {
                        refreshVisibleRows(in: tableView)
                    } else {
                        for index in merged.changedPreviewIndices {
                            refreshRowContent(at: index, in: tableView)
                        }
                    }
                    return false
                }
                dragPreview = nil
                abandonedPreview = true
            }

            reloadedDataRevision = parent.dataRevision
            reloadedRowCount = newRows.count
            reloadedLocale = parent.locale
            reloadedSearchQuery = parent.searchQuery

            let idsChanged = abandonedPreview
                || rows.count != newRows.count
                || zip(rows, newRows).contains { pair in pair.0.id != pair.1.id }
            guard localeChanged || idsChanged else {
                let oldRows = rows
                rows = newRows
                if queryChanged {
                    refreshVisibleRows(in: tableView)
                } else {
                    for (index, pair) in zip(oldRows, newRows).enumerated() where pair.0 != pair.1 {
                        refreshRowContent(at: index, in: tableView)
                    }
                }
                return false
            }

            rows = newRows
            selectionMirror.reset()
            tableView.reloadData()
            renderedSelection = RenderedSelection(id: selectedItemID, isActive: isSelectionActive)
            renderedCopyFeedbackID = copiedItemID
            return true
        }

        private func refreshVisibleRows(in tableView: NSTableView) {
            let visible = tableView.rows(in: tableView.visibleRect)
            guard visible.location != NSNotFound else { return }
            for index in visible.location..<(visible.location + visible.length)
            where index >= 0 && index < rowCount {
                refreshRowContent(at: index, in: tableView)
            }
        }

        // MARK: - 选中外观

        /// 只刷新选中状态变化的两行；行内观察全局选中会让每次点击重算整屏。
        func syncSelectionAppearance(in tableView: NSTableView) {
            let current = RenderedSelection(id: selectedItemID, isActive: isSelectionActive)
            guard current != renderedSelection else { return }
            let previous = renderedSelection
            renderedSelection = current
            for id in Set([previous.id, current.id].compactMap { $0 }) {
                guard let index = displayRows.firstIndex(where: { $0.id == id }) else { continue }
                refreshRowContent(at: index, in: tableView)
            }
        }

        /// 复制反馈落点变化时只刷新前后两行。
        func syncCopyFeedback(in tableView: NSTableView) {
            guard copiedItemID != renderedCopyFeedbackID else { return }
            let previous = renderedCopyFeedbackID
            renderedCopyFeedbackID = copiedItemID
            for id in Set([previous, copiedItemID].compactMap { $0 }) {
                guard let index = displayRows.firstIndex(where: { $0.id == id }) else { continue }
                refreshRowContent(at: index, in: tableView)
            }
        }

        // MARK: - 选中镜像

        func syncSelection(in tableView: NSTableView) {
            selectionMirror.sync(selectedItemID, in: tableView) { id in
                displayRows.firstIndex(where: { $0.id == id })
            }
        }

        // MARK: - 滚动

        func handle(
            _ commands: [HistoryListScrollCommand],
            in tableView: NSTableView,
            of scrollView: ListScrollView
        ) {
            guard !commands.isEmpty else { return }
            for (offset, command) in commands.enumerated() {
                handle(
                    command,
                    isLast: offset == commands.count - 1,
                    in: tableView,
                    of: scrollView
                )
            }
        }

        private func handle(
            _ command: HistoryListScrollCommand,
            isLast: Bool,
            in tableView: NSTableView,
            of scrollView: ListScrollView
        ) {
            let display = displayRows
            guard !display.isEmpty else { return }

            let index: Int
            var alignsContext = false
            switch command.target {
            case .row(let id):
                guard let found = display.firstIndex(where: { $0.id == id }) else { return }
                index = found
            case .rowWithContext(let id, let rowsAbove):
                guard let found = display.firstIndex(where: { $0.id == id }) else { return }
                // 让目标行上方保留同样多的行：视口位置与来源窗口一致。
                index = max(0, found - rowsAbove)
                alignsContext = true
            case .top:
                index = 0
            }

            // 滚「行 + 留白」，让被切掉的一侧也留出呼吸空间。
            let visible = scrollView.contentView.bounds
            guard visible.height > 0 else { return }
            let paddedRect = tableView.rect(ofRow: index)
                .insetBy(dx: 0, dy: -ClipboardLayout.verticalPadding)
            let targetY = alignsContext
                ? HistoryListScrollGeometry.topAlignedOriginY(
                    paddedRow: paddedRect,
                    visible: visible,
                    documentHeight: tableView.frame.height
                )
                : HistoryListScrollGeometry.targetOriginY(
                    paddedRow: paddedRect,
                    visible: visible,
                    documentHeight: tableView.frame.height
                )
            if scrollView.scrollViewport(toY: targetY) {
                return
            }
            guard command.isEndpointJump else { return }
            // 无位移不点亮滚动条；仅端点空操作且是最后一条命令时响一声。
            if command.isSelectionAlreadyAtEndpoint, isLast {
                beep()
            }
        }

        // MARK: - 点击

        /// 窗口级左键兜底；正常路径收口后追踪器已清空，不会重复落点。
        override func handleClickMonitor(_ event: NSEvent) {
            guard let tableView, event.window === tableView.window else { return }
            switch event.type {
            case .leftMouseDown:
                rowClickTracker.cancel()
            case .leftMouseUp:
                guard let pressed = rowClickTracker.pressedRowID else { return }
                guard let index = displayRows.firstIndex(where: { $0.id == pressed }) else {
                    rowClickTracker.cancel()
                    return
                }
                // 按按下那一条的当前矩形判定是否拖出；行被应用滚走不算。
                let point = tableView.convert(event.locationInWindow, from: nil)
                rowClickTracker.end(
                    event: event,
                    releaseInsideRow: tableView.rect(ofRow: index).contains(point)
                )
            case .leftMouseDragged:
                startDragIfNeeded(with: event, in: tableView)
            default:
                break
            }
        }

        // MARK: - 拖拽

        private func startDragIfNeeded(with event: NSEvent, in tableView: NSTableView) {
            guard dragSession == nil,
                  let pressedID = rowClickTracker.pressedRowID,
                  rowClickTracker.exceedsClickSlop(event),
                  let rowIndex = rows.firstIndex(where: { $0.id == pressedID })
            else { return }
            rowClickTracker.cancel()
            let content = dragContent(pressedID)
            guard canStartDrag(rowIndex: rowIndex, content: content) else {
                content?.stopAccess()
                return
            }
            let isPinnedRow = rowIndex < pinnedRowCount
            guard let listScrollView,
                  tableView.window != nil,
                  let dragImage = HistoryDragItemFactory.rowImage(row: rowIndex, in: tableView)
            else {
                content?.stopAccess()
                return
            }
            if isPinnedRow {
                guard beginDragPreview(sourceID: pressedID) else {
                    content?.stopAccess()
                    return
                }
            }

            dragSelect(pressedID)
            dragBegan(pressedID)

            let rowRect = tableView.rect(ofRow: rowIndex)
            let writers = HistoryDragPasteboardBuilder.writers(itemID: pressedID, content: content)
            let draggingItems = HistoryDragItemFactory.items(
                writers: writers,
                rowRect: rowRect,
                rowImage: dragImage
            )

            let session = HistoryDragSession(
                itemID: pressedID,
                content: content,
                isInsideSourceWindow: { [weak tableView] point in
                    tableView?.window?.frame.contains(point) ?? false
                }
            )
            session.onEnd = { [weak self] outcome in self?.finishDrag(outcome) }
            let dropTarget = HistoryDropTargetView(
                sourceID: pressedID,
                tableView: tableView,
                scrollView: listScrollView,
                visibleIDs: { [weak self] in self?.displayRows.map(\.id) ?? [] },
                pinnedRowCount: { [weak self] in self?.pinnedRowCount ?? 0 },
                onPreviewMove: { [weak self] target in self?.previewMove(target) },
                onDrop: { [weak self] in
                    guard let self, self.commitDragPreview() else { return false }
                    self.dragSession?.markDroppedLocally()
                    return true
                }
            )
            dropTargetView = dropTarget
            dragSession = session
            draggingRowID = pressedID
            listScrollView.addSubview(dropTarget, positioned: .above, relativeTo: nil)
            refreshRowContent(at: rowIndex, in: tableView)
            tableView.beginDraggingSession(with: draggingItems, event: event, source: session)
        }

        /// 是否允许起拖：置顶行无内容也能只带内部类型排序；未置顶行必须有外部内容。
        func canStartDrag(rowIndex: Int, content: ClipboardPasteContent?) -> Bool {
            guard rowIndex >= 0, rowIndex < rows.count else { return false }
            return rowIndex < pinnedRowCount || content?.hasExternalContent == true
        }

        /// 开始一次拖拽预览；来源必须是可见置顶行。
        func beginDragPreview(sourceID: UUID) -> Bool {
            guard let preview = HistoryDragPreview(
                rows: rows,
                pinnedRowCount: pinnedRowCount,
                sourceID: sourceID
            ) else { return false }
            dragPreview = preview
            return true
        }

        /// 拖拽中按当前预览顺序即时让位：只移动源行，其余行随动画换位。
        func previewMove(_ target: HistoryDropTarget) {
            guard var preview = dragPreview,
                  let move = preview.move(target) else { return }
            dragPreview = preview
            guard let tableView else { return }
            animateRowMove(from: move.from, to: move.to, in: tableView)
        }

        /// 松手落库：预览有偏移才写库，落库锚点取预览里源行的相邻置顶行。
        func commitDragPreview() -> Bool {
            guard let preview = dragPreview else { return false }
            guard let target = preview.commitTarget() else { return true }
            guard movePinned(target.sourceID, target.anchorID, target.placement) else { return false }
            // 库已按预览落定，规范行立即跟进，避免异步重载前列表回弹或二次拖拽读到旧序。
            rows = preview.rows
            dragPreview = nil
            return true
        }

        private func animateRowMove(from oldIndex: Int, to newIndex: Int, in tableView: NSTableView) {
            let count = displayRows.count
            guard oldIndex != newIndex,
                  oldIndex >= 0, newIndex >= 0,
                  oldIndex < count, newIndex < count else {
                tableView.reloadData()
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = PanelTiming.dragReorder
                context.allowsImplicitAnimation = true
                tableView.beginUpdates()
                tableView.moveRow(at: oldIndex, to: newIndex)
                tableView.endUpdates()
            }
            refreshRowRange(min(oldIndex, newIndex), max(oldIndex, newIndex), in: tableView)
        }

        private func refreshRowRange(_ lower: Int, _ upper: Int, in tableView: NSTableView) {
            guard lower <= upper else { return }
            let count = rowCount
            for index in lower...upper where index >= 0 && index < count {
                refreshRowContent(at: index, in: tableView)
            }
        }

        func finishDrag(_ outcome: HistoryDragEndOutcome) {
            let draggedID = draggingRowID
            dragSession = nil
            draggingRowID = nil
            dropTargetView?.tearDown()
            dropTargetView?.removeFromSuperview()
            dropTargetView = nil
            guard let tableView else {
                dragPreview = nil
                dragEnded(outcome)
                return
            }
            switch outcome {
            case .reordered:
                dragPreview = nil
                if let draggedID, let index = rows.firstIndex(where: { $0.id == draggedID }) {
                    refreshRowContent(at: index, in: tableView)
                }
            case .cancelled, .droppedExternally:
                restoreDragPreview(in: tableView, draggedID: draggedID)
            }
            dragEnded(outcome)
        }

        /// 取消拖拽：源行动画移回原位并清掉预览覆盖；预览已被放弃时也要恢复源行。
        private func restoreDragPreview(in tableView: NSTableView, draggedID: UUID?) {
            guard var preview = dragPreview else {
                if let draggedID, let index = rows.firstIndex(where: { $0.id == draggedID }) {
                    refreshRowContent(at: index, in: tableView)
                }
                return
            }
            let hadChange = preview.hasOrderChange
            let move = preview.restore()
            let restoredIDs = preview.rows.map(\.id)
            dragPreview = nil
            if hadChange, let move, rows.map(\.id) == restoredIDs {
                animateRowMove(from: move.from, to: move.to, in: tableView)
            } else if hadChange {
                selectionMirror.reset()
                tableView.reloadData()
                renderedSelection = RenderedSelection(id: selectedItemID, isActive: isSelectionActive)
                renderedCopyFeedbackID = copiedItemID
            } else if let index = rows.firstIndex(where: { $0.id == preview.sourceID }) {
                refreshRowContent(at: index, in: tableView)
            } else if let draggedID, let index = rows.firstIndex(where: { $0.id == draggedID }) {
                refreshRowContent(at: index, in: tableView)
            }
        }

        /// 视图拆除时只清理本地状态；面板收起已清掉拖拽状态。
        func cancelDragForTeardown() {
            dropTargetView?.tearDown()
            dropTargetView?.removeFromSuperview()
            dropTargetView = nil
            dragSession?.cancelWithoutCallback()
            dragSession = nil
            draggingRowID = nil
            dragPreview = nil
        }
    }
}
