//
//  LayoutBarsSection.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import SwiftUI
import ThawUI

struct LayoutBarsSection: View {
    @Environment(AppState.self) private var appState
    let itemManager: MenuBarItemManager
    /// The Layout window's selection, shared with its item list.
    var selection: LayoutSelectionModel?
    /// In the Layout window: a one-line hint, without the controls its toolbar already has, and bars that wrap.
    var isInLayoutWindow = false
    /// Told the bars' height as it changes, so the Layout window can fit its pane to them.
    var onBarsHeightChange: ((CGFloat) -> Void)?

    var body: some View {
        // A header avoids row clipping 20pt below the card's top edge; no rows means no card obscuring the first bar.
        Section { /* No rows: the bars are the header. */ } header: {
            LayoutDraftBars()
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { onBarsHeightChange?($0) }
                .textCase(nil)
                .font(nil)
                .foregroundStyle(.primary)
                // Grouped Form rows stop growing at a fixed width; match the cards in Settings and fill the Layout window, but never set the Form's minimum.
                .containerRelativeFrame(.horizontal) { width, _ in FormCardWidth.inColumn(width, capped: !isInLayoutWindow) }.frame(minWidth: 0, maxWidth: .infinity)
        } footer: {
            if appState.layoutFeedback.draft.isEditing {
                Text("Drag icons in the draft, then save or cancel.")
                    .font(ThawType.footnote)
                    .foregroundStyle(ThawInk.supporting)
            } else if isInLayoutWindow {
                // The window's toolbar has Capture and the notice; one line keeps the bars close to the list.
                Text("Start editing to change the layout.")
                    .font(ThawType.footnote)
                    .foregroundStyle(ThawInk.supporting)
                    .help(Self.dragHint)
                    // The same width as the bars, which the form would otherwise centre at its row width.
                    .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in FormCardWidth.inColumn(width, capped: !isInLayoutWindow) }
            } else {
                HiddenItemCaptureFooter(text: Text(Self.dragHint), searchAnchor: "layout.captureHiddenItems") {
                    if showsPopOutButton {
                        popOutButton
                    }
                }
                .disabled(appState.layoutFeedback.draft.isEditing || appState.layoutFeedback.screenLayouts.isPreviewingOtherScreen)
            }
        }

        if !isInLayoutWindow {
            LayoutRefusalNotice()
        }
    }

    private static let dragHint: LocalizedStringKey = "Start editing, drag icons between sections, then save or cancel."

    /// Not inside the pop-out itself.
    private var showsPopOutButton: Bool {
        !appState.navigationState.isLayoutEditorPresented
    }

    private var popOutButton: some View {
        Button {
            guard let screen = MenuBarLayoutEditorPanel.defaultScreen else { return }
            appState.menuBarManager.layoutEditorPanel.showWindow(on: screen)
        } label: {
            Label("Pop Out Editor", systemImage: "rectangle.portrait.and.arrow.right")
        }
        .buttonStyle(.settingsGlass)
        .help("Opens Layout in a window that stays on this menu bar while you work.")
    }
}
