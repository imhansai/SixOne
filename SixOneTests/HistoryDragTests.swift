//  HistoryDragTests.swift
//  SixOneTests

import AppKit
import Foundation
import Testing
@testable import SixOne

@Suite("历史列表拖拽")
@MainActor
struct HistoryDragTests {
    @Test("内部拖拽类型用来源条目 UUID 标识")
    func pasteboardItemCarriesSourceID() throws {
        let id = UUID()
        let item = NSPasteboardItem()
        item.setString(id.uuidString, forType: HistoryDragPasteboard.itemID)
        let decoded = try #require(item.string(forType: HistoryDragPasteboard.itemID))
        #expect(UUID(uuidString: decoded) == id)
    }

    @Test("落点分类：应用内落点为排序，外部接受为拖出，取消为未落点，且只回调一次")
    func sessionOutcomeClassification() {
        var outcomes: [HistoryDragEndOutcome] = []
        let reordered = HistoryDragSession(itemID: UUID())
        reordered.onEnd = { outcomes.append($0) }
        reordered.markDroppedLocally()
        reordered.finish(operation: .copy)
        reordered.finish()
        #expect(outcomes.last == .reordered)

        let external = HistoryDragSession(itemID: UUID())
        external.onEnd = { outcomes.append($0) }
        external.finish(operation: .copy)
        external.finish(operation: .move)
        #expect(outcomes.last == .droppedExternally)

        let cancelled = HistoryDragSession(itemID: UUID())
        cancelled.onEnd = { outcomes.append($0) }
        cancelled.finish()
        cancelled.finish(operation: .copy)

        #expect(outcomes == [.reordered, .droppedExternally, .cancelled])
    }

    @Test("释放点在来源面板窗口内时，即使系统 operation 非空也不判为外部拖出")
    func dropInsideOwnWindowIsNotExternal() {
        let inside = NSPoint(x: 120, y: 80)
        let outside = NSPoint(x: 600, y: 400)
        var outcomes: [HistoryDragEndOutcome] = []

        let local = HistoryDragSession(
            itemID: UUID(),
            isInsideSourceWindow: { $0 == inside }
        )
        local.onEnd = { outcomes.append($0) }
        local.finish(operation: .copy, endedAt: inside)

        let external = HistoryDragSession(
            itemID: UUID(),
            isInsideSourceWindow: { $0 == inside }
        )
        external.onEnd = { outcomes.append($0) }
        external.finish(operation: .copy, endedAt: outside)

        #expect(outcomes == [.cancelled, .droppedExternally])
    }

    @Test("会话结束或拆除时都会释放文件作用域")
    func sessionStopsContentAccess() throws {
        let file = try TemporaryFiles.makeFile(prefix: "sixone-drag-scope", contents: "hi")
        defer { try? FileManager.default.removeItem(at: file) }
        let url = URL(fileURLWithPath: file.path)
        let scoped = ScopedFileURL(url: url, needsStop: false)

        let ended = ClipboardPasteContent(
            payload: .fileURLs([url]),
            scopedURLs: [scoped]
        )
        let session = HistoryDragSession(itemID: UUID(), content: ended)
        session.finish(operation: .copy)
        #expect(ended.scopedURLs.isEmpty)

        let abandoned = ClipboardPasteContent(
            payload: .fileURLs([url]),
            scopedURLs: [scoped]
        )
        let abandonedSession = HistoryDragSession(itemID: UUID(), content: abandoned)
        abandonedSession.onEnd = { _ in Issue.record("拆除收口不应触发落点回调") }
        abandonedSession.cancelWithoutCallback()
        #expect(abandoned.scopedURLs.isEmpty)
    }

    @Test("只有内部类型或内容缺失时，拖拽项仍带内部类型")
    func internalOnlyPayloads() throws {
        let id = UUID()
        let writers = HistoryDragPasteboardBuilder.writers(itemID: id, content: nil)
        let pasteboard = try roundTrip(writers)
        #expect(pasteboard.string(forType: HistoryDragPasteboard.itemID) == id.uuidString)

        let clearContent = ClipboardPasteContent(payload: .clear)
        let clearWriters = HistoryDragPasteboardBuilder.writers(itemID: id, content: clearContent)
        #expect(clearWriters.count == 1)
        #expect(try roundTrip(clearWriters).string(forType: HistoryDragPasteboard.itemID) == id.uuidString)

        let missing = URL(fileURLWithPath: "/definitely/not/here-\(UUID().uuidString).txt")
        let missingContent = ClipboardPasteContent(payload: .fileURLs([missing]))
        let missingWriters = HistoryDragPasteboardBuilder.writers(itemID: id, content: missingContent)
        #expect(missingWriters.count == 1)
        #expect(missingContent.payload == .fileURLs([missing]), "复制写回仍可保留原始路径")
        #expect(try roundTrip(missingWriters).string(forType: .fileURL) == nil)
    }

    @Test("文本、图片、链接与颜色：拖拽项同时携带内部类型与真实内容类型")
    func contentPayloadsCarryInternalAndStandardTypes() throws {
        let id = UUID()
        let rtf = Data("{\\rtf1 hi}".utf8)

        let textPasteboard = try roundTrip(
            HistoryDragPasteboardBuilder.writers(
                itemID: id,
                content: ClipboardPasteContent(payload: .text("你好", rtf: rtf))
            )
        )
        #expect(textPasteboard.string(forType: HistoryDragPasteboard.itemID) == id.uuidString)
        #expect(textPasteboard.string(forType: .string) == "你好")
        #expect(textPasteboard.data(forType: .rtf) == rtf)

        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let imagePasteboard = try roundTrip(
            HistoryDragPasteboardBuilder.writers(
                itemID: id,
                content: ClipboardPasteContent(payload: .image(png, type: .png))
            )
        )
        #expect(imagePasteboard.string(forType: HistoryDragPasteboard.itemID) == id.uuidString)
        #expect(imagePasteboard.data(forType: .png) == png)

        let urlPasteboard = try roundTrip(
            HistoryDragPasteboardBuilder.writers(
                itemID: id,
                content: ClipboardPasteContent(payload: .url("https://example.com"))
            )
        )
        #expect(urlPasteboard.string(forType: HistoryDragPasteboard.itemID) == id.uuidString)
        #expect(urlPasteboard.string(forType: .URL) == "https://example.com")
        #expect(urlPasteboard.string(forType: .string) == "https://example.com")

        let archive = Data([1, 2, 3])
        let colorPasteboard = try roundTrip(
            HistoryDragPasteboardBuilder.writers(
                itemID: id,
                content: ClipboardPasteContent(payload: .color(text: "#0000FF", archive: archive))
            )
        )
        #expect(colorPasteboard.string(forType: HistoryDragPasteboard.itemID) == id.uuidString)
        #expect(colorPasteboard.propertyList(forType: .color) as? Data == archive)
        #expect(colorPasteboard.string(forType: .string) == "#0000FF")
    }

    @Test("文件组一项一个原始 NSURL：保留沙盒扩展，内部落点靠拖拽源识别")
    func fileGroupWritersUseRawURLsAndSessionMatching() throws {
        let files = try TemporaryFiles.makeFiles(count: 2, prefix: "sixone-drag-group")
        defer { try? FileManager.default.removeItem(at: files.directory) }
        let id = UUID()
        let first = URL(fileURLWithPath: files.paths[0])
        let second = URL(fileURLWithPath: files.paths[1])
        let content = ClipboardPasteContent(payload: .fileURLs([first, second]))
        let writers = HistoryDragPasteboardBuilder.writers(itemID: id, content: content)
        let pasteboard = try roundTrip(writers)

        #expect(writers.count == 2)
        let firstURL = try #require(writers[0] as? NSURL)
        let secondURL = try #require(writers[1] as? NSURL)
        #expect(firstURL as URL == first)
        #expect(secondURL as URL == second)
        #expect(firstURL.writableTypes(for: pasteboard).contains(.fileURL))
        #expect(pasteboard.string(forType: HistoryDragPasteboard.itemID) == nil)
        #expect(HistoryDragPasteboard.draggedTypes.contains(.fileURL), "文件拖拽不带内部类型，落点层也要接住")

        let urls = (pasteboard.pasteboardItems ?? []).compactMap {
            $0.string(forType: .fileURL)
        }
        #expect(urls == [first.absoluteString, second.absoluteString])

        let session = HistoryDragSession(itemID: id)
        #expect(HistoryDragSourceMatcher.matches(
            sourceID: id,
            draggingSource: session,
            pasteboard: pasteboard
        ))
        #expect(!HistoryDragSourceMatcher.matches(
            sourceID: UUID(),
            draggingSource: session,
            pasteboard: pasteboard
        ))
        #expect(!HistoryDragSourceMatcher.matches(
            sourceID: id,
            draggingSource: nil,
            pasteboard: pasteboard
        ))
    }

    @Test("非文件拖拽项没有拖拽源时仍按内部类型识别")
    func internalTypeMatcherFallback() throws {
        let id = UUID()
        let pasteboard = try roundTrip(
            HistoryDragPasteboardBuilder.writers(
                itemID: id,
                content: ClipboardPasteContent(payload: .text("hi", rtf: nil))
            )
        )
        #expect(HistoryDragSourceMatcher.matches(
            sourceID: id,
            draggingSource: nil,
            pasteboard: pasteboard
        ))
        #expect(!HistoryDragSourceMatcher.matches(
            sourceID: UUID(),
            draggingSource: nil,
            pasteboard: pasteboard
        ))
    }

    @Test("落定副作用：外部拖出触达并收起，其余复查焦点")
    func panelDragEndEffects() {
        #expect(
            PanelDragEndEffects.forOutcome(.reordered)
                == PanelDragEndEffects(
                    recordsExternalUse: false,
                    hidesPanel: false,
                    rechecksFocus: true
                )
        )
        #expect(
            PanelDragEndEffects.forOutcome(.cancelled)
                == PanelDragEndEffects(
                    recordsExternalUse: false,
                    hidesPanel: false,
                    rechecksFocus: true
                )
        )
        #expect(
            PanelDragEndEffects.forOutcome(.droppedExternally)
                == PanelDragEndEffects(
                    recordsExternalUse: true,
                    hidesPanel: true,
                    rechecksFocus: false
                )
        )
    }

    private func roundTrip(_ writers: [any NSPasteboardWriting]) throws -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects(writers))
        return pasteboard
    }
}
