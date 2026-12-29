//  RowTitleText.swift
//  SixOne
//  行标题：搜索时高亮并居中命中；文本截断时才挂完整标题 tooltip。

import AppKit
import SwiftUI

struct RowTitleText: View {
    let text: String
    let isActiveSelection: Bool
    /// tooltip 的第二行：文件路径或失联提示；没有就只显示标题。
    var detail: String?
    /// 当前搜索词；为空时不启用高亮。
    var query: String = ""

    @Environment(\.locale) private var locale
    @State private var isTruncated = false
    @State private var availableWidth: CGFloat = 0

    private var fullWidth: CGFloat {
        RowTitleLayout.typographicWidth(of: text)
    }

    private var tooltipText: String {
        guard let detail, !detail.isEmpty else { return text }
        return "\(text)\n\(detail)"
    }

    private var hasHighlight: Bool {
        SearchHighlight.hasMatch(of: query, in: text, locale: locale)
    }

    var body: some View {
        Group {
            if query.isEmpty || !hasHighlight {
                titleText
            } else {
                titleText
                    .opacity(0)
                    .overlay {
                        HighlightedTitleView(
                            text: text,
                            query: query,
                            isActiveSelection: isActiveSelection,
                            locale: locale
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .mask { highlightEdgeFade }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { setWidth(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, width in setWidth(width) }
            }
        }
        .onChange(of: text) { _, _ in
            updateTruncation(for: availableWidth)
        }
        .appTooltipIf(isTruncated, text: tooltipText)
    }

    private var titleText: some View {
        Text(text)
            .font(.system(size: 15.5))
            .foregroundStyle(isActiveSelection ? .white : .primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .multilineTextAlignment(.leading)
    }

    /// 居中后仍被裁掉的一侧淡出。
    @ViewBuilder
    private var highlightEdgeFade: some View {
        let layout = RowTitleLayout(
            text: text,
            query: query,
            availableWidth: availableWidth,
            locale: locale
        )
        let clippedLeading = availableWidth > 0 && layout.offsetX < -0.5
        let clippedTrailing = availableWidth > 0
            && layout.offsetX + layout.textWidth > availableWidth + 0.5
        if clippedLeading || clippedTrailing {
            LinearGradient(
                stops: [
                    .init(color: clippedLeading ? .clear : .black, location: 0),
                    .init(color: .black, location: 0.04),
                    .init(color: .black, location: 0.96),
                    .init(color: clippedTrailing ? .clear : .black, location: 1),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        } else {
            Color.black
        }
    }

    private func setWidth(_ width: CGFloat) {
        availableWidth = width
        updateTruncation(for: width)
    }

    private func updateTruncation(for width: CGFloat) {
        guard width > 0 else { return }
        let truncated = fullWidth > width + 1
        if truncated != isTruncated {
            isTruncated = truncated
        }
    }
}

/// 自绘单行标题：命中区间铺高亮并按居中偏移绘制。
private struct HighlightedTitleView: NSViewRepresentable {
    let text: String
    let query: String
    let isActiveSelection: Bool
    let locale: Locale

    func makeNSView(context: Context) -> TitleView {
        TitleView()
    }

    func updateNSView(_ nsView: TitleView, context: Context) {
        nsView.update(
            text: text,
            query: query,
            isActiveSelection: isActiveSelection,
            locale: locale
        )
    }

    final class TitleView: NSView {
        private var text = ""
        private var query = ""
        private var isActiveSelection = false
        private var locale = Locale.current
        private var cachedLayout: RowTitleLayout?
        private var cachedWidth: CGFloat = -1

        override var isFlipped: Bool { true }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        func update(text: String, query: String, isActiveSelection: Bool, locale: Locale) {
            guard text != self.text
                || query != self.query
                || isActiveSelection != self.isActiveSelection
                || locale != self.locale else { return }
            self.text = text
            self.query = query
            self.isActiveSelection = isActiveSelection
            self.locale = locale
            cachedLayout = nil
            needsDisplay = true
        }

        override func layout() {
            super.layout()
            guard abs(bounds.width - cachedWidth) > 0.5 else { return }
            cachedWidth = bounds.width
            cachedLayout = nil
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard !text.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
            let layout = cachedLayout ?? RowTitleLayout(
                text: text,
                query: query,
                availableWidth: bounds.width,
                locale: locale
            )
            cachedLayout = layout

            let attributes: [NSAttributedString.Key: Any] = [
                .font: RowTitleLayout.font,
                .foregroundColor: isActiveSelection ? NSColor.white : NSColor.labelColor,
            ]
            let source = text as NSString
            let textHeight = source.size(withAttributes: attributes).height
            let origin = CGPoint(
                x: layout.offsetX,
                y: (bounds.height - textHeight) / 2
            )
            let highlightColor = isActiveSelection
                ? NSColor.white.withAlphaComponent(0.34)
                : NSColor(srgbRed: 84 / 255, green: 140 / 255, blue: 235 / 255, alpha: 0.36)

            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: bounds).addClip()
            highlightColor.setFill()
            for rect in layout.highlightRects {
                let pill = CGRect(
                    x: rect.minX - 2,
                    y: 1,
                    width: rect.width + 4,
                    height: max(4, bounds.height - 2)
                )
                NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            }
            source.draw(at: origin, withAttributes: attributes)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
