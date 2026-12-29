// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import AppKit
import ApplicationServices

/// The window layouts, for the parts of the app that offer them outside of the module.
public extension Toolkit {
    static var canMoveWindows: Bool { AXIsProcessTrusted() }

    /// Shows the system's own request, which leads to the settings.
    static func askToMoveWindows() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// Moves the window in front. The name is one of the module's layouts.
    static func moveFrontWindow(_ layout: String) {
        guard let action = WindowLayoutAction(rawValue: layout) else { return }
        WindowLayoutService.shared.apply(action)
    }
}
