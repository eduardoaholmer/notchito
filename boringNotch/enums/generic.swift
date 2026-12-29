//
//  generic.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import SwiftUI
import Defaults

public enum Style {
    case notch
    case floating
}

public enum ContentType: Int, Codable, Hashable, Equatable {
    case normal
    case menu
    case settings
}

public enum NotchState {
    case closed
    case open
}

/// The pages of the open island, in the order the grid shows them.
public enum NotchViews: String, CaseIterable, Identifiable {
    case home
    case dashboard
    case calendar
    case tasks
    case weather
    case screenTime
    case health
    case translation
    case code
    case lyrics
    case queue
    case shelf
    case clipboard
    case notes
    case claude
    case agents
    case notifications
    case downloads
    case captures
    case tools
    case utilities
    case controls
    case timer
    case system
    case sound
    case watch
    /// The grid itself.
    case sections

    public var id: String { rawValue }
}

enum SettingsEnum {
    case general
    case about
    case charge
    case download
    case mediaPlayback
    case hud
    case shelf
    case extensions
}

enum DownloadIndicatorStyle: String, Defaults.Serializable {
    case progress = "Progress"
    case percentage = "Percentage"
}

enum DownloadIconStyle: String, Defaults.Serializable {
    case onlyAppIcon = "Only app icon"
    case onlyIcon = "Only download icon"
    case iconAndAppIcon = "Icon and app icon"
}

enum MirrorShapeEnum: String, Defaults.Serializable {
    case rectangle = "Rectangular"
    case circle = "Circular"
}

enum WindowHeightMode: String, Defaults.Serializable {
    case matchMenuBar = "Match menubar height"
    case matchRealNotchSize = "Match real notch height"
    case custom = "Custom height"
}

enum SliderColorEnum: String, CaseIterable, Defaults.Serializable {
    case white = "White"
    case albumArt = "Match album art"
    case accent = "Accent color"

    var title: LocalizedStringKey {
        switch self {
        case .white: return "White"
        case .albumArt: return "Match album art"
        case .accent: return "Accent color"
        }
    }
}
