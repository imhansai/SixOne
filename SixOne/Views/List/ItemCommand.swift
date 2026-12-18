//
//  ItemCommand.swift
//  SixOne
//
//  条目动作词汇表：列表行菜单与文件组网格菜单共用；标题、快捷键、⇧ 备用项只此一份。
//

import AppKit

enum ItemCommand: String, CaseIterable {
    case preview
    case paste
    case pasteAsPlainText
    case copy
    case copyAsPlainText
    case editAlias
    case pin
    case movePinUp
    case movePinDown
    case moveToGroup
    case showInHistory
    case share
    case open
    case revealInFinder
    case delete

    var title: String {
        switch self {
        case .preview: Localizer.string("Preview")
        case .paste: Localizer.string("Paste")
        case .pasteAsPlainText: Localizer.string("Paste as Plain Text")
        case .copy: Localizer.string("Copy")
        case .copyAsPlainText: Localizer.string("Copy as Plain Text")
        case .editAlias: Localizer.string("Edit Alias…")
        case .pin: Localizer.string("Pin")
        case .movePinUp: Localizer.string("Move Up")
        case .movePinDown: Localizer.string("Move Down")
        case .moveToGroup: Localizer.string("Move to Group")
        case .showInHistory: Localizer.string("Show in History")
        case .share: Localizer.string("Share")
        case .open: Localizer.string("Open")
        case .revealInFinder: Localizer.string("Reveal in Finder")
        case .delete: Localizer.string("Delete")
        }
    }

    /// 菜单快捷键；仅 AppKit 行菜单使用，避免与面板按键判定语义重叠。
    var keyEquivalent: String? {
        switch self {
        case .paste, .pasteAsPlainText: "v"
        case .copy, .copyAsPlainText: "c"
        case .showInHistory: "g"
        case .movePinUp: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .movePinDown: String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case .preview, .editAlias, .pin, .moveToGroup, .share, .open, .revealInFinder, .delete: nil
        }
    }

    var modifiers: NSEvent.ModifierFlags {
        switch self {
        case .pasteAsPlainText, .copyAsPlainText: [.command, .shift]
        case .movePinUp, .movePinDown: .option
        case .paste, .copy, .showInHistory: .command
        case .preview, .editAlias, .pin, .moveToGroup, .share, .open, .revealInFinder, .delete: []
        }
    }

    var isAlternate: Bool {
        self == .pasteAsPlainText || self == .copyAsPlainText
    }

    var requiresReachableFile: Bool {
        self == .share || self == .open
    }
}

/// 菜单项：动作或分隔符；测试要构造布局，故保持 internal。
enum ItemMenuEntry: Equatable {
    case command(ItemCommand)
    case separator
}

extension ItemCommand {
    /// 文件组行菜单布局；分享、打开与访达按可达性启用。
    static let groupFileMenuLayout: [ItemMenuEntry] = [
        .command(.preview),
        .command(.paste),
        .command(.copy),
        .separator,
        .command(.share),
        .command(.open),
        .command(.revealInFinder),
    ]

    /// 菜单标题；别名与置顶动作随当前状态切换。
    func title(alias: String?, isPinned: Bool = false) -> String {
        switch self {
        case .editAlias:
            return Localizer.string(
                AliasNormalizer.displayable(alias) == nil ? "Add Alias…" : "Edit Alias…"
            )
        case .pin:
            return Localizer.string(isPinned ? "Unpin" : "Pin")
        default:
            return title
        }
    }

    /// 列表行菜单布局：链接 / 图片 / 文件多分享与打开，图片与文件另有在访达中显示；搜索态多定位项。
    static func rowMenuLayout(
        for kind: ClipboardItemKind,
        canReveal: Bool = true,
        canLocateInHistory: Bool = false,
        canMovePinUp: Bool = false,
        canMovePinDown: Bool = false
    ) -> [ItemMenuEntry] {
        var entries: [ItemMenuEntry] = []
        entries.append(.command(.paste))
        if kind.hasPlainText { entries.append(.command(.pasteAsPlainText)) }
        entries.append(.command(.copy))
        if kind.hasPlainText { entries.append(.command(.copyAsPlainText)) }
        entries.append(.separator)
        entries.append(.command(.pin))
        if canMovePinUp { entries.append(.command(.movePinUp)) }
        if canMovePinDown { entries.append(.command(.movePinDown)) }
        entries.append(.command(.editAlias))
        entries.append(.command(.moveToGroup))
        if canLocateInHistory {
            entries.append(.separator)
            entries.append(.command(.showInHistory))
        }
        if kind != .text && kind != .color {
            entries.append(.separator)
            entries.append(.command(.share))
            entries.append(.command(.open))
            if (kind == .file || kind == .image), canReveal {
                entries.append(.command(.revealInFinder))
            }
        }
        entries.append(.separator)
        entries.append(.command(.delete))
        return entries
    }
}
