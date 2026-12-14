//
//  LayoutDashboardView.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import MenuBarModel
import SwiftUI
import ThawUI

/// 布局窗口以图标列表为主，选中项目时才显示详情，高级工具按需打开。
struct LayoutDashboardView: View {
    let appState: AppState
    let model: LayoutDashboardModel
    /// The bars' height as they last laid out; their rows wrap, so it follows the window's width.
    @State private var barsContentHeight: CGFloat?
    /// The window's content height, which caps the bars.
    @State private var availableHeight: CGFloat?
    @State private var warnings = LayoutWarningState()
    @State private var showsAdvancedSettings = false

    private var enabledSectionCount: Int {
        MenuBarSectionName.allCases.count { appState.menuBarManager.section(withName: $0)?.isEnabled == true }
    }

    var body: some View {
        VStack(spacing: 0) {
            if case let .elsewhere(current) = model.pin.state {
                SettingsWarningPill(
                    title: "Not the menu bar you're editing",
                    message: "\(LayoutDashboardText.elsewhere(pinned: model.pin.pinned, current: current))",
                    systemImage: "rectangle.on.rectangle.slash",
                    actionTitle: "Edit This One",
                    action: { model.retargetToCurrent() }
                )
                .padding(ThawSpacing.inset)
            }
            if appState.menuBarManager.isMenuBarHiddenBySystemUserDefaults {
                CannotArrangeLayoutView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Away from the bar it edits the window only reads, and the notice above says so.
                if model.pin.isEditable, let banner = warnings.banner(itemManager: appState.itemManager) {
                    LayoutWarningView(banner: banner, state: $warnings, itemManager: appState.itemManager)
                        .padding(ThawSpacing.inset)
                }
                editor
                LayoutRefusalNotice()
                    .padding(.horizontal, ThawSpacing.inset)
                    .padding(.bottom, ThawSpacing.base)
            }
        }
        .frame(minWidth: LayoutDashboardMetrics.windowMinSize.width, minHeight: LayoutDashboardMetrics.windowMinSize.height)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
            if availableHeight != height {
                availableHeight = height
            }
        }
        .navigationTitle("Layout")
        .navigationSubtitle(LayoutDashboardText.title(profileName: model.profileName))
        .toolbar { LayoutDashboardToolbar(model: model, isEditing: appState.layoutFeedback.draft.isEditing || appState.layoutFeedback.screenLayouts.isPreviewingOtherScreen) }
        .modifier(LayoutWarningSync(state: $warnings, itemManager: appState.itemManager))
        .environment(appState)
    }

    /// The bars across the window, as tall as their rows up to a cap; the list and the item editor take the rest.
    private var editor: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            ThawForm(readingWidth: .full) {
                LayoutBarsSection(
                    itemManager: appState.itemManager,
                    selection: model.selection,
                    isInLayoutWindow: true,
                    onBarsHeightChange: { height in
                        if barsContentHeight != height {
                            barsContentHeight = height
                        }
                    }
                )
            }
            .frame(height: LayoutDashboardMetrics.barsHeight(
                fitting: barsContentHeight,
                sections: enabledSectionCount,
                available: availableHeight
            ))
            // The bars always show the live bar, so away from the target they only show it.
            .disabled(!model.pin.isEditable)
            .opacity(model.pin.isEditable ? 1 : 0.5)
            Divider()
            HStack {
                Text("Menu Bar Items").font(.headline)
                Spacer()
                if model.selection.anchorItemID != nil {
                    Button("Close Details", systemImage: "sidebar.right") { model.selection.clear() }
                }
                Button("Advanced Settings", systemImage: "slider.horizontal.3") {
                    if model.sidePane == .item { model.sidePane = .groups }
                    showsAdvancedSettings = true
                }
                .disabled(appState.layoutFeedback.draft.isEditing || appState.layoutFeedback.screenLayouts.isPreviewingOtherScreen)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, ThawSpacing.inset)
            .padding(.vertical, ThawSpacing.base)
            HSplitView {
                LayoutItemListPane(
                    selection: model.selection,
                    query: $model.filterText,
                    scope: $model.scope,
                    isEditable: model.pin.isEditable && !appState.layoutFeedback.draft.isEditing && !appState.layoutFeedback.screenLayouts.isPreviewingOtherScreen,
                    showEditor: { model.sidePane = .item },
                    close: { NSApp.keyWindow?.performClose(nil) },
                    filterAnchor: { model.filterAnchor = $0 }
                )
                .frame(minWidth: LayoutDashboardMetrics.listMinWidth, maxWidth: .infinity)
                if model.selection.anchorItemID != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Item Details")
                            .font(.headline)
                            .padding(ThawSpacing.inset)
                        Divider()
                        LayoutItemEditor(selection: model.selection, isEditable: model.pin.isEditable && !appState.layoutFeedback.draft.isEditing && !appState.layoutFeedback.screenLayouts.isPreviewingOtherScreen)
                    }
                    .frame(minWidth: 320, idealWidth: 360, maxWidth: 420)
                }
            }
        }
        .sheet(isPresented: $showsAdvancedSettings) {
            LayoutAdvancedSettingsSheet(
                selection: model.selection,
                pane: $model.sidePane,
                isEditable: model.pin.isEditable && !appState.layoutFeedback.draft.isEditing && !appState.layoutFeedback.screenLayouts.isPreviewingOtherScreen
            )
            .environment(appState)
        }
    }
}

/// The window toolbar: what it edits, then capture and undo.
private struct LayoutDashboardToolbar: ToolbarContent {
    let model: LayoutDashboardModel
    let isEditing: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                Button("Edit the Menu Bar You're On") { model.retargetToCurrent() }
                    .disabled(model.pin.isEditable)
            } label: {
                Label(LayoutDashboardText.target(model.pin.pinned), systemImage: "scope")
                    .labelStyle(.titleAndIcon)
            }
            .help("The display and Space this window edits.")
        }
        ToolbarItem(placement: .primaryAction) {
            HiddenItemCaptureButton().disabled(isEditing)
        }
        // Capture and the history are different jobs, so each gets its own glass group.
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { model.undo.undo() }
                .help(model.undo.undoTitle)
                .disabled(isEditing || !model.pin.isEditable || !model.undo.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { model.undo.redo() }
                .help(model.undo.redoTitle)
                .disabled(isEditing || !model.pin.isEditable || !model.undo.canRedo)
        }
    }
}

/// The window's text, kept apart so tests can read it.
enum LayoutDashboardText {
    static func title(profileName: String?) -> String {
        if let profileName {
            return String(localized: "Editing \(profileName)")
        }
        return String(localized: "Editing the current layout")
    }

    /// "Desktop 13, Studio Display", or the display alone before its Space is known.
    static func target(_ target: LayoutEditTarget) -> String {
        guard let spaceName = target.spaceName else {
            return target.displayName
        }
        return String(localized: "\(spaceName), \(target.displayName)", comment: "A Space and the display it is on.")
    }

    static func elsewhere(pinned: LayoutEditTarget, current: LayoutEditTarget) -> String {
        let here = place(current, comparedWith: pinned)
        let there = place(pinned, comparedWith: current)
        return String(localized: "You're on \(here). Switch back to \(there), or edit this one instead.")
    }

    /// The Space's name when the two differ by Space, otherwise the display's.
    private static func place(_ target: LayoutEditTarget, comparedWith other: LayoutEditTarget) -> String {
        if let name = target.spaceName, target.spaceKey != other.spaceKey {
            return name
        }
        return target.displayName
    }
}
