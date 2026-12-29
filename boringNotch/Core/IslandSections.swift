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

    static let columns = 6
    private static let tileHeight: CGFloat = 74
    private static let spacing: CGFloat = 8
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
                    SectionTile(page: page, isCurrent: page == controller.previousPage,
                                isHighlighted: page == (controller.highlightedPage ?? controller.previousPage)) {
                        controller.show(page)
                    }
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
    /// The page the grid was opened from.
    let isCurrent: Bool
    /// The page the Return key opens.
    let isHighlighted: Bool
    let open: () -> Void
    @State private var isHovering = false

    private var tint: Color {
        switch page {
        case .home: return .pink
        case .timer: return .orange
        case .calendar, .weather: return PanelColor.water
        case .tasks: return PanelColor.move
        case .health: return PanelColor.warning
        case .screenTime: return PanelColor.mindful
        default: return .white.opacity(0.85)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: open) {
            VStack(spacing: 6) {
                Image(systemName: page.symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(height: 24)
                Text(verbatim: page.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                KeyHint(text: String(page.letter).uppercased())
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(isHovering ? 0.18 : isHighlighted ? 0.12 : 0.06), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(isHighlighted ? 0.5 : 0.05), lineWidth: 1) }
            .overlay(alignment: .topTrailing) {
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(7)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .animation(.smooth(duration: 0.15), value: isHighlighted)
        .help(Text(verbatim: [page.title, page.shortcut.keys].compactMap { $0 }.joined(separator: "  ")))
        .accessibilityLabel(Text(verbatim: page.title))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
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
                KeyHint(text: action.shortcut?.keys ?? "\(number)")
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isOn ? Color.yellow.opacity(0.25) : .white.opacity(isHovering ? 0.18 : 0.06), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(IslandPressStyle())
        .foregroundStyle(isOn ? .yellow : .white)
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .accessibilityLabel(Text(verbatim: action.title))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The key that does the same as the button it is on.
private struct KeyHint: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The left side of the open island: the name of the page, which also leads to the grid.
struct IslandTitle: View {
    @ObservedObject private var coordinator = BoringViewCoordinator.shared

    var body: some View {
        Button { IslandController.shared.toggleGrid() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: coordinator.currentView.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                IslandSubtitle(page: coordinator.currentView)
            }
            .lineLimit(1)
            .contentTransition(.opacity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, 4)
    }
}
