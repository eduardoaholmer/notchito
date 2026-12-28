// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import AppKit
import SwiftUI

/// A command the app adds to the menu bar icon's menu.
public struct ToolkitMenuAction {
    let title: String
    let key: String
    let perform: () -> Void

    public init(title: String, key: String = "", perform: @escaping () -> Void) {
        self.title = title
        self.key = key
        self.perform = perform
    }
}

/// What the module asks of the app around it.
public enum ToolkitHost {
    /// Commands listed in the menu bar icon's menu.
    public static var menuActions: () -> [ToolkitMenuAction] = { [] }
    /// Whether the app wants its icon in the menu bar.
    public static var showsMenuBarIcon: () -> Bool = { true }
    /// Told when a tool is switched on or off.
    public static var toolsChanged: () -> Void = {}
}

/// Parts of the Mac only one engine at a time may hold. While the module's
/// tool is on, the app's own counterpart must let go.
public enum ToolkitEngine {
    case appVolumes, keepAwake, microphone
}

/// The way in from the app: Vorssaint's tools, adapted to run inside Notchito.
public enum Toolkit {
    private static var configuredKeys: Set<String> = []

    /// First thing in `main`, before the app object exists. A second copy of
    /// the program started only to guard an input setting ends here.
    public static func prepare() {
        if let command = SettingsBackupSupport.command(in: CommandLine.arguments) {
            SettingsBackup.runCommandAndExit(command)
        }
        SuperKeyMappingGuard.runIfRequestedAndExit()
        Defaults.register()
        configuredKeys = SettingsBackup.applyConfigFileAtLaunch()
        MouseAccelerationGuard.runIfRequestedAndExit()
        MouseAccelerationService.recoverPendingAtLaunch()
    }

    /// Once the app has launched. Only the features that are on are loaded.
    public static func start() {
        AppDelegate.start(configuredFeatureKeys: configuredKeys)
    }

    public static func shouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppDelegate.current?.applicationShouldTerminate(sender) ?? .terminateNow
    }

    /// Hands every input, sound and display setting back to macOS.
    public static func stop() {
        AppDelegate.current?.applicationWillTerminate(
            Notification(name: NSApplication.willTerminateNotification))
    }

    public static func runs(_ engine: ToolkitEngine) -> Bool {
        switch engine {
        case .appVolumes: return AppFeature.mixer.isAvailable
        case .keepAwake: return AppFeature.keepAwake.isAvailable
        case .microphone: return AppFeature.micMute.isAvailable
        }
    }

    /// The switches the app shows too, for when the module's tool is the one in charge.
    public static var isKeepingAwake: Bool { AppFeature.keepAwake.isAvailable && KeepAwakeManager.shared.isActive }
    public static func toggleKeepAwake() { KeepAwakeManager.shared.toggle() }
    public static var isMicrophoneMuted: Bool { AppFeature.micMute.isAvailable && MicMuteService.shared.isMuted }
    public static func toggleMicrophone() { MicMuteService.shared.toggle() }

    /// After `ToolkitHost.showsMenuBarIcon` changes its answer.
    public static func refreshMenuBarIcon() {
        AppDelegate.current?.refreshMenuBarIcon()
    }

    /// Requests from the "New File" menu of the Finder extension.
    public static func open(_ urls: [URL]) {
        FinderNewFileService.handleOpenURLs(urls)
    }

    public static func openSettings() {
        AppDelegate.current?.openSettingsWindow()
    }
}

final class ToolkitMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(_ action: ToolkitMenuAction) {
        perform = action.perform
        super.init(title: action.title, action: #selector(run), keyEquivalent: action.key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Not used") }

    @objc private func run() { perform() }
}
