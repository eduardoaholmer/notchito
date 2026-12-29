//
//  IslandPage.swift
//  boringNotch
//
//  What each page of the open island is called, how large it is and which keys open it.
//

import Defaults
import KeyboardShortcuts
import SwiftUI
import Toolkit

extension NotchViews {
    /// The page's counterpart in the Toolkit module, for the pages that come from there.
    var toolkitPage: ToolkitPage? {
        switch self {
        case .lyrics: return .lyrics
        case .queue: return .queue
        case .notes: return .notes
        case .agents: return .agents
        case .notifications: return .notifications
        case .downloads: return .downloads
        case .captures: return .captures
        case .tools: return .tools
        case .utilities: return .utilities
        case .controls: return .controls
        case .watch: return .watch
        case .home, .shelf, .clipboard, .claude, .timer, .system, .sound, .sections,
             .dashboard, .calendar, .tasks, .weather, .screenTime, .health, .translation, .code: return nil
        }
    }

    init?(_ page: ToolkitPage) {
        if page == .mixer {
            self = .sound
        } else if let match = Self.allCases.first(where: { $0.toolkitPage == page }) {
            self = match
        } else {
            return nil
        }
    }

    /// The pages the grid offers now: a tool that is off has no page.
    static var available: [NotchViews] { allCases.filter { $0 != .sections && $0.isAvailable } }

    var isAvailable: Bool {
        switch self {
        case .claude: return Defaults[.claudeIntegration]
        case .shelf: return Defaults[.boringShelf]
        default: return toolkitPage?.isAvailable ?? true
        }
    }

    var title: String {
        switch self {
        case .home: return String(localized: "Music")
        case .dashboard: return String(localized: "Overview")
        case .calendar: return String(localized: "Agenda")
        case .tasks: return String(localized: "Tasks")
        case .weather: return String(localized: "Weather")
        case .screenTime: return String(localized: "Screen Time")
        case .health: return String(localized: "Wellbeing")
        case .translation: return String(localized: "Translation")
        case .code: return String(localized: "Code")
        case .shelf: return String(localized: "Shelf")
        case .claude: return String(localized: "Claude")
        case .clipboard: return String(localized: "Clipboard")
        case .timer: return String(localized: "Timer")
        case .system: return String(localized: "System")
        case .sound: return String(localized: "Sound")
        case .sections: return String(localized: "Sections")
        case .notes: return String(localized: "Notes")
        case .captures: return String(localized: "Captures")
        default: return toolkitPage?.title ?? ""
        }
    }

    var symbol: String {
        switch self {
        case .home: return "music.note"
        case .dashboard: return "house.fill"
        case .calendar: return "calendar"
        case .tasks: return "checklist"
        case .weather: return "cloud.sun.fill"
        case .screenTime: return "hourglass"
        case .health: return "heart.fill"
        case .translation: return "translate"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .shelf: return "tray.fill"
        case .claude: return "asterisk"
        case .clipboard: return "doc.on.clipboard"
        case .timer: return "timer"
        case .system: return "gauge.with.dots.needle.50percent"
        case .sound: return "slider.vertical.3"
        case .sections: return "square.grid.2x2"
        default: return toolkitPage?.symbol ?? "square"
        }
    }

    /// Opens the page from the grid.
    var letter: Character {
        switch self {
        case .home: return "m"
        case .dashboard: return "h"
        case .calendar: return "a"
        case .tasks: return "e"
        case .weather: return "w"
        case .screenTime: return "x"
        case .health: return "z"
        case .translation: return "y"
        case .code: return "j"
        case .lyrics: return "l"
        case .queue: return "q"
        case .shelf: return "f"
        case .clipboard: return "b"
        case .notes: return "p"
        case .claude: return "c"
        case .agents: return "g"
        case .notifications: return "n"
        case .downloads: return "d"
        case .captures: return "s"
        case .tools: return "t"
        case .utilities: return "u"
        case .controls: return "k"
        case .timer: return "r"
        case .system: return "i"
        case .sound: return "v"
        case .watch: return "o"
        // The grid does not list itself.
        case .sections: return " "
        }
    }

    /// Opens the page from any app. Only the music and the grid come with a combination.
    var shortcut: KeyboardShortcuts.Name {
        switch self {
        case .home: return .openMusicPage
        case .sections: return .openSections
        default: return KeyboardShortcuts.Name("openPage-\(rawValue)")
        }
    }

    /// Pages that also have a smaller size, which a button in the header changes.
    var hasCompactSize: Bool {
        switch self {
        case .dashboard, .calendar, .weather, .screenTime, .health: return true
        default: return false
        }
    }

    /// The size of the open island on this page.
    func size(isCameraExpanded: Bool) -> CGSize {
        let isCompact = hasCompactSize && Defaults[.compactPages].contains(rawValue)
        switch self {
        case .dashboard: return CGSize(width: 680, height: isCompact ? 200 : 330)
        case .calendar: return CGSize(width: 680, height: isCompact ? 215 : 350)
        case .tasks: return CGSize(width: 620, height: 340)
        case .weather: return CGSize(width: 660, height: isCompact ? 220 : 330)
        case .screenTime: return CGSize(width: 660, height: isCompact ? 215 : 300)
        case .health: return CGSize(width: 660, height: isCompact ? 225 : 260)
        case .translation: return CGSize(width: 660, height: 280)
        case .code: return CGSize(width: 680, height: 320)
        case .home:
            let calendar: CGFloat = Defaults[.showCalendar] ? 160 : 0
            let camera: CGFloat = isCameraExpanded && Defaults[.showMirror] ? 130 : 0
            return CGSize(width: min(740, 580 + calendar + camera), height: 190)
        case .shelf: return openNotchSize
        case .timer: return CGSize(width: 580, height: 180)
        case .claude: return CGSize(width: 640, height: 240)
        case .clipboard: return CGSize(width: 680, height: 230)
        case .system: return CGSize(width: 660, height: 225)
        case .sound: return CGSize(width: 640, height: 250)
        case .lyrics, .queue: return CGSize(width: 580, height: 300)
        case .notes: return CGSize(width: 580, height: 330)
        case .agents: return CGSize(width: 680, height: 340)
        case .notifications: return CGSize(width: 580, height: 310)
        case .downloads: return CGSize(width: 600, height: 270)
        case .captures: return CGSize(width: 680, height: 270)
        case .tools: return CGSize(width: 620, height: 280)
        case .utilities, .controls: return CGSize(width: 660, height: 380)
        case .watch: return CGSize(width: 620, height: 300)
        case .sections: return IslandSectionsView.size(pages: Self.available.count)
        }
    }
}

extension KeyboardShortcuts.Name {
    static let openMusicPage = Self("openPage-home", default: .init(.m, modifiers: [.option, .command]))
    static let openSections = Self("openPage-sections", default: .init(.g, modifiers: [.option, .command]))
    static let pickColor = Self("pickColor")
    static let toggleCamera = Self("toggleCamera")
    static let toggleKeepAwake = Self("toggleKeepAwake")

    /// The combination as the Mac writes it, like ⌥⌘M.
    @MainActor var keys: String? { KeyboardShortcuts.getShortcut(for: self)?.description }
}

/// What the grid does besides opening pages.
enum IslandAction: String, CaseIterable, Identifiable {
    case pickColor, camera, muteMicrophone, keepAwake, tools, settings

    var id: String { rawValue }

    static var available: [IslandAction] {
        allCases.filter { $0 != .camera || Defaults[.showMirror] }
    }

    var title: String {
        switch self {
        case .pickColor: return String(localized: "Color")
        case .camera: return String(localized: "Camera")
        case .muteMicrophone: return String(localized: "Microphone")
        case .keepAwake: return String(localized: "Awake")
        case .tools: return String(localized: "Functions")
        case .settings: return String(localized: "Settings")
        }
    }

    var symbol: String {
        switch self {
        case .pickColor: return "eyedropper"
        case .camera: return "web.camera"
        case .muteMicrophone: return "mic.slash"
        case .keepAwake: return "cup.and.saucer"
        case .tools: return "switch.2"
        case .settings: return "gear"
        }
    }

    var shortcut: KeyboardShortcuts.Name? {
        switch self {
        case .pickColor: return .pickColor
        case .camera: return .toggleCamera
        case .muteMicrophone: return .muteMicrophone
        case .keepAwake: return .toggleKeepAwake
        case .tools, .settings: return nil
        }
    }

    @MainActor func perform() {
        let island = IslandController.shared
        switch self {
        case .pickColor:
            // The open notch would cover part of the screen.
            island.close()
            ScreenColorPicker.shared.pick()
        case .camera:
            island.open(.home, keepsOpen: true)
            island.viewModel?.toggleCameraPreview()
        case .muteMicrophone: MicrophoneMute.shared.toggle()
        case .keepAwake: KeepAwake.shared.toggle()
        case .tools:
            island.close()
            Toolkit.openSettings()
        case .settings:
            island.close()
            SettingsWindowController.shared.showWindow()
        }
    }
}
