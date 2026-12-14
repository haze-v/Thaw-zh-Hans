//
//  LayoutDraftSessionTests.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel
import Testing
@testable import Thaw

/// 验证草稿的隔离、取消、跨区移动和保存顺序合并，不访问真实菜单栏写入。
@MainActor
@Suite(.serialized, .scratchDefaults)
struct LayoutDraftSessionTests {
    private func world(_ items: [MenuBarItem], saved: [String]? = nil) -> (LayoutEditorWorld, RecordingSectionController) {
        let world = LayoutEditorWorld()
        world.seat(items)
        let controller = RecordingSectionController(order: [.visible: items.map(\.canonicalIdentifier)])
        controller.authoredSections = Dictionary(uniqueKeysWithValues: items.map { ($0.uniqueIdentifier, .visible) })
        world.appState.menuBarManager.sectionController = controller
        world.appState.itemManager.savedSectionOrder = ["visible": saved ?? items.map(\.canonicalIdentifier)]
        return (world, controller)
    }

    @Test
    func draggingOnlyChangesTheDraftAndCancelDoesNotWrite() {
        let items = ["A", "B", "C"].map(LayoutEditorWorld.item)
        let (world, controller) = world(items)
        let original = world.appState.itemManager.savedSectionOrder
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        #expect(draft.move(draft.payload(for: items[2]), to: .visible, before: items[0].canonicalIdentifier, appState: world.appState))
        #expect(draft.rows[.visible]?.map(\.canonicalIdentifier) == [items[2], items[0], items[1]].map(\.canonicalIdentifier))
        #expect(draft.hasChanges)
        #expect(MenuBarPositionStoreProvider.current.refusesOrdering)
        #expect(world.appState.itemManager.savedSectionOrder == original)
        #expect(controller.sectionAssignments.isEmpty)
        #expect(controller.sectionOrderCalls.isEmpty)
        draft.cancel()
        #expect(!draft.isEditing)
        #expect(!LayoutDraftSession.suspendsAutomaticOrdering)
        #expect(world.appState.itemManager.savedSectionOrder == original)
        #expect(controller.sectionOrderCalls.isEmpty)
    }

    @Test
    func anInventoryRefreshCannotReplaceTheFrozenDraft() {
        let items = ["A", "B"].map(LayoutEditorWorld.item)
        let (world, _) = world(items)
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        world.seat([items[1]])
        draft.begin(appState: world.appState)
        #expect(draft.rows[.visible]?.map(\.canonicalIdentifier) == items.map(\.canonicalIdentifier))
        #expect(!draft.hasChanges)
    }

    @Test
    func aCancelledSessionsDragIsRejected() {
        let item = LayoutEditorWorld.item("A")
        let (world, _) = world([item])
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        let stale = draft.payload(for: item)
        draft.cancel()
        draft.begin(appState: world.appState)
        #expect(!draft.move(stale, to: .hidden, before: nil, appState: world.appState))
        #expect(!draft.hasChanges)
    }

    @Test
    func proposedSavePreservesClosedItemsSlots() {
        let items = ["A", "B"].map(LayoutEditorWorld.item)
        let closed = "com.example.Closed:Closed"
        let (world, _) = world(items, saved: [items[0].canonicalIdentifier, closed, items[1].canonicalIdentifier])
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        #expect(draft.move(draft.payload(for: items[1]), to: .visible, before: items[0].canonicalIdentifier, appState: world.appState))
        #expect(draft.proposedOrder()["visible"] == [items[1].canonicalIdentifier, closed, items[0].canonicalIdentifier])
    }

    @Test
    func movingSectionsDoesNotLeaveADuplicateInTheOldSection() {
        let items = ["A", "B"].map(LayoutEditorWorld.item)
        let (world, controller) = world(items)
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        #expect(draft.move(draft.payload(for: items[0]), to: .hidden, before: nil, appState: world.appState))
        let order = draft.proposedOrder()
        #expect(order["visible"] == [items[1].canonicalIdentifier])
        #expect(order["hidden"] == [items[0].canonicalIdentifier])
        #expect(controller.sectionAssignments.isEmpty)
        #expect(controller.sectionOrderCalls.isEmpty)
    }

    @Test
    func anotherSavedLayoutIsNotOverwrittenByAnOldDraft() async {
        let items = ["A", "B"].map(LayoutEditorWorld.item)
        let (world, controller) = world(items)
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        #expect(draft.move(draft.payload(for: items[1]), to: .visible, before: items[0].canonicalIdentifier, appState: world.appState))
        let newer = ["visible": ["com.example.New:New"]]
        world.appState.itemManager.savedSectionOrder = newer
        await draft.save(appState: world.appState)
        #expect(draft.isEditing)
        #expect(draft.message != nil)
        #expect(world.appState.itemManager.savedSectionOrder == newer)
        #expect(controller.sectionOrderCalls.isEmpty)
        #expect(controller.sectionAssignments.isEmpty)
    }

    @Test
    func accessibleAdjacentMovesAlsoStayInTheDraft() {
        let items = ["A", "B", "C"].map(LayoutEditorWorld.item)
        let (world, controller) = world(items)
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        draft.moveByOnePosition(items[2], towardLeadingEdge: true, in: .visible, appState: world.appState)
        #expect(draft.rows[.visible]?.map(\.canonicalIdentifier) == [items[0], items[2], items[1]].map(\.canonicalIdentifier))
        #expect(controller.sectionOrderCalls.isEmpty)
        draft.moveByOnePosition(items[2], towardLeadingEdge: false, in: .visible, appState: world.appState)
        #expect(!draft.hasChanges)
    }

    @Test
    func movingIntoVisibleKeepsLeadingAndTrailingSystemItemsInPlace() {
        let pill = LayoutEditorWorld.item(MenuBarItemTag(namespace: .menuBarAgent, title: "av-module-pill-test", instanceIndex: 0))
        let app = LayoutEditorWorld.item("A")
        let control = LayoutEditorWorld.item(MenuBarItemTag(namespace: .menuBarAgent, title: "com.apple.menuextra.controlcenter", instanceIndex: 0))
        let hidden = LayoutEditorWorld.item("B")
        let (world, controller) = world([pill, app, control])
        world.seat([hidden], in: .hidden)
        controller.authoredSections[hidden.uniqueIdentifier] = .hidden
        let draft = world.appState.layoutFeedback.draft
        draft.begin(appState: world.appState)
        #expect(draft.move(draft.payload(for: hidden), to: .visible, before: nil, appState: world.appState))
        #expect(draft.rows[.visible]?.map(\.canonicalIdentifier) == [pill, app, hidden, control].map(\.canonicalIdentifier))
        #expect(draft.proposedOrder()["visible"] == [app, hidden, control].map(\.canonicalIdentifier))
    }
}
