//
//  GroupFileDragTests.swift
//  SixOneTests
//  文件组预览列表：单文件行拖出资格与落定回调。

import AppKit
import Foundation
import Testing
@testable import SixOne

@Suite("文件组行拖拽")
@MainActor
struct GroupFileDragTests {
    @MainActor
    private final class Recorder {
        var began = 0
        var outcomes: [HistoryDragEndOutcome] = []
    }

    private func makeParent(
        context: PanelContext,
        files: [GroupFileEntry],
        recorder: Recorder,
        onDragContent: @escaping (GroupFileEntry) -> ClipboardPasteContent? = { entry in
            guard let url = entry.url else { return nil }
            return ClipboardPasteContent(payload: .fileURLs([url]))
        }
    ) -> GroupListTableView {
        GroupListTableView(
            context: context,
            files: files,
            selectedIndex: nil,
            isListActive: true,
            sourceAppBundleIdentifier: nil,
            thumbnailCache: context.caches.fileGroupThumbnails,
            scrollRequest: nil,
            scrollRequestID: 0,
            isScrollBlocked: false,
            quickPasteRange: nil,
            onVisibleRowRangeChanged: nil,
            locale: Locale(identifier: "en"),
            displayScale: 2,
            onSelect: { _ in },
            onPreview: { _ in },
            onCommand: { _, _ in },
            onShare: { _, _ in },
            onDragBegan: { recorder.began += 1 },
            onDragEnded: { recorder.outcomes.append($0) },
            onDragContent: onDragContent
        )
    }

    @Test("只有解析到可读文件的组内行允许拖出")
    func dragEligibilityRequiresReadableFile() throws {
        let context = try TestPanel.context()
        let file = try TemporaryFiles.makeFile(prefix: "sixone-group-row", contents: "hi")
        defer { try? FileManager.default.removeItem(at: file) }
        let files = [
            GroupFileEntry(index: 0, path: file.path, url: file),
            GroupFileEntry(index: 1, path: "/tmp/sixone-group-missing.txt", url: nil),
        ]
        let recorder = Recorder()
        let parent = makeParent(context: context, files: files, recorder: recorder)
        let coordinator = GroupListTableView.Coordinator()
        let (_, tableView) = ListTableScaffold.make(
            columnIdentifier: GroupListTableView.Coordinator.columnIdentifier
        )
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        coordinator.tableView = tableView
        coordinator.apply(parent)
        _ = coordinator.syncRows(with: parent, in: tableView)

        let readable = try #require(parent.onDragContent(files[0]))
        #expect(readable.payload == .fileURLs([file]))
        #expect(coordinator.canStartDrag(rowIndex: 0, content: readable))
        #expect(!coordinator.canStartDrag(rowIndex: 0, content: nil))
        #expect(!coordinator.canStartDrag(rowIndex: 0, content: ClipboardPasteContent(payload: .clear)))
        #expect(!coordinator.canStartDrag(rowIndex: 2, content: readable))
        let missing = parent.onDragContent(files[1])
        #expect(missing == nil)
        #expect(!coordinator.canStartDrag(rowIndex: 1, content: missing))
        readable.stopAccess()
    }

    @Test("组内行落定后回调结果")
    func finishDragRestoresPlaceholderAndReportsOutcome() throws {
        let context = try TestPanel.context()
        let file = try TemporaryFiles.makeFile(prefix: "sixone-group-finish", contents: "hi")
        defer { try? FileManager.default.removeItem(at: file) }
        let files = [GroupFileEntry(index: 0, path: file.path, url: file)]
        let recorder = Recorder()
        let parent = makeParent(context: context, files: files, recorder: recorder)
        let coordinator = GroupListTableView.Coordinator()
        let (_, tableView) = ListTableScaffold.make(
            columnIdentifier: GroupListTableView.Coordinator.columnIdentifier
        )
        tableView.dataSource = coordinator
        tableView.delegate = coordinator
        coordinator.tableView = tableView
        coordinator.apply(parent)
        _ = coordinator.syncRows(with: parent, in: tableView)

        coordinator.finishDrag(.droppedExternally)
        #expect(recorder.outcomes == [.droppedExternally])
        coordinator.finishDrag(.cancelled)
        #expect(recorder.outcomes == [.droppedExternally, .cancelled])
    }
}
