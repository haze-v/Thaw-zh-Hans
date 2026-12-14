//
//  LayoutDraftSession.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Algorithms
import AppKit
import MenuBarModel
import Observation

/// 保存布局编辑草稿，拖放期间不调用系统菜单栏或写入已保存的顺序。
@MainActor
@Observable
final class LayoutDraftSession {
    private static weak var activeSession: LayoutDraftSession?
    static var suspendsAutomaticOrdering: Bool { activeSession?.isEditing == true }

    private(set) var isEditing = false
    var isSaving = false
    private(set) var layoutKind: ScreenLayoutKind?
    private(set) var baseLayout: ScreenLayout?
    private(set) var originalScreenLayout: ScreenLayout?
    private(set) var needsInitialSave = false
    var message: String?
    private(set) var rows: [MenuBarSectionName: [MenuBarItem]] = [:]
    private(set) var token = UUID().uuidString
    private(set) var displayID: CGDirectDisplayID?
    private(set) var spaceID: CGSSpaceID?
    private(set) var originalOrder: [String: [String]] = [:]
    private(set) var originalAssignments: [String: String] = [:]
    private(set) var originalRows: [MenuBarSectionName: [MenuBarItem]] = [:]

    var hasChanges: Bool {
        needsInitialSave || MenuBarSectionName.allCases.contains {
            rows[$0, default: []].map(\.canonicalIdentifier) != originalRows[$0, default: []].map(\.canonicalIdentifier)
        }
    }

    /// 固定当前显示器、空间、成员和顺序，之后的扫描不会覆盖草稿。
    func begin(appState: AppState, kind: ScreenLayoutKind? = nil) {
        guard !isEditing, !isSaving, !appState.layoutFeedback.screenLayouts.isApplying else { return }
        let controller = appState.menuBarManager.sectionController
        let items = RecoveredItemAliases.removing(from: appState.itemManager.managedItems)
            .filter { !appState.menuBarManager.systemExtraTakeover.replacedOriginalIdentifiers.contains($0.canonicalIdentifier) }
            .filter { appState.settings.general.showThawIcon || !$0.tag.matchesVisibleControlItem }
        originalOrder = appState.itemManager.savedSectionOrder
        originalAssignments = controller.sectionAssignment.mapValues(\.rawValue)
        rows = [:]
        for section in MenuBarSectionName.allCases {
            let members = items.filter { controller.authoredSection(for: $0.uniqueIdentifier) == section }
            let byID = Dictionary(members.map { ($0.canonicalIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
            let saved = kind == nil ? (controller.sectionItemOrder[section] ?? []) : members.map(\.canonicalIdentifier)
            let order = LayoutEditorOrder.completingOrder(saved, withLive: members.map(\.canonicalIdentifier))
            rows[section] = order.compactMap { byID[MenuBarItemTag.canonicalPersistentIdentifier($0)] }
                .uniqued(on: \.canonicalIdentifier)
        }
        layoutKind = kind
        let store = appState.layoutFeedback.screenLayouts
        store.reload()
        baseLayout = kind.flatMap { store.layout(for: $0) }
        originalScreenLayout = baseLayout
        needsInitialSave = kind != nil && baseLayout == nil
        if let baseLayout { rows = ScreenLayoutStore.rows(for: baseLayout, items: items) }
        originalRows = rows
        displayID = Bridging.getActiveMenuBarDisplayID()
        spaceID = Bridging.getActiveSpaceID()
        token = UUID().uuidString
        message = nil
        isEditing = true
        Self.activeSession = self
    }

    /// 丢弃页面中的草稿，取消不会应用之前拖动的项目。
    func cancel() {
        guard !isSaving else { return }
        isEditing = false
        if Self.activeSession === self { Self.activeSession = nil }
        rows = [:]
        originalRows = [:]
        layoutKind = nil
        baseLayout = nil
        originalScreenLayout = nil
        needsInitialSave = false
        message = nil
    }

    /// 复制只修改当前草稿，不写入另一套方案，也不触发菜单栏移动。
    func copyOtherScreenLayout(appState: AppState) {
        guard isEditing, !isSaving, let layoutKind else { return }
        let store = appState.layoutFeedback.screenLayouts
        store.reload()
        guard let source = store.layout(for: layoutKind.other) else {
            message = String(localized: "Save the other screen layout before copying it.")
            return
        }
        baseLayout = source
        rows = ScreenLayoutStore.rows(for: source, items: RecoveredItemAliases.removing(from: appState.itemManager.managedItems))
        needsInitialSave = true
        message = String(localized: "Copied into this draft. Save to keep it, or Cancel to discard it.")
    }

    /// 生成仅对本次编辑有效的拖放内容，拒绝其他应用和过期草稿的拖放。
    func payload(for item: MenuBarItem) -> String {
        "\(token)|\(item.canonicalIdentifier)"
    }

    /// 将项目及其分组移入草稿目标位置，固定系统图标仍作为边界保留。
    @discardableResult
    func move(_ payload: String, to section: MenuBarSectionName, before anchor: String?, appState: AppState) -> Bool {
        guard isEditing, !isSaving, payload.hasPrefix(token + "|") else { return false }
        let identifier = String(payload.dropFirst(token.count + 1))
        guard let source = rows.first(where: { $0.value.contains { $0.canonicalIdentifier == identifier } })?.key,
              let sourceItems = rows[source], let index = sourceItems.firstIndex(where: { $0.canonicalIdentifier == identifier })
        else { return false }
        let groups = MenuBarItemGroupResolver.resolve(tags: sourceItems.map(\.tag), groupSet: appState.itemGroupManager.groupSet)
        let indices = groups.first { $0.memberIndices.contains(index) }?.memberIndices ?? [index]
        let moving = indices.sorted().compactMap { sourceItems.indices.contains($0) ? sourceItems[$0] : nil }
        let experimental = appState.settings.layout.enableExperimentalSystemItemHiding
        guard moving.allSatisfy({ !$0.tag.isTransientIndicator && (!$0.isControlItem || $0.tag.matchesVisibleControlItem) }),
              moving.allSatisfy({ !$0.tag.matchesVisibleControlItem || section == .visible }),
              moving.allSatisfy({ MenuBarBackendProvider.current.canAssign($0, to: section, experimentalSystemItemHiding: experimental) })
        else {
            message = String(localized: "This item cannot be moved to that section.")
            return false
        }
        let movingIDs = Set(moving.map(\.canonicalIdentifier))
        guard anchor.map({ !movingIDs.contains($0) }) ?? true else { return false }
        var destination = (rows[section] ?? []).filter { !movingIDs.contains($0.canonicalIdentifier) }
        let insertion = insertionIndex(before: anchor, in: destination, section: section, appState: appState)
        if source == .visible, section == .visible {
            let fixedBefore = sourceItems.prefix(index).filter { !$0.isPhysicallyOrderable(experimentalSystemItemHiding: false) }.map(\.canonicalIdentifier)
            let fixedAfter = destination.prefix(insertion).filter { !$0.isPhysicallyOrderable(experimentalSystemItemHiding: false) }.map(\.canonicalIdentifier)
            guard moving.allSatisfy({ $0.isPhysicallyOrderable(experimentalSystemItemHiding: false) }), fixedBefore == fixedAfter else {
                message = String(localized: "macOS keeps this item in place.")
                return false
            }
        }
        rows[source] = sourceItems.filter { !movingIDs.contains($0.canonicalIdentifier) }
        destination.insert(contentsOf: moving, at: insertion)
        rows[section] = destination
        message = nil
        return true
    }

    /// 落点吸附到目标分组开头，移入显示区末尾时保留系统固定图标在右侧。
    private func insertionIndex(before anchor: String?, in destination: [MenuBarItem], section: MenuBarSectionName, appState: AppState) -> Int {
        guard let anchor, let index = destination.firstIndex(where: { $0.canonicalIdentifier == anchor }) else {
            guard section == .visible else { return destination.count }
            if let lastMovable = destination.lastIndex(where: { $0.isPhysicallyOrderable(experimentalSystemItemHiding: false) }) {
                return lastMovable + 1
            }
            return destination.firstIndex { !$0.tag.isTransientIndicator } ?? destination.count
        }
        let groups = MenuBarItemGroupResolver.resolve(tags: destination.map(\.tag), groupSet: appState.itemGroupManager.groupSet)
        return groups.first { $0.memberIndices.contains(index) }?.memberIndices.min() ?? index
    }

    /// 提供与拖放相同的相邻移动，键盘和辅助功能用户也可以调整草稿。
    func moveByOnePosition(_ item: MenuBarItem, towardLeadingEdge: Bool, in section: MenuBarSectionName, appState: AppState) {
        let members = rows[section, default: []]
        let groups = MenuBarItemGroupResolver.resolve(tags: members.map(\.tag), groupSet: appState.itemGroupManager.groupSet)
        let units = LayoutEditorOrder.units(itemIDs: members.map(\.canonicalIdentifier), groups: groups.map { (id: $0.origin.description, memberIndices: $0.memberIndices) })
        guard let index = units.firstIndex(where: { $0.memberIDs.contains(item.canonicalIdentifier) }) else { return }
        let target = index + (towardLeadingEdge ? -1 : 1)
        guard units.indices.contains(target) else { return }
        let anchor = towardLeadingEdge ? target : target + 1
        let before = units.indices.contains(anchor) ? units[anchor].memberIDs.first : nil
        move(payload(for: item), to: section, before: before, appState: appState)
    }

    /// 录屏等临时活动图标由系统控制，其每次变化的标识不作为用户保存的布局。
    static func isTransientSystemItem(_ identifier: String) -> Bool {
        guard let parts = MenuBarItemTag.persistentIdentifierParts(identifier) else { return false }
        return MenuBarItemTag(namespace: .string(parts.namespace), title: parts.title, instanceIndex: 0).isTransientIndicator
    }

    /// 将草稿合并到保存顺序中，未运行应用的记录继续保留。
    func proposedOrder() -> [String: [String]] {
        var order = baseLayout?.order ?? originalOrder
        let destinations = Dictionary(rows.flatMap { section, items in
            items.map { ($0.canonicalIdentifier, section.rawValue) }
        }, uniquingKeysWith: { first, _ in first })
        for section in MenuBarSectionName.allCases {
            let ids = rows[section, default: []].map(\.canonicalIdentifier).filter { !Self.isTransientSystemItem($0) }
            let base = Array(order[section.rawValue, default: []].filter { identifier in
                let canonical = MenuBarItemTag.canonicalPersistentIdentifier(identifier)
                return !Self.isTransientSystemItem(canonical) && (destinations[canonical].map { $0 == section.rawValue } ?? true)
            }.map(MenuBarItemTag.canonicalPersistentIdentifier).uniqued())
            // 不在当前清单中的记录保留原槽位，只改草稿中真正移动的成员。
            order[section.rawValue] = LayoutEditorOrder.mergingAchievableOrder(ids, into: base)
        }
        return order
    }
}
