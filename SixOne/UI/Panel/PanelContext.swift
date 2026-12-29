//  PanelContext.swift
//  SixOne

import AppKit
import Foundation

enum PinMoveDirection {
    case up
    case down

    var offset: Int { self == .up ? -1 : 1 }
}

protocol ItemActionHandling: AnyObject {
    func panelDidActivate(id: UUID, asPlainText: Bool)
    func panelDidPasteAsPlainText(id: UUID)
    func panelDidRequestDelete(id: UUID)
    func panelDidRequestOpen(id: UUID)
    func panelDidRequestReveal(id: UUID)
    func panelDidRequestOpenInShottr(id: UUID)
    func panelDidRequestShare(id: UUID, anchorView: NSView)
    /// 复制指定条目回剪贴板；反馈由调用方负责。
    func panelDidRequestCopy(id: UUID)
    func panelDidRequestCopyAsPlainText(id: UUID)
    /// 复制一段不属于历史条目的文字（路径、标题、色值）。
    func panelDidRequestCopyText(_ text: String)
    func panelDidRequestThumbnailRefresh(id: UUID)
    /// 添加或编辑条目别名；`currentAlias` 由调用方提供，避免再次查库。
    func panelDidRequestEditAlias(id: UUID, currentAlias: String?)
    /// 把条目移到指定分组；nil 表示未分组。
    func panelDidRequestAssignCollection(itemID: UUID, collectionID: UUID?)
    func panelDidRequestTogglePin(id: UUID)
    func panelDidRequestMovePinned(id: UUID, direction: PinMoveDirection)
    /// 把置顶条目移到锚点邻居前/后；返回是否真的移动。
    @discardableResult
    func panelDidRequestMovePinned(id: UUID, relativeTo anchorID: UUID, placement: PinnedPlacement) -> Bool
    /// 行拖拽开始：期间面板不因失焦收起。
    func panelDidBeginItemDrag(id: UUID)
    func panelDidEndItemDrag(outcome: HistoryDragEndOutcome)
    func panelDidRequestNewCollection(assigningItemID: UUID)
    /// 搜索命中回到历史列表：清空搜索并定位该条目。
    func panelDidRequestShowInHistory(id: UUID)
}

protocol EditingActionHandling: AnyObject {
    func panelDidRequestEscape()
    func panelDidRequestCancelEditing()
    func panelDidRequestSaveEditedText(id: UUID, text: String, richText: Data?)
}

protocol SearchActionHandling: AnyObject {
    func panelDidRequestSearchCancel()
    /// 先把防抖期未落库的词应用掉，再进列表。
    func panelDidRequestSearchMoveDown()
    func panelDidRequestSearchTab(backwards: Bool)
}

protocol GroupActionHandling: AnyObject {
    func panelDidRequestGroupFileShare(at index: Int, anchorView: NSView)
    func panelDidRequestShareGroup(anchorView: NSView?)
    func panelDidInvokeGroupFileCommand(_ command: GroupFileCommand, index: Int)
}

protocol CollectionActionHandling: AnyObject {
    func panelDidRequestCreateCollection()
    func panelDidRequestRenameCollection(id: UUID)
    func panelDidRequestDeleteCollection(id: UUID)
}

protocol FilterActionHandling: AnyObject {
    func panelDidRequestHistoryFilter(_ filter: HistoryFilter)
    func panelDidRequestClearHistoryFilters()
}

protocol ShellActionHandling: AnyObject {
    /// 是否接上了设置入口；没接上时「更多操作」不显示该项。
    var canRequestSettings: Bool { get }
    func panelDidRequestSettings()
    /// 已交给外部应用：收起面板且不抢回原应用焦点。
    func panelDidHandOffToExternalApp()
    func panelDidRequestFocusContent()
    func panelDidRequestClearHistory()
    /// 系统筛选 popover 关闭后重新按焦点决定面板是否收起。
    func panelDidDismissFilterPopover()
}

/// 面板动作的完整集合；控制器实现它，视图只依赖上面用得到的窄协议。
protocol PanelActionHandler: ItemActionHandling, EditingActionHandling, SearchActionHandling,
    GroupActionHandling, CollectionActionHandling, FilterActionHandling, ShellActionHandling {}

@Observable
final class PanelContext {
    let manager: ClipboardManager
    let store: HistoryListStore
    /// 面板行为偏好；测试可省略。
    let settings: SettingsStore?
    let caches: PanelCaches
    /// 分组列表；测试可省略。
    let collections: CollectionListStore?
    /// 筛选弹层的来源候选；面板唤出时刷新。
    let filterSources: FilterSourceCatalog

    let panelState = PanelState()
    let confirmationState = ConfirmationState()
    let searchState = SearchState()
    let moreActionsState = MoreActionsState()
    let filterState = FilterState()
    let previewState = PreviewState()
    let navigationState = NavigationState()
    let copyState = CopyState()
    let noticeState = NoticeState()
    let quickPasteHintState = QuickPasteHintState()
    let shareState = ShareState()
    let dragState = DragState()
    /// 列表滚动条形态：`HistoryListTableView` 发布、行视图读取。
    let scrollerLayout = ScrollerLayoutState()
    /// 搜索词到库查询链路：输入变化、Esc 清空与唤出对齐。
    let searchSession: PanelSearchSession
    /// 菜单校验用的文件能力缓存：校验只读，解析在后台。
    let fileCapabilities: PanelFileCapabilityCache

    /// 面板级动作的实现方；控制器在 init 里认领。
    weak var actions: PanelActionHandler?

    /// 各视图按需取用的窄接口，避免拿到整张动作表。
    var itemActions: ItemActionHandling? { actions }
    var editingActions: EditingActionHandling? { actions }
    var searchActions: SearchActionHandling? { actions }
    var groupActions: GroupActionHandling? { actions }
    var collectionActions: CollectionActionHandling? { actions }
    var filterActions: FilterActionHandling? { actions }
    var shellActions: ShellActionHandling? { actions }

    init(
        manager: ClipboardManager,
        store: HistoryListStore,
        caches: PanelCaches,
        collections: CollectionListStore? = nil,
        settings: SettingsStore? = nil
    ) {
        self.manager = manager
        self.store = store
        self.settings = settings
        self.caches = caches
        self.collections = collections
        self.filterSources = FilterSourceCatalog(store: store)
        self.fileCapabilities = PanelFileCapabilityCache(
            onBookmarksRefreshed: { [weak manager] itemID, refreshes in
                manager?.refreshSecurityScopeBookmarks(id: itemID, refreshes)
            }
        )
        self.searchSession = PanelSearchSession(
            store: store,
            searchState: searchState,
            navigationState: navigationState
        )
    }
}

/// 视图侧的统一意图入口：有控制器时交给它，独立预览/测试没有接线时直接落回 manager。
extension PanelContext {
    func copyItem(id: UUID) {
        if let itemActions {
            itemActions.panelDidRequestCopy(id: id)
        } else {
            manager.copy(id: id)
        }
    }

    func copyItemAsPlainText(id: UUID) {
        if let itemActions {
            itemActions.panelDidRequestCopyAsPlainText(id: id)
        } else {
            manager.copyAsPlainText(id: id)
        }
    }

    func copyText(_ text: String) {
        if let itemActions {
            itemActions.panelDidRequestCopyText(text)
        } else {
            manager.copyPlainText(text)
        }
    }

    func saveEditedText(id: UUID, text: String, richText: Data?) {
        if let editingActions {
            editingActions.panelDidRequestSaveEditedText(id: id, text: text, richText: richText)
        } else {
            manager.updateEditedText(id: id, text: text, richText: richText)
        }
    }
}
