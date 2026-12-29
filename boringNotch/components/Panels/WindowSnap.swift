//
//  WindowSnap.swift
//  boringNotch
//
//  A window dragged to the notch finds places to be left in: halves, corners, the whole screen.
//

import AppKit
import Combine
import Defaults
import SwiftUI
import Toolkit

struct SnapTile: Identifiable {
    /// The name the Toolkit module knows it by.
    let action: String
    let title: LocalizedStringKey
    let area: CGRect
    var id: String { action }

    static let all: [SnapTile] = [
        .init(action: "leftHalf", title: "Left half", area: CGRect(x: 0, y: 0, width: 0.5, height: 1)),
        .init(action: "maximize", title: "Whole screen", area: CGRect(x: 0, y: 0, width: 1, height: 1)),
        .init(action: "rightHalf", title: "Right half", area: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)),
        .init(action: "topLeft", title: "Top left", area: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)),
        .init(action: "center", title: "Center", area: CGRect(x: 0.2, y: 0.18, width: 0.6, height: 0.64)),
        .init(action: "topRight", title: "Top right", area: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)),
        .init(action: "bottomLeft", title: "Bottom left", area: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)),
        .init(action: "centerThird", title: "Middle third", area: CGRect(x: 1 / 3.0, y: 0, width: 1 / 3.0, height: 1)),
        .init(action: "bottomRight", title: "Bottom right", area: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)),
        .init(action: "leftThird", title: "Left third", area: CGRect(x: 0, y: 0, width: 1 / 3.0, height: 1)),
        .init(action: "rightThird", title: "Right third", area: CGRect(x: 2 / 3.0, y: 0, width: 1 / 3.0, height: 1))
    ]
    /// The ones offered to a window that is being dragged, in one row.
    static let dragged = ["leftThird", "leftHalf", "topLeft", "maximize", "center", "topRight", "rightHalf", "rightThird"].compactMap { name in all.first { $0.action == name } }
}

/// A small screen with the part a window would take.
struct SnapShape: View {
    let area: CGRect
    let isLit: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: geometry.size.width - 6, height: geometry.size.height - 6)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(isLit ? 0.2 : 0.09))
                RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(isLit ? PanelColor.event : .white.opacity(0.6))
                    .frame(width: max(3, size.width * area.width - 1), height: max(3, size.height * area.height - 1))
                    .offset(x: 3 + size.width * area.minX, y: 3 + size.height * area.minY)
            }
        }
        .contentShape(.rect)
    }
}

extension Defaults.Keys {
    static let windowSnap = Key<Bool>("windowSnap", default: false)
}

@MainActor
final class WindowSnap: ObservableObject {
    static let shared = WindowSnap()

    @Published fileprivate var lit: String?
    private var monitors: [Any] = []
    private var subscription: AnyCancellable?
    private var panel: NSPanel?
    /// The window in front when the button went down, and where it was.
    private var grabbed: (number: Int, frame: CGRect)?
    private var lastLook = Date.distantPast

    private static let tile = CGSize(width: 66, height: 44)
    private static let spacing: CGFloat = 8
    private static let padding: CGFloat = 14
    private static var size: CGSize {
        CGSize(width: CGFloat(SnapTile.dragged.count) * (tile.width + spacing) - spacing + padding * 2, height: tile.height + padding * 2)
    }

    func start() {
        guard subscription == nil else { return }
        subscription = Defaults.publisher(.windowSnap).sink { [weak self] change in
            Task { @MainActor in change.newValue ? self?.watch() : self?.stop() }
        }
    }

    private func watch() {
        guard monitors.isEmpty else { return }
        // Watching the mouse asks for nothing; moving the window asks for Accessibility.
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in MainActor.assumeIsolated { WindowSnap.shared.grabbed = Self.frontWindow() } },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { _ in MainActor.assumeIsolated { WindowSnap.shared.dragged() } },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in MainActor.assumeIsolated { WindowSnap.shared.dropped() } }
        ].compactMap { $0 }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        hide()
    }

    private static func frontWindow() -> (number: Int, frame: CGRect)? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && window[kCGWindowLayer as String] as? Int == 0 {
            guard let number = window[kCGWindowNumber as String] as? Int, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { continue }
            return (number, frame)
        }
        return nil
    }

    private func dragged() {
        let pointer = NSEvent.mouseLocation
        if panel != nil { light(pointer); return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              abs(pointer.x - screen.frame.midX) < 170, screen.frame.maxY - pointer.y < 70,
              lastLook.timeIntervalSinceNow < -0.12, let grabbed else { return }
        lastLook = .now
        // A window that moved and kept its size is being dragged; text being selected moves nothing.
        guard let now = Self.frontWindow(), now.number == grabbed.number, now.frame.size == grabbed.frame.size, now.frame.origin != grabbed.frame.origin else { return }
        show(on: screen)
    }

    private func show(on screen: NSScreen) {
        guard IslandController.shared.openIsland == nil, !IslandSnooze.shared.isOn else { return }
        let size = Self.size, top = screen.frame.maxY - max(32, screen.safeAreaInsets.top) - 6
        let panel = NSPanel(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .mainMenu + 4
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: SnapBar(tile: Self.tile, spacing: Self.spacing))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        self.panel = panel
    }

    private func light(_ pointer: NSPoint) {
        guard let panel else { return }
        // Away from it, the person changed their mind.
        guard panel.frame.insetBy(dx: -90, dy: -90).contains(pointer) else { return hide() }
        let x = pointer.x - panel.frame.minX - Self.padding, step = Self.tile.width + Self.spacing, index = Int((x / step).rounded(.down))
        let isInside = panel.frame.insetBy(dx: 0, dy: -8).contains(pointer) && x >= 0 && SnapTile.dragged.indices.contains(index)
        let found = isInside ? SnapTile.dragged[index].action : nil
        if found != lit { lit = found }
    }

    private func dropped() {
        defer { grabbed = nil }
        guard panel != nil else { return }
        let action = lit
        hide()
        guard let action else { return }
        guard Toolkit.canMoveWindows else { return Toolkit.askToMoveWindows() }
        // The app finishes its own drag first.
        Task { try? await Task.sleep(for: .milliseconds(80)); Toolkit.moveFrontWindow(action) }
    }

    private func hide() {
        lit = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct SnapBar: View {
    let tile: CGSize
    let spacing: CGFloat
    @ObservedObject private var snap = WindowSnap.shared

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(SnapTile.dragged) { item in
                SnapShape(area: item.area, isLit: snap.lit == item.action)
                    .frame(width: tile.width, height: tile.height)
                    .scaleEffect(snap.lit == item.action ? 1.08 : 1)
            }
        }
        .animation(.spring(duration: 0.2), value: snap.lit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.94), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.75) }
    }
}
