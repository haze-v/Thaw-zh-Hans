//
//  ScreenLayoutStore+Applying.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import MenuBarModel

extension ScreenLayoutStore {
    /// 每次切屏只提交最新目标，旧屏幕任务可取消，失败标记不冒充应用成功。
    func applyForCurrentScreen(appState: AppState) async -> Bool {
        refreshActiveDisplay(followSelection: !appState.layoutFeedback.draft.isEditing)
        guard let displayID = activeDisplayID, let kind = activeKind,
              Self.allowsAutomaticSwitch(
                  isEditing: appState.layoutFeedback.draft.isEditing,
                  focusFilterActive: appState.profileManager.focusFilterActive,
                  profiles: ProfilesFeature.isOnInDefaults ? appState.profileManager.profiles : [],
                  space: SpaceInfo.activeSpace().persistentKey,
                  display: Bridging.getActiveMenuBarDisplayUUID()
              )
        else { return false }
        let context = "\(displayID):\(Bridging.getActiveSpaceID()):\(kind.rawValue)"
        reload()
        guard let layout = layout(for: kind) else { return false }
        if pendingContext == context, let task = automaticApplyTask {
            if !task.isCancelled { return await task.value }
            lastAttemptContext = nil
        }
        guard lastAppliedContext != context, lastAttemptContext != context else { return true }
        automaticApplyTask?.cancel()
        automaticGeneration += 1
        let generation = automaticGeneration
        lastAttemptContext = context
        pendingContext = context
        let task = Task { [weak self] in
            guard let self else { return false }
            return await apply(layout, context: context, displayID: displayID, kind: kind, appState: appState)
        }
        automaticApplyTask = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if automaticGeneration == generation {
            automaticApplyTask = nil
            pendingContext = nil
        }
        return result
    }

    /// 核对实际屏幕、成员和顺序后才记录成功；核对失败保留错误，不循环移动图标。
    private func apply(_ layout: ScreenLayout, context: String, displayID: CGDirectDisplayID, kind: ScreenLayoutKind, appState: AppState) async -> Bool {
        guard !Task.isCancelled, Self.currentContext == context else { return false }
        activeApplyCount += 1
        defer { activeApplyCount -= 1 }
        message = nil
        diagLog.info("Applying screen layout: display=\(displayID), kind=\(kind.rawValue), context=\(context)")
        let accepted = await LayoutDraftSession.apply(layout: layout, appState: appState)
        guard !Task.isCancelled, Self.currentContext == context else { return false }
        let items = await MenuBarItem.getFreshMenuBarItemsForMove()
        let confirmed = accepted && items.map {
            appState.itemManager.liveOrderConfirmed(layout.order[MenuBarSectionName.visible.rawValue, default: []], section: .visible, controller: appState.menuBarManager.sectionController, items: $0) &&
                $0.allSatisfy { item in
                    guard let expected = layout.assignments[item.canonicalIdentifier] else { return true }
                    return appState.menuBarManager.sectionController.authoredSection(for: item.canonicalIdentifier).rawValue == expected
                } && LayoutDraftSession.visibleOrderMatches(layout.order[MenuBarSectionName.visible.rawValue, default: []], items: $0, displayID: displayID)
        } == true
        let observed = items?.filter {
            $0.isOnScreen && CGDisplayBounds(displayID).intersects($0.bounds) &&
                layout.assignments[$0.canonicalIdentifier] == MenuBarSectionName.visible.rawValue
        }.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.canonicalIdentifier) ?? []
        diagLog.info("Screen layout order: display=\(displayID), expected=\(layout.order[MenuBarSectionName.visible.rawValue, default: []]), observed=\(observed)")
        diagLog.info("Screen layout verification: display=\(displayID), kind=\(kind.rawValue), accepted=\(accepted), confirmed=\(confirmed)")
        if confirmed {
            lastAppliedContext = context
            await appState.itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
        } else {
            message = String(localized: "The screen layout could not be verified. Open Layout to review it before saving.")
        }
        return true
    }

    /// 显式绑定和未完成草稿优先，屏幕类型布局作为没有专门绑定时的默认方案。
    static func allowsAutomaticSwitch(isEditing: Bool, focusFilterActive: Bool, profiles: [ProfileMetadata], space: String?, display: String?) -> Bool {
        guard !isEditing, !focusFilterActive else { return false }
        return !profiles.contains {
            ($0.associatedSpaceKey != nil && $0.associatedSpaceKey == space) ||
                ($0.associatedDisplayUUID != nil && $0.associatedDisplayUUID == display)
        }
    }
}
