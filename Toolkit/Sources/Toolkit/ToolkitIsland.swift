// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import AppKit
import SwiftUI

/// The module's pages that live in the island.
public enum ToolkitPage: String, CaseIterable, Identifiable, Sendable {
    case notifications, downloads, notes, agents, captures, tools, mixer, watch, lyrics, queue

    public var id: String { rawValue }

    init?(module: NotchModule) {
        switch module {
        case .notifications: self = .notifications
        case .downloads: self = .downloads
        case .scratchpad: self = .notes
        case .agents: self = .agents
        case .captures: self = .captures
        case .tools: self = .tools
        case .mixer: self = .mixer
        case .watch: self = .watch
        case .controls, .music, .clipboard, .files, .system, .calendar, .timer, .camera: return nil
        }
    }

    var module: NotchModule {
        switch self {
        case .notifications: return .notifications
        case .downloads: return .downloads
        case .notes: return .scratchpad
        case .agents: return .agents
        case .captures: return .captures
        case .tools: return .tools
        case .mixer: return .mixer
        case .watch: return .watch
        case .lyrics, .queue: return .music
        }
    }

    /// Whether the feature behind the page is on.
    public var isAvailable: Bool {
        switch self {
        case .lyrics: return NotchLyricsSupport.isEnabled()
        case .queue: return AppFeature.notchQueue.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.notchQueueEnabled)
        default: return NotchSupport.modules().contains(module)
        }
    }

    /// The page's name in the language the person chose.
    public var title: String {
        let language = L10n.shared.language
        switch self {
        case .lyrics: return FeatureStrings.notchMusicExtras(language).lyrics
        case .queue: return FeatureStrings.notchMusicExtras(language).queue
        default: return module.title(language)
        }
    }

    public var symbol: String {
        switch self {
        case .lyrics: return "quote.bubble"
        case .queue: return "list.bullet"
        default: return module.symbol
        }
    }
}

/// Something that just happened, for the closed island to show for a while.
public struct ToolkitNotice: Equatable {
    public let title: String
    public let detail: String
    public let symbol: String
    /// A volume, brightness or battery reading from 0 to 1.
    public let level: Double?
    public let duration: TimeInterval
    /// A notice only replaces one that matters as much or less.
    public let priority: Int
    /// The icon of the app a message came from.
    public let icon: NSImage?
    private let notice: NotchNotice

    init(_ notice: NotchNotice) {
        self.notice = notice
        let app = notice.notification?.app ?? ""
        title = notice.title.isEmpty ? app : notice.title
        detail = notice.detail
        symbol = notice.symbol
        level = notice.level
        duration = notice.event.duration
        priority = notice.event.priority
        icon = notice.notification.flatMap { NotchNotificationService.shared.icon(for: $0.app) }
    }

    /// What a click on the notice does.
    public func activate() { NotchService.shared.activate(notice) }

    public static func == (left: ToolkitNotice, right: ToolkitNotice) -> Bool { left.notice == right.notice }
}

public extension ToolkitHost {
    /// Opens the island, on a page of the module when one is given.
    static var openIsland: (ToolkitPage?) -> Void = { _ in }
    static var closeIsland: () -> Void = {}
    /// Shows a notice in the closed island; false when it cannot.
    static var showNotice: (ToolkitNotice) -> Bool = { _ in false }
    /// Whether the island already shows Claude by itself.
    static var showsClaude: () -> Bool = { false }
    /// The island's window, so panels opened from it stay above it.
    static var islandWindow: () -> NSWindow? = { nil }
}

public extension Toolkit {
    /// Told whenever the island opens, closes or changes page.
    static func islandChanged(isOpen: Bool, page: ToolkitPage?) {
        NotchService.shared.islandChanged(expanded: isOpen, page: page?.module)
    }
}
