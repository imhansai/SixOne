//  ClipboardListView.swift
//  SixOne

import Foundation
import SwiftUI

/// Tahoe 风格剪贴板面板：搜索框 + 最近一窗历史列表（虚拟化 NSTableView）；行存轻量快照、大字段惰性补齐，搜索走 DB 谓词并封顶 windowLimit。
struct ClipboardListView: View {
    let context: PanelContext

    private var store: HistoryListStore { context.store }
    private var manager: ClipboardManager { context.manager }
    private var panelState: PanelState { context.panelState }
    private var confirmationState: ConfirmationState { context.confirmationState }
    private var previewState: PreviewState { context.previewState }
    private var navigationState: NavigationState { context.navigationState }
    private var copyState: CopyState { context.copyState }
    private var noticeState: NoticeState { context.noticeState }
    private var filterState: FilterState { context.filterState }
    private var actions: ItemActionHandling? { context.itemActions }

    @Environment(\.locale) private var locale
    @State private var noticeFeedback = TransientFeedback()
    @State private var coordinator: HistoryListCoordinator

    init(context: PanelContext) {
        self.context = context
        _coordinator = State(initialValue: HistoryListCoordinator(context: context))
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                PanelHeaderChrome {
                    ClipboardTopBar(context: context)
                }
                ActiveFilterBar(context: context)
                content
                if store.hasOlder {
                    PanelFooterHint {
                        Text(String(
                            format: Localizer.string("Showing the latest %@ items. Search to find older ones."),
                            "\(store.windowLimit)"
                        ))
                    }
                }
            }
            .opacity(previewState.mode == .historyList ? 1 : 0)
            .allowsHitTesting(previewState.mode == .historyList)

            if let item = previewState.item {
                PreviewDetailView(
                    item: item,
                    context: context,
                    // 编辑落盘后关闭预览滚回顶部，展示已置顶条目。
                    onItemEdited: { coordinator.markPreviewEdited() },
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                // 按 id 重建，避免切换条目时 @State 残留。
                .id(item.id)
            }
        }
        .frame(width: ClipboardLayout.panelWidth, height: ClipboardLayout.panelHeight)
        .overlay(alignment: .top) {
            if let message = noticeState.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(
                        Capsule().fill(.regularMaterial)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    .padding(.top, noticeTopInset)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: noticeState.message) { _, message in
            noticeFeedback.cancel()
            guard let message, !message.isEmpty else { return }
            noticeFeedback.schedule(after: PanelTiming.notice) {
                withAnimation(.easeOut(duration: 0.25)) {
                    noticeState.message = nil
                }
            }
        }
        .onAppear {
            if store.rows.isEmpty {
                store.loadLatest()
            }
            context.filterSources.reload()
        }
        .onChange(of: panelState.isVisible) { _, visible in
            // 唤出时预热来源候选，弹层打开不再临时长高。
            if visible { context.filterSources.reload() }
        }
        .onDisappear {
            noticeFeedback.cancel()
            coordinator.stop()
        }
        .onChange(of: copyState.itemID) { _, id in
            guard let id else { return }
            coordinator.setCopiedFeedback(for: id)
        }
        .onChange(of: store.dataRevision) { _, _ in
            coordinator.handleDataRevisionChange()
        }
        .onChange(of: previewState.item?.id) { oldID, newID in
            coordinator.handlePreviewIDChange(from: oldID, to: newID)
            // 键盘打开预览时，筛选层不能盖在预览上。
            if newID != nil { filterState.dismiss() }
        }
        .onChange(of: store.didFailToLoad) { _, failed in
            // 有旧行时不显示空态；加载失败另发顶部提示。
            guard failed, !store.rows.isEmpty else { return }
            noticeState.message = Localizer.string("Could not load clipboard history.")
        }
    }

    // MARK: - 列表

    private var noticeTopInset: CGFloat {
        ClipboardLayout.headerHeight
            + (store.isFiltering ? ClipboardLayout.filterBarHeight : 0)
            + 8
    }

    @ViewBuilder
    private var content: some View {
        if store.rows.isEmpty {
            if store.didFailToLoad {
                // 读库失败报「读取失败」，不能说成空历史。
                emptyState(icon: "exclamationmark.triangle", text: "Could not load clipboard history.")
            } else if store.isSearching {
                emptyState(icon: "magnifyingglass", text: "No matches found")
            } else if store.isLoading, store.dataRevision == 0 {
                // 首次加载未落定：留白，避免闪出空历史。
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.isFiltering {
                if store.filter.isCollectionOnly, store.filter.collections.count == 1 {
                    emptyState(icon: "folder", text: "This group is empty")
                } else {
                    emptyState(
                        icon: "line.3.horizontal.decrease.circle",
                        text: "No items match the filters"
                    )
                }
            } else {
                emptyState(icon: "clipboard", text: "Recently copied content will appear here")
            }
        } else {
            rowList
        }
    }

    /// 按住 ⌘ 才读取可见范围，平时滚动不额外触发列表更新。
    private var quickPasteRange: ClosedRange<Int>? {
        guard context.quickPasteHintState.isShowing else { return nil }
        return navigationState.fullyVisibleRange
    }

    /// 关闭搜索高亮时传空串，让行保持普通标题展示。
    private var searchHighlightQuery: String {
        guard context.settings?.highlightsSearchMatches ?? true else { return "" }
        return store.rowsActiveQuery.text
    }

    private var rowList: some View {
        HistoryListTableView(
            context: context,
            rows: store.rows,
            dataRevision: store.dataRevision,
            locale: locale,
            selectedItemID: navigationState.selectedItemID,
            copiedItemID: copyState.feedbackItemID,
            isSelectionActive: navigationState.isSelectionActive,
            scrollRevision: navigationState.scrollRevision,
            isScrollBlocked: confirmationState.isPresenting,
            quickPasteRange: quickPasteRange,
            onSelect: { coordinator.select(id: $0) },
            onActivate: { coordinator.activate(id: $0, asPlainText: $1) },
            onCopy: { coordinator.copyWithFeedback(id: $0) },
            menuProvider: { row, anchor in rowMenuBuilder.makeMenu(for: row, anchor: anchor) },
            onVisibleRowRangeChanged: { coordinator.noteVisibleRowRange($0) },
            onScrollerLayoutChanged: { usesOverlayScrollers in
                // 行尾内缩跟随实际滚动条形态；写入可观察状态触发行重建。
                context.scrollerLayout.usesOverlayScrollers = usesOverlayScrollers
            },
            pinnedRowCount: store.pinnedRowCount,
            onDragSelect: { coordinator.selectForDrag(id: $0) },
            onMovePinned: { sourceID, anchorID, placement in
                context.itemActions?.panelDidRequestMovePinned(
                    id: sourceID,
                    relativeTo: anchorID,
                    placement: placement
                ) ?? false
            },
            onDragBegan: { context.itemActions?.panelDidBeginItemDrag(id: $0) },
            onDragEnded: { context.itemActions?.panelDidEndItemDrag(outcome: $0) },
            onDragContent: { context.manager.dragContent(id: $0) },
            searchQuery: searchHighlightQuery
        )
    }

    // MARK: - 行右键菜单

    private var rowMenuBuilder: RowMenuBuilder {
        RowMenuBuilder(
            manager: manager,
            fileCapabilities: context.fileCapabilities,
            panelActions: { actions },
            selectRow: { coordinator.select(id: $0) },
            copyFeedback: { coordinator.setCopiedFeedback(for: $0) },
            copyItem: { context.copyItem(id: $0) },
            copyItemAsPlainText: { context.copyItemAsPlainText(id: $0) },
            deleteRow: { coordinator.requestDelete(id: $0) },
            collections: { context.collections?.groups ?? [] },
            canLocateInHistory: { row in
                guard store.isSearching else { return false }
                // 置顶行清空搜索后仍在顶部，不受未置顶窗口名次限制。
                if row.isPinned { return true }
                guard let rank = manager.historyRank(
                    ofRowWith: row.recencyID,
                    filter: store.filter,
                    upTo: store.windowLimit
                ) else { return false }
                return rank < store.windowLimit
            },
            pinMoveAvailability: { row in
                guard row.isPinned,
                      let index = store.rows.firstIndex(where: { $0.id == row.id }),
                      index < store.pinnedRowCount
                else { return (false, false) }
                return (index > 0, index + 1 < store.pinnedRowCount)
            }
        )
    }

    private func emptyState(icon: String, text: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}
