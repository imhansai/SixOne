//
//  HistoryListPreviewMoveTests.swift
//  SixOneTests
//  列表实时让位集成：预览移动、取消回位、提交交接与规范行合并。

import AppKit
import Foundation
import Testing
@testable import SixOne

@Suite("历史列表实时让位")
@MainActor
struct HistoryListPreviewMoveTests {
    @MainActor
    private final class DragRecorder {
        var moves: [(sourceID: UUID, anchorID: UUID, placement: PinnedPlacement)] = []
        var outcomes: [HistoryDragEndOutcome] = []
    }

    @MainActor
    private struct Harness {
        let context: PanelContext
        let a: HistoryRow
        let b: HistoryRow
        let c: HistoryRow
        let d: HistoryRow
        let coordinator: HistoryListTableView.Coordinator
        let scrollView: ListScrollView
        let tableView: NSTableView
        let window: NSWindow
        let recorder: DragRecorder

        func parent(
            rows: [HistoryRow],
            dataRevision: Int = 0,
            pinnedRowCount: Int = 3
        ) -> HistoryListTableView {
            HistoryListTableView(
                context: context,
                rows: rows,
                dataRevision: dataRevision,
                locale: Locale(identifier: "en"),
                selectedItemID: nil,
                scrollRevision: 0,
                onSelect: { _ in },
                onActivate: { _, _ in },
                onCopy: { _ in },
                menuProvider: { _, _ in nil },
                pinnedRowCount: pinnedRowCount,
                onMovePinned: { [recorder] sourceID, anchorID, placement in
                    recorder.moves.append((sourceID, anchorID, placement))
                    return true
                },
                onDragEnded: { [recorder] outcome in
                    recorder.outcomes.append(outcome)
                }
            )
        }

        func rowViews() throws -> [NSTableRowView] {
            try (0..<3).map { row in
                try #require(tableView.rowView(atRow: row, makeIfNecessary: false))
            }
        }
    }

    private func makeHarness() throws -> Harness {
        let context = try TestPanel.context()
        let a = HistoryRow.stub(title: "A", isPinned: true)
        let b = HistoryRow.stub(title: "B", isPinned: true)
        let c = HistoryRow.stub(title: "C", isPinned: true)
        let d = HistoryRow.stub(title: "D")
        let recorder = DragRecorder()
        let coordinator = HistoryListTableView.Coordinator(
            onVisibleRowRangeChanged: nil,
            onScrollerLayoutChanged: nil
        )
        let (scrollView, tableView) = ListTableScaffold.make(
            columnIdentifier: HistoryListTableView.Coordinator.columnIdentifier
        )
        scrollView.frame = NSRect(x: 0, y: 0, width: ClipboardLayout.panelWidth, height: 400)
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        coordinator.tableView = tableView

        let harness = Harness(
            context: context,
            a: a,
            b: b,
            c: c,
            d: d,
            coordinator: coordinator,
            scrollView: scrollView,
            tableView: tableView,
            window: NSWindow(
                contentRect: NSRect(x: -10000, y: -10000, width: ClipboardLayout.panelWidth, height: 400),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            ),
            recorder: recorder
        )
        let parent = harness.parent(rows: [a, b, c])
        coordinator.apply(parent)
        coordinator.syncRows(with: parent, in: tableView)
        harness.window.contentView = scrollView
        harness.window.orderFrontRegardless()
        scrollView.layoutSubtreeIfNeeded()
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])
        #expect(tableView.numberOfRows == 3)
        return harness
    }

    @Test("预览移动实时调整表格顺序，提交后规范行到达不弹回")
    func previewMoveReordersRowsAndCommits() async throws {
        let harness = try makeHarness()
        defer { harness.window.orderOut(nil) }
        let a = harness.a
        let b = harness.b
        let c = harness.c
        let coordinator = harness.coordinator
        let tableView = harness.tableView
        let initialRowViews = try harness.rowViews()

        #expect(coordinator.beginDragPreview(sourceID: a.id))
        #expect(!coordinator.beginDragPreview(sourceID: UUID()))

        let down = try #require(HistoryDropPolicy.target(
            visibleIDs: coordinator.displayedRowIDs,
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 2
        ))
        coordinator.previewMove(down)
        #expect(coordinator.displayedRowIDs == [b.id, a.id, c.id])
        let afterFirst = try harness.rowViews()
        #expect(afterFirst[0] === initialRowViews[1], "B 的行视图应上移让位")
        #expect(afterFirst[1] === initialRowViews[0], "源行空槽应移到 B 后")
        #expect(afterFirst[2] === initialRowViews[2])

        let further = try #require(HistoryDropPolicy.target(
            visibleIDs: coordinator.displayedRowIDs,
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 3
        ))
        coordinator.previewMove(further)
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id])
        let afterSecond = try harness.rowViews()
        #expect(afterSecond[0] === initialRowViews[1])
        #expect(afterSecond[1] === initialRowViews[2])
        #expect(afterSecond[2] === initialRowViews[0])
        for row in 0..<3 {
            #expect(tableView.view(atColumn: 0, row: row, makeIfNecessary: false) != nil)
        }

        #expect(coordinator.commitDragPreview())
        #expect(harness.recorder.moves.count == 1)
        #expect(harness.recorder.moves.first?.sourceID == a.id)
        #expect(harness.recorder.moves.first?.anchorID == c.id)
        #expect(harness.recorder.moves.first?.placement == .after)
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id], "提交后应立即保持预览顺序")

        coordinator.finishDrag(.reordered)
        #expect(harness.recorder.outcomes == [.reordered])
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id])

        // 模拟异步重载到达：顺序一致应原位刷新，不整表重载、不弹回。
        let reloadedParent = harness.parent(rows: [b, c, a], dataRevision: 1)
        coordinator.apply(reloadedParent)
        let reloaded = coordinator.syncRows(with: reloadedParent, in: tableView)
        #expect(!reloaded)
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id])
        let afterReload = try harness.rowViews()
        #expect(afterReload[0] === initialRowViews[1])
        #expect(afterReload[1] === initialRowViews[2])
        #expect(afterReload[2] === initialRowViews[0])

        try await Task.sleep(for: .milliseconds(250))
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id])
    }

    @Test("取消拖拽：源行动画移回原位并恢复原顺序")
    func cancelRestoresPreviewOrder() async throws {
        let harness = try makeHarness()
        defer { harness.window.orderOut(nil) }
        let a = harness.a
        let b = harness.b
        let c = harness.c
        let coordinator = harness.coordinator
        let initialRowViews = try harness.rowViews()

        #expect(coordinator.beginDragPreview(sourceID: a.id))
        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: coordinator.displayedRowIDs,
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 3
        ))
        coordinator.previewMove(move)
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id])

        coordinator.finishDrag(.cancelled)
        #expect(harness.recorder.outcomes == [.cancelled])
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])
        let restored = try harness.rowViews()
        #expect(restored[0] === initialRowViews[0])
        #expect(restored[1] === initialRowViews[1])
        #expect(restored[2] === initialRowViews[2])

        try await Task.sleep(for: .milliseconds(250))
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])
    }

    @Test("预览中规范行内容刷新按 ID 合并且不回退顺序")
    func contentUpdateMergesIntoPreviewOrder() throws {
        let harness = try makeHarness()
        defer { harness.window.orderOut(nil) }
        let a = harness.a
        let b = harness.b
        let c = harness.c
        let coordinator = harness.coordinator
        let tableView = harness.tableView
        let initialRowViews = try harness.rowViews()

        #expect(coordinator.beginDragPreview(sourceID: a.id))
        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: coordinator.displayedRowIDs,
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 2
        ))
        coordinator.previewMove(move)
        #expect(coordinator.displayedRowIDs == [b.id, a.id, c.id])

        let updatedB = HistoryRow.stub(
            title: "B 新标题",
            id: b.id,
            lastActivityAt: b.lastActivityAt,
            isPinned: true
        )
        let parent = harness.parent(rows: [a, updatedB, c], dataRevision: 1)
        coordinator.apply(parent)
        let reloaded = coordinator.syncRows(with: parent, in: tableView)
        #expect(!reloaded)
        #expect(coordinator.displayedRowIDs == [b.id, a.id, c.id])
        let afterMerge = try harness.rowViews()
        #expect(afterMerge[0] === initialRowViews[1])
        #expect(afterMerge[1] === initialRowViews[0])
        #expect(afterMerge[2] === initialRowViews[2])

        coordinator.finishDrag(.cancelled)
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])
        #expect(harness.recorder.outcomes == [.cancelled])
    }

    @Test("原位落下不写库，预览结构被放弃时取消也能收口")
    func noOpDropAndAbandonedPreviewCancel() throws {
        let harness = try makeHarness()
        defer { harness.window.orderOut(nil) }
        let a = harness.a
        let b = harness.b
        let c = harness.c
        let coordinator = harness.coordinator
        let tableView = harness.tableView

        #expect(coordinator.beginDragPreview(sourceID: a.id))
        #expect(coordinator.commitDragPreview())
        #expect(harness.recorder.moves.isEmpty)
        coordinator.finishDrag(.reordered)
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])

        // 预览中规范行结构变化：放弃预览并重载，随后取消不崩溃。
        #expect(coordinator.beginDragPreview(sourceID: a.id))
        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: coordinator.displayedRowIDs,
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 2
        ))
        coordinator.previewMove(move)
        let structural = harness.parent(rows: [b, c], dataRevision: 2)
        coordinator.apply(structural)
        _ = coordinator.syncRows(with: structural, in: tableView)
        #expect(coordinator.displayedRowIDs == [b.id, c.id])

        coordinator.finishDrag(.cancelled)
        #expect(coordinator.displayedRowIDs == [b.id, c.id])
        #expect(harness.recorder.outcomes.last == .cancelled)
    }

    @Test("拖出外部落定：预览恢复原顺序并上报外部落点")
    func externalDropRestoresPreviewOrder() async throws {
        let harness = try makeHarness()
        defer { harness.window.orderOut(nil) }
        let a = harness.a
        let b = harness.b
        let c = harness.c
        let coordinator = harness.coordinator
        let initialRowViews = try harness.rowViews()

        #expect(coordinator.beginDragPreview(sourceID: a.id))
        let move = try #require(HistoryDropPolicy.target(
            visibleIDs: coordinator.displayedRowIDs,
            pinnedRowCount: 3,
            sourceID: a.id,
            insertionIndex: 3
        ))
        coordinator.previewMove(move)
        #expect(coordinator.displayedRowIDs == [b.id, c.id, a.id])

        coordinator.finishDrag(.droppedExternally)
        #expect(harness.recorder.outcomes == [.droppedExternally])
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])
        let restored = try harness.rowViews()
        #expect(restored[0] === initialRowViews[0])
        #expect(restored[1] === initialRowViews[1])
        #expect(restored[2] === initialRowViews[2])

        try await Task.sleep(for: .milliseconds(250))
        #expect(coordinator.displayedRowIDs == [a.id, b.id, c.id])
    }

    @Test("拖拽资格：置顶行无内容也可排序，未置顶行必须带外部内容")
    func dragEligibilityFollowsPinnedAndContent() throws {
        let harness = try makeHarness()
        defer { harness.window.orderOut(nil) }
        let rows = [harness.a, harness.b, harness.c, harness.d]
        let parent = harness.parent(rows: rows, pinnedRowCount: 3)
        harness.coordinator.apply(parent)
        harness.coordinator.syncRows(with: parent, in: harness.tableView)

        let clear = ClipboardPasteContent(payload: .clear)
        let text = ClipboardPasteContent(payload: .text("hi", rtf: nil))

        #expect(harness.coordinator.canStartDrag(rowIndex: 0, content: nil))
        #expect(harness.coordinator.canStartDrag(rowIndex: 0, content: clear))
        #expect(harness.coordinator.canStartDrag(rowIndex: 0, content: text))
        #expect(!harness.coordinator.canStartDrag(rowIndex: 3, content: nil))
        #expect(!harness.coordinator.canStartDrag(rowIndex: 3, content: clear))
        #expect(harness.coordinator.canStartDrag(rowIndex: 3, content: text))
        #expect(!harness.coordinator.canStartDrag(rowIndex: 4, content: text))
        #expect(!harness.coordinator.canStartDrag(rowIndex: -1, content: text))
        clear.stopAccess()
        text.stopAccess()
    }
}
