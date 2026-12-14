//
//  LayoutAdvancedSettingsSheet.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import SwiftUI
import ThawUI

/// 高级工具独立显示，避免未使用的分组和空详情长期占据布局窗口。
struct LayoutAdvancedSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let selection: LayoutSelectionModel
    @Binding var pane: LayoutDashboardSidePane.Pane
    let isEditable: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Advanced Settings", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(ThawSpacing.inset)
            Divider()
            LayoutDashboardSidePane(selection: selection, pane: $pane, isEditable: isEditable, includesItem: false)
        }
        .frame(width: 560, height: 440)
    }
}
