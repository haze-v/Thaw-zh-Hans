//
//  LayoutDraftSession+ScreenLayouts.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel

extension LayoutDraftSession {
    /// 编辑另一种屏幕时只保存记录，当前屏幕的状态栏保持不动。
    func saveForOtherScreen(appState: AppState) -> Bool {
        guard let layoutKind, layoutKind != ScreenLayoutKind.current else { return false }
        do {
            try appState.layoutFeedback.screenLayouts.save(proposedLayout(), for: layoutKind, replacing: originalScreenLayout)
            cancel()
            message = String(localized: "Layout saved locally. It will apply on a matching screen.")
        } catch { message = error.localizedDescription }
        return true
    }

    /// 合成待保存的整份布局，未运行应用的归属和顺序继续保留。
    func proposedLayout() -> ScreenLayout {
        var assignments = (baseLayout?.assignments ?? originalAssignments).filter { !Self.isTransientSystemItem($0.key) }
        for (section, members) in rows {
            for item in members where !item.tag.isTransientIndicator {
                assignments[item.canonicalIdentifier] = section.rawValue
            }
        }
        return ScreenLayout(order: proposedOrder(), assignments: assignments)
    }
}
