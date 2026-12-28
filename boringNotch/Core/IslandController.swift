//
//  IslandController.swift
//  boringNotch
//
//  Opens the island on a page, by key or by click, and decides who has the keyboard meanwhile.
//

import AppKit
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import Toolkit

@MainActor
final class IslandController: ObservableObject {
    static let shared = IslandController()

    /// The app's islands and their windows, one per display that shows one.
    var islands: () -> [(model: BoringViewModel, window: NSWindow)] = { [] }

    /// The island stays open without the pointer over it, until a key, or a click elsewhere, closes it.
    @Published private(set) var staysOpen = false
    /// Menus opened from a page take the pointer away from the island.
    private(set) var isMenuOpen = false
    /// The page to go back to from the grid.
    @Published private(set) var previousPage = NotchViews.home
    /// The page the arrow keys are on in the grid.
    @Published private(set) var highlightedPage: NotchViews?

    private let coordinator = BoringViewCoordinator.shared
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var shrinkTask: Task<Void, Never>?

    private init() {
        for (name, isOpen) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isMenuOpen = isOpen }
            })
        }
    }

    // MARK: - Islands

    /// The open island, or the one on the display with the pointer.
    var viewModel: BoringViewModel? { island?.model }

    private var island: (model: BoringViewModel, window: NSWindow)? {
        let all = islands()
        return all.first { $0.model.notchState == .open }
            ?? all.first { $0.window.screen?.frame.contains(NSEvent.mouseLocation) == true }
            ?? all.first
    }

    var openIsland: (model: BoringViewModel, window: NSWindow)? { islands().first { $0.model.notchState == .open } }
    var isOpen: Bool { openIsland != nil }

    // MARK: - Opening

    /// Registers the key of every page and action.
    func registerShortcuts() {
        for page in NotchViews.allCases {
            KeyboardShortcuts.onKeyDown(for: page.shortcut) { [weak self] in self?.toggle(page) }
        }
        for action in IslandAction.allCases where action != .muteMicrophone {
            guard let name = action.shortcut else { continue }
            KeyboardShortcuts.onKeyDown(for: name) { action.perform() }
        }
    }

    func toggle(_ page: NotchViews) {
        if isOpen, coordinator.currentView == page { close() } else { open(page, keepsOpen: true) }
    }

    func open(_ page: NotchViews, keepsOpen: Bool) {
        guard page.isAvailable, let island, !coordinator.firstLaunch else { return }
        show(page)
        if island.model.notchState == .closed {
            withAnimation(BoringViewModel.resizing) { island.model.open() }
        }
        if keepsOpen { holdOpen(island.window) }
    }

    /// Changes the page without touching what keeps the island open.
    func show(_ page: NotchViews) {
        guard coordinator.currentView != page else { return }
        if page == .sections {
            previousPage = coordinator.currentView
            highlightedPage = nil
        }
        coordinator.currentView = page
        // Switches and tools are worked through at leisure, so the pointer may wander off.
        if page == .utilities || page == .controls, isOpen { holdOpen() }
    }

    /// To the grid, and from it back to where the person was.
    func toggleGrid() {
        guard coordinator.currentView == .sections else { return show(.sections) }
        show(previousPage.isAvailable ? previousPage : .home)
    }

    func close() {
        staysOpen = false
        islands().forEach { island in
            guard island.model.notchState == .open else { return }
            withAnimation(BoringViewModel.resizing) { island.model.close() }
        }
    }

    // MARK: - Keyboard

    /// Gives the island the keyboard without bringing Notchito to the front.
    func holdOpen(_ window: NSWindow? = nil) {
        guard let window = window ?? openIsland?.window else { return }
        staysOpen = true
        if !window.isKeyWindow { window.makeKey() }
        guard monitors.isEmpty else { return }
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) == true ? nil : event }
            },
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isWorkingElsewhere else { return }
                    self.close()
                }
            },
            NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.clicked(event) }
                return event
            }
        ].compactMap { $0 }
    }

    /// One of the utilities is open, and what it needs may be outside of the island.
    private var isWorkingElsewhere: Bool { coordinator.currentView == .utilities && Toolkit.isUsingIsland }

    /// A click in the transparent part of the island's window, or in another window of the app, is a click elsewhere.
    private func clicked(_ event: NSEvent) {
        guard let island = openIsland, !isMenuOpen, !isWorkingElsewhere else { return }
        if event.window === island.window {
            if !island.model.isMouseHovering(), !island.model.isMouseNearButtons() { close() }
        } else if let window = event.window, window.level.rawValue < island.window.level.rawValue {
            close()
        }
    }

    private func releaseKeyboard() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        staysOpen = false
        for island in islands() where island.window.isKeyWindow {
            island.window.resignKey()
            // With one of Notchito's own windows in front, the island would go on receiving what is typed.
            if NSApp.isActive, let next = NSApp.orderedWindows.first(where: { $0.isVisible && $0.canBecomeMain }) {
                next.makeKey()
            }
        }
    }

    /// True when the key was meant for the island.
    private func handle(_ event: NSEvent) -> Bool {
        guard let island = openIsland, event.window === island.window else { return false }
        if event.keyCode == 53 {
            close()
            return true
        }
        if Toolkit.handleIslandKey(event) { return true }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        if modifiers == .command, event.charactersIgnoringModifiers == "," {
            IslandAction.settings.perform()
            return true
        }
        guard modifiers.isEmpty, !(island.window.firstResponder is NSText) else { return false }
        switch coordinator.currentView {
        case .sections: return handleSectionKey(event)
        case .home: return handleMusicKey(event)
        default: return false
        }
    }

    private func handleSectionKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 123: return moveHighlight(by: -1)
        case 124: return moveHighlight(by: 1)
        case 125: return moveHighlight(by: IslandSectionsView.columns)
        case 126: return moveHighlight(by: -IslandSectionsView.columns)
        case 36, 76:
            show(highlightedPage ?? previousPage)
            return true
        default: break
        }
        guard let key = event.charactersIgnoringModifiers?.lowercased().first else { return false }
        if let page = NotchViews.available.first(where: { $0.letter == key }) {
            show(page)
            return true
        }
        let actions = IslandAction.available
        if let number = key.wholeNumberValue, actions.indices.contains(number - 1) {
            actions[number - 1].perform()
            return true
        }
        return false
    }

    private func moveHighlight(by step: Int) -> Bool {
        let pages = NotchViews.available
        let index = pages.firstIndex(of: highlightedPage ?? previousPage) ?? 0
        if pages.indices.contains(index + step) { highlightedPage = pages[index + step] }
        return true
    }

    private func handleMusicKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 49: MusicManager.shared.togglePlay()
        case 123: MusicManager.shared.previousTrack()
        case 124: MusicManager.shared.nextTrack()
        default: return false
        }
        return true
    }

    // MARK: - Changes told by the islands

    func islandDidOpen(_ model: BoringViewModel) {
        if coordinator.currentView != .sections, !coordinator.currentView.isAvailable { coordinator.currentView = .home }
        IslandNotices.shared.dismiss()
        tellToolkit()
    }

    func islandDidClose() {
        guard !isOpen else { return }
        releaseKeyboard()
        tellToolkit()
        shrinkTask?.cancel()
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled, !self.isOpen else { return }
            for island in self.islands() { self.setHeight(windowSize.height, of: island.window) }
        }
    }

    func pageDidChange() { tellToolkit() }

    /// The window only grows while the island is open: shrinking it mid-animation would cut the page.
    func fitWindow(of model: BoringViewModel, to size: CGSize) {
        guard let window = islands().first(where: { $0.model === model })?.window else { return }
        shrinkTask?.cancel()
        let height = max(windowSize.height, size.height + shadowPadding + IslandButtonLayout.bottomRoom)
        if height > window.frame.height { setHeight(height, of: window) }
    }

    private func setHeight(_ height: CGFloat, of window: NSWindow) {
        var frame = window.frame
        guard frame.height != height else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        window.setFrame(frame, display: true)
    }

    private func tellToolkit() {
        let page = coordinator.currentView
        Toolkit.islandChanged(isOpen: isOpen, page: page == .sound ? .mixer : page.toolkitPage)
    }
}
