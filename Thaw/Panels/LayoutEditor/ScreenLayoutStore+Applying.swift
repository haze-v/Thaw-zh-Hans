//
//  ScreenLayoutStore+Applying.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import MenuBarModel

extension ScreenLayoutStore {
    /// 自动切屏只应用已保存布局；编辑期间和已有明确的专注、桌面或显示器方案优先。
    func applyForCurrentScreen(appState: AppState) async -> Bool {
        guard let kind = ScreenLayoutKind.current, let displayID = Bridging.getActiveMenuBarDisplayID(), let context = Self.currentContext,
              Self.allowsAutomaticSwitch(
                  isEditing: appState.layoutFeedback.draft.isEditing,
                  focusFilterActive: appState.profileManager.focusFilterActive,
                  profiles: ProfilesFeature.isOnInDefaults ? appState.profileManager.profiles : [],
                  space: SpaceInfo.activeSpace().persistentKey,
                  display: Bridging.getActiveMenuBarDisplayUUID()
              )
        else { return false }
        reload()
        guard let layout = layout(for: kind) else { return false }
        guard lastAppliedContext != context else { return true }
        // 每次切屏只尝试一次，失败不循环重排，避免图标持续跳动。
        lastAppliedContext = context
        activeApplyCount += 1
        defer { activeApplyCount -= 1 }
        let accepted = await LayoutDraftSession.apply(layout: layout, appState: appState)
        guard !Task.isCancelled, ScreenLayoutKind.current == kind,
              Bridging.getActiveMenuBarDisplayID() == displayID
        else {
            if lastAppliedContext == context { lastAppliedContext = nil }
            return false
        }
        if accepted, let items = await MenuBarItem.getFreshMenuBarItemsForMove(),
           appState.itemManager.liveOrderConfirmed(layout.order[MenuBarSectionName.visible.rawValue, default: []], section: .visible, controller: appState.menuBarManager.sectionController, items: items),
           items.allSatisfy({ item in
               guard let expected = layout.assignments[item.canonicalIdentifier] else { return true }
               return appState.menuBarManager.sectionController.authoredSection(for: item.canonicalIdentifier).rawValue == expected
           }),
           LayoutDraftSession.visibleOrderMatches(layout.order[MenuBarSectionName.visible.rawValue, default: []], items: items, displayID: displayID)
        {
            await appState.itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
        } else {
            message = String(localized: "The screen layout could not be verified. Open Layout to review it before saving.")
        }
        return true
    }

    /// 显式绑定和未完成草稿优先，屏幕类型布局作为没有专门绑定时的默认方案。
    static func allowsAutomaticSwitch(isEditing: Bool, focusFilterActive: Bool, profiles: [ProfileMetadata], space: String?, display: String?) -> Bool {
        guard !isEditing, !focusFilterActive else { return false }
        return !profiles.contains {
            ($0.associatedSpaceKey != nil && $0.associatedSpaceKey == space) ||
                ($0.associatedDisplayUUID != nil && $0.associatedDisplayUUID == display)
        }
    }
}
