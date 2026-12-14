//
//  LayoutDraftBars.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import Algorithms
import AppKit
import MenuBarModel
import SwiftUI
import ThawUI

/// 布局页的草稿编辑器，只有保存按钮才会向实际菜单栏提交更改。
struct LayoutDraftBars: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let draft = appState.layoutFeedback.draft
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                if draft.isEditing {
                    Text("Changes are kept in this draft until you save.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { draft.cancel() }
                        .disabled(draft.isSaving)
                    Button("Save") {
                        Task { await draft.save(appState: appState) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.isSaving || !draft.hasChanges)
                    if draft.isSaving { ProgressView().controlSize(.small) }
                } else {
                    Text("Start editing to change the layout.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Start Editing") { draft.begin(appState: appState) }
                        .buttonStyle(.borderedProminent)
                }
            }
            ForEach(MenuBarSectionName.allCases, id: \.self) { section in
                if section != .alwaysHidden || appState.settings.layout.enableAlwaysHiddenSection {
                    row(section)
                }
            }
            if let message = draft.message {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    /// 编辑期间读取固定快照，非编辑状态只展示当前清单。
    private func items(in section: MenuBarSectionName) -> [MenuBarItem] {
        if appState.layoutFeedback.draft.isEditing {
            return appState.layoutFeedback.draft.rows[section, default: []]
        }
        return LayoutDisplayedItems.items(
            in: section,
            appState: appState,
            runningApplications: NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        ).uniqued(on: \.canonicalIdentifier)
    }

    /// 每个区域均有末尾落点，空区域也能接收拖放。
    private func row(_ section: MenuBarSectionName) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.localizedName).font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(items(in: section), id: \.canonicalIdentifier) { item in
                        tile(item, in: section)
                    }
                    Color.clear.frame(width: 36, height: 38)
                        .contentShape(Rectangle())
                        .dropDestination(for: String.self) { payloads, _ in
                            guard payloads.count == 1, let payload = payloads.first else { return false }
                            return appState.layoutFeedback.draft.move(payload, to: section, before: nil, appState: appState)
                        }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minWidth: 300, minHeight: 54, alignment: .leading)
            }
            .menuBarItemContainer(appState: appState)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    /// 图标仅在编辑期间可拖动，落点更新草稿而不访问系统状态栏。
    @ViewBuilder
    private func tile(_ item: MenuBarItem, in section: MenuBarSectionName) -> some View {
        let content = LayoutDraftTile(item: item)
            .environment(appState)
        if appState.layoutFeedback.draft.isEditing, !appState.layoutFeedback.draft.isSaving {
            content
                .draggable(appState.layoutFeedback.draft.payload(for: item))
                .contextMenu {
                    Button("Move Left") {
                        appState.layoutFeedback.draft.moveByOnePosition(item, towardLeadingEdge: true, in: section, appState: appState)
                    }
                    Button("Move Right") {
                        appState.layoutFeedback.draft.moveByOnePosition(item, towardLeadingEdge: false, in: section, appState: appState)
                    }
                    Divider()
                    ForEach(MenuBarSectionName.allCases, id: \.self) { target in
                        if target != section, target != .alwaysHidden || appState.settings.layout.enableAlwaysHiddenSection {
                            Button(target.localizedName) {
                                appState.layoutFeedback.draft.move(appState.layoutFeedback.draft.payload(for: item), to: target, before: nil, appState: appState)
                            }
                        }
                    }
                }
                .dropDestination(for: String.self) { payloads, _ in
                    guard payloads.count == 1, let payload = payloads.first else { return false }
                    return appState.layoutFeedback.draft.move(payload, to: section, before: item.canonicalIdentifier, appState: appState)
                }
        } else {
            content
        }
    }
}

/// 保留编辑开始时的图标图片，CPU 数字和截图刷新不改变草稿中的位置。
private struct LayoutDraftTile: View {
    @Environment(AppState.self) private var appState
    let item: MenuBarItem
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed")
            }
        }
        .frame(width: image.map { min(100, max(28, $0.size.width)) } ?? 28, height: 28)
        .padding(4)
        .contentShape(Rectangle())
        .help(item.displayName + "\n" + item.tag.title)
        .accessibilityLabel(item.displayName + " " + item.tag.title)
        .task(id: item.canonicalIdentifier) {
            if let capture = appState.imageCache.image(for: item.tag) {
                image = NSImage(cgImage: capture.cgImage, size: capture.pointSize)
            } else {
                image = NSRunningApplication(processIdentifier: item.sourcePID ?? item.ownerPID)?.icon
            }
        }
    }
}
