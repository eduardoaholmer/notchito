//
//  IslandSections.swift
//  boringNotch
//
//  The grid of the open island: every page and quick action, each with the key that calls it.
//

import KeyboardShortcuts
import SwiftUI
import Toolkit

struct IslandSectionsView: View {
    @ObservedObject private var controller = IslandController.shared
    @ObservedObject private var microphone = MicrophoneMute.shared
    @ObservedObject private var keepAwake = KeepAwake.shared

    private static let columns = 7
    private static let tileHeight: CGFloat = 60
    private static let spacing: CGFloat = 6
    private static let actionHeight: CGFloat = 30

    static func size(pages: Int) -> CGSize {
        let rows = CGFloat(max(1, (pages + columns - 1) / columns))
        // The header, the space around the content and the line of actions.
        return CGSize(width: 640, height: 32 + 32 + rows * tileHeight + (rows - 1) * spacing + 12 + actionHeight)
    }

    var body: some View {
        VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columns),
                      spacing: Self.spacing) {
                ForEach(NotchViews.available) { page in
                    SectionTile(page: page) { controller.show(page) }
                        .frame(height: Self.tileHeight)
                }
            }
            HStack(spacing: Self.spacing) {
                ForEach(Array(IslandAction.available.enumerated()), id: \.element) { index, action in
                    SectionAction(action: action, number: index + 1, isOn: isOn(action))
                        .frame(height: Self.actionHeight)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // A click here is enough to ask for the keyboard, so the letters on the tiles work.
        .onAppear { controller.holdOpen() }
    }

    private func isOn(_ action: IslandAction) -> Bool {
        switch action {
        case .muteMicrophone: return microphone.state != .live || Toolkit.isMicrophoneMuted
        case .keepAwake: return keepAwake.session != nil || Toolkit.isKeepingAwake
        default: return false
        }
    }
}

private struct SectionTile: View {
    let page: NotchViews
    let open: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                Image(systemName: page.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(height: 20)
                Text(verbatim: page.title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(isHovering ? 0.18 : 0.08), in: .rect(cornerRadius: 12))
            .overlay(alignment: .topTrailing) {
                KeyCap(text: String(page.letter).uppercased()).padding(5)
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .help(Text(verbatim: [page.title, page.shortcut.keys].compactMap { $0 }.joined(separator: "  ")))
        .accessibilityLabel(Text(verbatim: page.title))
    }
}

private struct SectionAction: View {
    let action: IslandAction
    let number: Int
    let isOn: Bool
    @State private var isHovering = false

    var body: some View {
        Button { action.perform() } label: {
            HStack(spacing: 5) {
                Image(systemName: action.symbol).font(.system(size: 11, weight: .medium))
                Text(verbatim: action.title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                KeyCap(text: action.shortcut?.keys ?? "\(number)")
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isOn ? Color.yellow.opacity(0.25) : .white.opacity(isHovering ? 0.18 : 0.08), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn ? .yellow : .white)
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .accessibilityLabel(Text(verbatim: action.title))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A key drawn small, beside what it does.
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: 14, minHeight: 14)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 4))
            .accessibilityHidden(true)
    }
}

/// The left side of the open island: the way to the grid, and where the person is.
struct IslandTitle: View {
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @ObservedObject private var controller = IslandController.shared
    /// The page to go back to from the grid.
    @State private var lastPage = NotchViews.home

    private var isGrid: Bool { coordinator.currentView == .sections }

    var body: some View {
        HStack(spacing: 7) {
            Button { controller.show(isGrid ? lastPage : .sections) } label: {
                Image(systemName: isGrid ? "square.grid.2x2.fill" : "square.grid.2x2")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 24)
                    .background(.white.opacity(isGrid ? 0.2 : 0.1), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: [NotchViews.sections.title, NotchViews.sections.shortcut.keys]
                .compactMap { $0 }.joined(separator: "  ")))
            .accessibilityLabel(Text(verbatim: NotchViews.sections.title))
            Text(verbatim: coordinator.currentView.title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .contentTransition(.opacity)
            if let keys = coordinator.currentView.shortcut.keys { KeyCap(text: keys) }
        }
        .padding(.leading, 2)
        .onChange(of: coordinator.currentView, initial: true) { old, page in
            if page != .sections { lastPage = page }
        }
    }
}
