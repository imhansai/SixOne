//  PreviewState.swift
//  SixOne
//  预览的对外门面：组合呈现、编辑与文件组三块状态，调用方无需感知拆分。

import Foundation
import Observation

/// 组内列表的程序化滚动请求；同一目标重复点选也要再发。
enum GroupScrollRequest: Equatable {
    case row(Int)
    case top
}

@Observable
final class PreviewState {
    let presentation = PreviewPresentationState()
    let editing = PreviewEditingState()
    let group = FileGroupPreviewState()

    // MARK: - 呈现

    var item: ClipboardItem? {
        get { presentation.item }
        set { presentation.item = newValue }
    }

    var showsFormatting: Bool {
        get { presentation.showsFormatting }
        set { presentation.showsFormatting = newValue }
    }

    var scopedFileURL: ScopedFileURL? {
        get { presentation.scopedFileURL }
        set { presentation.scopedFileURL = newValue }
    }

    var scopedGroupURLs: [ScopedFileURL?] {
        get { presentation.scopedGroupURLs }
        set { presentation.scopedGroupURLs = newValue }
    }

    // MARK: - 编辑

    var isEditing: Bool {
        get { editing.isEditing }
        set { editing.isEditing = newValue }
    }

    var shouldCommitEditing: Bool {
        get { editing.shouldCommitEditing }
        set { editing.shouldCommitEditing = newValue }
    }

    var hasUnsavedChanges: Bool {
        get { editing.hasUnsavedChanges }
        set { editing.hasUnsavedChanges = newValue }
    }

    var saveRequestID: Int { editing.saveRequestID }

    func startEditing() {
        // 超上限的正文只渲染了开头，编辑会把这截写回条目。
        guard item?.exceedsTextPreviewLimit != true else { return }
        editing.start()
    }
    func finishEditing() { editing.finish() }
    func requestSave() { editing.requestSave() }
    func cancelEditing() { editing.cancel() }

    // MARK: - 文件组

    var groupFileIndex: Int? { group.fileIndex }
    var groupSelectedIndex: Int? { group.selectedIndex }
    var groupFilterText: String { group.filterText }

    var isGroupFilterFocused: Bool {
        get { group.isFilterFocused }
        set { group.isFilterFocused = newValue }
    }

    var groupFilterNeedsFocus: Bool { group.filterNeedsFocus }
    var groupFilterFocusRequestID: Int { group.filterFocusRequestID }
    var groupFilterBlurRequestID: Int { group.filterBlurRequestID }
    var groupScrollRequest: GroupScrollRequest? { group.scrollRequest }
    var groupScrollRequestID: Int { group.scrollRequestID }

    var groupVisibleRowRange: ClosedRange<Int>? {
        get { group.visibleRowRange }
        set { group.visibleRowRange = newValue }
    }

    var groupCopyFeedbackIndex: Int? { group.copyFeedbackIndex }
    var groupCopyFeedbackRevision: Int { group.copyFeedbackRevision }

    var focusedGroupFileIndex: Int? { group.focusedFileIndex }

    var isGroupFilterActive: Bool { group.isFilterActive }

    var isGroupOverview: Bool { mode.isGroupOverview }

    var visibleGroupFileIndices: [Int] {
        group.visibleIndices(item: presentation.item, scopedURLs: presentation.scopedGroupURLs)
    }

    func setGroupFilterText(_ text: String) {
        group.setFilterText(text, item: presentation.item, scopedURLs: presentation.scopedGroupURLs)
    }

    func focusGroupFilter() { group.focusFilter() }

    func groupFilterFocusDidChange(_ focused: Bool) { group.filterFocusDidChange(focused) }

    func cancelGroupFilter() {
        group.cancelFilter(item: presentation.item, scopedURLs: presentation.scopedGroupURLs)
    }

    func dismissGroupFilter() { group.dismissFilter() }

    func moveFromGroupFilterToList() {
        group.moveFromFilterToList(item: presentation.item, scopedURLs: presentation.scopedGroupURLs)
    }

    func releaseGroupFilterFocus() { group.releaseFilterFocus() }
    func showGroupFile(_ index: Int) { group.showFile(index) }
    func showGroupOverview() { group.showOverview() }
    func selectGroupFile(_ index: Int?) { group.selectFile(index) }

    func markGroupFileCopied(at index: Int) { group.markFileCopied(at: index) }

    func groupFileIndex(atVisiblePosition position: Int) -> Int? {
        group.fileIndex(atVisiblePosition: position, visibleIndices: visibleGroupFileIndices)
    }

    func canMoveGroupSelection(by delta: Int, visibleIndices: [Int]) -> Bool {
        group.canMoveSelection(by: delta, visibleIndices: visibleIndices)
    }

    @discardableResult
    func moveGroupSelection(by delta: Int, visibleIndices: [Int]) -> Bool {
        group.moveSelection(by: delta, visibleIndices: visibleIndices)
    }

    @discardableResult
    func jumpGroupSelection(toFirst: Bool, visibleIndices: [Int]) -> Bool {
        group.jumpSelection(toFirst: toFirst, visibleIndices: visibleIndices)
    }

    @discardableResult
    func stepGroupFile(delta: Int, visibleIndices: [Int]) -> Bool {
        group.stepFile(delta: delta, visibleIndices: visibleIndices)
    }

    @discardableResult
    func jumpGroupFile(toFirst: Bool, visibleIndices: [Int]) -> Bool {
        group.jumpFile(toFirst: toFirst, visibleIndices: visibleIndices)
    }

    var viewingGroupFilePosition: (position: Int, total: Int)? {
        group.viewingPosition(item: presentation.item, scopedURLs: presentation.scopedGroupURLs)
    }

    // MARK: - 关闭

    /// 关闭预览：释放安全作用域访问权并清空三块状态。面板收起不走这里，收起只是挂起。
    func close() {
        presentation.reset()
        editing.reset()
        group.reset()
    }
}
