// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Notchito contributors
//
//  The round buttons around the open island. They leave its edge like drops and go back into it when it closes.
//

import Defaults
import SwiftUI

enum IslandButton: Hashable, Identifiable {
    case grid
    case page(NotchViews)
    case action(IslandAction)

    enum Side: CaseIterable { case left, right, bottom }

    var id: Self { self }

    /// At most three on each side, which is what the shortest page has room for.
    @MainActor static func buttons(on side: Side) -> [IslandButton] {
        guard BoringViewCoordinator.shared.alwaysShowTabs else { return [] }
        switch side {
        case .left: return [.grid, .page(.timer)] + (Defaults[.showMirror] ? [.action(.camera)] : [])
        case .right:
            return (Defaults[.settingsIconInNotch] ? [.action(.settings)] : []) + [.page(.sound)]
                + (Defaults[.colorPickerInNotch] ? [.action(.pickColor)] : [])
        case .bottom:
            guard !Defaults[.moduleBar] else { return [] }
            return [NotchViews.controls, .home, .utilities].filter(\.isAvailable).map(IslandButton.page)
        }
    }

    var title: String {
        switch self {
        case .grid: return NotchViews.sections.title
        case .page(let page): return page.title
        case .action(let action): return action.title
        }
    }

    var symbol: String {
        switch self {
        case .grid: return NotchViews.sections.symbol
        case .page(let page): return page.symbol
        case .action(let action): return action.symbol
        }
    }

    @MainActor var keys: String? {
        switch self {
        case .grid: return NotchViews.sections.shortcut.keys
        case .page(let page): return page.shortcut.keys
        case .action(let action): return action.shortcut?.keys
        }
    }

    @MainActor func perform() {
        switch self {
        case .grid: IslandController.shared.toggleGrid()
        case .page(let page): IslandController.shared.show(page)
        case .action(let action): action.perform()
        }
    }
}

/// Where the buttons are, measured from the middle of the island's top edge, downwards.
enum IslandButtonLayout {
    static let diameter: CGFloat = 40
    static let gap: CGFloat = 12
    static let spacing: CGFloat = 50
    /// The room the window keeps below the island.
    static let bottomRoom: CGFloat = gap + diameter + 12
    private static let hoverMargin: CGFloat = 14

    /// The black shape is narrower than the island's frame, which includes the curves beside the screen's edge.
    static var sideInset: CGFloat {
        Defaults[.cornerRadiusScaling] ? cornerRadiusInsets.opened.top : cornerRadiusInsets.closed.top
    }

    /// From -14, hidden behind the edge, to its place outside.
    static func distance(progress: CGFloat) -> CGFloat { -14 + progress * (14 + gap + diameter / 2) }

    static func center(_ index: Int, of count: Int, on side: IslandButton.Side, island: CGSize, menuBar: CGFloat,
                       progress: CGFloat = 1) -> CGPoint {
        let edge = island.width / 2 - sideInset
        // The columns start below the menu bar, whatever the page, so they only move sideways.
        let y = menuBar + 6 + diameter / 2 + CGFloat(index) * spacing
        switch side {
        case .left: return CGPoint(x: -edge - distance(progress: progress), y: y)
        case .right: return CGPoint(x: edge + distance(progress: progress), y: y)
        case .bottom:
            return CGPoint(x: (CGFloat(index) - CGFloat(count - 1) / 2) * spacing, y: island.height + distance(progress: progress))
        }
    }

    /// The buttons and the way to them, so the island does not close under a pointer that is going there.
    @MainActor static func isNear(_ point: CGPoint, island: CGSize, menuBar: CGFloat) -> Bool {
        if Defaults[.moduleBar], BoringViewCoordinator.shared.alwaysShowTabs {
            let bar = CGRect(x: -ModuleBar.width / 2, y: island.height, width: ModuleBar.width, height: gap + ModuleBar.height)
            if bar.insetBy(dx: -hoverMargin, dy: -hoverMargin).contains(point) { return true }
        }
        return IslandButton.Side.allCases.contains { side in
            let count = IslandButton.buttons(on: side).count
            guard count > 0 else { return false }
            let radius = diameter / 2
            let first = center(0, of: count, on: side, island: island, menuBar: menuBar)
            let last = center(count - 1, of: count, on: side, island: island, menuBar: menuBar)
            var area = CGRect(x: first.x - radius, y: first.y - radius, width: last.x - first.x + diameter,
                              height: last.y - first.y + diameter)
            switch side {
            case .left: area.size.width += gap + sideInset
            case .right: area.origin.x -= gap + sideInset; area.size.width += gap + sideInset
            case .bottom: area.origin.y -= gap; area.size.height += gap
            }
            return area.insetBy(dx: -hoverMargin, dy: -hoverMargin).contains(point)
        }
    }
}

struct IslandButtonsView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.showMirror) private var showMirror
    @Default(.settingsIconInNotch) private var showSettings
    @Default(.colorPickerInNotch) private var showColorPicker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Default(.moduleBar) private var moduleBar
    @State private var progress: CGFloat = 0

    private var isVisible: Bool { vm.notchState == .open && !coordinator.helloAnimationRunning && !coordinator.firstLaunch }

    var body: some View {
        ZStack(alignment: .top) {
            if moduleBar, coordinator.alwaysShowTabs {
                ModuleBar()
                    .scaleEffect(0.7 + 0.3 * progress, anchor: .top)
                    .opacity(min(1, max(0, progress)))
                    .offset(y: vm.notchSize.height + IslandButtonLayout.gap - 30 * (1 - progress))
            }
            ForEach(IslandButton.Side.allCases, id: \.self) { side in
                let buttons = IslandButton.buttons(on: side)
                ForEach(Array(buttons.enumerated()), id: \.element) { index, button in
                    IslandDropButton(button: button, index: index, count: buttons.count, side: side,
                                     menuBar: vm.closedNotchSize.height, progress: progress, island: vm.notchSize)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(BoringViewModel.resizing, value: vm.notchSize)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .onChange(of: isVisible, initial: true) { _, visible in
            // They come out once the island has grown, and leave before it shrinks.
            let motion: Animation = visible ? .spring(duration: 0.38, bounce: 0.2).delay(0.12) : .easeIn(duration: 0.16)
            withAnimation(reduceMotion ? nil : motion) { progress = visible ? 1 : 0 }
        }
    }
}

/// The button and the drop under it move by the same numbers, frame by frame.
private struct IslandDropButton: View, Animatable {
    let button: IslandButton
    let index: Int
    let count: Int
    let side: IslandButton.Side
    let menuBar: CGFloat
    var progress: CGFloat
    var island: CGSize

    var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(progress, island.animatableData) }
        set {
            progress = newValue.first
            island.animatableData = newValue.second
        }
    }

    var body: some View {
        let center = IslandButtonLayout.center(index, of: count, on: side, island: island, menuBar: menuBar, progress: progress)
        let scale = 0.4 + 0.6 * min(1.1, max(0, progress))
        ZStack(alignment: .top) {
            if progress > 0.001 {
                IslandDrop(center: center, radius: IslandButtonLayout.diameter / 2 * scale, side: side,
                           neck: max(0, 1 - progress / 0.84), distance: IslandButtonLayout.distance(progress: progress))
                    .fill(.black)
                    .allowsHitTesting(false)
            }
            IslandBubble(button: button)
                .scaleEffect(scale)
                .opacity(min(1, max(0, progress)))
                .offset(x: center.x, y: center.y - IslandButtonLayout.diameter / 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// A circle that is still joined to the island by a neck, until it is far enough to let go.
private struct IslandDrop: Shape {
    let center: CGPoint
    let radius: CGFloat
    let side: IslandButton.Side
    /// How thick the neck is beside the radius.
    let neck: CGFloat
    /// From the island's edge to the center.
    let distance: CGFloat

    func path(in rect: CGRect) -> Path {
        // Drawn as if leaving to the right of the origin, then turned to its side.
        var path = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        let half = radius * neck
        if half > 0, distance > radius {
            path.move(to: CGPoint(x: -distance - 2, y: -half))
            path.addCurve(to: CGPoint(x: -radius * 0.55, y: -half * 0.75),
                          control1: CGPoint(x: -distance + 7, y: -half), control2: CGPoint(x: -radius, y: -half * 0.15))
            path.addLine(to: CGPoint(x: -radius * 0.55, y: half * 0.75))
            path.addCurve(to: CGPoint(x: -distance - 2, y: half),
                          control1: CGPoint(x: -radius, y: half * 0.15), control2: CGPoint(x: -distance + 7, y: half))
            path.closeSubpath()
        }
        let angle: CGFloat = switch side { case .right: 0; case .left: .pi; case .bottom: .pi / 2 }
        return path.applying(CGAffineTransform(rotationAngle: angle))
            .applying(CGAffineTransform(translationX: rect.midX + center.x, y: rect.minY + center.y))
    }
}

private struct IslandBubble: View {
    let button: IslandButton
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @EnvironmentObject private var vm: BoringViewModel
    @State private var isHovering = false

    private var goesBack: Bool { button == .grid && coordinator.currentView == .sections }

    private var isSelected: Bool {
        switch button {
        case .grid: return goesBack
        case .page(let page): return coordinator.currentView == page
        case .action(.camera): return vm.isCameraExpanded
        case .action: return false
        }
    }

    private var title: String { goesBack ? String(localized: "Back") : button.title }

    var body: some View {
        Button { button.perform() } label: {
            Image(systemName: goesBack ? "arrow.uturn.backward" : button.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: IslandButtonLayout.diameter, height: IslandButtonLayout.diameter)
                .background(Color(white: isHovering ? 0.3 : isSelected ? 0.2 : 0), in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(isSelected ? 0.6 : 0.16), lineWidth: 0.75) }
                .contentShape(.circle)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .help(Text(verbatim: [title, button.keys].compactMap { $0 }.joined(separator: "  ")))
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Gives way a little under the click.
struct IslandPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}
