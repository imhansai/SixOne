//  SearchHighlightTests.swift
//  SixOneTests
//  搜索命中：匹配口径、正文摘要、行标题居中偏移与摘要缓存。

import AppKit
import CoreText
import Foundation
import Testing
@testable import SixOne

@Suite("搜索命中高亮")
@MainActor
struct SearchHighlightTests {
    @Test("匹配忽略大小写、变音与全半角，并找出所有出现位置")
    func matchRangesFollowSearchOptions() {
        let text = "Hello café ＡＢＣ hello"
        let hello = SearchHighlight.matchRanges(of: "HELLO", in: text)
        #expect(hello.count == 2)
        #expect(hello.map { (text as NSString).substring(with: $0) } == ["Hello", "hello"])

        #expect(SearchHighlight.hasMatch(of: "cafe", in: text))
        #expect(SearchHighlight.hasMatch(of: "abc", in: text))
        #expect(!SearchHighlight.hasMatch(of: "", in: text))
        #expect(SearchHighlight.matchRanges(of: "关键词", in: "关键词与关键词").count == 2)
        #expect(SearchHighlight.matchRanges(of: "缺失", in: text).isEmpty)
    }

    @Test("长文本摘要围绕命中保留前后文并补省略号")
    func excerptKeepsContextAroundMatch() throws {
        let text = String(repeating: "甲", count: 120)
            + "关键词"
            + String(repeating: "乙", count: 120)
        let excerpt = try #require(SearchExcerpt.make(from: text, query: "关键词"))

        #expect(excerpt.contains("关键词"))
        #expect(excerpt.hasPrefix("…"))
        #expect(excerpt.hasSuffix("…"))
        #expect(excerpt.count < text.count)
        #expect(SearchHighlight.matchRanges(of: "关键词", in: excerpt).count == 1)
    }

    @Test("短文本摘要保持完整，无命中返回 nil")
    func excerptShortAndMissing() {
        let short = "前缀关键词后缀"
        #expect(SearchExcerpt.make(from: short, query: "关键词") == short)
        #expect(SearchExcerpt.make(from: short, query: "缺失") == nil)
    }

    @Test("长标题首个命中的中心落在可用宽度中点")
    func longTitleCentersFirstMatch() throws {
        let text = String(repeating: "a", count: 40)
            + "find"
            + String(repeating: "b", count: 40)
        let width: CGFloat = 200
        let layout = RowTitleLayout(text: text, query: "find", availableWidth: width)

        #expect(layout.textWidth > width)
        #expect(layout.offsetX < 0)
        let rect = try #require(layout.highlightRects.first)
        #expect(abs(rect.midX - width / 2) < 1)
    }

    @Test("命中靠开头不回退、靠结尾不越过右边界，短标题保持左对齐")
    func layoutClampsOffsetAtEdges() throws {
        let width: CGFloat = 200
        let atStart = RowTitleLayout(
            text: "find" + String(repeating: "b", count: 80),
            query: "find",
            availableWidth: width
        )
        #expect(atStart.offsetX == 0)
        #expect(try #require(atStart.highlightRects.first).minX >= 0)

        let atEnd = RowTitleLayout(
            text: String(repeating: "a", count: 80) + "find",
            query: "find",
            availableWidth: width
        )
        #expect(atEnd.offsetX < 0)
        #expect(abs(atEnd.offsetX - (width - atEnd.textWidth)) < 0.5)
        #expect(abs(try #require(atEnd.highlightRects.first).maxX - width) < 1)

        let fitting = RowTitleLayout(text: "短 find 标题", query: "find", availableWidth: width)
        #expect(fitting.offsetX == 0)
        #expect(fitting.highlightRects.count == 1)
    }

    @Test("重复命中都生成高亮区间，零宽不崩")
    func layoutHighlightsEveryOccurrence() {
        let layout = RowTitleLayout(
            text: "关键词，中间，关键词",
            query: "关键词",
            availableWidth: 80
        )
        #expect(layout.highlightRects.count == 2)
        #expect(RowTitleLayout(text: "abc", query: "abc", availableWidth: 0).offsetX == 0)
    }

    @Test("前缀以标点结尾时按整行排版取高亮起止位置，不向左多铺")
    func punctuationPrefixAlignsWithTypesetOffsets() throws {
        let text = "整理、清理改动，注释要简洁"
        let layout = RowTitleLayout(text: text, query: "清理", availableWidth: 500)
        let rect = try #require(layout.highlightRects.first)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: RowTitleLayout.font])
        )
        let start = CGFloat(CTLineGetOffsetForStringIndex(line, 3, nil))
        let end = CGFloat(CTLineGetOffsetForStringIndex(line, 5, nil))

        #expect(abs(rect.minX - start) < 0.5)
        #expect(abs(rect.maxX - end) < 0.5)
        #expect(abs(rect.width - (end - start)) < 0.5)
        #expect(rect.minX > 45)
    }

    @Test("正文摘要按查询词缓存，换词或同词不重复读取")
    func storeCachesExcerptsPerQuery() async throws {
        let repository = FakeHistoryRepository()
        let id = UUID()
        let source = String(repeating: "甲", count: 80)
            + "关键词"
            + String(repeating: "乙", count: 80)
        await repository.setExcerptSource(source, for: id)
        let store = HistoryListStore(repository: repository, events: ClipboardHistoryEventBus())

        let first = await store.matchExcerpt(for: id, query: "关键词")
        let second = await store.matchExcerpt(for: id, query: "关键词")
        #expect(first != nil)
        #expect(first == second)
        #expect(await repository.excerptRequests == [id])

        #expect(await store.matchExcerpt(for: id, query: "关键词2") == nil)
        #expect(await repository.excerptRequests.count == 2)
    }
}
