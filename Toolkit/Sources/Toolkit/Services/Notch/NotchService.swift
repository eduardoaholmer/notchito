// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Notchito contributors
// Changed in December 2026: the original drew and moved its own island. This
// one hands notices and pages to the island Notchito already has.

import AppKit
import Combine
import SwiftUI

struct NotchNotice: Equatable {
    let event: NotchEvent
    let title: String
    let detail: String
    let symbol: String
    var accessibilityDetail: String? = nil
    var level: Double? = nil
    var notification: NotchNotificationContent? = nil
    var notificationID: UUID? = nil
    /// The agent an AI notice is about, which tints its mark.
    var agent: AgentProvider? = nil
}

/// Runs the services behind the island's pages, and speaks to the island
/// through `ToolkitHost`.
final class NotchService: ObservableObject {
    static let shared = NotchService()

    /// What the app's island is showing, told by the app.
    @Published private(set) var expanded = false
    @Published private(set) var selected: NotchModule?

    /// The notes page has keys of its own while it is open.
    @Published private(set) var scratchpadCloseSerial = 0
    @Published private(set) var scratchpadFindSerial = 0
    private(set) var scratchpadFindAction = NSTextFinder.Action.showFindInterface

    private var running = false
    private var suspended = false
    private var subscriptions = Set<AnyCancellable>()
    private var sessionObservers: [NSObjectProtocol] = []

    private init() {}

    // MARK: - Running

    func syncWithPreferences() {
        guard NotchSupport.isEnabled() else { stop(); return }
        if !running {
            running = true
            observeSession()
        }
        NotchWatchService.shared.syncWithPreferences()
        if !NotchAgentSupport.isEnabled() { AgentUsageService.shared.stop() }
        guard !suspended else { return }
        NotchDownloadService.shared.syncWithPreferences()
        NotchNotificationService.shared.syncWithPreferences()
        NotchAudioLevelService.shared.syncWithPreferences()
        AgentUsageService.shared.syncWithPreferences()
        NotchAccessoryService.shared.syncWithPreferences()
        bindEvents()
        syncVisibleConsumers()
        ToolkitActivityCenter.shared.sync()
        objectWillChange.send()
    }

    func stop(restoreCapture: Bool = true) {
        guard running else { return }
        running = false
        subscriptions.removeAll()
        sessionObservers.forEach(DistributedNotificationCenter.default().removeObserver)
        sessionObservers = []
        NotchWatchService.shared.stop()
        pauseServices()
    }

    private func pauseServices() {
        ToolkitActivityCenter.shared.stop()
        NotchDownloadService.shared.stop()
        NotchNotificationService.shared.stop()
        NotchAudioLevelService.shared.stop()
        AgentUsageService.shared.stop()
        NotchAccessoryService.shared.stop()
        NotchMusicService.shared.stop()
        NotchLyricsService.shared.stop()
    }

    /// Nothing reads messages, downloads or agents while the Mac is locked.
    private func observeSession() {
        let center = DistributedNotificationCenter.default()
        let changes: [(String, Bool)] = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)]
        sessionObservers = changes.map { name, locked in
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                guard let self, self.running, self.suspended != locked else { return }
                self.suspended = locked
                if locked {
                    self.subscriptions.removeAll()
                    self.pauseServices()
                } else {
                    self.syncWithPreferences()
                }
            }
        }
    }

    private func bindEvents() {
        subscriptions.removeAll()
        if NotchSupport.routes(.download) {
            NotchDownloadService.shared.onArrival = { [weak self] item in
                self?.show(NotchNotice(event: .download,
                                       title: FeatureStrings.notchFiles(L10n.shared.language).completed,
                                       detail: item.name, symbol: "arrow.down.circle.fill"))
            }
        }
        if NotchSupport.routes(.agents) {
            AgentUsageService.shared.events.receive(on: DispatchQueue.main)
                .sink { [weak self] in self?.showAgentEvent($0) }
                .store(in: &subscriptions)
        }
        if NotchSupport.routes(.systemNotification) {
            NotchNotificationService.shared.received.sink { [weak self] item in
                guard let self else { return }
                let shown = self.show(NotchNotice(event: .systemNotification, title: item.content.title,
                                                  detail: item.content.body, symbol: "bell.fill",
                                                  notification: item.content, notificationID: item.id))
                if shown, !self.expanded { NotchNotificationService.shared.hideNative(item.id) }
            }.store(in: &subscriptions)
        }
    }

    private func showAgentEvent(_ event: AgentUsageEvent) {
        let text = FeatureStrings.notchAgents(L10n.shared.language)
        let locale = L10n.shared.language.formattingLocale()
        func window(_ window: AgentLimitWindow) -> String {
            switch window.kind {
            case .session: return text.session
            case .weekly: return window.scope.map { "\(text.weekly) · \($0)" } ?? text.weekly
            case .other: return window.minutes.map { AgentFormat.duration(TimeInterval($0) * 60, locale: locale, units: 1) }
                ?? text.readoutLimit
            }
        }
        switch event {
        case .finished(let provider, let duration, let cost, _, _):
            show(NotchNotice(event: .agents, title: text.finished(provider.displayName),
                             detail: [AgentFormat.duration(duration, locale: locale), cost > 0 ? AgentFormat.cost(cost) : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · "),
                             symbol: provider.symbol, agent: provider))
        case .limitWarning(let provider, let limit):
            show(NotchNotice(event: .agents, title: "\(provider.displayName) · \(window(limit))",
                             detail: NotchAgentSupport.limitShare(limit, display: NotchAgentSupport.limitDisplay(),
                                                                  text: text),
                             symbol: "exclamationmark.triangle.fill", agent: provider))
        case .limitReset(let provider, let limit):
            show(NotchNotice(event: .agents, title: "\(provider.displayName) · \(window(limit))",
                             detail: text.limitRenewed, symbol: "arrow.clockwise", agent: provider))
        case .budgetReached(let spent, _, let partial):
            let amount = AgentFormat.cost(spent, partial: partial)
            show(NotchNotice(event: .agents, title: text.budgetTitle, detail: amount, symbol: "dollarsign.circle.fill",
                             accessibilityDetail: text.costDescription(amount, partial: partial)))
        }
    }

    // MARK: - The app's island

    /// The app calls this as its island opens, closes or changes page.
    func islandChanged(expanded: Bool, page: NotchModule?) {
        guard self.expanded != expanded || selected != page else { return }
        self.expanded = expanded
        selected = page
        syncVisibleConsumers()
    }

    /// Readings only a page on screen needs.
    private func syncVisibleConsumers() {
        let page = expanded && running ? selected : nil
        NotchWatchService.shared.pageVisible = page == .watch
        // The song's words, its queue and the bars that follow its sound read
        // the player; nothing else in the module does.
        let readsPlayer = running && !suspended
            && (page == .music || NotchAudioLevelSupport.isEnabled() && AppFeature.notchLiveEqualizer.isAvailable)
        if readsPlayer { NotchMusicService.shared.start() } else { NotchMusicService.shared.stop() }
        if page == .agents { AgentUsageService.shared.pageDidAppear() } else { AgentUsageService.shared.pageDidDisappear() }
    }

    var presentationWindow: NSWindow? { ToolkitHost.islandWindow() }
    var acceptsSystemFeedback: Bool { running && !suspended }
    var showsSystemFeedback: Bool { acceptsSystemFeedback }
    /// The island never appears in what the person captures.
    var protectedWindowIDs: Set<CGWindowID> {
        guard let window = presentationWindow, window.windowNumber > 0 else { return [] }
        return [CGWindowID(window.windowNumber)]
    }

    func open(_ module: NotchModule? = nil) {
        guard running else { return }
        ToolkitHost.openIsland((module ?? selected).flatMap(ToolkitPage.init(module:)))
    }

    func collapse() { ToolkitHost.closeIsland() }

    /// Closes the island before an action that needs the screen or the app
    /// that was in front.
    func perform(_ action: @escaping () -> Void) {
        collapse()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: action)
    }

    /// A page of the module the island can show: false sends the caller to
    /// its own window.
    private func openPage(_ module: NotchModule, toggle: Bool) -> Bool {
        guard acceptsSystemFeedback, NotchSupport.modules().contains(module),
              ToolkitPage(module: module) != nil else { return false }
        if toggle, expanded, selected == module { collapse() } else { open(module) }
        return true
    }

    func showScratchpad(toggle: Bool = false) -> Bool { openPage(.scratchpad, toggle: toggle) }
    func openQuickPanel(toggle: Bool = false) -> Bool { openPage(.tools, toggle: toggle) }

    func openSettings() {
        collapse()
        AppDelegate.current?.openSettingsWindow()
    }

    // MARK: - The notes page's keys

    /// The floating pad's tab shortcuts work on its page too. With one pad
    /// left, Command-W closes the island the way it hides the pad.
    func handleScratchpadKey(_ event: NSEvent) -> Bool {
        guard running, expanded, selected == .scratchpad else { return false }
        let pad = ScratchpadService.shared
        let commandOnly = event.modifierFlags.intersection([.command, .control, .option]) == .command
        let shift = event.modifierFlags.contains(.shift)
        guard let action = ScratchpadFocusedShortcut.action(charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                                                            commandOnly: commandOnly, shift: shift,
                                                            canCreatePad: pad.canCreatePad,
                                                            canClosePad: pad.canClosePad) else {
            // At the tab limit Command-T still belongs to the pad, not the text.
            return commandOnly && !shift && event.charactersIgnoringModifiers?.lowercased() == "t"
        }
        switch action {
        case .createPad: pad.createPad(defaultName: FeatureStrings.scratchpad(L10n.shared.language).pageTitle)
        case .closeSelectedPad: scratchpadCloseSerial += 1
        case .hidePad: collapse()
        case .find: requestScratchpadFind(.showFindInterface)
        case .findNext: requestScratchpadFind(.nextMatch)
        case .findPrevious: requestScratchpadFind(.previousMatch)
        }
        return true
    }

    /// The editor lives in the view, so the request goes out as a serial and
    /// the view reads which of the finder's actions it was for.
    private func requestScratchpadFind(_ action: NSTextFinder.Action) {
        scratchpadFindAction = action
        scratchpadFindSerial += 1
    }

    // MARK: - Notices

    @discardableResult
    func show(_ notice: NotchNotice) -> Bool {
        guard showsSystemFeedback, NotchSupport.routes(notice.event) else { return false }
        return ToolkitHost.showNotice(ToolkitNotice(notice))
    }

    func activate(_ notice: NotchNotice) {
        if let id = notice.notificationID {
            guard NotchNotificationService.shared.openingID == nil else { return }
            NotchNotificationService.shared.open(id) { [weak self] result in
                if result == .unavailable || result == .uncertain { self?.open(.notifications) }
            }
            return
        }
        switch notice.event {
        case .download: open(.downloads)
        case .agents: open(.agents)
        case .watch: open(.watch)
        case .microphone, .volume: open(.mixer)
        default: open()
        }
    }

    func showMicrophone(muted: Bool) -> Bool {
        let strings = L10n.shared.s
        return show(NotchNotice(event: .microphone, title: muted ? strings.micMutedHUD : strings.micUnmutedHUD,
                                detail: "", symbol: muted ? "mic.slash.fill" : "mic.fill"))
    }

    func showBrightness(_ level: Double) -> Bool {
        show(NotchNotice(event: .brightness, title: FeatureStrings.notch(L10n.shared.language).brightness,
                         detail: "\(Int((level * 100).rounded()))%", symbol: "sun.max.fill", level: level))
    }

    func showKeyboardLight(_ level: Double) -> Bool {
        show(NotchNotice(event: .keyboardLight, title: FeatureStrings.brightness(L10n.shared.language).keyboardLight,
                         detail: "\(Int((level * 100).rounded()))%", symbol: "light.max", level: level))
    }

    func showVolume(_ volume: Double, muted: Bool? = nil) -> Bool {
        let silent = muted == true || volume <= 0
        return show(NotchNotice(event: .volume, title: FeatureStrings.notch(L10n.shared.language).volume,
                                detail: "\(Int((volume * 100).rounded()))%",
                                symbol: silent ? "speaker.slash.fill" : "speaker.wave.2.fill", level: silent ? 0 : volume))
    }
}
