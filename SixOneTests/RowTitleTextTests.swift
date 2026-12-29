//  RowTitleTextTests.swift
//  SixOneTests

import AppKit
import SwiftUI
import Testing
@testable import SixOne

@Suite("标题截断才显示 tooltip")
@MainActor
struct RowTitleTextTests {
    private func makeHost(text: String, width: CGFloat, query: String = "") -> (NSHostingView<AnyView>, NSWindow) {
        let view = AnyView(
            RowTitleText(text: text, isActiveSelection: false, query: query)
                .frame(width: width)
        )
        let (host, window) = OffscreenHost.make(view, size: NSSize(width: 400, height: 80))
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }

    private func trackingViewCount(in host: NSView) -> Int {
        OffscreenHost.allSubviews(of: host)
            .compactMap { $0 as? TooltipAnchor.TrackingView }
            .count
    }

    @Test("长标题被截断时挂 tooltip")
    func truncatedTitleHasTooltip() async {
        let (host, window) = makeHost(
            text: "这是一个非常非常长的文件名，用来确认标题被截断后才显示 tooltip.txt",
            width: 120
        )
        defer { window.orderOut(nil) }

        let mounted = await Wait.until(timeout: .seconds(2)) {
            trackingViewCount(in: host) > 0
        }
        #expect(mounted, "长标题被截断后没有挂 tooltip")
    }

    @Test("短标题完全显示时不挂 tooltip")
    func fittingTitleHasNoTooltip() async {
        let (host, window) = makeHost(text: "短标题", width: 300)
        defer { window.orderOut(nil) }

        await Wait.settle(milliseconds: 150)
        #expect(trackingViewCount(in: host) == 0, "标题完全显示却挂了 tooltip")
    }

    @Test("搜索高亮的长标题仍按截断挂 tooltip")
    func highlightedLongTitleHasTooltip() async {
        let (host, window) = makeHost(
            text: "前面很长的一段文字后面才出现关键词再接着很长很长的一段文字",
            width: 120,
            query: "关键词"
        )
        defer { window.orderOut(nil) }

        let mounted = await Wait.until(timeout: .seconds(2)) {
            trackingViewCount(in: host) > 0
        }
        #expect(mounted, "搜索高亮后长标题没有挂 tooltip")
    }

    @Test("标题未命中搜索词时按可见行拉取正文摘要")
    func rowLoadsExcerptWhenTitleMissesQuery() async throws {
        let harness = try ClipboardHarness()
        let repository = FakeHistoryRepository()
        let row = HistoryRow.stub(title: "短标题")
        let source = String(repeating: "甲", count: 80)
            + "关键词"
            + String(repeating: "乙", count: 80)
        await repository.setExcerptSource(source, for: row.id)
        let store = HistoryListStore(repository: repository, events: ClipboardHistoryEventBus())
        let context = PanelContext(manager: harness.manager, store: store, caches: PanelCaches())
        let view = AnyView(
            ClipboardRowView(
                row: row,
                isSelected: false,
                isListActive: false,
                onSelect: { _ in },
                onActivate: { _, _ in },
                onCopy: {},
                menuProvider: { _ in nil },
                searchQuery: "关键词"
            )
            .environment(context)
        )
        let (host, window) = OffscreenHost.make(view, size: NSSize(width: 640, height: 80))
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()

        let requested = await Wait.untilAsync {
            await repository.excerptRequests == [row.id]
        }
        #expect(requested, "标题未命中时没有拉取正文摘要")
    }
}
