//
//  RecoveredItemAliasesTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel
import Testing
@testable import Thaw

/// 验证恢复别名去重时不会合并同一应用真正独立的状态项。
@MainActor
struct RecoveredItemAliasesTests {
    @Test
    func aRecoveredAliasOfALivePositionIsRemoved() {
        let items = LayoutEditorWorld.pair()
        let filtered = RecoveredItemAliases.removing(from: items, recovered: [items[1].tag], keyForItem: { _ in "same-position" })
        #expect(filtered == [items[0]])
    }

    @Test
    func independentLiveSiblingsAreKeptEvenWhenKeyResolutionIsAmbiguous() {
        let items = LayoutEditorWorld.pair()
        let filtered = RecoveredItemAliases.removing(from: items, recovered: [], keyForItem: { _ in "same-position" })
        #expect(filtered == items)
    }

    @Test
    func distinctRecoveryKeysAndUnresolvedRecoveriesAreKept() {
        let items = LayoutEditorWorld.pair()
        let filtered = RecoveredItemAliases.removing(from: items, recovered: Set(items.map(\.tag)), keyForItem: { $0.canonicalIdentifier })
        #expect(filtered == items)
        #expect(RecoveredItemAliases.removing(from: items, recovered: Set(items.map(\.tag)), keyForItem: { _ in nil }) == items)
    }
}
