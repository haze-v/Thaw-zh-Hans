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
    var message: String?
    private(set) var rows: [MenuBarSectionName: [MenuBarItem]] = [:]
    private(set) var token = UUID().uuidString
    private(set) var displayID: CGDirectDisplayID?
    private(set) var spaceID: CGSSpaceID?
    private(set) var originalOrder: [String: [String]] = [:]
    private(set) var originalAssignments: [String: String] = [:]
    private(set) var originalRows: [MenuBarSectionName: [MenuBarItem]] = [:]

    var hasChanges: Bool {
        MenuBarSectionName.allCases.contains {
            rows[$0, default: []].map(\.canonicalIdentifier) != originalRows[$0, default: []].map(\.canonicalIdentifier)
        }
    }

    /// 固定当前显示器、空间、成员和顺序，之后的扫描不会覆盖草稿。
    func begin(appState: AppState) {
        guard !isEditing, !isSaving else { return }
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
            let saved = controller.sectionItemOrder[section] ?? []
            let order = LayoutEditorOrder.completingOrder(saved, withLive: members.map(\.canonicalIdentifier))
            rows[section] = order.compactMap { byID[MenuBarItemTag.canonicalPersistentIdentifier($0)] }
                .uniqued(on: \.canonicalIdentifier)
        }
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
        message = nil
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
        guard moving.allSatisfy({ !$0.isControlItem || $0.tag.matchesVisibleControlItem }),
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
            return section == .visible
                ? destination.firstIndex { !$0.isPhysicallyOrderable(experimentalSystemItemHiding: false) } ?? destination.count
                : destination.count
        }
        let groups = MenuBarItemGroupResolver.resolve(tags: destination.map(\.tag), groupSet: appState.itemGroupManager.groupSet)
        return groups.first { $0.memberIndices.contains(index) }?.memberIndices.min() ?? index
    }

    /// 将草稿合并到保存顺序中，未运行应用的记录继续保留。
    func proposedOrder() -> [String: [String]] {
        var order = originalOrder
        let destinations = Dictionary(rows.flatMap { section, items in
            items.map { ($0.canonicalIdentifier, section.rawValue) }
        }, uniquingKeysWith: { first, _ in first })
        for section in MenuBarSectionName.allCases {
            let ids = rows[section, default: []].map(\.canonicalIdentifier)
            let base = Array(order[section.rawValue, default: []].filter { identifier in
                let canonical = MenuBarItemTag.canonicalPersistentIdentifier(identifier)
                return destinations[canonical].map { $0 == section.rawValue } ?? true
            }.map(MenuBarItemTag.canonicalPersistentIdentifier).uniqued())
            // 不在当前清单中的记录保留原槽位，只改草稿中真正移动的成员。
            order[section.rawValue] = LayoutEditorOrder.mergingAchievableOrder(ids, into: base)
        }
        return order
    }
}
