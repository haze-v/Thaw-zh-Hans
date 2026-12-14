//
//  RecoveredItemAliases.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel
import PlatformRuntimeKit

/// 合并指向同一个系统位置键的恢复记录，保留应用实际发布的所有独立状态项。
@MainActor
enum RecoveredItemAliases {
    static func removing(from items: [MenuBarItem]) -> [MenuBarItem] {
        let recovered = PositionStoreItemSource.recoveredTags
        guard items.contains(where: { recovered.contains($0.tag) }) else { return items }
        let store = MenuBarPositionStoreProvider.current
        let positions = store.currentPositions()
        let keys = Array(positions.keys)
        func key(_ item: MenuBarItem) -> String? {
            store.resolveKey(for: item, existingKeys: keys, positions: positions, liveItems: items)
        }
        return removing(from: items, recovered: recovered, keyForItem: key)
    }

    /// 仅合并恢复出来的别名；真实扫描里的多个独立项目全部保留。
    static func removing(from items: [MenuBarItem], recovered: Set<MenuBarItemTag>, keyForItem: (MenuBarItem) -> String?) -> [MenuBarItem] {
        var occupied = Set(items.filter { !recovered.contains($0.tag) }.compactMap(keyForItem))
        var identifiers = Set(items.filter { !recovered.contains($0.tag) }.map(\.canonicalIdentifier))
        return items.filter { item in
            guard recovered.contains(item.tag) else { return true }
            guard identifiers.insert(item.canonicalIdentifier).inserted else { return false }
            guard let resolved = keyForItem(item) else { return true }
            return occupied.insert(resolved).inserted
        }
    }
}
