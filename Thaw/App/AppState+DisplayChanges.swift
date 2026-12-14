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

    /// 焦点从一块屏幕切到另一块时，也运行布局匹配，而不只等待显示器插拔。
    func refreshActiveScreenLayout() async {
        layoutFeedback.screenLayouts.refreshActiveDisplay(followSelection: !layoutFeedback.draft.isEditing)
        if !layoutFeedback.draft.isEditing { layoutFeedback.draft.message = nil }
        displayEnvironment.noteScreenParametersChanged()
        await itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
    }
}
