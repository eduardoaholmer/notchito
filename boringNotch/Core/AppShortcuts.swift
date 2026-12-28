//
//  AppShortcuts.swift
//  boringNotch
//
//  Every key of the notch in one screen, with a warning when two commands ask for the same one.
//

import AppKit
import KeyboardShortcuts
import SwiftUI
import Toolkit

/// A command of the notch that a combination can call from any app.
struct AppShortcut: Identifiable {
    let title: String
    let symbol: String
    let name: KeyboardShortcuts.Name

    var id: String { name.rawValue }
}

@MainActor
enum AppShortcuts {
    static var pages: [AppShortcut] {
        ([.sections] + NotchViews.available).map { AppShortcut(title: $0.title, symbol: $0.symbol, name: $0.shortcut) }
    }

    static var actions: [AppShortcut] {
        [
            AppShortcut(title: String(localized: "Open the notch"), symbol: "rectangle.topthird.inset.filled", name: .toggleNotchOpen),
            AppShortcut(title: String(localized: "Show the song"), symbol: "music.note.list", name: .toggleSneakPeek)
        ] + IslandAction.available.compactMap { action in
            action.shortcut.map { AppShortcut(title: action.title, symbol: action.symbol, name: $0) }
        }
    }

    /// Which command of the notch already uses a combination.
    static func owner(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags) -> String? {
        owner(keyCode, modifiers, except: nil)
    }

    private static func owner(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags, except name: KeyboardShortcuts.Name?) -> String? {
        let wanted = modifiers.intersection([.command, .option, .control, .shift])
        return (pages + actions).first { command in
            guard command.name != name, let shortcut = KeyboardShortcuts.getShortcut(for: command.name) else { return false }
            return shortcut.carbonKeyCode == keyCode
                && shortcut.modifiers.intersection([.command, .option, .control, .shift]) == wanted
        }?.title
    }

    /// Who else, in the notch or in the functions, uses the combination of a command.
    static func conflict(for name: KeyboardShortcuts.Name) -> String? {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: name) else { return nil }
        return owner(shortcut.carbonKeyCode, shortcut.modifiers, except: name)
            ?? Toolkit.shortcutOwner(keyCode: shortcut.carbonKeyCode, modifiers: shortcut.modifiers)
    }
}

struct IslandShortcutsView: View {
    /// Any recording can create or settle a conflict in another line.
    @State private var changes = 0

    var body: some View {
        Form {
            Section {
                ForEach(AppShortcuts.pages) { row($0) }
            } header: {
                Text("Sections")
            } footer: {
                Text("These work from any app. With the grid open, the letter on each section is enough, and Esc closes the notch.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Section {
                ForEach(AppShortcuts.actions) { row($0) }
            } header: {
                Text("Actions")
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ command: AppShortcut) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label { Text(verbatim: command.title) } icon: { Image(systemName: command.symbol) }
                Spacer()
                KeyboardShortcuts.Recorder(for: command.name) { _ in changes += 1 }
            }
            if let owner = AppShortcuts.conflict(for: command.name) {
                Label("Already used by \\(owner)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .id("\\(command.id)-\\(changes)")
    }
}
