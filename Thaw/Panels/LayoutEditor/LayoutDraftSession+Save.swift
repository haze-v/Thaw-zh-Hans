//
//  LayoutDraftSession+Save.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Algorithms
import AppKit
import MenuBarModel

extension LayoutDraftSession {
    /// 保存时一次提交成员和顺序，核对实际位置后再写入本地备份；失败时恢复原来的保存记录。
    func save(appState: AppState) async {
        guard isEditing, !isSaving, hasChanges else { return }
        if saveForOtherScreen(appState: appState) { return }
        do { try validateTarget(appState: appState) } catch {
            message = error.localizedDescription
            return
        }
        let currentAssignments = appState.menuBarManager.sectionController.sectionAssignment.mapValues(\.rawValue)
        let bounds = displayID.map(CGDisplayBounds) ?? .zero
        let visibleIDs = Set(originalRows[.visible, default: []].filter {
            $0.isOnScreen && $0.bounds.width > 0 && bounds.intersects($0.bounds) && !$0.tag.isTransientIndicator
        }.map(\.canonicalIdentifier))
        isSaving = true
        defer { isSaving = false }
        let order = proposedOrder()
        let assignments = proposedLayout().assignments
        let previousOrder = appState.itemManager.savedSectionOrder
        let previousAssignments = currentAssignments
        var applied = false
        do {
            try await validateInventory(visibleIDs: visibleIDs)
            try validateTarget(appState: appState)
            applied = true
            let accepted = await Self.apply(layout: ScreenLayout(order: order, assignments: assignments), appState: appState)
            guard accepted, !Task.isCancelled else { throw DraftSaveError.notApplied }
            guard await verifies(order: order, appState: appState) else { throw DraftSaveError.notApplied }
            if let layoutKind {
                try appState.layoutFeedback.screenLayouts.save(ScreenLayout(order: order, assignments: assignments), for: layoutKind, replacing: originalScreenLayout)
                appState.layoutFeedback.screenLayouts.lastAppliedContext = ScreenLayoutStore.currentContext
            } else {
                try persist(order: order, assignments: assignments)
            }
            appState.itemManager.persistSavedSectionOrder()
            cancelAfterSave()
            message = String(localized: "Layout saved locally.")
        } catch {
            if applied {
                let sameTarget = displayID == Bridging.getActiveMenuBarDisplayID() && spaceID == Bridging.getActiveSpaceID()
                var restored = false
                if sameTarget {
                    restored = await restore(order: previousOrder, assignments: previousAssignments, appState: appState)
                }
                message = restored
                    ? String(localized: "The layout could not be applied completely. The previous saved layout was restored; your draft is still available.")
                    : String(localized: "The layout and its rollback could not be verified. Your draft is still available; check the menu bar before trying again.")
            } else {
                message = error.localizedDescription
            }
        }
    }

    /// 隐藏项可只有系统位置记录，但短读不能遗漏编辑开始时的可见项。
    private func validateInventory(visibleIDs: Set<String>) async throws {
        guard let fresh = await MenuBarItem.getFreshMenuBarItemsForMove() else { throw DraftSaveError.inventoryUnavailable }
        guard visibleIDs.isSubset(of: Set(fresh.map(\.canonicalIdentifier))),
              displayID == Bridging.getActiveMenuBarDisplayID(), spaceID == Bridging.getActiveSpaceID()
        else { throw DraftSaveError.itemsChanged }
    }

    /// 编辑期间的显示器、空间或已保存布局发生变化时，保留草稿并停止提交。
    private func validateTarget(appState: AppState) throws {
        guard displayID == Bridging.getActiveMenuBarDisplayID(), spaceID == Bridging.getActiveSpaceID() else {
            throw DraftSaveError.targetChanged
        }
        let controller = appState.menuBarManager.sectionController
        guard controller.isOperational else { throw DraftSaveError.notReady }
        guard controller.sectionAssignment.mapValues(\.rawValue) == originalAssignments,
              appState.itemManager.savedSectionOrder == originalOrder
        else { throw DraftSaveError.conflict }
    }

    /// 只备份核对成功的布局，原子写入不会留下半份 JSON 文件。
    private func persist(order: [String: [String]], assignments: [String: String]) throws {
        let record = SavedDraft(displayID: displayID, spaceID: spaceID, assignments: assignments, order: order)
        let directory = URL.applicationSupportDirectory.appending(path: "Thaw/Layout", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(record)
        try data.write(to: directory.appendingPathComponent("SavedLayout.json"), options: .atomic)
    }

    /// 使用现有的整份布局应用入口，防止逐个拖放触发后台顺序修复。
    static func apply(layout: ScreenLayout, appState: AppState) async -> Bool {
        await ExplicitLayoutEdit.$isActive.withValue(true) {
            let manager = appState.itemManager
            guard await manager.applyProfileLayout(
                pinnedHidden: appState.itemManager.pinnedHiddenBundleIDs,
                pinnedAlwaysHidden: appState.itemManager.pinnedAlwaysHiddenBundleIDs,
                sectionOrder: layout.order,
                itemSectionMap: layout.assignments,
                itemOrder: layout.order
            ) else { return false }
            guard !Task.isCancelled else { return false }
            // 手动模式拒绝方案自动重排，保存草稿还需以用户编辑的身份提交实际顺序。
            guard let hold = await manager.repairs.enterForUserEdit() else { return false }
            defer { manager.repairs.leave(hold) }
            await manager.applySectionItemOrder(
                sections: [.visible],
                controller: appState.menuBarManager.sectionController,
                visibleOrderOverride: layout.order[MenuBarSectionName.visible.rawValue],
                reason: .userReorder,
                permit: StoreWritePermit(hold)
            )
            return true
        }
    }

    /// 回滚同样需要核对实际顺序，不能把已派发当作恢复成功。
    private func restore(order: [String: [String]], assignments: [String: String], appState: AppState) async -> Bool {
        guard await Self.apply(layout: ScreenLayout(order: order, assignments: assignments), appState: appState) else { return false }
        return await verifies(order: order, appState: appState, checkDraftAssignments: false)
    }

    /// 等待系统重排完成，验证期间不再次发出位置写入。
    private func verifies(order: [String: [String]], appState: AppState, checkDraftAssignments: Bool = true) async -> Bool {
        for _ in 0 ..< 6 {
            guard !Task.isCancelled, displayID == Bridging.getActiveMenuBarDisplayID(),
                  spaceID == Bridging.getActiveSpaceID()
            else { return false }
            if let items = await MenuBarItem.getFreshMenuBarItemsForMove(),
               !checkDraftAssignments || assignmentsMatch(appState: appState),
               Self.visibleOrderMatches(order[MenuBarSectionName.visible.rawValue, default: []], items: items, displayID: displayID),
               appState.itemManager.liveOrderConfirmed(
                   order[MenuBarSectionName.visible.rawValue, default: []],
                   section: .visible,
                   controller: appState.menuBarManager.sectionController,
                   items: items
               )
            {
                await appState.itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
                return true
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return false }
        }
        return false
    }

    /// 检查分区成员，不把“已派发应用请求”当作成员实际变更成功。
    private func assignmentsMatch(appState: AppState) -> Bool {
        let controller = appState.menuBarManager.sectionController
        return rows.allSatisfy { section, items in
            items.allSatisfy { $0.tag.isTransientIndicator || controller.authoredSection(for: $0.canonicalIdentifier) == section }
        }
    }

    /// 按当前屏幕的实际坐标逐项比较，固定锚点也参与，避免不可达的移动被误判为成功。
    static func visibleOrderMatches(_ desired: [String], items: [MenuBarItem], displayID: CGDirectDisplayID?) -> Bool {
        guard let displayID else { return false }
        let wanted = desired.map(MenuBarItemTag.canonicalPersistentIdentifier).filter { !Self.isTransientSystemItem($0) }
        let included = Set(wanted)
        let bounds = CGDisplayBounds(displayID)
        let actual = Array(MenuBarItem.sortByLeadingEdge(items.filter {
            $0.isOnScreen && $0.bounds.width > 0 && bounds.intersects($0.bounds) && included.contains($0.canonicalIdentifier)
        }).map(\.canonicalIdentifier).uniqued())
        return Array(wanted.filter(Set(actual).contains).uniqued()) == actual
    }

    /// 只在核对和本地写入完成后退出编辑，失败时继续保留草稿。
    private func cancelAfterSave() {
        isSaving = false
        cancel()
    }

    private struct SavedDraft: Codable {
        let displayID: CGDirectDisplayID?
        let spaceID: CGSSpaceID?
        let assignments: [String: String]
        let order: [String: [String]]
    }

    private enum DraftSaveError: LocalizedError {
        case inventoryUnavailable, itemsChanged, notApplied, targetChanged, notReady, conflict
        var errorDescription: String? {
            switch self {
            case .targetChanged:
                String(localized: "Return to the display and Space where you started editing before saving.")
            case .notReady:
                String(localized: "The menu bar is not ready. Your draft has been kept.")
            case .conflict:
                String(localized: "The saved layout changed while you were editing. Cancel and start again.")
            case .inventoryUnavailable:
                String(localized: "The menu bar could not be read. Your draft has been kept.")
            case .itemsChanged:
                String(localized: "An item quit or changed while you were editing. Cancel and start again.")
            case .notApplied:
                String(localized: "The system did not apply the requested layout.")
            }
        }
    }
}
