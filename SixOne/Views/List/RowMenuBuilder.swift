//
//  RowMenuBuilder.swift
//  SixOne
//
//  历史列表的行右键菜单：把 `ItemCommand` 的布局渲染成 NSMenu。
//

import AppKit

/// 行菜单的依赖与落点：面板动作、选中、复制反馈与删除收尾。
struct RowMenuBuilder {
    let manager: ClipboardManager
    let fileCapabilities: PanelFileCapabilityCache
    let panelActions: () -> ItemActionHandling?
    let selectRow: (UUID) -> Void
    let copyFeedback: (UUID) -> Void
    let copyItem: (UUID) -> Void
    let copyItemAsPlainText: (UUID) -> Void
    let deleteRow: (UUID) -> Void
    /// 分组子菜单的数据源；测试可省略。
    var collections: () -> [CollectionRow] = { [] }
    /// 搜索态且条目落在清空搜索后的窗口内；测试可省略。
    var canLocateInHistory: (HistoryRow) -> Bool = { _ in false }
    /// 置顶条目在当前列表中的可移动方向；测试可省略。
    var pinMoveAvailability: (HistoryRow) -> (canMoveUp: Bool, canMoveDown: Bool) = { _ in
        (false, false)
    }

    func makeMenu(for row: HistoryRow, anchor: RowInteractionHost.HostView) -> NSMenu {
        selectRow(row.id)

        let items = menuItems(for: row, anchor: anchor)

        // 备用项露面会撑宽菜单导致跳变：先按全部露出量一次宽度，再钉成最小宽度。
        let alternates = items.filter(\.isAlternate)
        alternates.forEach { $0.isAlternate = false }
        let measuring = NSMenu()
        items.forEach(measuring.addItem)
        let minimumWidth = measuring.size.width
        measuring.removeAllItems()
        alternates.forEach { $0.isAlternate = true }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.minimumWidth = minimumWidth
        items.forEach(menu.addItem)
        return menu
    }

    /// 顺序、标题、快捷键都在 `ItemCommand` 里，这里只渲染。
    private func menuItems(for row: HistoryRow, anchor: RowInteractionHost.HostView) -> [NSMenuItem] {
        let capabilities = resolvedCapabilities(for: row)
        let canReveal = (row.kind == .file || row.kind == .image) && capabilities.canReveal
        let pinMove = pinMoveAvailability(row)
        let layout = ItemCommand.rowMenuLayout(
            for: row.kind,
            canReveal: canReveal,
            canLocateInHistory: canLocateInHistory(row),
            canMovePinUp: pinMove.canMoveUp,
            canMovePinDown: pinMove.canMoveDown
        )
        let needsReachableFile = layout.contains { entry in
            guard case .command(let command) = entry else { return false }
            return command.requiresReachableFile
        }
        let canOpenExternally = needsReachableFile && capabilities.canOpen
        return layout.map { entry in
            switch entry {
            case .separator:
                return .separator()
            case .command(.moveToGroup):
                return moveToGroupItem(for: row, anchor: anchor)
            case .command(let command):
                return menuItem(
                    for: command,
                    row: row,
                    anchor: anchor,
                    canOpenExternally: canOpenExternally
                )
            }
        }
    }

    /// 当前归属打勾；末尾可新建并移入。
    private func moveToGroupItem(
        for row: HistoryRow,
        anchor: RowInteractionHost.HostView
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: ItemCommand.moveToGroup.title,
            action: nil,
            keyEquivalent: ""
        )
        item.isEnabled = true

        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let actions = panelActions()

        let ungrouped = menuItem(
            Localizer.string("Ungrouped"),
            target: anchor,
            handler: {
                actions?.panelDidRequestAssignCollection(
                    itemID: row.id,
                    collectionID: nil
                )
            }
        )
        ungrouped.state = row.collectionID == nil ? .on : .off
        submenu.addItem(ungrouped)

        let groups = collections()
        if !groups.isEmpty {
            submenu.addItem(.separator())
            for group in groups {
                let groupItem = menuItem(
                    group.name,
                    target: anchor,
                    handler: {
                        actions?.panelDidRequestAssignCollection(
                            itemID: row.id,
                            collectionID: group.id
                        )
                    }
                )
                groupItem.state = row.collectionID == group.id ? .on : .off
                submenu.addItem(groupItem)
            }
        }

        submenu.addItem(.separator())
        submenu.addItem(menuItem(
            Localizer.string("New Group…"),
            target: anchor,
            handler: {
                actions?.panelDidRequestNewCollection(assigningItemID: row.id)
            }
        ))
        item.submenu = submenu
        return item
    }

    /// 只读缓存；未命中先给乐观值，后台探测，动作执行时复检。
    private func resolvedCapabilities(for row: HistoryRow) -> FileCapabilities {
        switch row.kind {
        case .text, .color:
            return .none
        case .link, .image, .file:
            guard let item = manager.fetchLightItem(id: row.id) else { return .none }
            return fileCapabilities.capabilities(for: item, manager: manager)
        }
    }

    /// 渲染一条动作；源文件不在了就把分享/打开置灰。
    private func menuItem(
        for command: ItemCommand,
        row: HistoryRow,
        anchor: RowInteractionHost.HostView,
        canOpenExternally: Bool
    ) -> NSMenuItem {
        let item = menuItem(
            command.title(alias: row.alias, isPinned: row.isPinned),
            target: anchor,
            keyEquivalent: command.keyEquivalent ?? "",
            modifiers: command.modifiers,
            isAlternate: command.isAlternate,
            handler: { [self] in perform(command, on: row, anchor: anchor) }
        )
        if command.requiresReachableFile {
            item.isEnabled = canOpenExternally
        }
        return item
    }

    private func perform(_ command: ItemCommand, on row: HistoryRow, anchor: RowInteractionHost.HostView) {
        let actions = panelActions()
        switch command {
        case .paste:
            actions?.panelDidActivate(id: row.id, asPlainText: false)
        case .pasteAsPlainText:
            actions?.panelDidPasteAsPlainText(id: row.id)
        case .copy:
            copyItem(row.id)
            copyFeedback(row.id)
        case .copyAsPlainText:
            copyItemAsPlainText(row.id)
            copyFeedback(row.id)
        case .editAlias:
            actions?.panelDidRequestEditAlias(
                id: row.id,
                currentAlias: AliasNormalizer.displayable(row.alias)
            )
        case .pin:
            actions?.panelDidRequestTogglePin(id: row.id)
        case .movePinUp:
            actions?.panelDidRequestMovePinned(id: row.id, direction: .up)
        case .movePinDown:
            actions?.panelDidRequestMovePinned(id: row.id, direction: .down)
        case .share:
            actions?.panelDidRequestShare(id: row.id, anchorView: anchor)
        case .open:
            actions?.panelDidRequestOpen(id: row.id)
        case .revealInFinder:
            actions?.panelDidRequestReveal(id: row.id)
        case .delete:
            deleteRow(row.id)
        case .showInHistory:
            actions?.panelDidRequestShowInHistory(id: row.id)
        case .moveToGroup:
            assertionFailure("分组子菜单应直接落到面板动作")
        case .preview:
            assertionFailure("行菜单动作未接线：\(command.rawValue)")
        }
    }

    /// 动作挂在 `representedObject` 上，避免 NSMenuItem.target 的弱引用提前释放。
    private func menuItem(
        _ title: String,
        target: RowInteractionHost.HostView,
        keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        isAlternate: Bool = false,
        handler: @escaping () -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(RowInteractionHost.HostView.performMenuAction(_:)),
            keyEquivalent: keyEquivalent
        )
        item.target = target
        item.keyEquivalentModifierMask = modifiers
        item.isAlternate = isAlternate
        item.representedObject = MenuAction(handler)
        return item
    }
}
