//
//  HIDEventManager+Overflow.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import AppKit
import ThawAXProvider

extension HIDEventManager {
    /// 将 macOS 溢出箭头的普通点击交给 Thaw 浮动栏。
    func handleOverflowActivation(_ event: CGEvent) -> CGEvent? {
        if event.type == .leftMouseUp {
            guard ownsOverflowMouseUp else { return event }
            ownsOverflowMouseUp = false
            return nil
        }
        ownsOverflowMouseUp = false
        guard isEnabled, let appState, !NotificationCenterEventReplay.isReplay(event),
              event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]),
              let screen = NSScreen.screenWithMouseOrMain,
              MenuBarItemAXProvider.nativeOverflowControlBounds(on: screen.displayID).contains(where: { $0.contains(event.location) }),
              let section = appState.menuBarManager.section(withName: .hidden), section.isEnabled
        else { return event }

        ownsOverflowMouseUp = true
        cancelPendingMenuBarClick()
        cancelSmartRehide()
        if appState.menuBarManager.thawBarPanelIfCreated?.currentSection == .hidden {
            section.hide()
        } else {
            if !section.isHidden { section.hide() }
            section.show(on: screen, forcingThawBar: true)
        }
        return nil
    }
}
