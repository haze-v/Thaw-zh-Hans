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
    @MainActor static var current: Self? {
        NSScreen.screenWithActiveMenuBar.map { $0.hasNotch ? .notched : .unnotched }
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
    var activeApplyCount = 0
    var isApplying: Bool { activeApplyCount > 0 }

    var selected: ScreenLayoutKind { selection ?? ScreenLayoutKind.current ?? .unnotched }
    var isPreviewingOtherScreen: Bool { selected != ScreenLayoutKind.current }

    init() { reload() }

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
        guard let displayID = Bridging.getActiveMenuBarDisplayID(), let kind = ScreenLayoutKind.current else { return nil }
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
