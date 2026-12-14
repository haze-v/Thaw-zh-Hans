//
//  ScreenLayoutStoreTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Foundation
import MenuBarModel
import Testing
@testable import Thaw

/// 使用隔离首选项验证两份布局的保存、复制、取消与自动切换优先级，不移动真实图标。
@MainActor
@Suite(.serialized, .scratchDefaults)
struct ScreenLayoutStoreTests {
    private let first = ScreenLayout(order: ["visible": ["com.example.A:A"]], assignments: ["com.example.A:A": "visible"])
    private let second = ScreenLayout(order: ["hidden": ["com.example.B:B"]], assignments: ["com.example.B:B": "hidden"])

    @Test
    func savingEitherKindPreservesTheOtherAndSurvivesReload() throws {
        let store = ScreenLayoutStore()
        try store.save(first, for: .notched, replacing: nil)
        try store.save(second, for: .unnotched, replacing: nil)
        let fresh = ScreenLayoutStore()
        #expect(fresh.layout(for: .notched) == first)
        #expect(fresh.layout(for: .unnotched) == second)
        try fresh.save(second, for: .notched, replacing: first)
        #expect(ScreenLayoutStore().layout(for: .unnotched) == second)
    }

    @Test
    func staleWindowCannotOverwriteANewerSave() throws {
        let stale = ScreenLayoutStore()
        let current = ScreenLayoutStore()
        try current.save(first, for: .notched, replacing: nil)
        #expect(throws: (any Error).self) { try stale.save(second, for: .notched, replacing: nil) }
        #expect(ScreenLayoutStore().layout(for: .notched) == first)
    }

    @Test
    func corruptDataCannotBeReplacedWithAnEmptyLayout() {
        let broken = Data("not JSON".utf8)
        Defaults.store.set(broken, forKey: ScreenLayoutStore.defaultsKey)
        let store = ScreenLayoutStore()
        #expect(store.message != nil)
        #expect(throws: (any Error).self) { try store.save(first, for: .notched, replacing: nil) }
        #expect(Defaults.store.data(forKey: ScreenLayoutStore.defaultsKey) == broken)
    }

    @Test
    func temporaryIndicatorsNeverReachTheStoredLayout() throws {
        let transient = "com.apple.MenuBarAgent:av-module-pill-test"
        let store = ScreenLayoutStore()
        try store.save(ScreenLayout(order: ["visible": [transient, "com.example.A:A"]], assignments: [transient: "visible", "com.example.A:A": "visible"]), for: .notched, replacing: nil)
        #expect(store.layout(for: .notched) == first)
    }

    @Test
    func rowsKeepClosedAppRecordsAndDoNotDuplicateIcons() {
        let item = LayoutEditorWorld.item("A")
        let closed = "com.example.Closed:Closed"
        let layout = ScreenLayout(order: ["hidden": [closed, item.canonicalIdentifier]], assignments: [closed: "hidden", item.canonicalIdentifier: "hidden"])
        let rows = ScreenLayoutStore.rows(for: layout, items: [item, item])
        #expect(rows[.hidden]?.map(\.canonicalIdentifier) == [item.canonicalIdentifier])
        #expect(layout.order["hidden"] == [closed, item.canonicalIdentifier])
    }

    @Test
    func copyThenCancelLeavesBothSavedLayoutsAndTheMenuBarUntouched() throws {
        let (world, controller, items) = world()
        let store = world.appState.layoutFeedback.screenLayouts
        let source = ScreenLayout(order: ["hidden": items.map(\.canonicalIdentifier)], assignments: Dictionary(uniqueKeysWithValues: items.map { ($0.canonicalIdentifier, "hidden") }))
        try store.save(source, for: .unnotched, replacing: nil)
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState, kind: .notched)
        draft.copyOtherScreenLayout(appState: world.appState)
        #expect(draft.rows[.hidden]?.map(\.canonicalIdentifier) == items.map(\.canonicalIdentifier))
        #expect(draft.proposedLayout().assignments == source.assignments)
        #expect(draft.proposedLayout().order["hidden"] == source.order["hidden"])
        draft.cancel()
        #expect(store.layout(for: .notched) == nil)
        #expect(store.layout(for: .unnotched) == source)
        #expect(controller.sectionAssignments.isEmpty)
        #expect(controller.sectionOrderCalls.isEmpty)
    }

    @Test
    func savingAnotherScreenTypeNeverAppliesToTheCurrentMenuBar() async {
        let (world, controller, _) = world()
        let kind = ScreenLayoutKind.current?.other ?? .notched
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState, kind: kind)
        await draft.save(appState: world.appState)
        #expect(!draft.isEditing)
        #expect(world.appState.layoutFeedback.screenLayouts.layout(for: kind) != nil)
        #expect(controller.sectionAssignments.isEmpty)
        #expect(controller.sectionOrderCalls.isEmpty)
    }

    @Test
    func editingAndExplicitBindingsTakePriorityOverAutomaticShapeLayouts() {
        let profile = ProfileMetadata(id: UUID(), name: "Display", createdAt: .now, modifiedAt: .now, associatedDisplayUUID: "DISPLAY", associatedSpaceKey: "SPACE")
        #expect(ScreenLayoutStore.allowsAutomaticSwitch(isEditing: false, focusFilterActive: false, profiles: [profile], space: "OTHER", display: "OTHER"))
        #expect(!ScreenLayoutStore.allowsAutomaticSwitch(isEditing: true, focusFilterActive: false, profiles: [], space: nil, display: nil))
        #expect(!ScreenLayoutStore.allowsAutomaticSwitch(isEditing: false, focusFilterActive: true, profiles: [], space: nil, display: nil))
        #expect(!ScreenLayoutStore.allowsAutomaticSwitch(isEditing: false, focusFilterActive: false, profiles: [profile], space: "SPACE", display: "OTHER"))
        #expect(!ScreenLayoutStore.allowsAutomaticSwitch(isEditing: false, focusFilterActive: false, profiles: [profile], space: "OTHER", display: "DISPLAY"))
    }

    @Test
    func automaticApplyBlocksStartingAnOverlappingDraft() {
        let (world, controller, _) = world()
        let store = world.appState.layoutFeedback.screenLayouts
        store.activeApplyCount = 1
        world.appState.layoutFeedback.draft.begin(appState: world.appState, kind: .notched)
        #expect(!world.appState.layoutFeedback.draft.isEditing)
        #expect(controller.sectionOrderCalls.isEmpty)
        store.activeApplyCount = 0
        world.appState.layoutFeedback.draft.begin(appState: world.appState, kind: .notched)
        #expect(world.appState.layoutFeedback.draft.isEditing)
        world.appState.layoutFeedback.draft.cancel()
    }

    @Test
    func builtinAndEveryExternalScreenUseDifferentKinds() {
        #expect(ScreenLayoutKind.classify(isBuiltIn: true) == .notched)
        #expect(ScreenLayoutKind.classify(isBuiltIn: false) == .unnotched)
    }

    @Test
    func focusSwitchUpdatesSelectionWithoutScreenParameterChanges() {
        let store = ScreenLayoutStore()
        var display: UInt32 = 900
        store.observeDisplay(display, isBuiltIn: true, name: "Internal", followSelection: true)
        let watcher = ActiveMenuBarDisplayWatcher(readDisplayID: { display })
        watcher.onChange = {
            store.observeDisplay(display, isBuiltIn: display == 900, name: "External", followSelection: true)
        }
        watcher.check()
        store.selection = .notched
        store.lastAppliedContext = "old-screen"
        store.lastAttemptContext = "old-screen"
        display = 901
        watcher.check()
        #expect(store.activeDisplayID == 901)
        #expect(store.activeKind == .unnotched)
        #expect(store.selected == .unnotched)
        #expect(!store.isPreviewingOtherScreen)
        #expect(store.lastAppliedContext == nil)
        #expect(store.lastAttemptContext == nil)
        display = 900
        watcher.check()
        #expect(store.selected == .notched)
    }

    @Test
    func switchingScreensCancelsTheOldApplyButPreservesAnEditingPreview() {
        let store = ScreenLayoutStore()
        store.observeDisplay(900, isBuiltIn: true, name: "Internal", followSelection: true)
        store.selection = .notched
        let oldTask = Task { !Task.isCancelled }
        store.automaticApplyTask = oldTask
        store.observeDisplay(901, isBuiltIn: false, name: "External", followSelection: false)
        #expect(oldTask.isCancelled)
        #expect(store.activeKind == .unnotched)
        #expect(store.selected == .notched)
        #expect(store.isPreviewingOtherScreen)
    }

    private func world() -> (LayoutEditorWorld, RecordingSectionController, [MenuBarItem]) {
        let world = LayoutEditorWorld()
        let items = ["A", "B"].map(LayoutEditorWorld.item)
        world.seat(items)
        let controller = RecordingSectionController(order: [.visible: items.map(\.canonicalIdentifier)])
        controller.authoredSections = Dictionary(uniqueKeysWithValues: items.map { ($0.uniqueIdentifier, .visible) })
        world.appState.menuBarManager.sectionController = controller
        world.appState.itemManager.savedSectionOrder = ["visible": items.map(\.canonicalIdentifier)]
        return (world, controller, items)
    }
}
