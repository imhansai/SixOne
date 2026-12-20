//
//  ClipboardPasteContentTests.swift
//  SixOneTests
//  粘贴内容构建：拖拽负载与复制写回共用同一套类型形态，文件作用域由调用方释放。

import AppKit
import Foundation
import Testing
@testable import SixOne

@Suite("粘贴内容构建")
@MainActor
struct ClipboardPasteContentTests {
    @Test("文本与图片：拖拽负载与复制写回形态一致，且不触达历史或粘贴板")
    func dragPayloadMatchesWriteBackForTextAndImage() throws {
        let harness = try ClipboardHarness()
        let rtf = Data("{\\rtf1\\ansi 富文本}".utf8)
        let text = try insert(
            ClipboardItem(kind: .text, text: "富文本", attributedTextData: rtf),
            into: harness
        )
        let sourceText = try #require(harness.manager.dragContent(id: text.id))
        #expect(sourceText.payload == .text("富文本", rtf: rtf))
        #expect(sourceText.hasExternalContent)
        #expect(harness.pasteboard.lastWrite == nil)
        #expect(harness.pasteboard.changeCount == 0)
        #expect(harness.recorder.events.allSatisfy { event in
            if case .touched = event { return false }
            return true
        })

        let bitmap = Data([0x89, 0x50, 0x4E, 0x47])
        let image = try insert(
            ClipboardItem(kind: .image, imageData: bitmap, contentType: "PNG"),
            into: harness
        )
        let sourceImage = try #require(harness.manager.dragContent(id: image.id))
        #expect(sourceImage.payload == .image(bitmap, type: .png))

        harness.manager.copy(image)
        #expect(harness.pasteboard.lastWrite == sourceImage.payload)
    }

    @Test("链接与颜色：拖拽负载沿用各自写回形态")
    func dragPayloadMatchesWriteBackForLinkAndColor() throws {
        let harness = try ClipboardHarness()
        let link = try insert(
            ClipboardItem(kind: .link, text: "https://example.com/x"),
            into: harness
        )
        let sourceLink = try #require(harness.manager.dragContent(id: link.id))
        #expect(sourceLink.payload == .url("https://example.com/x"))

        let archive = try #require(
            PasteboardFormat.colorData(of: NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        )
        let color = try insert(
            ClipboardItem(kind: .color, colorData: archive),
            into: harness
        )
        let sourceColor = try #require(harness.manager.dragContent(id: color.id))
        #expect(sourceColor.payload == .color(text: "#0000FF", archive: archive))

        harness.manager.copy(color)
        #expect(harness.pasteboard.lastWrite == sourceColor.payload)

        link.text = "改坏的链接"
        let broken = try #require(harness.manager.dragContent(id: link.id))
        #expect(broken.payload == .text("改坏的链接", rtf: nil))
    }

    @Test("文件与文件组：构建负载时持有作用域，stopAccess 才释放")
    func fileContentHoldsScopedURLsUntilStopped() throws {
        let harness = try ClipboardHarness()
        let files = try TemporaryFiles.makeFiles(count: 2, prefix: "sixone-drag-content")
        defer { try? FileManager.default.removeItem(at: files.directory) }

        let single = try insert(
            ClipboardItem(kind: .file, filePath: files.paths[0]),
            into: harness
        )
        let singleContent = try #require(harness.manager.dragContent(id: single.id))
        let singleURL = URL(fileURLWithPath: files.paths[0])
        #expect(singleContent.payload == .fileURLs([singleURL]))
        #expect(singleContent.hasExternalContent)
        #expect(singleContent.scopedURLs.count == 1)
        #expect(!singleContent.scopedURLs[0].needsStop)
        singleContent.stopAccess()
        #expect(singleContent.scopedURLs.isEmpty)
        singleContent.stopAccess()

        let group = try insert(
            ClipboardItem(kind: .file, filePaths: files.paths),
            into: harness
        )
        let groupContent = try #require(harness.manager.dragContent(id: group.id))
        #expect(
            groupContent.payload
                == .fileURLs(files.paths.map { URL(fileURLWithPath: $0) })
        )
        #expect(groupContent.hasExternalContent)
        #expect(groupContent.scopedURLs.count == 2)
        groupContent.stopAccess()
        #expect(groupContent.scopedURLs.isEmpty)
    }

    @Test("带 bookmark 的文件：作用域标记需要 stop，并在 stopAccess 后释放")
    func bookmarkedFileStartsScopedAccess() throws {
        let harness = try ClipboardHarness()
        let file = try TemporaryFiles.makeFile(prefix: "sixone-drag-bookmark", contents: "hi")
        defer { try? FileManager.default.removeItem(at: file) }
        let item = ClipboardItem(kind: .file, filePath: file.path)
        item.securityScopeBookmark = SecurityScopedFileAccess.payload(forPaths: [file.path]).bookmark
        harness.context.insert(item)
        try harness.context.save()

        let content = try #require(harness.manager.dragContent(id: item.id))
        #expect(content.scopedURLs.count == 1)
        #expect(content.scopedURLs[0].needsStop)
        content.stopAccess()
        #expect(content.scopedURLs.isEmpty)
    }

    @Test("组内单文件拖拽：只解析该文件并持有作用域")
    func groupFileDragContentHoldsScope() throws {
        let harness = try ClipboardHarness()
        let files = try TemporaryFiles.makeFiles(count: 2, prefix: "sixone-group-drag")
        defer { try? FileManager.default.removeItem(at: files.directory) }
        let item = try insert(
            ClipboardItem(kind: .file, filePaths: files.paths),
            into: harness
        )

        let content = try #require(
            harness.manager.dragContent(id: item.id, fileAt: 1)
        )
        let expected = URL(fileURLWithPath: files.paths[1])
        #expect(content.payload == .fileURLs([expected]))
        #expect(content.scopedURLs.count == 1)
        #expect(!content.scopedURLs[0].needsStop)
        content.stopAccess()
        #expect(content.scopedURLs.isEmpty)

        #expect(harness.manager.dragContent(id: item.id, fileAt: 2) == nil)

        let bookmarks = SecurityScopedFileAccess.payload(forPaths: files.paths)
        item.securityScopeBookmarks = bookmarks.bookmarks
        try harness.context.save()
        let scoped = try #require(
            harness.manager.dragContent(id: item.id, fileAt: 0)
        )
        #expect(scoped.scopedURLs.first?.needsStop == true)
        scoped.stopAccess()
    }

    @Test("内容缺失或路径为空：负载为 clear，不构成可拖出的外部内容")
    func missingContentFallsBackToClear() throws {
        let harness = try ClipboardHarness()
        let image = try insert(ClipboardItem(kind: .image), into: harness)
        let emptyFile = try insert(ClipboardItem(kind: .file), into: harness)

        let imageContent = try #require(harness.manager.dragContent(id: image.id))
        #expect(imageContent.payload == .clear)
        #expect(!imageContent.hasExternalContent)

        let fileContent = try #require(harness.manager.dragContent(id: emptyFile.id))
        #expect(fileContent.payload == .clear)
        #expect(!fileContent.hasExternalContent)

        let missingPath = "/definitely/not/here-\(UUID().uuidString).txt"
        let missingFile = try insert(
            ClipboardItem(kind: .file, filePath: missingPath),
            into: harness
        )
        let missingContent = try #require(harness.manager.dragContent(id: missingFile.id))
        #expect(missingContent.payload == .fileURLs([URL(fileURLWithPath: missingPath)]))
        #expect(!missingContent.hasExternalContent, "解析不到的文件不构成可拖出的外部内容")

        #expect(harness.manager.dragContent(id: UUID()) == nil)
    }

    @Test("拖出外部成功：按一次使用触达并广播，不写回粘贴板")
    func externalUseTouchesWithoutWritingPasteboard() throws {
        let harness = try ClipboardHarness()
        let item = try insert(ClipboardItem(kind: .text, text: "拖出去"), into: harness)
        let recencyBefore = item.recencyID

        #expect(harness.manager.recordExternalUse(id: item.id))
        #expect(item.recencyID != recencyBefore)
        #expect(harness.pasteboard.lastWrite == nil)
        #expect(harness.pasteboard.changeCount == 0)
        #expect(harness.recorder.events.contains(.touched(id: item.id, isExternal: false)))
        #expect(!harness.manager.recordExternalUse(id: UUID()))
    }

    @discardableResult
    private func insert(_ item: ClipboardItem, into harness: ClipboardHarness) throws -> ClipboardItem {
        harness.context.insert(item)
        try harness.context.save()
        return item
    }
}
