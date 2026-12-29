//  SearchHighlight.swift
//  SixOne
//  搜索命中：匹配区间、正文摘要与行标题居中布局。

import AppKit
import CoreText
import Foundation

nonisolated enum SearchHighlight {
    /// 与搜索框一致的匹配口径。
    static let options: NSString.CompareOptions = [
        .caseInsensitive, .diacriticInsensitive, .widthInsensitive,
    ]

    static func matchRanges(
        of query: String,
        in text: String,
        locale: Locale = .current
    ) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let source = text as NSString
        var ranges: [NSRange] = []
        var location = 0
        while location < source.length {
            let searchRange = NSRange(location: location, length: source.length - location)
            let found = source.range(of: query, options: options, range: searchRange, locale: locale)
            guard found.location != NSNotFound, found.length > 0 else { break }
            ranges.append(found)
            location = found.location + found.length
        }
        return ranges
    }

    static func hasMatch(of query: String, in text: String, locale: Locale = .current) -> Bool {
        guard !query.isEmpty, !text.isEmpty else { return false }
        let source = text as NSString
        let whole = NSRange(location: 0, length: source.length)
        return source.range(of: query, options: options, range: whole, locale: locale)
            .location != NSNotFound
    }
}

nonisolated enum SearchExcerpt {
    /// 命中前后保留的字符数。
    static let contextCharacters = 60

    static func make(
        from text: String,
        query: String,
        contextCharacters: Int = contextCharacters,
        locale: Locale = .current
    ) -> String? {
        guard let nsRange = SearchHighlight.matchRanges(of: query, in: text, locale: locale).first,
              let range = Range(nsRange, in: text) else { return nil }
        let lower = text.index(
            range.lowerBound,
            offsetBy: -contextCharacters,
            limitedBy: text.startIndex
        ) ?? text.startIndex
        let upper = text.index(
            range.upperBound,
            offsetBy: contextCharacters,
            limitedBy: text.endIndex
        ) ?? text.endIndex
        var excerpt = String(text[lower..<upper])
        if lower > text.startIndex { excerpt = "…" + excerpt }
        if upper < text.endIndex { excerpt += "…" }
        return excerpt
    }
}

/// 单行标题布局：高亮区间与首个命中居中偏移。
@MainActor
struct RowTitleLayout: Equatable {
    static let font = NSFont.systemFont(ofSize: 15.5)

    let text: String
    let matchRanges: [NSRange]
    let textWidth: CGFloat
    let offsetX: CGFloat
    let highlightRects: [CGRect]

    init(text: String, query: String, availableWidth: CGFloat, locale: Locale = .current) {
        self.init(
            text: text,
            matchRanges: SearchHighlight.matchRanges(of: query, in: text, locale: locale),
            availableWidth: availableWidth
        )
    }

    init(text: String, matchRanges: [NSRange], availableWidth: CGFloat) {
        self.text = text
        self.matchRanges = matchRanges
        let line = Self.makeLine(text)
        let total = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        textWidth = total

        let offset: CGFloat
        if availableWidth > 0, total > availableWidth, let first = matchRanges.first {
            let start = CGFloat(CTLineGetOffsetForStringIndex(line, first.location, nil))
            let end = CGFloat(CTLineGetOffsetForStringIndex(line, first.location + first.length, nil))
            let desired = availableWidth / 2 - (start + end) / 2
            offset = min(max(desired, availableWidth - total), 0)
        } else {
            offset = 0
        }
        offsetX = offset
        highlightRects = matchRanges.map { range in
            let start = CGFloat(CTLineGetOffsetForStringIndex(line, range.location, nil))
            let end = CGFloat(CTLineGetOffsetForStringIndex(line, range.location + range.length, nil))
            return CGRect(x: start + offset, y: 0, width: end - start, height: 0)
        }
    }

    /// 整行排版前进宽度（含尾随标点与空白），与绘制偏移同源。
    static func typographicWidth(of text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(makeLine(text), nil, nil, nil))
    }

    private static func makeLine(_ text: String) -> CTLine {
        CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font])
        )
    }
}
