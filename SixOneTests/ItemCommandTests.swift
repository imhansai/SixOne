//
//  ItemCommandTests.swift
//  SixOneTests
//  条目动作词汇表：菜单顺序、备用项归属、标题非空。

import AppKit
import Testing
@testable import SixOne

@Suite("条目动作词汇表")
@MainActor
struct ItemCommandTests {
    @Test("文本条目：粘贴 / 纯文本粘贴 / 拷贝 / 纯文本拷贝 / 置顶 / 别名 / 删除")
    func textRowLayout() {
        #expect(ItemCommand.rowMenuLayout(for: .text) == [
            .command(.paste),
            .command(.pasteAsPlainText),
            .command(.copy),
            .command(.copyAsPlainText),
            .separator,
            .command(.pin),
            .command(.editAlias),
            .command(.moveToGroup),
            .separator,
            .command(.delete),
        ])
    }

    @Test("图片条目：没有纯文本版本，多出别名、分享、打开与在访达中显示")
    func imageRowLayout() {
        #expect(ItemCommand.rowMenuLayout(for: .image) == [
            .command(.paste),
            .command(.copy),
            .separator,
            .command(.pin),
            .command(.editAlias),
            .command(.moveToGroup),
            .separator,
            .command(.share),
            .command(.open),
            .command(.revealInFinder),
            .separator,
            .command(.delete),
        ])
    }

    @Test("文件条目与图片条目同构（都只有整条的文件动作）")
    func fileRowLayoutMatchesImage() {
        #expect(ItemCommand.rowMenuLayout(for: .file) == ItemCommand.rowMenuLayout(for: .image))
    }

    @Test("定位不到文件时，行菜单不出现「在访达中显示」")
    func revealItemIsOmittedWhenUnavailable() {
        #expect(
            !ItemCommand.rowMenuLayout(for: .file, canReveal: false)
                .contains(.command(.revealInFinder))
        )
        #expect(
            !ItemCommand.rowMenuLayout(for: .image, canReveal: false)
                .contains(.command(.revealInFinder))
        )
    }

    @Test("链接条目：有纯文本版本，也可以打开、分享")
    func linkRowLayout() {
        #expect(ItemCommand.rowMenuLayout(for: .link) == [
            .command(.paste),
            .command(.pasteAsPlainText),
            .command(.copy),
            .command(.copyAsPlainText),
            .separator,
            .command(.pin),
            .command(.editAlias),
            .command(.moveToGroup),
            .separator,
            .command(.share),
            .command(.open),
            .separator,
            .command(.delete),
        ])
    }

    @Test("颜色条目：纯文本是十六进制色值；没有打开/分享")
    func colorRowLayout() {
        #expect(ItemCommand.rowMenuLayout(for: .color) == [
            .command(.paste),
            .command(.pasteAsPlainText),
            .command(.copy),
            .command(.copyAsPlainText),
            .separator,
            .command(.pin),
            .command(.editAlias),
            .command(.moveToGroup),
            .separator,
            .command(.delete),
        ])
    }

    @Test("文件组网格菜单不出现「移到分组」")
    func groupFileMenuHasNoMoveToGroup() {
        #expect(!ItemCommand.groupFileMenuLayout.contains(.command(.moveToGroup)))
    }

    @Test("搜索态且条目可定位时，行菜单多出「在历史记录中显示」（⌘G）")
    func showInHistoryOnlyWhenLocatable() {
        #expect(
            ItemCommand.rowMenuLayout(for: .text, canLocateInHistory: true) == [
                .command(.paste),
                .command(.pasteAsPlainText),
                .command(.copy),
                .command(.copyAsPlainText),
                .separator,
                .command(.pin),
                .command(.editAlias),
                .command(.moveToGroup),
                .separator,
                .command(.showInHistory),
                .separator,
                .command(.delete),
            ]
        )
        #expect(
            !ItemCommand.rowMenuLayout(for: .text)
                .contains(.command(.showInHistory)),
            "默认（非搜索态）不出现定位项"
        )
        #expect(ItemCommand.showInHistory.keyEquivalent == "g")
        #expect(ItemCommand.showInHistory.modifiers == .command)
        #expect(!ItemCommand.showInHistory.isAlternate)
        #expect(!ItemCommand.showInHistory.requiresReachableFile)
    }

    @Test("每个动作都有非空标题，且 ⇧ 备用项成对出现")
    func everyCommandHasTitle() {
        for command in ItemCommand.allCases {
            #expect(!command.title.isEmpty)
            if command.isAlternate {
                #expect(command.modifiers.contains(.command))
                #expect(command.modifiers.contains(.shift))
                #expect(command.keyEquivalent != nil)
            }
        }
    }

    @Test("别名动作标题随是否已设置切换")
    func aliasTitleFollowsState() {
        #expect(ItemCommand.editAlias.title(alias: nil) == Localizer.string("Add Alias…"))
        #expect(ItemCommand.editAlias.title(alias: "别名") == Localizer.string("Edit Alias…"))
        #expect(ItemCommand.copy.title(alias: nil) == ItemCommand.copy.title)
    }

    @Test("置顶动作标题随当前状态切换")
    func pinTitleFollowsState() {
        #expect(ItemCommand.pin.title(alias: nil, isPinned: false) == Localizer.string("Pin"))
        #expect(ItemCommand.pin.title(alias: nil, isPinned: true) == Localizer.string("Unpin"))
        #expect(!ItemCommand.pin.isAlternate)
        #expect(ItemCommand.pin.keyEquivalent == nil)
    }

    @Test("置顶条目可按边界出现上移 / 下移，带 ⌥ 方向键")
    func pinMoveEntriesFollowAvailability() {
        #expect(
            !ItemCommand.rowMenuLayout(for: .text)
                .contains(.command(.movePinUp))
        )
        #expect(
            ItemCommand.rowMenuLayout(for: .text, canMovePinUp: true) == [
                .command(.paste),
                .command(.pasteAsPlainText),
                .command(.copy),
                .command(.copyAsPlainText),
                .separator,
                .command(.pin),
                .command(.movePinUp),
                .command(.editAlias),
                .command(.moveToGroup),
                .separator,
                .command(.delete),
            ]
        )
        #expect(
            ItemCommand.rowMenuLayout(for: .text, canMovePinUp: true, canMovePinDown: true)
                .prefix(9) == [
                    .command(.paste),
                    .command(.pasteAsPlainText),
                    .command(.copy),
                    .command(.copyAsPlainText),
                    .separator,
                    .command(.pin),
                    .command(.movePinUp),
                    .command(.movePinDown),
                    .command(.editAlias),
                ]
        )

        #expect(ItemCommand.movePinUp.title == Localizer.string("Move Up"))
        #expect(ItemCommand.movePinDown.title == Localizer.string("Move Down"))
        #expect(ItemCommand.movePinUp.keyEquivalent == String(UnicodeScalar(NSUpArrowFunctionKey)!))
        #expect(ItemCommand.movePinDown.keyEquivalent == String(UnicodeScalar(NSDownArrowFunctionKey)!))
        #expect(ItemCommand.movePinUp.modifiers == .option)
        #expect(ItemCommand.movePinDown.modifiers == .option)
    }

    @Test("只有整条文件动作需要「文件还在」这一前提")
    func reachableFileRequirement() {
        for command in ItemCommand.allCases {
            let expected = command == .share || command == .open
            #expect(command.requiresReachableFile == expected)
        }
    }
}
