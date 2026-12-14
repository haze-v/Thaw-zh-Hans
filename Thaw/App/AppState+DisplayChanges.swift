//
//  AppState+DisplayChanges.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

extension AppState {
    /// Always-show starts holding here, with the coordinator, so every hold it takes ends with a coordinator run.
    func startDisplayChangeCoordinator() {
        menuBarManager.alwaysShowHiddenItemsController?.holdDuringDisplayChanges(
            invalidations: displayEnvironment.invalidations,
            settlements: displayEnvironment.settlements
        )
        displayChangeCoordinator.start()
    }

    /// 切屏时仅更新屏幕提示和实际图标缓存，不自动应用手动方案。
    func refreshActiveScreenLayout() async {
        layoutFeedback.screenLayouts.refreshActiveDisplay()
        if !layoutFeedback.draft.isEditing { layoutFeedback.draft.message = nil }
        await itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
    }
}
