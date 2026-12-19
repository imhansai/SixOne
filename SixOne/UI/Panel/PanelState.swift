//
//  PanelState.swift
//  SixOne
//  面板界面状态容器：只装界面状态，不含业务规则。

import Foundation
import Observation

@Observable
final class PanelState {
    var isVisible = false
}

/// 面板上的模态二次确认：清空历史、删除单条、丢弃编辑。
@Observable
final class ConfirmationState {
    var isClearingHistory = false
    var pendingDeletionID: UUID?
    var isDiscardingPreviewEdit = false

    var isPresenting: Bool {
        isClearingHistory || pendingDeletionID != nil || isDiscardingPreviewEdit
    }

    func reset() {
        isClearingHistory = false
        pendingDeletionID = nil
        isDiscardingPreviewEdit = false
    }
}

@Observable
final class SearchState {
    var text = ""
    var isFocused = false
    var focusRequestID = 0
    var blurRequestID = 0

    func resignFocus() {
        guard isFocused else { return }
        isFocused = false
        blurRequestID += 1
    }
}

@Observable
final class MoreActionsState {
    var isFocused = false
    var focusRequestID = 0

    func resignFocus() {
        guard isFocused else { return }
        isFocused = false
    }
}

/// 顶栏筛选按钮与筛选弹层：开合、键盘焦点与关闭请求。
@Observable
final class FilterState {
    var isPresented = false
    var isFocused = false
    var focusRequestID = 0

    func toggle() {
        isPresented.toggle()
    }

    func dismiss() {
        guard isPresented else { return }
        isPresented = false
    }

    func resignFocus() {
        guard isFocused else { return }
        isFocused = false
    }
}

/// 复制反馈：SwiftUI 据此显示 checkmark 动画。
@Observable
final class CopyState {
    /// 值变即触发；同一条目重复复制不重复触发。
    var itemID: UUID?
    /// checkmark 动画期间的高亮条目；行视图直接观察它。
    var feedbackItemID: UUID?
}

@Observable
final class NoticeState {
    var message: String?
}

/// 文件失联/不可读的统一提示入口。
extension NoticeState {
    func showMissingFile(_ name: String) {
        message = String(format: Localizer.string("File no longer exists: %@"), name)
    }

    func showInaccessibleFile(_ name: String) {
        message = String(format: Localizer.string("Cannot access file: %@"), name)
    }

    /// 文件组只能从历史列表打开，预览间切换会换掉整套键盘语义。
    func showGroupPreviewRequiresList() {
        message = Localizer.string("Select the file group in the history list to preview it.")
    }

    /// 移到分组成功后的短反馈；nil 表示未分组。
    func showMovedToCollection(named name: String?) {
        guard let name, !name.isEmpty else {
            message = Localizer.string("Moved to Ungrouped")
            return
        }
        message = String(format: Localizer.string("Moved to %@"), name)
    }
}

/// 分享进行期间面板不因失焦收起；外部分享界面抢焦点属于本次操作。
@Observable
final class ShareState {
    enum Stage {
        case idle
        /// 分享面板已打开、还没选服务。
        case picking
        /// 服务正在执行，只能等它自己回话。
        case running
    }

    var stage: Stage = .idle

    var isActive: Bool { stage != .idle }
}

/// 行拖拽进行期间面板不因失焦收起；会话结束清空。
final class DragState {
    var activeItemID: UUID?

    var isActive: Bool { activeItemID != nil }

    func clear() {
        activeItemID = nil
    }
}

/// 列表要滚到哪里。
enum HistoryListScrollTarget: Equatable {
    /// 滚到某一行；用 id 而非行号，因为列表随时会被置顶、裁剪或换掉。
    case row(UUID)
    /// 滚到某一行，并让它上方保留与来源窗口相同的行数；跨窗口定位用。
    case rowWithContext(UUID, rowsAbove: Int)
    /// 滚回顶部；换搜索词时列表整份替换，没有行 id 可用。
    case top
}

/// 清空搜索后待定位的条目，以及它在来源窗口里上方的行数。
struct PendingHistoryLocation: Equatable {
    let itemID: UUID
    let rowsAbove: Int
}

/// 列表的一次滚动命令；排队保证快速 ⌘↑/⌘↓ 的中间按键不丢。
struct HistoryListScrollCommand: Equatable {
    var target: HistoryListScrollTarget
    var isEndpointJump: Bool = false
    /// 发出命令时选中项已在目标端点，用于判断「按了但没动」。
    var isSelectionAlreadyAtEndpoint: Bool = false
}

/// 删除前的行号；补位后同一下标即接替行。
struct PendingDeletionSelection: Equatable {
    let deletedID: UUID
    let deletedIndex: Int
    /// 删除时的下一条；行序变化时优先用它。
    let replacementID: UUID?
    /// 删除时的完整查询条件；换词或换分组后不再接替。
    let query: HistoryQuery
}

/// 键盘导航状态：选中、待滚动行与列表发布的首个完整可见行。
@Observable
final class NavigationState {
    var selectedItemID: UUID?
    /// 已排队、待列表下一轮取走的滚动命令。
    @ObservationIgnored private var pendingScrollCommands: [HistoryListScrollCommand] = []
    /// 每次入队自增，让选中未变时也触发一轮更新。
    private(set) var scrollRevision = 0
    /// 复制 / 粘贴置顶后，等条目到第 0 行再滚进视野（用 id，置顶会换行号）。
    private(set) var pendingRevealItemID: UUID?
    /// 清空搜索后待定位的条目；等无搜索词的窗口落定再选中并滚入视野。
    private(set) var pendingLocate: PendingHistoryLocation?
    /// 删除后待接替的行；等被删行离开窗口再应用。
    @ObservationIgnored private(set) var pendingDeletionSelection: PendingDeletionSelection?
    /// 首个完整可见行；会话锚点与「是否滚到深处」都只认它。
    var fullyVisibleFirstIndex = 0
    /// 完整可见行范围；快速粘贴编号与视口同源。
    var fullyVisibleRange: ClosedRange<Int>?
    /// 列表为键盘焦点时实心高亮；搜索框/更多操作聚焦时保留选中但置灰。
    var isSelectionActive = false

    /// 请求把某行滚进视野；端点跳转参数用于提示音判断。
    func requestScroll(
        toRow id: UUID,
        isEndpointJump: Bool = false,
        isSelectionAlreadyAtEndpoint: Bool = false
    ) {
        enqueueScrollCommand(
            HistoryListScrollCommand(
                target: .row(id),
                isEndpointJump: isEndpointJump,
                isSelectionAlreadyAtEndpoint: isSelectionAlreadyAtEndpoint
            )
        )
    }

    func requestScrollToTop(isEndpointJump: Bool = false) {
        enqueueScrollCommand(
            HistoryListScrollCommand(target: .top, isEndpointJump: isEndpointJump)
        )
    }

    func takePendingScrollCommands() -> [HistoryListScrollCommand] {
        defer { pendingScrollCommands.removeAll(keepingCapacity: true) }
        return pendingScrollCommands
    }

    func requestRevealAfterStoreChange(id: UUID) {
        pendingRevealItemID = id
    }

    func clearPendingReveal() {
        pendingRevealItemID = nil
    }

    func requestLocateInHistory(id: UUID, rowsAbove: Int) {
        pendingLocate = PendingHistoryLocation(itemID: id, rowsAbove: max(0, rowsAbove))
    }

    func clearPendingLocate() {
        pendingLocate = nil
    }

    /// 滚到某行并让它上方保留 `rowsAbove` 行，保持来源窗口的视口位置。
    func requestScroll(toRow id: UUID, rowsAbove: Int) {
        enqueueScrollCommand(
            HistoryListScrollCommand(
                target: .rowWithContext(id, rowsAbove: max(0, rowsAbove))
            )
        )
    }

    func requestSelectionAfterDeletion(
        deletedID: UUID,
        deletedIndex: Int,
        replacementID: UUID? = nil,
        query: HistoryQuery = HistoryQuery()
    ) {
        pendingDeletionSelection = PendingDeletionSelection(
            deletedID: deletedID,
            deletedIndex: deletedIndex,
            replacementID: replacementID,
            query: query
        )
    }

    func clearPendingDeletionSelection() {
        pendingDeletionSelection = nil
    }

    private func enqueueScrollCommand(_ command: HistoryListScrollCommand) {
        pendingScrollCommands.append(command)
        scrollRevision &+= 1
    }
}

enum PanelAnchor {
    case statusItem
    case mouse
}
