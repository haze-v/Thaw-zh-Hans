//
//  LayoutDraftSession+ScreenLayouts.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel

extension LayoutDraftSession {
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
