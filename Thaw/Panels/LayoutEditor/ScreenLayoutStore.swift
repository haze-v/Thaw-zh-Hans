//
//  ScreenLayoutStore.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import MenuBarModel
import Observation

/// 根据菜单栏所在屏幕是否有刘海，选择两份独立布局。
enum ScreenLayoutKind: String, Codable, CaseIterable, Identifiable {
    case notched, unnotched
    var id: String { rawValue }
    var title: String { self == .notched ? String(localized: "With Notch") : String(localized: "Without Notch") }
    var other: Self { self == .notched ? .unnotched : .notched }
    /// 内屏使用有刘海布局，所有外接显示器均使用无刘海布局。
    static func classify(isBuiltIn: Bool) -> Self { isBuiltIn ? .notched : .unnotched }
    @MainActor static var current: Self? {
        Bridging.getActiveMenuBarDisplayID().map { classify(isBuiltIn: CGDisplayIsBuiltin($0) != 0) }
    }
}

/// 每套布局只保存成员归属和顺序，不切换主题、快捷键或其他全局设置。
struct ScreenLayout: Codable, Equatable {
    var order: [String: [String]]
    var assignments: [String: String]

    /// 清除临时指示灯，防止下一次录音生成的新标识污染持久顺序。
    @MainActor var persistent: Self {
        Self(
            order: order.mapValues { $0.filter { !LayoutDraftSession.isTransientSystemItem($0) } },
            assignments: assignments.filter { !LayoutDraftSession.isTransientSystemItem($0.key) }
        )
    }
}

/// 两套布局共用一个本地记录，写入一套时保留另一套；选择预览不会修改实际菜单栏。
@MainActor
@Observable
final class ScreenLayoutStore {
    static let defaultsKey = "ScreenShapeLayouts"
    static let changed = Notification.Name("com.stonerl.Thaw.screenShapeLayoutsChanged")
    var selection: ScreenLayoutKind?
    private(set) var layouts: [String: ScreenLayout] = [:]
    var message: String?
    var lastAppliedContext: String?
    var lastAttemptContext: String?
    var automaticApplyTask: Task<Bool, Never>?
    var pendingContext: String?
    var automaticGeneration = 0
    private(set) var activeDisplayID: CGDirectDisplayID?
    private(set) var activeKind: ScreenLayoutKind?
    private(set) var activeDisplayName = String(localized: "Unknown")
    let diagLog = DiagLog(category: "ScreenLayoutStore")
    var activeApplyCount = 0
    var isApplying: Bool { activeApplyCount > 0 }

    var selected: ScreenLayoutKind { selection ?? activeKind ?? ScreenLayoutKind.current ?? .unnotched }
    var isPreviewingOtherScreen: Bool { selected != activeKind }

    init() {
        reload()
        refreshActiveDisplay(followSelection: false)
    }

    /// 在焦点切屏时立即更新页面，并取消尚未完成的旧屏幕应用。
    func refreshActiveDisplay(followSelection: Bool) {
        guard let id = Bridging.getActiveMenuBarDisplayID() else { return }
        observeDisplay(id, isBuiltIn: CGDisplayIsBuiltin(id) != 0, name: NSScreen.screen(for: id)?.localizedName ?? String(localized: "Display"), followSelection: followSelection)
    }

    /// 屏幕改变时清除旧屏幕的成功或失败标记；显式预览保留到下一次切屏。
    func observeDisplay(_ id: CGDirectDisplayID, isBuiltIn: Bool, name: String, followSelection: Bool) {
        guard activeDisplayID != id else { return }
        automaticApplyTask?.cancel()
        activeDisplayID = id
        activeKind = ScreenLayoutKind.classify(isBuiltIn: isBuiltIn)
        activeDisplayName = name
        lastAppliedContext = nil
        lastAttemptContext = nil
        if followSelection { selection = nil }
    }

    /// 刷新另一个设置进程写入的记录，解码失败时明确提示，不覆盖坏文件。
    func reload() {
        do { layouts = try read() } catch { message = error.localizedDescription }
    }

    /// 原子替换首选项中的整份数据；从最新数据合并，避免覆盖另一份方案。
    func save(_ layout: ScreenLayout, for kind: ScreenLayoutKind, replacing previous: ScreenLayout?) throws {
        var updated = try read()
        guard updated[kind.rawValue] == previous else { throw SaveError.conflict }
        updated[kind.rawValue] = layout.persistent
        let data = try JSONEncoder().encode(updated)
        Defaults.store.set(data, forKey: Self.defaultsKey)
        Defaults.store.synchronize()
        layouts = updated
        lastAppliedContext = nil
        lastAttemptContext = nil
        message = nil
        if Defaults.store === UserDefaults.standard {
            DistributedNotificationCenter.default().postNotificationName(Self.changed, object: nil)
        }
    }

    /// 尚未保存过的类型返回 nil，由编辑器显示当前布局作为起点。
    func layout(for kind: ScreenLayoutKind) -> ScreenLayout? { layouts[kind.rawValue] }

    /// 保存时拒绝覆盖编辑期间被其他窗口更新的那一份布局。
    private enum SaveError: LocalizedError {
        case conflict
        var errorDescription: String? { String(localized: "This screen layout changed in another window. Cancel and start editing again.") }
    }

    /// 与实际显示器和桌面绑定，避免切回同一类屏幕时误用另一个桌面的已应用标记。
    static var currentContext: String? {
        guard let displayID = Bridging.getActiveMenuBarDisplayID() else { return nil }
        let kind = ScreenLayoutKind.classify(isBuiltIn: CGDisplayIsBuiltin(displayID) != 0)
        return "\(displayID):\(Bridging.getActiveSpaceID()):\(kind.rawValue)"
    }

    private func read() throws -> [String: ScreenLayout] {
        Defaults.store.synchronize()
        guard let data = Defaults.store.data(forKey: Self.defaultsKey) else { return [:] }
        return try JSONDecoder().decode([String: ScreenLayout].self, from: data)
    }

    /// 根据保存记录投影图标；未运行应用的记录保留在存储中，不生成假的图标。
    static func rows(for layout: ScreenLayout, items: [MenuBarItem]) -> [MenuBarSectionName: [MenuBarItem]] {
        var rows: [MenuBarSectionName: [MenuBarItem]] = [:]
        var seen = Set<String>()
        let items = items.filter { seen.insert($0.canonicalIdentifier).inserted }
        for section in MenuBarSectionName.allCases {
            let members = items.filter {
                let assigned = layout.assignments[$0.canonicalIdentifier] ?? ($0.canBeHidden ? MenuBarSectionName.hidden.rawValue : MenuBarSectionName.visible.rawValue)
                return assigned == section.rawValue
            }
            let byID = Dictionary(members.map { ($0.canonicalIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
            rows[section] = LayoutEditorOrder.completingOrder(layout.order[section.rawValue, default: []], withLive: members.map(\.canonicalIdentifier))
                .compactMap { byID[MenuBarItemTag.canonicalPersistentIdentifier($0)] }
        }
        return rows
    }
}
