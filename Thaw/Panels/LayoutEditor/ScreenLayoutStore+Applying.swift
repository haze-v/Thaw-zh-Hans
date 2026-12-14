//
//  ScreenLayoutStore+Applying.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import MenuBarModel

extension ScreenLayoutStore {
    /// 仅响应用户明确点击，将选定方案应用到所有显示器共享的原生菜单栏。
    func applySelectedLayout(appState: AppState) async {
        guard !isApplying, !appState.layoutFeedback.draft.isEditing else { return }
        reload()
        guard let layout = layout(for: selected) else { return }
        activeApplyCount += 1
        defer { activeApplyCount -= 1 }
        message = nil
        let accepted = await LayoutDraftSession.apply(layout: layout, appState: appState)
        guard accepted, !Task.isCancelled,
              let displayID = Bridging.getActiveMenuBarDisplayID(),
              let items = await MenuBarItem.getFreshMenuBarItemsForMove()
        else {
            message = String(localized: "The manual preset could not be applied. Check the menu bar before trying again.")
            return
        }
        let desired = layout.order[MenuBarSectionName.visible.rawValue, default: []]
        let orderMatches = LayoutDraftSession.visibleOrderMatches(desired, items: items, displayID: displayID) &&
            appState.itemManager.liveOrderConfirmed(desired, section: .visible, controller: appState.menuBarManager.sectionController, items: items)
        let assignmentsMatch = items.allSatisfy { item in
            guard let section = layout.assignments[item.canonicalIdentifier] else { return true }
            return appState.menuBarManager.sectionController.authoredSection(for: item.canonicalIdentifier).rawValue == section
        }
        if orderMatches, assignmentsMatch {
            await appState.itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
            message = String(localized: "Preset manually applied to all displays.")
        } else {
            message = String(localized: "The manual preset could not be applied. Check the menu bar before trying again.")
        }
    }
}
