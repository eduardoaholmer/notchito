// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Notchito contributors
// Changed in December 2026: only what the module's own pages and notices need
// is left; the island's shape, motion and resting content are Notchito's.

import AppKit
import CoreGraphics
import Foundation

enum NotchModule: String, CaseIterable, Identifiable {
    case controls, mixer, music, clipboard, captures, files, system, tools, calendar, notifications, timer, camera, downloads, scratchpad, agents, watch
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .controls: return "slider.horizontal.3"
        // A speaker reads as sound at a glance; faders beside the settings
        // gear looked like a second settings button.
        case .mixer: return "speaker.wave.2"
        case .music: return "music.note"
        case .timer: return "timer"
        case .camera: return "web.camera"
        case .downloads: return "arrow.down.circle"
        case .notifications: return "bell"
        case .calendar: return "calendar"
        case .clipboard: return "doc.on.clipboard"
        case .captures: return "camera.viewfinder"
        case .files: return "tray.full"
        case .system: return "gauge.with.dots.needle.50percent"
        // The quick panel's own mark; the grid belongs to the sections button.
        case .tools: return AppFeature.quickLauncher.symbolName
        case .scratchpad: return "note.text"
        case .agents: return "sparkles"
        case .watch: return "eye"
        }
    }

    /// Stable across ordering and languages; every destination has a direct key.
    var shortcutKey: String {
        switch self {
        case .controls: return "c"
        case .mixer: return "v"
        case .music: return "m"
        case .clipboard: return "b"
        case .captures: return "s"
        case .files: return "f"
        case .system: return "i"
        case .tools: return "t"
        case .calendar: return "a"
        case .notifications: return "n"
        case .timer: return "r"
        case .camera: return "w"
        case .downloads: return "d"
        case .scratchpad: return "p"
        case .agents: return "g"
        case .watch: return "o"
        }
    }

    func isAvailable(in defaults: UserDefaults = .standard) -> Bool {
        switch self {
        case .controls, .music: return true
        case .timer: return false
        case .camera: return AppFeature.cameraPreview.isAvailable(in: defaults)
        case .downloads: return AppFeature.notchDownloads.isAvailable(in: defaults)
        case .notifications: return AppFeature.notchNotifications.isAvailable(in: defaults)
        case .calendar: return false
        case .mixer: return AppFeature.mixer.isAvailable(in: defaults)
        case .tools: return AppFeature.quickLauncher.isAvailable(in: defaults)
        case .clipboard: return AppFeature.clipboardHistory.isAvailable(in: defaults)
        case .captures:
            return AppFeature.screenshot.isAvailable(in: defaults)
                || AppFeature.screenRecorder.isAvailable(in: defaults)
                || AppFeature.screenOCR.isAvailable(in: defaults)
                || AppFeature.colorPicker.isAvailable(in: defaults)
        case .files: return AppFeature.shelf.isAvailable(in: defaults)
        case .scratchpad: return AppFeature.scratchpad.isAvailable(in: defaults)
        case .agents: return AppFeature.notchAgents.isAvailable(in: defaults)
        case .watch: return AppFeature.notchWatch.isAvailable(in: defaults)
        case .system:
            return [.monitorCPU, .monitorGPU, .monitorMemory, .monitorNetwork,
                    .monitorDisk, .monitorPower, .connectedDevices].contains { (feature: AppFeature) in
                feature.isAvailable(in: defaults)
            }
        }
    }
}

extension NotchModule {
    func title(_ language: AppLanguage) -> String {
        switch self {
        case .timer: return FeatureStrings.notchActivities(language).timer
        case .camera: return FeatureStrings.notchActivities(language).camera
        case .notifications: return FeatureStrings.notchNotifications(language).title
        case .downloads: return FeatureStrings.notchFiles(language).downloadsTitle
        case .calendar: return FeatureStrings.notchCalendar(language).title
        case .controls: return FeatureStrings.notch(language).controls
        case .mixer: return Strings.localized(language).mixerSection
        case .music: return FeatureStrings.radialMenu(language).mediaNowPlaying
        case .clipboard: return FeatureStrings.clipboard(language).title
        case .captures: return FeatureStrings.recentCaptures(language).title
        case .files: return FeatureStrings.notch(language).files
        case .system: return FeatureStrings.notch(language).system
        case .tools: return FeatureStrings.notch(language).tools
        case .scratchpad: return FeatureStrings.scratchpad(language).pageTitle
        case .agents: return FeatureStrings.notchAgents(language).title
        case .watch: return FeatureStrings.notchWatch(language).title
        }
    }
}

/// Shared measurements of the pages the module draws in the island.
enum NotchLayout {
    static let headerHeight: CGFloat = 36
    static let rowSpacing: CGFloat = 10
    static let toolHeight: CGFloat = 72
    static let toolWidth: CGFloat = 76
    static let toolSpacing: CGFloat = 6
    /// Tools that would just miss the island's width close their gaps, down
    /// to none, before their rail scrolls.
    static let toolLeastSpacing: CGFloat = 0
    static let emptyHeight: CGFloat = 140
    /// The mixer's faders at their shortest: each track still long enough to
    /// drag between its icon and level.
    static let mixerMinimumHeight: CGFloat = 104
    // MARK: Rails
    // Items fill the rows a height allows and continue sideways. Every page
    // and the geometry that sizes it share these three functions, so the
    // window never reserves a row the page cannot draw.

    static func railCapacity(width: CGFloat, itemWidth: CGFloat, spacing: CGFloat) -> Int {
        guard width.isFinite, itemWidth > 0 else { return 1 }
        return max(1, Int(((width + spacing) / (itemWidth + spacing)).rounded(.down)))
    }

    static func railRows(count: Int, perRow: Int, rowHeight: CGFloat, spacing: CGFloat, height: CGFloat) -> Int {
        let capacity = max(1, perRow)
        let needed = max(1, (max(0, count) + capacity - 1) / capacity)
        guard rowHeight > 0 else { return 1 }
        guard height.isFinite else { return height > 0 ? needed : 1 }
        let fitting = max(1, Int(((height + spacing) / (rowHeight + spacing)).rounded(.down)))
        return min(needed, fitting)
    }

    static func railHeight(rows: Int, rowHeight: CGFloat, spacing: CGFloat) -> CGFloat {
        CGFloat(max(1, rows)) * rowHeight + CGFloat(max(0, rows - 1)) * spacing
    }

    /// The columns a rail spreads its items over. A rail whose columns all
    /// fit lays the items out in reading order, this many per row, and
    /// centers a short last row; one that scrolls fills its columns instead.
    static func railColumns(count: Int, rows: Int) -> Int {
        (max(0, count) + max(1, rows) - 1) / max(1, rows)
    }

    static func railFits(columns: Int, itemWidth: CGFloat, spacing: CGFloat, width: CGFloat) -> Bool {
        CGFloat(columns) * itemWidth + CGFloat(max(0, columns - 1)) * spacing <= width
    }

    /// The room between the columns of a rail that fits: its own spacing,
    /// or what is left where that would just miss the width, down to
    /// `least`, so the rail closes its gaps before it scrolls. Nil once
    /// the columns would not fit even then.
    static func railGap(columns: Int, itemWidth: CGFloat, spacing: CGFloat, least: CGFloat, width: CGFloat) -> CGFloat? {
        if railFits(columns: columns, itemWidth: itemWidth, spacing: spacing, width: width) { return spacing }
        guard columns > 1, railFits(columns: columns, itemWidth: itemWidth, spacing: least, width: width) else { return nil }
        return (width - CGFloat(columns) * itemWidth) / CGFloat(columns - 1)
    }

    /// A tool's title spans its cell, where a shortcut's label keeps a
    /// margin, so where the rail closes its gaps each title gives up half
    /// of the closed gap on either side: neighbouring titles stay as far
    /// apart as the rail's spacing keeps them elsewhere. Zero where the
    /// rail keeps its gaps or scrolls.
    static func toolTitleInset(count: Int, rows: Int, width: CGFloat) -> CGFloat {
        let gap = railGap(columns: railColumns(count: count, rows: rows), itemWidth: toolWidth, spacing: toolSpacing,
                          least: toolLeastSpacing, width: width)
        return max(0, toolSpacing - (gap ?? toolSpacing)) / 2
    }
}

/// How urgently the charge is shown: amber for the early warning, red when low.
enum BatteryWarning: Equatable {
    case none, early, low
}

enum NotchEvent: String, CaseIterable {
    case volume, brightness, systemNotification, keyboardLight, accessory, download, agents, microphone, watch

    var preferenceKey: String {
        switch self {
        case .microphone: return DefaultsKey.notchMicrophone
        case .watch: return DefaultsKey.notchWatchEnabled
        case .accessory: return DefaultsKey.notchAccessoriesEnabled
        case .download: return DefaultsKey.notchDownloadsEnabled
        case .agents: return DefaultsKey.notchAgentsEnabled
        case .systemNotification: return DefaultsKey.notchNotificationsEnabled
        case .keyboardLight: return DefaultsKey.notchKeyboardLight
        case .volume: return DefaultsKey.notchVolume
        case .brightness: return DefaultsKey.notchBrightness
        }
    }

    var priority: Int {
        switch self {
        case .volume, .brightness, .keyboardLight, .microphone: return 3
        case .watch: return 2
        case .systemNotification, .accessory, .agents: return 1
        case .download: return 0
        }
    }

    var duration: TimeInterval {
        switch self {
        case .volume, .brightness, .keyboardLight, .microphone: return 1.6
        case .systemNotification: return 3
        case .download, .watch: return 6
        case .agents: return 5
        case .accessory: return 4
        }
    }
}

/// Which pages and notices of the module the island shows now.
enum NotchSupport {
    static let toolColumns = 5

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool { true }

    static func modules(in defaults: UserDefaults = .standard) -> [NotchModule] {
        NotchModule.allCases.filter {
            $0.isAvailable(in: defaults)
                && ($0 != .notifications || defaults.bool(forKey: DefaultsKey.notchNotificationsEnabled))
                && ($0 != .agents || defaults.bool(forKey: DefaultsKey.notchAgentsEnabled))
                && ($0 != .watch || defaults.bool(forKey: DefaultsKey.notchWatchEnabled))
        }
    }

    static func routes(_ event: NotchEvent, in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: event.preferenceKey) else { return false }
        switch event {
        case .watch: return NotchWatchSupport.isEnabled(in: defaults)
        case .accessory: return NotchAccessorySupport.isEnabled(in: defaults)
        case .download: return AppFeature.notchDownloads.isAvailable(in: defaults)
        case .agents: return AppFeature.notchAgents.isAvailable(in: defaults)
        case .systemNotification: return NotchNotificationSupport.isEnabled(in: defaults)
        case .keyboardLight: return AppFeature.brightness.isAvailable(in: defaults)
        case .volume: return AppFeature.mixer.isAvailable(in: defaults)
        case .microphone: return AppFeature.micMute.isAvailable(in: defaults)
        case .brightness:
            return AppFeature.brightness.isAvailable(in: defaults)
                && defaults.bool(forKey: DefaultsKey.brightnessControlEnabled)
        }
    }

    static func routesQuickPanel(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: DefaultsKey.notchQuickPanel) && AppFeature.quickLauncher.isAvailable(in: defaults)
    }

    static func routesScratchpad(in defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: DefaultsKey.notchScratchpad) as? Bool ?? true)
            && AppFeature.scratchpad.isAvailable(in: defaults)
    }

    // MARK: Battery warning in the menu bar

    static let defaultLowBatteryThreshold = 10
    static let lowBatteryThresholdRange = 1...99
    static let defaultEarlyBatteryThreshold = 20
    static let earlyBatteryThresholdRange = 2...100

    /// The charge turns red at or below the chosen level once the person asks
    /// for it, and amber a little earlier when they want a first warning.
    /// Neither shows while the Mac is plugged in.
    static func batteryWarning(percent: Int?, externalConnected: Bool, tint: Bool, threshold: Int,
                               early: Bool = false, earlyThreshold: Int = defaultEarlyBatteryThreshold) -> BatteryWarning {
        guard tint, !externalConnected, let percent else { return .none }
        if percent <= min(lowBatteryThresholdRange.upperBound, max(lowBatteryThresholdRange.lowerBound, threshold)) {
            return .low
        }
        if early, percent <= min(earlyBatteryThresholdRange.upperBound,
                                 max(earlyBatteryThresholdRange.lowerBound, earlyThreshold)) { return .early }
        return .none
    }

    static func menuBarBatteryWarning(percent: Int?, externalConnected: Bool,
                                      in defaults: UserDefaults = .standard) -> BatteryWarning {
        batteryWarning(percent: percent, externalConnected: externalConnected,
                       tint: defaults.bool(forKey: DefaultsKey.notchLowBatteryTint),
                       threshold: defaults.object(forKey: DefaultsKey.notchLowBatteryThreshold) as? Int
                           ?? defaultLowBatteryThreshold,
                       early: defaults.bool(forKey: DefaultsKey.notchLowBatteryEarly),
                       earlyThreshold: defaults.object(forKey: DefaultsKey.notchLowBatteryEarlyThreshold) as? Int
                           ?? defaultEarlyBatteryThreshold)
    }

    static func volumeLevel(current: Double, direction: Int, fine: Bool) -> Double {
        guard current.isFinite else { return 0 }
        return min(1, max(0, current + Double(direction.signum()) / (fine ? 64 : 16)))
    }
}
