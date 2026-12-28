// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import AppKit
import SwiftUI

public extension ToolkitHost {
    /// The name of the app's own command that already uses a combination.
    static var shortcutOwner: (_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags) -> String? = { _, _ in nil }
}

public extension Toolkit {
    /// The name of the module's command that already uses a combination.
    static func shortcutOwner(keyCode: Int, modifiers: NSEvent.ModifierFlags) -> String? {
        let shortcut = GlobalShortcut(keyCode: Int64(keyCode), modifiers: GlobalShortcutModifiers(eventFlags: modifiers))
        if let role = GlobalShortcutRole.conflict(for: shortcut, excluding: nil) { return role.title(L10n.shared.s) }
        guard AppFeature.windowLayout.isAvailable else { return nil }
        return WindowLayoutService.shared.shortcutConflictTitle(shortcut)
    }

    /// The keys an open page answers to by itself; true when it took the key.
    static func handleIslandKey(_ event: NSEvent) -> Bool { NotchService.shared.handleScratchpadKey(event) }
}

extension GlobalShortcut {
    var hostOwner: String? { ToolkitHost.shortcutOwner(Int(keyCode), modifiers.eventFlags) }
}

private extension GlobalShortcutModifiers {
    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }
}

/// Every global shortcut of the tools that are on, for the app's own
/// shortcuts screen.
public struct ToolkitShortcutsView: View {
    public init() {}
    public var body: some View { ShortcutsSettings() }
}
