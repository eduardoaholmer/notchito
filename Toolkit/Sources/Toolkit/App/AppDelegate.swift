// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import os.log
import Combine
import SwiftUI
import UserNotifications

/// The module's own controller. Notchito's app delegate owns the application
/// and calls it; it is never installed as the application's delegate.
final class AppDelegate: NSObject, NSPopoverDelegate, NSWindowDelegate {
    /// The one the app started, nil while the module is not running.
    static private(set) var current: AppDelegate?

    static func start(configuredFeatureKeys: Set<String>) {
        guard current == nil else { return }
        let delegate = AppDelegate()
        delegate.configuredFeatureKeys = configuredFeatureKeys
        current = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    }

    var configuredFeatureKeys: Set<String> = []
    private var statusController: StatusItemController!
    private let popover = NSPopover()
    private var popoverDismissMonitor: Any?
    private var popoverLocalDismissMonitor: Any?
    private var popoverKeyboardMonitor: Any?
    private var popoverIsClosing = false
    /// Counts close fades, so a fade cut short by a reopen never closes the
    /// panel shown after it.
    private var popoverCloseFadeSerial = 0
    private var popoverIsFadingOut = false
    /// The window being faded, kept for the end of the fade even if the
    /// popover has let go of it by then.
    private weak var fadingPopoverWindow: NSWindow?
    private var popoverIsReopening = false
    private var popoverCloseIsAppRequested = false
    /// The last visible geometry and event destination survive AppKit's teardown.
    private var popoverLastFrame: CGRect?
    private var popoverLastWindowNumber: Int?
    private var popoverForeignReopenAt = Date.distantPast
    private var popoverIsSwitchingAnchor = false
    private var panelPresentation: PanelPresentation?
    private var panelPresentationSerial = 0
    private var panelPresentationObservers: [NSObjectProtocol] = []
    /// The app to hand activation back to when the panel is dismissed, so
    /// Vorssaint does not stay in front. Captured when a click opens the panel
    /// and kept current by the observers below while the panel is shown.
    private var panelActivationSource: NSRunningApplication?

    /// Actions opened from our panel keep the app that was actually active,
    /// even when it has no ordinary window in the current Space.
    var panelActivationSourcePID: pid_t? {
        guard let source = panelActivationSource, !source.isTerminated else { return nil }
        return source.processIdentifier
    }
    private var panelActivationObservers: [NSObjectProtocol] = []
    private var popoverCloseReason: PanelCloseReason?
    private var metricAnchorSwitchSerial = 0
    private var storedMetricReading: MenuBarMetric?
    /// The reading last clicked in the menu bar, while its detail is what the
    /// panel shows. The detail header's back button changes the focus without
    /// telling us, so the stored reading alone would still look active.
    private var activeMetricReading: MenuBarMetric? {
        get {
            guard MenuPanelFocus.shared.activeMetric != nil else { return nil }
            return storedMetricReading
        }
        set { storedMetricReading = newValue }
    }
    private var popoverCloseCompletions: [() -> Void] = []
    private var isTerminating = false
    private var terminationPreparationPending = false
    private var cancellables = Set<AnyCancellable>()
    private var settingsWindow: NSWindow?
    private var settingsKeepsAppRegular = false

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Before any window exists, so nothing is ever built with the wrong
        // appearance and then repainted.
        AppAppearanceController.shared.apply()
        GlobalShortcut.startObservingKeyboardLayout()
        // UNUserNotificationCenter aborts in a process without a bundle;
        // guard keeps ad-hoc runs of the bare binary alive for probing.
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
        }
        Self.boundAccessibilityWaits()
        // Pay the first AppKit process lookup before an input callback needs
        // it. Each click still resolves the current process independently.
        _ = AssistiveKeyboard.isRunning

        DispatchQueue.global(qos: .utility).async {
            RecorderGIFWorkspace.sweep()
        }

        // Shape a clean install before any feature can create a listener,
        // timer or shortcut. The onboarding can replace this set after the
        // person chooses what they actually want.
        FeaturePreset.prepareFirstRunAvailability(preserving: configuredFeatureKeys)

        // Recover displays before other services read the screen layout. The
        // saved list can outlive an uninstall, so it alone decides whether
        // this launch needs the brightness service for recovery.
        if BrightnessService.hasDisplaysToRestore {
            BrightnessService.shared.restoreDisplaysLeftOff()
        }

        HorizontalWheelScrolling.install()
        PanelLayout.resetCollapsedSectionsOnce(for: "2.15.1")

        statusController = StatusItemController()
        statusController.onLeftClick = { [weak self] in
            self?.captureStatusClick()
            self?.toggleMainPopover()
        }
        statusController.onRightClick = { [weak self] button in
            if AppFeature.keepAwake.isAvailable
                && UserDefaults.standard.bool(forKey: DefaultsKey.keepAwakeRightClickToggle) {
                KeepAwakeManager.shared.toggle()
            } else {
                self?.showContextMenu(from: button)
            }
        }
        statusController.onMetricClick = { [weak self] metric, button, anchorRect in
            self?.captureStatusClick()
            self?.showMetricPanel(for: metric, anchoredTo: button, anchorRect: anchorRect)
        }
        statusController.onClipboardPreviewClick = {
            // No captureStatusClick() here, unlike the other click handlers:
            // it only ever helps anchor the main popover to a status item,
            // and this action opens the clipboard quick panel instead, which
            // centers itself on the pointer's screen rather than anchoring to
            // any status item.
            ClipboardHistoryService.shared.toggleHistoryWindow()
        }
        // The shelf drop zone chip anchors itself under the menu bar icon. The
        // provider is registered on the type, so a launch with no shelf
        // installed never builds the service (and its saved items) for it.
        ShelfService.statusItemFrameProvider = { [weak self] in
            guard let item = self?.statusController.statusItem, item.isVisible,
                  let window = self?.statusController.button?.window else { return nil }
            let frame = window.frame
            guard StatusItemAnchorSupport.isTrustworthyStatusFrame(frame) else { return nil }
            return frame
        }

        setUpPopover()
        bindManagers()

        // A marker from an earlier build may name a hotkey id this build no
        // longer owns; give it back before any feature decides what to hold,
        // except the ids the switcher is about to take over again, which stay
        // off rather than flipping on and back. It has to run before the first
        // claim of the launch — keep-awake makes one on the next line — because
        // a claim resolves what every source wants together, and a marker no
        // source has spoken for yet resolves to nothing and is handed back whole.
        SystemShortcutTakeover.recoverIfNeeded(keeping: AppSwitcher.launchTakeoverIDs())
        HotkeyManager.shared.onActivate = { KeepAwakeManager.shared.toggle() }
        HotkeyManager.shared.syncWithPreferences()

        KeepAwakeManager.shared.recoverIfNeeded {
            KeepAwakeManager.shared.activateOnLaunchIfNeeded()
        }
        SpacesOrderHold.recoverIfNeeded()
        // One binding per feature: only available features are touched, so a
        // feature switched off in the hub never even instantiates here.
        FeatureRuntime.shared.syncAtLaunch()
        if !AppFeature.finderNewFile.isAvailable { FinderNewFileService.suspend() }
        if AppFeature.monitorPower.isAvailable, PowerSampler.hasInternalBattery {
            MaxCapacityProbe.shared.refreshIfStale()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)

        // If Accessibility is granted while the app is running (e.g. during
        // onboarding), bring the input features up without a relaunch.
        Permissions.shared.$accessibilityScope
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in
                var features: [AppFeature] = [
                    .scrollInverter, .scrollHorizontal, .scrollZoom, .scrollSpeed, .focusFollowsMouse, .smoothScroll, .linearScroll, .mouseNavigation, .switcher,
                    .dockPreview, .finderCutPaste, .finderRename, .autoQuit, .dockClick,
                    .middleClick, .windowMaximizer, .keyboardDebounce, .windowLayout,
                    .textSnippets, .brightness, .radialMenu, .mouseButtonShortcuts,
                    .mouseClickDebounce, .superKey, .quitWindowProtection, .mixer, .musicBlock, .notch,
                ]
                // Cleaning Mode owns these taps until it releases the lock.
                if AppFeature.cleaningMode.isAvailable && CleaningModeManager.shared.isActive {
                    features.removeAll { [.keyboardDebounce, .mouseClickDebounce, .middleClick,
                                          .mouseNavigation, .mouseButtonShortcuts, .radialMenu].contains($0) }
                }
                FeatureRuntime.shared.sync(features)
            }
            .store(in: &cancellables)

        // Folder access can change without a change to Full Disk Access.
        Permissions.shared.$diskAccess
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in FeatureRuntime.shared.sync([.uninstaller]) }
            .store(in: &cancellables)

        Permissions.shared.$screenRecording
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in
                FeatureRuntime.shared.sync([.dockPreview, .screenRecorder])
            }
            .store(in: &cancellables)

        // Keep the menu titles in step with the in-app language.
        L10n.shared.$language
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                FeatureRuntime.shared.sync([.finderNewFile])
            }
            .store(in: &cancellables)

    }

    /// Asking another app about its windows waits for that app to answer, and
    /// the wait allowed by default is a second and a half per question. An app
    /// that is busy saving, or stuck on a slow disk, would hold this one still
    /// for that long each time, and this app asks in places where the whole
    /// session is waiting on it. The limit is set once here, low enough that a
    /// slow answer is dropped rather than felt. The value matches what the
    /// window features already settled on for themselves. It applies to every
    /// question asked from this process, whichever element it is asked of, so
    /// it also covers the places that never set one of their own.
    private static func boundAccessibilityWaits() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.35)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationPreparationPending { return .terminateLater }
        // Video delivery needs the main queue and may open an editor. Decline
        // this quit before AppKit enters its modal wait or we close admission.
        if ScreenRecorderService.shared.shouldCancelTerminationForVideo() {
            FeatureRuntime.shared.cancelRelaunch()
            return .terminateCancel
        }
        let finderPending = FinderNewFileService.beginTermination()
        _ = ScreenCaptureService.shared.cancelCountdownIfActive()
        let audioPending = ScreenRecorderService.shared.beginTermination()
        if !finderPending && !audioPending && InputSourceBorrow.restoreTo == nil {
            guard FeatureRuntime.shared.prepareRelaunchIfRequested() else {
                FinderNewFileService.cancelTermination()
                ScreenRecorderService.shared.cancelTermination()
                return .terminateCancel
            }
            return .terminateNow
        }
        terminationPreparationPending = true
        // AppKit can wait inside a main-queue callback. Both barriers deliver
        // on the main run loop in its ordinary and modal modes.
        ScreenRecorderService.shared.finishAudioBeforeTermination { [weak self] in
            FinderNewFileService.finishPendingIOBeforeTermination { [weak self] in
                InputSourceBorrow.restore()
                let accepted = FeatureRuntime.shared.prepareRelaunchIfRequested()
                if !accepted {
                    FinderNewFileService.cancelTermination()
                    ScreenRecorderService.shared.cancelTermination()
                }
                self?.terminationPreparationPending = false
                sender.reply(toApplicationShouldTerminate: accepted)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        InputSourceBorrow.restore()
        if AppFeature.notch.isAvailable { NotchService.shared.stop(restoreCapture: false) }
        if AppFeature.brightness.isAvailable {
            BrightnessService.shared.restoreDisplaysBeforeTermination()
        }
        ExtraBrightnessService.shared.stop()
        ProcessUsageService.shared.stopNetworkMonitoring(force: true)
        URLCleanerService.shared.stop()
        FocusFollowsMouseService.shared.stop()
        WindowMaximizer.shared.stop()
        WindowLayoutService.shared.suspend()
        KeyboardDebounceService.shared.suspend()
        MouseClickDebounceService.shared.suspend()
        TextSnippetService.shared.suspend()
        // Takes the Super key mapping back out before the process goes away.
        SuperKeyService.shared.suspend()
        // Dock's app and window switcher hotkeys persist after quit.
        AppSwitcher.shared.suspend()
        MouseButtonShortcutService.shared.suspend()
        MiddleClickService.shared.suspend()
        ScrollInverter.shared.suspend()
        SmoothScrollService.shared.suspend()
        if AppFeature.mouseAcceleration.isAvailable
            || MouseAccelerationRecovery.hasPendingEntries() {
            MouseAccelerationService.shared.stop()
        }
        MouseNavigationService.shared.suspend()
        DockPreviewService.shared.stop()
        SoundOutputSwitcher.shared.stop()
        PreciseVolumeRollerService.shared.stop()
        AppVolumeMixer.shared.stopAll()
        // Restore a singular preferred-microphone override. An active
        // microphone priority selection remains the system input on quit.
        AudioInputDeviceManager.shared.stop()
        // Flushes any scratchpad edit still inside the save debounce.
        ScratchpadService.shared.suspend()
        // Every macOS shortcut a feature took over goes back now, whichever
        // feature held it; not all of them suspend here.
        SystemShortcutTakeover.restoreAll()
        // The clipboard history persists through an async pipeline; the last
        // mutation (often a Clear) must land before the process dies.
        if AppFeature.clipboardHistory.isAvailable {
            ClipboardHistoryService.shared.flushBeforeTermination()
        }
        KeepAwakeManager.shared.deactivate(reason: .quit)
    }

    /// Whether the menu bar icon is actually visible on a screen, rather than
    /// present in the status bar but clipped or dropped by a crowded/notched menu
    /// bar (in which case the button still has a window, just not an on-screen one).
    private static let menuBarLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "notchito",
                                           category: "menubar")
    private static let updateLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "notchito",
                                          category: "update")

    private func iconIsOnScreen() -> Bool {
        // A hidden item is not on screen, whatever frame its window last had.
        guard statusController?.statusItem.isVisible == true,
              let frame = statusController?.statusItem.button?.window?.frame else { return false }
        // The band test, not mere intersection: an item macOS never places
        // keeps a full-size window at the main display's bottom-left origin,
        // which intersects that screen and read as "appeared" (#1394).
        return StatusItemPlacementSupport.isPlacedStatusFrame(frame, screenFrames: NSScreen.screens.map(\.frame))
    }

    private func iconIsSettling() -> Bool {
        StatusItemAnchorSupport.isSettlingStatusFrame(
            statusController?.statusItem.button?.window?.frame)
    }

    /// What the recovery saw, in the app's own log. Whether macOS gave the
    /// rebuilt item a place is invisible from the outside, so a report of an
    /// icon that never comes back has nothing to go on without this
    /// (issue #369). Read with:
    /// log show --last 1h --predicate 'category == "menubar"'
    private func logStatusItemPlacement(_ stage: String) {
        let window = statusController?.statusItem.button?.window
        let frame = window?.frame ?? .zero
        let placement = "\(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.width))x\(Int(frame.height))"
        let screens = NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }
            .joined(separator: ",")
        let visible = statusController?.statusItem.isVisible ?? false
        let manager = Self.runningMenuBarManagerName() ?? "none"
        Self.menuBarLog.log("reshow \(stage, privacy: .public) window=\(window != nil) frame=\(placement, privacy: .public) visible=\(visible) screens=\(screens, privacy: .public) organizer=\(manager, privacy: .public)")
    }

    private func bindManagers() {
        KeepAwakeManager.shared.onSessionEnded = { reason in
            let strings = L10n.shared.s
            switch reason {
            case .timer:
                Notifier.post(title: strings.notifySessionEndedTitle, body: strings.notifySessionEndedBody)
            case .battery:
                Notifier.post(title: strings.notifyBatteryTitle, body: strings.notifyBatteryBody)
            default:
                break
            }
        }
    }

    // MARK: - Main panel

    private func setUpPopover() {
        // Application-defined (not .transient) so the panel stays open while the
        // user works in our own Settings window and sees changes live. Click
        // monitors below dismiss it when it would block that same Settings window.
        popover.behavior = .applicationDefined
        popover.animates = true
        // On macOS 26 and later the panel paints across the balloon, including
        // the arrow, while its controls stay inside the safe area. Older AppKit
        // versions misplace full-size content, so keep the inset layout and let
        // the popover draw its native material and corners there.
        popover.hasFullSizeContent = PanelSurface.popoverHostsFullSizeContent
        popover.delegate = self
        let host = NSHostingController(rootView: MenuPanelView())
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        AppAppearanceController.shared.follow(panel: popover)
    }

    /// Shown and not on its way out. A click on a panel that is fading out
    /// opens it again rather than being lost to the fade.
    private var popoverIsOpen: Bool {
        popover.isShown && !popoverIsClosing
    }

    private func togglePopover(anchor button: NSStatusBarButton? = nil,
                               anchorRect: NSRect? = nil) {
        if popoverIsOpen {
            closePopover(reason: .statusItem)
            return
        }
        showPopover(anchor: button, anchorRect: anchorRect)
    }

    private func toggleMainPopover() {
        let wasMetric = MenuPanelFocus.shared.activeMetric != nil
        activeMetricReading = nil
        if popoverIsOpen, wasMetric {
            MenuPanelFocus.shared.showNormalPanel()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                guard let self, self.popover.isShown,
                      MenuPanelFocus.shared.activeMetric == nil else { return }
                self.reanchorMainPopover()
            }
            return
        }
        if !popoverIsOpen {
            MenuPanelFocus.shared.showNormalPanel()
        }
        togglePopover(anchorRect: statusController?.mainItemAnchorRect())
    }

    /// Moves an open panel from a reading to the main status icon without
    /// closing it, so the main menu and a reading chain both ways.
    private func reanchorMainPopover() {
        guard popover.isShown, let button = statusController?.button else { return }
        let anchorRect = statusController?.mainItemAnchorRect() ?? button.bounds
        popoverIsSwitchingAnchor = true
        PanelInteractionState.shared.anchorScreen = statusScreen(for: button)
        popover.animates = false
        popover.show(relativeTo: anchorRect, of: button, preferredEdge: .minY)
        MenuPanelFocus.shared.setPopoverVisible(popover.isShown)
        popover.animates = true
        if popover.isShown, !popoverIsFadingOut {
            popoverIsClosing = false
            popoverCloseIsAppRequested = false
            popoverCloseReason = nil
        }
        popover.contentViewController?.view.window?.makeKey()
        if let window = popover.contentViewController?.view.window {
            configurePopoverWindow(window)
            beginPopoverDriftCorrection(window: window,
                                        anchor: resolvePanelAnchor(for: button,
                                                                   anchorRect: anchorRect,
                                                                   window: window))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self else { return }
            self.popoverIsSwitchingAnchor = false
            guard self.popover.isShown else {
                self.statusController.setMicBadgeHeld(false)
                self.releasePanelResources()
                self.endPanelActivationTracking()
                return
            }
        }
    }

    func isOverStatusItem(_ point: NSPoint) -> Bool {
        statusController?.containsStatusItem(at: point) == true
    }

    private func showMetricPanel(for metric: MenuBarMetric,
                                 anchoredTo button: NSStatusBarButton,
                                 anchorRect: NSRect) {
        let detailKind = metric.detailKind
        if popoverIsOpen {
            if activeMetricReading == metric,
               MenuPanelFocus.shared.activeMetric == detailKind {
                activeMetricReading = nil
                metricAnchorSwitchSerial &+= 1
                MenuPanelFocus.shared.clearMetricFocus()
                closePopover(animated: false, reason: .statusItem)
                return
            }
            activeMetricReading = metric
            MenuPanelFocus.shared.focus(detailKind)
            scheduleMetricAnchorSwitch(to: detailKind, anchoredTo: button, anchorRect: anchorRect)
            return
        }
        activeMetricReading = metric
        MenuPanelFocus.shared.focus(detailKind)
        showPopover(anchor: button, anchorRect: anchorRect)
    }

    private func scheduleMetricAnchorSwitch(to detailKind: MetricDetailKind,
                                            anchoredTo button: NSStatusBarButton,
                                            anchorRect: NSRect) {
        metricAnchorSwitchSerial &+= 1
        let serial = metricAnchorSwitchSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self, weak button] in
            guard let self,
                  let button,
                  self.popover.isShown,
                  self.metricAnchorSwitchSerial == serial,
                  MenuPanelFocus.shared.activeMetric == detailKind else { return }
            self.reanchorMetricPopover(to: detailKind, anchoredTo: button, anchorRect: anchorRect)
        }
    }

    private func reanchorMetricPopover(to detailKind: MetricDetailKind,
                                       anchoredTo button: NSStatusBarButton,
                                       anchorRect: NSRect) {
        guard popover.isShown else {
            MenuPanelFocus.shared.focus(detailKind)
            showPopover(anchor: button, anchorRect: anchorRect, animate: false, activate: false)
            return
        }
        popoverIsSwitchingAnchor = true
        MenuPanelFocus.shared.setSwitchingMetricAnchor(true)
        let expectedMidX = statusButtonMidX(button, in: anchorRect)
        // The panel measures itself against this while the popover lays out,
        // so it has to be right before the content is asked for its size.
        PanelInteractionState.shared.anchorScreen = statusScreen(for: button)
        popover.animates = false
        popover.show(relativeTo: anchorRect, of: button, preferredEdge: .minY)
        MenuPanelFocus.shared.setPopoverVisible(popover.isShown)
        popover.animates = true
        if popover.isShown, !popoverIsFadingOut {
            popoverIsClosing = false
            popoverCloseIsAppRequested = false
            popoverCloseReason = nil
        }
        popover.contentViewController?.view.window?.makeKey()
        if let window = popover.contentViewController?.view.window {
            configurePopoverWindow(window)
            beginPopoverDriftCorrection(window: window,
                                        anchor: resolvePanelAnchor(for: button,
                                                                   anchorRect: anchorRect,
                                                                   window: window))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak button] in
            guard let self else {
                MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
                return
            }
            guard let button,
                  self.popover.isShown,
                  self.metricAnchorSwitchSerial > 0,
                  MenuPanelFocus.shared.activeMetric == detailKind else {
                self.popoverIsSwitchingAnchor = false
                MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
                // A close in this window, like a second click on the same
                // metric, ran while switching, so popoverDidClose kept these.
                if !self.popover.isShown {
                    self.statusController.setMicBadgeHeld(false)
                    self.releasePanelResources()
                    self.endPanelActivationTracking()
                }
                return
            }
            // The pinned anchor is the yardstick; a reported frame the system
            // has since parked out of the way is not.
            if let expectedMidX = self.popoverAnchor?.midX ?? expectedMidX,
               let popoverMidX = self.popover.contentViewController?.view.window?.frame.midX,
               abs(popoverMidX - expectedMidX) <= 34 {
                self.popoverIsSwitchingAnchor = false
                MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
                return
            }
            self.switchMetricPopover(to: detailKind, anchoredTo: button, anchorRect: anchorRect)
        }
    }

    private func statusButtonMidX(_ button: NSStatusBarButton, in rect: NSRect? = nil) -> CGFloat? {
        guard let window = button.window else { return nil }
        return window.convertToScreen(button.convert(rect ?? button.bounds, to: nil)).midX
    }

    /// Where the user last physically clicked a status button, captured at
    /// action time. The deferred metric re-shows fire up to ~0.2s after the
    /// click, and re-reading the pointer there would chase a flicked-away
    /// cursor; the captured point is immune to that. Accessibility presses
    /// (no mouse event) capture nothing, so they never "correct" toward a
    /// pointer parked anywhere on screen.
    private var lastStatusClick: (point: NSPoint, at: Date)?
    private var popoverAnchor: PanelAnchor?
    private var lastGoodPanelAnchor: PanelAnchor?
    private var popoverDriftObservers: [NSObjectProtocol] = []
    private var popoverPositioningPanel: NSPanel?

    /// How long a captured click still counts as "where the icon is".
    private static let statusClickFreshness: TimeInterval = 0.5

    /// The spot an open panel holds: the horizontal middle and the top edge it
    /// must keep across content resizes, plus the screen the menu bar icon was
    /// on. The screen travels with the anchor instead of being read back from
    /// the panel's window, because a window already flung to a corner can
    /// report a different display and would then be clamped against that one.
    private struct PanelAnchor {
        /// The opening popover window's horizontal center, used while direct
        /// frame correction is still responsible for placement.
        let midX: CGFloat
        /// The opening arrow's screen-space tip, used once the popover hangs
        /// from a stable positioning view. With a trustworthy status frame this
        /// is the status button's center, while `midX` is the already-placed
        /// window's center; AppKit's horizontal edge clamp can make them differ.
        /// Fallback anchors know only one x coordinate and use it for both.
        let tipX: CGFloat
        let top: CGFloat
        let screen: NSScreen?
        /// False when it came from a fallback, so a guess never becomes the
        /// remembered good anchor for the rest of the session.
        let trusted: Bool
        /// True when the anchor is known to beat the status item's frame from
        /// the moment the panel opens, because a physical click landed clearly
        /// outside that frame. Otherwise the anchor waits: while the frame
        /// still describes a spot in the menu bar the system places the panel
        /// better than any remembered point can, following the icon as the bar
        /// shuffles items around it.
        let overridesSoundFrame: Bool
        /// The button the anchor was taken from, so "does the frame still
        /// describe the bar?" asks the item the panel is actually hanging off
        /// (a metric item, not necessarily the main icon).
        weak var button: NSStatusBarButton?
    }

    private func captureStatusClick() {
        guard let event = NSApp.currentEvent,
              Self.statusClickEventTypes.contains(event.type),
              (0...Self.statusClickFreshness).contains(ProcessInfo.processInfo.systemUptime - event.timestamp)
        else {
            lastStatusClick = nil
            return
        }
        lastStatusClick = (NSEvent.mouseLocation, Date())
    }

    private var freshStatusClick: NSPoint? {
        guard let click = lastStatusClick,
              (0...Self.statusClickFreshness).contains(Date().timeIntervalSince(click.at)) else { return nil }
        return click.point
    }

    /// The on-screen midX the open panel must center on, or nil when the
    /// button's reported frame can be trusted. A fresh physical click landing
    /// clearly outside the frame the button claims to occupy is the macOS 27
    /// stale-frame mismatch (see StatusItemAnchorSupport): the click marks
    /// where the icon is actually drawn, so the panel centers there. The
    /// positioning rect cannot express this (AppKit intersects it with the
    /// button's bounds), so the correction moves the popover's window instead.
    private func correctedPopoverMidX(for button: NSStatusBarButton, in rect: NSRect?, on screen: NSScreen?) -> CGFloat? {
        guard let click = freshStatusClick else { return nil }
        if let rect, let screen, let local = statusController.localPoint(click, on: screen, in: button),
           let reported = statusButtonMidX(button, in: rect) {
            // The drawn reading may shift even while the click still lands
            // inside the old (wide) window. Preserve the center of its span.
            let drawn = click.x + rect.midX - local.x
            return abs(drawn - reported) > 1 ? drawn : nil
        }
        guard let reportedMidX = statusButtonMidX(button),
              StatusItemAnchorSupport.anchorDriftX(clickX: click.x,
                                                   reportedMidX: reportedMidX,
                                                   buttonWidth: button.bounds.width) != nil
        else { return nil }
        return click.x
    }

    private static let statusClickEventTypes: Set<NSEvent.EventType> = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
    ]

    /// The screen the menu bar icon lives on, for the panel's height cap and
    /// for clamping it once it is open.
    private func statusScreen(for button: NSStatusBarButton) -> NSScreen? {
        // Replicated menu bars (including Sidecar) can report the status
        // window on a different display. The captured click identifies the
        // actual bar, including vertically arranged screens with the same x.
        if let click = freshStatusClick,
           let clicked = NSScreen.screens.first(where: { NSMouseInRect(click, $0.frame, false) }) {
            return clicked
        }
        if let frame = button.window?.frame,
           let hosting = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            return hosting
        }
        // A window parked out of the visible area reports no screen of its own,
        // and that is exactly the state this path exists for, so fall back to
        // the display that owns the bar rather than to whichever one happens to
        // hold the key window.
        return button.window?.screen ?? NSScreen.withMenuBar
    }

    /// Whether the item the panel hangs off still reports a frame that sits in
    /// a menu bar. While it does, the system's own placement wins and the
    /// remembered anchor stays out of the way; once it stops (a bar that hides
    /// itself parks the window out of the visible area) the anchor takes over.
    private func frameStillDescribesMenuBar(_ anchor: PanelAnchor) -> Bool {
        guard let frame = anchor.button?.window?.frame,
              let screen = anchor.screen, screen.isStillAttached else { return false }
        return StatusItemAnchorSupport.isTrustworthyStatusFrame(frame, screenFrames: [screen.frame])
    }

    private func statusFrameNeedsAnchorOverride(_ anchor: PanelAnchor) -> Bool {
        anchor.overridesSoundFrame || !frameStillDescribesMenuBar(anchor)
    }

    /// The spot the panel must hold while it is open, decided at the moment it
    /// opens: the user has just clicked the icon, so the menu bar is up and its
    /// frame is at its most trustworthy. Everything after that (a bar that
    /// slides away, a status item stranded at the slot it was born in) is read
    /// from a frame that no longer describes where the icon is.
    private func resolvePanelAnchor(for button: NSStatusBarButton,
                                    anchorRect: NSRect? = nil,
                                    window: NSWindow) -> PanelAnchor {
        let screen = statusScreen(for: button)
        let statusFrame = button.window?.frame
        let frameIsSound = statusFrame.map {
            StatusItemAnchorSupport.isTrustworthyStatusFrame($0, screenFrames: screen.map { [$0.frame] } ?? [])
        } ?? false
        let corrected = correctedPopoverMidX(for: button, in: anchorRect, on: screen)
        if frameIsSound, statusFrame != nil {
            // Where the popover has just been placed is the anchor: with a
            // sound frame the system put it exactly right, including its own
            // clamping near a screen edge, so holding that spot changes
            // nothing about how an open panel looks. It is held in reserve,
            // though, and only applied once that frame stops describing the
            // bar. A fresh physical click that clearly disagrees with the
            // frame is the stranded item instead, and then the click marks
            // where the icon really is and outranks the frame right away.
            return PanelAnchor(midX: corrected ?? window.frame.midX,
                               tipX: corrected ?? statusButtonMidX(button, in: anchorRect) ?? window.frame.midX,
                               top: window.frame.maxY,
                               screen: screen,
                               trusted: true,
                               overridesSoundFrame: corrected != nil,
                               button: button)
        }
        // A real click outranks both a frame on another display and a spot
        // remembered from an earlier opening. Reset the top as well as x:
        // the first AppKit placement may have used an entirely different bar.
        if let click = freshStatusClick, let screen,
           NSMouseInRect(click, screen.frame, false) {
            let midX = corrected ?? click.x
            return PanelAnchor(midX: midX, tipX: midX,
                               top: screen.visibleFrame.maxY, screen: screen,
                               trusted: true, overridesSoundFrame: true, button: button)
        }
        // Without a click or a usable frame, reuse this session's last spot
        // before falling back to the corner of the screen that owns the bar.
        // The remembered spot is only worth reusing while it still describes
        // somewhere that exists. One captured on a display that has since been
        // unplugged would put the panel against an edge of the display that is
        // left, which is the very thing this is here to prevent.
        if let remembered = lastGoodPanelAnchor,
           let rememberedScreen = remembered.screen,
           rememberedScreen.isStillAttached,
           rememberedScreen.displayID == screen?.displayID {
            // Reused for an item whose frame is already pointing nowhere, so it
            // has to act now rather than wait for a frame that will not recover.
            return PanelAnchor(midX: remembered.midX, tipX: remembered.tipX,
                               top: remembered.top,
                               screen: screen, trusted: true,
                               overridesSoundFrame: true, button: button)
        }
        lastGoodPanelAnchor = nil
        let visible = screen?.visibleFrame ?? window.frame
        return PanelAnchor(midX: visible.maxX, tipX: visible.maxX,
                           top: visible.maxY, screen: screen,
                           trusted: false, overridesSoundFrame: true, button: button)
    }

    /// Keeps the popover at the opening anchor when its status item stops being
    /// trustworthy. Ordinary menu-bar movement remains AppKit's responsibility;
    /// an untrustworthy frame instead gets a stable screen-space positioning
    /// view so both the window and its arrow survive later geometry changes.
    private func beginPopoverDriftCorrection(window: NSWindow, anchor: PanelAnchor) {
        endPopoverDriftCorrection()
        armPopoverDriftCorrection(window: window, anchor: anchor)
    }

    /// Re-arms drift correction after AppKit re-shows the popover against our
    /// stable positioning view. Keeping the panel out of the ordinary teardown
    /// prevents `popoverDidClose` from closing the new anchor mid-switch.
    private func beginPopoverDriftCorrection(window: NSWindow,
                                             anchor: PanelAnchor,
                                             preserving positioningPanel: NSPanel) {
        endPopoverDriftCorrection(preserving: positioningPanel)
        popoverPositioningPanel = positioningPanel
        positioningPanel.orderFrontRegardless()
        armPopoverDriftCorrection(window: window, anchor: anchor)
    }

    private func armPopoverDriftCorrection(window: NSWindow, anchor: PanelAnchor) {
        popoverAnchor = anchor
        if anchor.trusted { lastGoodPanelAnchor = anchor }
        PanelInteractionState.shared.anchorScreen = anchor.screen
        if popoverPositioningPanel != nil {
            useStablePopoverPositioningViewIfNeeded(window)
        } else {
            applyPopoverDriftFrame(window)
        }
        popoverLastFrame = window.frame
        popoverLastWindowNumber = window.windowNumber
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            popoverDriftObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { [weak self, weak window] notification in
                guard let self, let window else { return }
                self.popoverLastFrame = window.frame
                // Once the popover hangs from the stable view, that view is the
                // only authority for placement. Recompute its screen-space
                // position on both resize and move; applying the old midX frame
                // as well would fight AppKit's tip-aware edge clamping.
                if self.popoverPositioningPanel != nil {
                    self.useStablePopoverPositioningViewIfNeeded(window)
                    return
                }
                let contentResized = notification.name == NSWindow.didResizeNotification
                if contentResized, self.useStablePopoverPositioningViewIfNeeded(window) { return }
                self.applyPopoverDriftFrame(window)
                guard contentResized else { return }
                // A status-item frame can become untrustworthy after the
                // popover opens. AppKit may run another placement pass after
                // publishing the resize, so check once more on the next turn.
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self,
                          let window,
                          self.popover.isShown,
                          window === self.popover.contentViewController?.view.window else { return }
                    self.useStablePopoverPositioningViewIfNeeded(window)
                }
            })
        }
    }

    private func applyPopoverDriftFrame(_ window: NSWindow) {
        guard let anchor = popoverAnchor,
              // A healthy bar places the panel better than the anchor can, and
              // keeps it under an icon that shifts as items come and go, so the
              // anchor stays dormant until that frame stops meaning anything.
              statusFrameNeedsAnchorOverride(anchor),
              let visible = anchorVisibleFrame(anchor, window: window) else { return }
        let frame = window.frame
        let target = StatusItemAnchorSupport.pinnedPanelFrame(size: frame.size,
                                                              anchorMidX: anchor.midX,
                                                              anchorTop: anchor.top,
                                                              visibleFrame: visible)
        // The 2pt tolerance breaks the loop with our own setFrame's didMove.
        guard abs(frame.midX - target.midX) > 2 || abs(frame.maxY - target.maxY) > 2 else { return }
        window.setFrame(target, display: true)
    }

    /// An untrustworthy status-item frame leaves AppKit pointing the arrow at a
    /// parked positioning view. Replace it with a transparent screen-space view
    /// at the opening arrow location, and keep that view current as the popover
    /// or display geometry changes.
    @discardableResult
    private func useStablePopoverPositioningViewIfNeeded(_ window: NSWindow) -> Bool {
        guard let anchor = popoverAnchor,
              popoverPositioningPanel != nil
                || statusFrameNeedsAnchorOverride(anchor),
              let visibleFrame = anchorVisibleFrame(anchor, window: window) else { return false }
        let targetFrame = StatusItemAnchorSupport.pinnedPanelFrame(size: window.frame.size,
                                                                  anchorMidX: anchor.midX,
                                                                  anchorTop: anchor.top,
                                                                  visibleFrame: visibleFrame)
        let tipX = min(max(anchor.tipX, visibleFrame.minX), visibleFrame.maxX)
        let anchorRect = CGRect(x: tipX - 0.5, y: targetFrame.maxY, width: 1, height: 1)
        if let panel = popoverPositioningPanel {
            if abs(panel.frame.minX - anchorRect.minX) > 0.5
                || abs(panel.frame.minY - anchorRect.minY) > 0.5 {
                panel.setFrame(anchorRect, display: false)
            }
            return true
        }
        let panel = OverlayPanel(contentRect: anchorRect,
                                 styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered,
                                 defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = window.level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        let positioningView = NSView(frame: CGRect(origin: .zero, size: anchorRect.size))
        panel.contentView = positioningView
        popoverPositioningPanel = panel
        panel.orderFrontRegardless()
        let preservedAnchor = anchor
        popoverIsSwitchingAnchor = true
        MenuPanelFocus.shared.setSwitchingMetricAnchor(true)
        popover.animates = false
        popover.show(relativeTo: positioningView.bounds,
                     of: positioningView,
                     preferredEdge: .minY)
        MenuPanelFocus.shared.setPopoverVisible(popover.isShown)
        popover.animates = true
        guard popover.isShown,
              let popoverWindow = popover.contentViewController?.view.window else {
            endPopoverDriftCorrection()
            panel.close()
            removePopoverDismissMonitor()
            popoverIsSwitchingAnchor = false
            MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
            // A close during the show ran while switching, so popoverDidClose
            // kept these for a panel that is not coming back.
            if !popover.isShown {
                statusController.setMicBadgeHeld(false)
                releasePanelResources()
                endPanelActivationTracking()
            }
            return false
        }
        if !popoverIsFadingOut {
            popoverIsClosing = false
            popoverCloseIsAppRequested = false
            popoverCloseReason = nil
        }
        configurePopoverWindow(popoverWindow)
        popoverWindow.makeKey()
        beginPopoverDriftCorrection(window: popoverWindow,
                                    anchor: preservedAnchor,
                                    preserving: panel)
        installPopoverDismissMonitor()
        DispatchQueue.main.async { [weak self] in
            self?.popoverIsSwitchingAnchor = false
            MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
        }
        return true
    }

    /// The usable area the panel is clamped to. Prefers the anchor's own screen
    /// and only falls back when that display has since been unplugged.
    private func anchorVisibleFrame(_ anchor: PanelAnchor, window: NSWindow) -> CGRect? {
        if let screen = anchor.screen, screen.isStillAttached {
            return screen.visibleFrame
        }
        return (window.screen ?? NSScreen.withMenuBar)?.visibleFrame
    }

    private func endPopoverDriftCorrection(preserving positioningPanel: NSPanel? = nil) {
        popoverDriftObservers.forEach { NotificationCenter.default.removeObserver($0) }
        popoverDriftObservers.removeAll()
        if popoverPositioningPanel !== positioningPanel {
            popoverPositioningPanel?.close()
        }
        popoverPositioningPanel = nil
        popoverAnchor = nil
        // Nothing is measuring itself against a screen with the panel closed,
        // and holding one keeps a display object alive for no reason.
        PanelInteractionState.shared.anchorScreen = nil
    }

    private func configurePopoverWindow(_ window: NSWindow) {
        // Keep the panel alive next to fullscreen apps and on any Space —
        // without this it blinks shut when another display is fullscreen.
        window.collectionBehavior.insert([.fullScreenAuxiliary, .canJoinAllSpaces])
        if let panel = window as? NSPanel {
            panel.hidesOnDeactivate = false
        }
    }

    private func switchMetricPopover(to detailKind: MetricDetailKind,
                                     anchoredTo button: NSStatusBarButton,
                                     anchorRect: NSRect) {
        popoverIsSwitchingAnchor = true
        MenuPanelFocus.shared.setSwitchingMetricAnchor(true)
        removePopoverDismissMonitor()
        popoverCloseIsAppRequested = true
        popoverIsClosing = true
        popover.animates = false
        popover.close()
        popover.animates = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self, weak button] in
            guard let self else {
                MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
                return
            }
            guard let button else {
                self.popoverIsSwitchingAnchor = false
                MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
                if !self.popover.isShown {
                    self.statusController.setMicBadgeHeld(false)
                    self.endPanelActivationTracking()
                }
                return
            }
            MenuPanelFocus.shared.focus(detailKind)
            self.showPopover(anchor: button, anchorRect: anchorRect, animate: false, activate: false)
            DispatchQueue.main.async {
                self.popoverIsSwitchingAnchor = false
                MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
            }
        }
    }

    private func showPopover(anchor button: NSStatusBarButton? = nil,
                             anchorRect: NSRect? = nil,
                             animate: Bool = true,
                             activate: Bool = true,
                             restoring savedAnchor: PanelAnchor? = nil) {
        // An interrupted or unfinished close continues the same presentation.
        // Keep the requested metric and activation source through its cleanup.
        let wasReopening = popoverIsReopening
        let reopening = wasReopening || (popoverIsFadingOut && popover.isShown)
            || (popoverIsClosing && !popover.isShown)
        let interruptedCloseReason = popoverCloseReason
        popoverIsReopening = reopening
        finishPopoverFadeOut()
        if popoverIsClosing, !popover.isShown, !popoverIsFadingOut {
            Self.menuBarLog.log("panel open completed a close that never finished")
            finishPopoverClose(recoverForeignClose: false)
        }
        popoverIsReopening = wasReopening
        defer {
            if reopening, !wasReopening, !popover.isShown {
                statusController.setMicBadgeHeld(false)
                releasePanelResources()
                returnActivation(to: endPanelActivationTracking(), after: interruptedCloseReason)
            }
        }
        guard !popover.isShown, !popoverIsClosing else { return }
        guard let button = button ?? statusController.button else { return }

        // The panel measures itself against this while the popover lays out, so
        // it has to be known before the content is asked for its size.
        PanelInteractionState.shared.anchorScreen = savedAnchor?.screen ?? statusScreen(for: button)
        statusController.setMicBadgeHeld(true)
        if !animate {
            popover.animates = false
        }
        MenuPanelFocus.shared.setPopoverVisible(true)
        let showStartedAt = ProcessInfo.processInfo.systemUptime
        let relativeRect = anchorRect ?? button.bounds
        popover.show(relativeTo: relativeRect, of: button, preferredEdge: .minY)
        let showDuration = ProcessInfo.processInfo.systemUptime - showStartedAt
        MenuPanelFocus.shared.setPopoverVisible(popover.isShown)
        if !animate {
            popover.animates = true
        }
        if popover.isShown, let window = popover.contentViewController?.view.window {
            configurePopoverWindow(window)
            window.contentView?.layoutSubtreeIfNeeded()
            window.makeKey()
            popoverIsClosing = false
            popoverCloseIsAppRequested = false
            popoverCloseReason = nil
        } else {
            statusController.setMicBadgeHeld(false)
        }
        if activate {
            if !reopening || panelActivationObservers.isEmpty {
                beginPanelActivationTracking()
            }
            // On a full-screen Space, activating Vorssaint makes macOS travel to
            // a desktop Space while the panel stays here. The panel is already
            // key; a click inside it activates the app without leaving the Space.
            if isOnFullScreenSpace(statusScreen(for: button)) {
                Self.menuBarLog.log("panel opened on a full-screen Space; activation skipped")
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        // Only arm the monitors and the anchor if the popover actually presented
        // — otherwise popoverDidClose never fires and both would leak, holding a
        // display object and a window observer for the rest of the session.
        guard popover.isShown else {
            if popoverIsClosing {
                popoverIsReopening = reopening
                finishPopoverClose(recoverForeignClose: false)
                popoverIsReopening = wasReopening
            } else {
                statusController.setMicBadgeHeld(false)
                endPopoverDriftCorrection()
                if !reopening { endPanelActivationTracking() }
            }
            return
        }
        if let window = popover.contentViewController?.view.window {
            beginPopoverDriftCorrection(window: window,
                                        anchor: savedAnchor ?? resolvePanelAnchor(for: button,
                                                                                  anchorRect: anchorRect,
                                                                                  window: window))
            beginPanelPresentationWatch(window: window, startedAt: showStartedAt,
                                        showDuration: showDuration)
        }
        installPopoverDismissMonitor()
    }

    private func installPopoverDismissMonitor() {
        removePopoverDismissMonitor()
        // AppKit can send the global monitor a copy of an activation click
        // delivered to the panel. The event retains its target window number.
        popoverDismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, self.popover.isShown else { return }
            guard !PanelInteractionState.shared.preventsPopoverDismissal else { return }
            let point = NSEvent.mouseLocation
            guard self.statusController.containsStatusItem(at: point) == false else { return }
            let panelNumber = self.popover.contentViewController?.view.window?.windowNumber
            guard !StatusItemAnchorSupport.isPanelSelfClick(eventWindowNumber: event.windowNumber,
                                                            panelWindowNumber: panelNumber) else { return }
            self.logPanelDismissal(source: "outside", event: event, location: point)
            self.closePopover(reason: .outsideClick)
        }

        // Local events cover our own Settings window. Keep Settings + panel open
        // when they sit side by side for live reordering, but close the panel if it
        // overlaps Settings and the user clicks Settings to get it out of the way.
        popoverLocalDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            if self.shouldDismissPopover(forLocalEvent: event) {
                self.logPanelDismissal(source: "settings-overlap", event: event,
                                       location: NSEvent.mouseLocation)
                self.closePopover(reason: .outsideClick)
            }
            return event
        }

        popoverKeyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handlePopoverKeyDown(event)
        }
    }

    // MARK: - Presentation timings

    /// Observation starts after `show()` and initial layout; an update is not
    /// a rendering-completion signal, and resizes during `show()` are excluded.
    private struct PanelPresentation {
        let serial: Int
        let startedAt: TimeInterval
        let showDuration: TimeInterval
        let openingHeight: CGFloat
        let switchingAnchor: Bool
        var firstUpdate: TimeInterval?
        var resizes = 0
        var finalHeight: CGFloat
    }

    private func beginPanelPresentationWatch(window: NSWindow, startedAt: TimeInterval,
                                             showDuration: TimeInterval) {
        logPanelPresentation()
        panelPresentationSerial &+= 1
        let serial = panelPresentationSerial
        panelPresentation = PanelPresentation(
            serial: serial,
            startedAt: startedAt,
            showDuration: showDuration,
            openingHeight: window.frame.height,
            switchingAnchor: popoverIsSwitchingAnchor,
            finalHeight: window.frame.height)
        for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification] {
            panelPresentationObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { [weak self, weak window] notification in
                guard let self, let window,
                      var watch = self.panelPresentation, watch.serial == serial else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - watch.startedAt
                if notification.name == NSWindow.didUpdateNotification {
                    if watch.firstUpdate == nil { watch.firstUpdate = elapsed }
                } else {
                    watch.resizes += 1
                    watch.finalHeight = window.frame.height
                }
                self.panelPresentation = watch
            })
        }
        // Long enough to cover AppKit's own show animation, then logged once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.panelPresentation?.serial == serial else { return }
            self.logPanelPresentation()
        }
    }

    private func logPanelPresentation() {
        guard let watch = panelPresentation else { return }
        let firstUpdate = watch.firstUpdate.map { Self.milliseconds($0) } ?? "none"
        Self.menuBarLog.log("panel open show=\(Self.milliseconds(watch.showDuration), privacy: .public) firstUpdate=\(firstUpdate, privacy: .public) postShowHeight=\(Int(watch.openingHeight))->\(Int(watch.finalHeight)) postShowResizes=\(watch.resizes) switching=\(watch.switchingAnchor)")
        endPanelPresentationWatch()
    }

    private func endPanelPresentationWatch() {
        panelPresentationObservers.forEach(NotificationCenter.default.removeObserver)
        panelPresentationObservers.removeAll()
        panelPresentation = nil
    }

    private static func milliseconds(_ interval: TimeInterval) -> String {
        // Log numbers read the same on every machine, whatever the decimal mark.
        String(format: "%.1fms", locale: Locale(identifier: "en_US_POSIX"), interval * 1000)
    }

    private func removePopoverDismissMonitor() {
        if let monitor = popoverDismissMonitor {
            NSEvent.removeMonitor(monitor)
            popoverDismissMonitor = nil
        }
        if let monitor = popoverLocalDismissMonitor {
            NSEvent.removeMonitor(monitor)
            popoverLocalDismissMonitor = nil
        }
        if let monitor = popoverKeyboardMonitor {
            NSEvent.removeMonitor(monitor)
            popoverKeyboardMonitor = nil
        }
    }

    /// An outside dismissal inside the panel's frame helps diagnose click-through.
    private func logPanelDismissal(source: String, event: NSEvent?, location: NSPoint) {
        let window = popover.contentViewController?.view.window
        let frame = window?.frame ?? .zero
        let inside = window != nil && frame.contains(location)
        let point = "\(Int(location.x)),\(Int(location.y))"
        let box = "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        Self.menuBarLog.log("panel dismiss \(source, privacy: .public) inside=\(inside) point=\(point, privacy: .public) frame=\(box, privacy: .public) eventWindow=\(event?.windowNumber ?? 0) panelWindow=\(window?.windowNumber ?? 0)")
    }

    private func shouldDismissPopover(forLocalEvent event: NSEvent) -> Bool {
        guard !PanelInteractionState.shared.preventsPopoverDismissal else { return false }
        guard let settingsWindow,
              event.windowNumber == settingsWindow.windowNumber && event.windowNumber > 0,
              let popoverFrame = popover.contentViewController?.view.window?.frame else {
            return false
        }
        return settingsWindow.frame.intersects(popoverFrame)
    }

    private func handlePopoverKeyDown(_ event: NSEvent) -> NSEvent? {
        if popover.isShown, event.keyCode == UInt16(kVK_Escape) {
            // The monitor sees the whole app; Esc in another window, such as
            // Settings or a popover or dialog opened from the panel, stays there.
            guard let window = popover.contentViewController?.view.window,
                  event.window === window else { return event }
            // While an input method is composing, Esc belongs to it and
            // drops the candidate; the panel closes on the next one.
            if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
            closePopover(reason: .escape)
            return nil
        }

        guard popover.isShown,
              PanelInteractionState.shared.viewKeepsPopoverOpen,
              isPlainPopoverHoldKey(event),
              let window = popover.contentViewController?.view.window else {
            return event
        }

        // Text controls inside the popover, especially the Homebrew search
        // field, need Space/Return delivered through AppKit's normal field
        // editor path so delegates and target/actions can submit correctly.
        if isTextEditingActive(in: window) {
            return event
        }

        if NSApp.keyWindow === window || event.window === window {
            window.firstResponder?.keyDown(with: event)
            return nil
        }
        return event
    }

    private func isPlainPopoverHoldKey(_ event: NSEvent) -> Bool {
        let blockedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blockedModifiers).isEmpty else { return false }
        return event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76
    }

    private func isTextEditingActive(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        if responder is NSTextView || responder is NSTextField {
            return true
        }
        guard let fieldEditor = window.fieldEditor(false, for: nil) else { return false }
        return responder === fieldEditor
    }

    @objc private func appBecameActive() {
        // Coming back to the app is a good moment to surface a fresh release.
        // (Menu bar icon recovery happens on a deliberate reopen, not here: this
        // fires on every activation, so rebuilding here would cause churn/flicker.)
        restoreAfterAppUpdateHandoff()
        if settingsWindow?.isVisible == true {
            NotificationCenter.default.post(name: LaunchAtLoginSupport.settingsRefreshRequested, object: nil)
        }
    }

    /// Some updates finish in another app. With no Dock icon there is no way
    /// back to the window that sent the person there, so returning brings it
    /// forward again, on the same page, while the list reads the truth again.
    private func restoreAfterAppUpdateHandoff() {
        guard AppFeature.appUpdates.isAvailable else { return }
        let service = AppUpdatesService.shared
        service.applicationBecameActive()
        // Only a window still on screen is brought back. A Settings window the
        // person closed themselves stays closed.
        guard service.consumeUpdateHandoffReturn(),
              settingsWindow?.isVisible == true else { return }
        openSettingsWindow()
    }

    /// Callers other than the dismissal paths are panel actions, so `reason`
    /// defaults to one that leaves activation alone.
    func closePopover(animated: Bool = true, after delay: TimeInterval = 0,
                      preservingNotch: Bool = false, reason: PanelCloseReason = .action,
                      completion: (() -> Void)? = nil) {
        if !preservingNotch { NotchService.shared.collapse() }
        if delay <= 0 {
            closePopoverNow(animated: animated, reason: reason, completion: completion)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.closePopoverNow(animated: animated, reason: reason, completion: completion)
        }
    }

    private func closePopoverNow(animated: Bool, reason: PanelCloseReason,
                                 completion: (() -> Void)?) {
        guard popover.isShown else {
            completion?()
            return
        }
        if let completion { popoverCloseCompletions.append(completion) }
        popoverCloseIsAppRequested = true
        // Any request in the same close that hands work to something else
        // wins, so a dismissal racing an action never takes activation back.
        if popoverCloseReason?.dismissesWithoutTakeover != false {
            popoverCloseReason = reason
        }
        guard !popoverIsClosing else { return }

        popoverIsClosing = true
        if animated, let window = popover.contentViewController?.view.window {
            fadeOutPopover(window)
        } else {
            closePopoverWithoutAnimation()
        }
    }

    /// AppKit's animated close keeps the popover on screen for about half a
    /// second after it has faded (measured on macOS 15 and 27), and the panel
    /// cannot be shown again until then, so a click on the icon in that time
    /// did nothing. The panel fades itself out and then closes at once.
    private func fadeOutPopover(_ window: NSWindow) {
        popoverCloseFadeSerial &+= 1
        let serial = popoverCloseFadeSerial
        popoverIsFadingOut = true
        fadingPopoverWindow = window
        window.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, self.popoverCloseFadeSerial == serial else { return }
            self.finishPopoverFadeOut()
        }
    }

    private func finishPopoverFadeOut() {
        guard popoverIsFadingOut else { return }
        popoverIsFadingOut = false
        popoverCloseFadeSerial &+= 1
        let window = fadingPopoverWindow ?? popover.contentViewController?.view.window
        fadingPopoverWindow = nil
        closePopoverWithoutAnimation()
        // The popover may present from the same window next time. A direct
        // set also stops a fade AppKit is still stepping, as when a click
        // reopens the panel mid-fade; a zero-length animation does not.
        if let window {
            window.alphaValue = 1
            window.ignoresMouseEvents = false
        }
    }

    private func closePopoverWithoutAnimation() {
        popover.animates = false
        popover.close()
        popover.animates = true
    }

    private func runPopoverCloseCompletions() {
        let completions = popoverCloseCompletions
        popoverCloseCompletions.removeAll()
        completions.forEach { $0() }
    }

    // The SwiftUI panel reports which monitor sections are actually visible; the
    // popover callback only handles update freshness.
    func popoverWillShow(_ notification: Notification) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .menuPanelWillShow, object: nil)
        }
        SystemMonitor.shared.suppressGPUReadsForTransientUI()
        if !popoverIsSwitchingAnchor {
        }
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if popoverCloseIsAppRequested { return true }
        // A status-item click is how the panel switches readings. AppKit can
        // ask to close first, which would turn the switch into a close and
        // make the person click twice. The accessibility frame covers macOS
        // 27's stale status-item window frame.
        let eventType = NSApp.currentEvent?.type
        if eventType == .leftMouseDown || eventType == .leftMouseUp,
           statusController?.containsStatusItem(at: NSEvent.mouseLocation) == true {
            return false
        }
        return !PanelInteractionState.shared.preventsPopoverDismissal
    }

    func popoverWillClose(_ notification: Notification) {
        popoverIsClosing = true
    }

    func popoverDidClose(_ notification: Notification) {
        // A recovered close can still report back after the next presentation.
        guard popoverIsClosing, !popover.isShown else { return }
        finishPopoverClose()
    }

    private func finishPopoverClose(recoverForeignClose: Bool = true) {
        logPanelPresentation()
        if !popover.isShown {
            MenuPanelFocus.shared.setPopoverVisible(false)
        }
        // Decided before anything below is torn down, and treated like a
        // metric anchor switch: the panel is about to be shown again in the
        // same turn, so the sampling and caches it is using stay alive.
        let recoveryAnchor = recoverForeignClose ? anchorAfterForeignClose() : nil
        if recoveryAnchor != nil {
            popoverIsSwitchingAnchor = true
            MenuPanelFocus.shared.setSwitchingMetricAnchor(true)
        }
        if !popoverIsSwitchingAnchor && !popover.isShown {
            statusController.setMicBadgeHeld(false)
        }
        if !popoverIsSwitchingAnchor && !popoverIsReopening {
            activeMetricReading = nil
            releasePanelResources()
        }
        removePopoverDismissMonitor()
        endPopoverDriftCorrection()
        PanelInteractionState.shared.viewKeepsPopoverOpen = false
        PanelInteractionState.shared.isPresentingPopoverModal = false
        popoverIsClosing = false
        popoverCloseIsAppRequested = false
        let closeReason = popoverCloseReason
        popoverCloseReason = nil
        // A completion may present another panel or run a nested menu loop.
        // Finish the old activation tracking before that new work starts.
        let activationSource = !popoverIsSwitchingAnchor && !popoverIsReopening
            ? endPanelActivationTracking() : nil
        runPopoverCloseCompletions()
        if let recoveryAnchor {
            reopenPanelAfterForeignClose(anchor: recoveryAnchor)
        } else {
            returnActivation(to: activationSource, after: closeReason)
        }
    }

    /// Remembers the app in front as the panel opens with activation, and
    /// follows it while the panel is shown. The observers live only as long as
    /// the panel: an anchor switch or an in-place reopen keeps them, a real
    /// close ends them.
    private func beginPanelActivationTracking() {
        endPanelActivationTracking()
        let ownPID = NSRunningApplication.current.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        // Opened while Vorssaint was already in front (from Settings, say):
        // there is nothing to hand back when the panel closes.
        panelActivationSource = front?.processIdentifier == ownPID ? nil : front
        let center = NSWorkspace.shared.notificationCenter
        panelActivationObservers = [
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                               object: nil, queue: .main) { [weak self] _ in
                self?.updatePanelActivationSource(.activeSpaceChanged)
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                               object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey]
                        as? NSRunningApplication else { return }
                self?.updatePanelActivationSource(.appActivated(app))
            },
        ]
    }

    private func updatePanelActivationSource(_ change: PanelActivationChange<NSRunningApplication>) {
        let ownPID = NSRunningApplication.current.processIdentifier
        panelActivationSource = StatusItemAnchorSupport.panelActivationSource(
            after: change, current: panelActivationSource,
            isOwnApp: { $0.processIdentifier == ownPID })
    }

    /// Stops following activation and returns the app remembered last.
    @discardableResult
    private func endPanelActivationTracking() -> NSRunningApplication? {
        let center = NSWorkspace.shared.notificationCenter
        panelActivationObservers.forEach { center.removeObserver($0) }
        panelActivationObservers.removeAll()
        let source = panelActivationSource
        panelActivationSource = nil
        return source
    }

    /// Closing the panel leaves Vorssaint active, and macOS keeps reporting it
    /// as the frontmost app until something else is focused, which misleads
    /// window managers and anything that follows the active app.
    private func returnActivation(to source: NSRunningApplication?, after closeReason: PanelCloseReason?) {
        guard let source, closeReason?.dismissesWithoutTakeover == true else { return }
        // One turn later, so the close animation has finished and anything the
        // dismissal itself focused has become key.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.popover.isShown, !source.isTerminated,
                  StatusItemAnchorSupport.shouldReturnActivation(
                      to: source.processIdentifier,
                      ownPID: NSRunningApplication.current.processIdentifier,
                      frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                      ownWindowIsKey: NSApp.keyWindow != nil || NSApp.modalWindow != nil,
                      closeReason: closeReason),
                  !self.handbackWouldSwitchDesktop(to: source.processIdentifier)
            else { return }
            ActivationHandoff.yield(to: source)
            if !source.activate(from: NSRunningApplication.current, options: []) {
                source.activate(options: [])
            }
        }
    }

    /// Whether the Space showing on this screen is a native full-screen one.
    private func isOnFullScreenSpace(_ screen: NSScreen?) -> Bool {
        guard let displayID = screen?.displayID ?? NSScreen.main?.displayID,
              let topology = SpaceWindowBridge.topology() else { return false }
        return topology.isFullscreen(on: displayID, separateSpaces: NSScreen.screensHaveSeparateSpaces)
    }

    /// Reads the Spaces of the app's normal windows from the window server.
    /// Windows the app has ordered out (minimized, or kept after a close) do
    /// not make activation travel, so they are left out.
    private func handbackWouldSwitchDesktop(to pid: pid_t) -> Bool {
        guard SpaceWindowBridge.canResolveSpaces,
              let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let windowSpaces: [[UInt64]] = info.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            else { return nil }
            let windowID = CGWindowID(number)
            guard SpaceWindowBridge.isWindowOrderedIn(windowID) != false else { return nil }
            return SpaceWindowBridge.spaces(of: windowID)
        }
        return StatusItemAnchorSupport.handbackWouldSwitchDesktop(
            windowSpaces: windowSpaces,
            visibleSpaces: SpaceWindowBridge.topology()?.visibleSpaces)
    }

    /// What the panel was holding open only for as long as it was on screen.
    private func releasePanelResources() {
        SystemMonitor.shared.setMenuPanelNeeds(.none)
        MenuPanelFocus.shared.clearMetricFocus()
        // Non-forced stop: the shortened lease lets nettop wind down on its
        // own within a few seconds while keeping the delta baseline, so a
        // quick reopen shows per-app rows immediately instead of re-priming.
        ProcessUsageService.shared.stopNetworkMonitoring()
        ProcessUsageService.shared.clearCachedRows()
        ResponsibleProcess.clearIconCache()
    }

    /// Preserve the corrected anchor, not just the status item's stale frame.
    /// A recent event targeting this panel is required; a parked pointer is not
    /// evidence that an unrelated system close should be undone.
    private func anchorAfterForeignClose() -> PanelAnchor? {
        guard !isTerminating, !popoverIsSwitchingAnchor,
              let anchor = popoverAnchor, anchor.screen?.isStillAttached == true,
              let button = anchor.button, button.window != nil,
              StatusItemAnchorSupport.shouldReopenPanel(
                  closedByApp: popoverCloseIsAppRequested,
                  lastFrame: popoverLastFrame,
                  panelWindowNumber: popoverLastWindowNumber,
                  event: NSApp.currentEvent,
                  secondsSinceLastReopen: Date().timeIntervalSince(popoverForeignReopenAt))
        else { return nil }
        return anchor
    }

    /// Reuses the anchor within the close callback. If presentation fails or
    /// another close follows immediately, release the resources held for recovery.
    private func reopenPanelAfterForeignClose(anchor: PanelAnchor) {
        popoverForeignReopenAt = Date()
        if let button = anchor.button {
            showPopover(anchor: button, animate: false, activate: false, restoring: anchor)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.popoverIsSwitchingAnchor = false
            MenuPanelFocus.shared.setSwitchingMetricAnchor(false)
            if !self.popover.isShown {
                self.statusController.setMicBadgeHeld(false)
                self.releasePanelResources()
                self.endPanelActivationTracking()
            }
        }
    }

    // MARK: - Context menu (right click)

    private func showContextMenu(from button: NSStatusBarButton?) {
        // The panel uses applicationDefined dismissal, so a right-click while it's
        // open won't close it on its own — and the menu would try to open behind it.
        // Close it first so the context menu always appears.
        if popover.isShown {
            closePopover { [weak self] in self?.presentContextMenu(from: button) }
            return
        }

        presentContextMenu(from: button)
    }

    private func presentContextMenu(from button: NSStatusBarButton?) {
        let manager = KeepAwakeManager.shared
        let strings = L10n.shared.s
        let menu = NSMenu()

        if AppFeature.keepAwake.isAvailable {
            let toggleItem = NSMenuItem(title: manager.isActive ? strings.menuDisableAwake : strings.menuEnableAwake,
                                        action: #selector(menuToggleAwake),
                                        keyEquivalent: "")
            toggleItem.target = self
            menu.addItem(toggleItem)
        }

        if AppFeature.keepAwake.isAvailable, !manager.isActive {
            let durationsItem = NSMenuItem(title: strings.menuActivateFor, action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            let options: [(String, Int)] = [(strings.minutes15, 15), (strings.minutes30, 30),
                                            (strings.hour1, 60), (strings.hours2, 120),
                                            (strings.hours4, 240), (strings.hours8, 480),
                                            (strings.indefinitely, 0)]
            for (label, minutes) in options {
                let item = NSMenuItem(title: label, action: #selector(menuActivateDuration(_:)), keyEquivalent: "")
                item.target = self
                item.tag = minutes
                submenu.addItem(item)
            }
            durationsItem.submenu = submenu
            menu.addItem(durationsItem)
        }

        if AppFeature.cleaningMode.isAvailable {
            let cleaningItem = NSMenuItem(title: strings.cleaningMenuItem,
                                          action: #selector(menuCleaningMode), keyEquivalent: "")
            cleaningItem.target = self
            menu.addItem(cleaningItem)
        }

        if menu.items.isEmpty == false {
            menu.addItem(.separator())
        }

        let settingsItem = NSMenuItem(title: strings.menuSettings, action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        for action in ToolkitHost.menuActions() {
            let item = ToolkitMenuItem(action)
            menu.addItem(item)
        }

        if AppFeature.uninstaller.isAvailable {
            let uninstallItem = NSMenuItem(title: strings.uninstallerMenuItem,
                                           action: #selector(menuOpenUninstaller), keyEquivalent: "")
            uninstallItem.target = self
            menu.addItem(uninstallItem)
        }

        if AppFeature.shelf.isAvailable, UserDefaults.standard.bool(forKey: DefaultsKey.shelfEnabled) {
            let shelfItem = NSMenuItem(title: strings.shelfMenuItem,
                                       action: #selector(menuOpenShelf), keyEquivalent: "")
            shelfItem.target = self
            menu.addItem(shelfItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: strings.menuQuit, action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        let host = statusController.menuHost(for: button)
        host.menu = menu
        host.button?.performClick(nil)
        DispatchQueue.main.async {
            host.menu = nil
        }
    }

    @objc private func menuToggleAwake() {
        KeepAwakeManager.shared.toggle()
    }

    @objc private func menuCleaningMode() {
        CleaningModeManager.shared.activate()
    }

    @objc private func menuActivateDuration(_ sender: NSMenuItem) {
        KeepAwakeManager.shared.activate(minutes: sender.tag)
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuOpenUninstaller() {
        SettingsRouter.shared.page = .uninstaller
        openSettingsWindow()
    }

    /// Opens the Uninstaller already reviewing `appURL`. When `select` says
    /// no, a removal already running is still worth showing; anything else
    /// the Uninstaller refused stays closed rather than opening on nothing.
    func openUninstaller(for appURL: URL, trashMove: UninstallerSupport.TrashMove? = nil) {
        let uninstaller = AppUninstaller.shared
        guard AppFeature.uninstaller.isAvailable,
              uninstaller.select(appURL: appURL, trashMove: trashMove) || (trashMove == nil && uninstaller.isRemoving)
        else { return }
        SettingsRouter.shared.page = .uninstaller
        openSettingsWindow()
    }

    @objc private func menuOpenShelf() {
        ShelfService.shared.expandDocked()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Windows

    func openSettingsWindow() {
        // Intentionally does NOT close the panel: the panel uses applicationDefined
        // dismissal, so it stays open beside Settings for a live preview.
        // Capture the destination before activation changes the key window.
        let targetScreen = (popover.isShown
            ? popoverAnchor?.screen ?? popover.contentViewController?.view.window?.screen
            : nil) ?? NSScreen.withMouse
        let createdWindow = settingsWindow == nil
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView())
            // Empty on purpose: any automatic option here (.intrinsicContentSize,
            // .maxSize, .preferredContentSize) lets SwiftUI's content - which
            // varies wildly page to page, from a short toggle list to Kill
            // Process's few-hundred-row List - drive the window's size, either
            // growing it to fit content or freezing it at a stale snapshot.
            // The window's size is fully owned by SettingsWindowSupport's
            // explicit sizing below plus ordinary user drag-resize.
            host.sizingOptions = []
            let window = SettingsWindow(contentViewController: host)
            window.isMouseButtonCaptureActive = { MouseButtonShortcutService.isCaptureActive }
            // .miniaturizable so the Window menu's Minimize (Cmd+M) actually works.
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.collectionBehavior = SettingsWindowSupport.collectionBehavior
            host.view.widthAnchor.constraint(greaterThanOrEqualToConstant: SettingsWindowSupport.minContentWidth).isActive = true
            host.view.heightAnchor.constraint(greaterThanOrEqualToConstant: SettingsWindowSupport.minContentHeight).isActive = true
            let minFrame = window.frameRect(forContentRect: NSRect(
                x: 0, y: 0,
                width: SettingsWindowSupport.minContentWidth,
                height: SettingsWindowSupport.minContentHeight
            )).size
            window.minSize = minFrame
            window.contentMinSize = NSSize(width: SettingsWindowSupport.minContentWidth,
                                           height: SettingsWindowSupport.minContentHeight)
            let visible = targetScreen?.visibleFrame ?? NSScreen.pointerVisibleFrame
            let size = SettingsWindowSupport.initialContentSize(
                savedWidth: UserDefaults.standard.double(forKey: DefaultsKey.settingsWindowWidth),
                savedHeight: UserDefaults.standard.double(forKey: DefaultsKey.settingsWindowHeight),
                availableHeight: Double(visible.height - 40))
            window.setContentSize(NSSize(width: size.width, height: size.height))
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.hidesOnDeactivate = false
            window.canHide = false
            window.delegate = self
            settingsWindow = window
        }
        settingsWindow?.title = L10n.shared.s.settingsTitle
        if let window = settingsWindow {
            positionSettingsWindow(window, force: createdWindow, on: targetScreen)
        }
        // Settings in its own full screen owns the full-screen Space it is on;
        // it is not over another app there.
        let settingsIsFullScreen = settingsWindow?.styleMask.contains(.fullScreen) == true
        let overFullScreenApp = !settingsIsFullScreen && isOnFullScreenSpace(targetScreen)
        if SettingsWindowSupport.keepsAppRegular(overFullScreenApp: overFullScreenApp) {
            if !settingsKeepsAppRegular {
                settingsKeepsAppRegular = true
                WindowActivationPolicy.retain()
            }
        } else if settingsKeepsAppRegular {
            // Reopened over a full-screen app after opening on a desktop.
            settingsKeepsAppRegular = false
            WindowActivationPolicy.release()
        }
        if overFullScreenApp {
            // Put the window on this Space first, so activating has a window
            // here to go to instead of travelling to a desktop Space.
            settingsWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            Self.menuBarLog.log("settings opened over a full-screen app")
        } else {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow?.makeKeyAndOrderFront(nil)
        }
        // Reopening on the very page that was showing at close never runs
        // that page's own onAppear, since its view was never removed from
        // the hierarchy; the window itself is the only reliable signal here.
        SecureInputMonitor.shared.setSettingsWindowOpen(true)
        SettingsWindowVisibility.shared.set(true)
        NotificationCenter.default.post(name: LaunchAtLoginSupport.settingsRefreshRequested, object: nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.settingsWindow else { return }
            self.positionSettingsWindow(window, force: false, on: targetScreen)
        }
    }

    private func positionSettingsWindow(_ window: NSWindow, force: Bool, on targetScreen: NSScreen? = nil) {
        window.contentView?.layoutSubtreeIfNeeded()
        let popoverWindow = popover.isShown ? popover.contentViewController?.view.window : nil
        let screen = targetScreen.flatMap { $0.isStillAttached ? $0 : nil } ?? popoverWindow?.screen ?? window.screen
        let visible = screen?.visibleFrame ?? NSScreen.pointerVisibleFrame
        let shouldCenter = force || screen?.displayID != window.screen?.displayID || !visible.intersects(window.frame)
        let margin: CGFloat = 40
        let availableWidth = max(1, visible.width - margin)
        let availableHeight = max(1, visible.height - margin)
        let minFrame = window.frameRect(forContentRect: NSRect(
            x: 0, y: 0,
            width: SettingsWindowSupport.minContentWidth,
            height: SettingsWindowSupport.minContentHeight
        )).size
        let width = min(max(window.frame.width, minFrame.width), availableWidth)
        let height = min(max(window.frame.height, minFrame.height), availableHeight)
        var frame = shouldCenter
            ? NSRect(x: visible.midX - width / 2,
                     y: visible.midY - height / 2,
                     width: width,
                     height: height)
            : NSRect(x: window.frame.minX,
                     y: window.frame.minY,
                     width: width,
                     height: height)

        if let popoverFrame = popoverWindow?.frame,
           visible.intersects(popoverFrame),
           frame.intersects(popoverFrame) {
            let placement = SettingsWindowSupport.panelPlacement(
                preferredFrame: frame, panelFrame: popoverFrame, visibleFrame: visible)
            frame = placement.frame
            if placement.closesPanel {
                closePopover()
            }
        } else if shouldCenter {
            frame.origin.x = min(max(frame.origin.x, visible.minX + margin / 2), visible.maxX - width - margin / 2)
            frame.origin.y = min(max(frame.origin.y, visible.minY + margin / 2), visible.maxY - height - margin / 2)
        }
        window.setFrame(frame.integral, display: false)
    }

    /// Rebuilds the menu bar item so the icon reappears when the OS has dropped it
    /// from a crowded or notched menu bar. Backs the "Show menu bar icon" button.
    /// The rebuild can silently lose to a full bar or to a menu bar manager app
    /// stuffing the fresh item into its hidden section, so
    /// after the frame settles this checks the icon really made it on screen
    /// and, if not, says so instead of looking like the button did nothing.
    func reshowStatusItem() {
        // The button is an explicit "I want the icon back": neither hiding
        // option may immediately re-hide what the user just asked to see
        // (and then trip the "still hidden" alert).
        UserDefaults.standard.set(false, forKey: DefaultsKey.menuBarHideIconWithMetrics)
        UserDefaults.standard.set(false, forKey: DefaultsKey.notchHidesMenuBarIcon)
        guard !isReshowingStatusItem else { return }
        isReshowingStatusItem = true
        statusController?.recreateStatusItem()
        verifyIconReappeared(attemptsLeft: Self.reshowVerifyAttempts)
    }

    /// macOS places a rebuilt status item on its own schedule, and a busy bar
    /// can take longer than one look to settle. Judging it once meant a slow
    /// placement read as a failure and the person was told the bar was full
    /// when it was not, so the answer is asked for several times before
    /// anything is said. A newborn item also reports a zero-height frame for
    /// a few seconds (#1394); that settling grace is separate from the
    /// "still hidden" countdown so recovery does not burn the arranged spot
    /// while macOS is still placing the window.
    private var isReshowingStatusItem = false
    private static let reshowVerifyAttempts = 6
    private static let reshowSettlingGraceAttempts = 8
    private static let reshowVerifyInterval: TimeInterval = 0.8

    private func verifyIconReappeared(attemptsLeft: Int,
                                      settlingGraceLeft: Int = AppDelegate.reshowSettlingGraceAttempts,
                                      placementWasReset: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reshowVerifyInterval) { [weak self] in
            guard let self else { return }
            // A later choice to hide the icon cancels the explicit recovery.
            guard !UserDefaults.standard.bool(forKey: DefaultsKey.menuBarHideIconWithMetrics) else {
                self.isReshowingStatusItem = false
                return
            }
            if self.iconIsOnScreen() {
                self.isReshowingStatusItem = false
                self.logStatusItemPlacement("appeared")
                return
            }
            if StatusItemPlacementSupport.shouldKeepWaitingForSettlement(
                isOnScreen: false,
                isSettling: self.iconIsSettling(),
                settlingGraceLeft: settlingGraceLeft) {
                self.logStatusItemPlacement("settling")
                self.verifyIconReappeared(attemptsLeft: attemptsLeft,
                                          settlingGraceLeft: settlingGraceLeft - 1,
                                          placementWasReset: placementWasReset)
                return
            }
            guard attemptsLeft <= 1 else {
                self.verifyIconReappeared(attemptsLeft: attemptsLeft - 1,
                                          settlingGraceLeft: settlingGraceLeft,
                                          placementWasReset: placementWasReset)
                return
            }
            // With the app switched off under System Settings > Menu Bar >
            // "Allow in the Menu Bar" (macOS 26), macOS never places the item
            // whatever its identity, so a reset would only burn the arranged
            // spot. Name the switch instead (#1394).
            if MenuBarAllowanceSupport.currentAllowance() == .disallowed {
                self.isReshowingStatusItem = false
                self.logStatusItemPlacement("disallowed by system")
                let s = L10n.shared.s
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = s.menuBarIconStillHiddenTitle
                alert.informativeText = s.menuBarIconDisallowedBody
                alert.runModal()
                return
            }
            // Keeping the arranged spot did not bring the icon back, so the
            // saved position is itself part of what macOS will not show. Start
            // the item over completely and look again before telling anyone
            // there is nothing left to try.
            guard placementWasReset else {
                self.logStatusItemPlacement("resetting placement")
                self.statusController?.resetStatusItemPlacementIdentity()
                self.verifyIconReappeared(attemptsLeft: Self.reshowVerifyAttempts,
                                          settlingGraceLeft: Self.reshowSettlingGraceAttempts,
                                          placementWasReset: true)
                return
            }
            self.isReshowingStatusItem = false
            self.logStatusItemPlacement("still hidden")
            let s = L10n.shared.s
            var body = s.menuBarIconStillHiddenBody
            if let manager = Self.runningMenuBarManagerName() {
                body += "\n\n" + String(format: s.menuBarIconManagerHintFormat, manager, manager)
            }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = s.menuBarIconStillHiddenTitle
            alert.informativeText = body
            alert.runModal()
        }
    }

    /// Known menu bar organizers, by bundle id; any of them can be holding
    /// the icon in its hidden section, which explains it never reappearing
    /// on this machine. The hint names whichever one is running by its own
    /// localized app name.
    private static let menuBarManagerBundlePrefixes = [
        "com.jordanbaird.Ice",
        "com.surteesstudios.Bartender",
        "com.dwarvesv.minimalbar",
        "com.mortenjust.Dozer",
    ]

    private static func runningMenuBarManagerName() -> String? {
        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier else { continue }
            if menuBarManagerBundlePrefixes.contains(where: { bundleID.hasPrefix($0) }) {
                return app.localizedName
            }
        }
        return nil
    }

    /// Quits and reopens the app. Full Disk Access only applies to a fresh
    /// process, so this is how the uninstaller picks up a just-granted grant.
    func relaunchApp() {
        FeatureRuntime.shared.relaunchApp()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        if sender === settingsWindow {
            let minFrame = sender.frameRect(forContentRect: NSRect(
                x: 0, y: 0,
                width: SettingsWindowSupport.minContentWidth,
                height: SettingsWindowSupport.minContentHeight
            )).size
            return NSSize(
                width: max(frameSize.width, minFrame.width),
                height: max(frameSize.height, minFrame.height)
            )
        }
        return frameSize
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        saveSettingsWindowSize(window)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        // Minimized, on another Space or covered, Settings draws for nobody too.
        SettingsWindowVisibility.shared.set(window.isVisible && window.occlusionState.contains(.visible))
    }

    /// Remembers the user-chosen Settings size (as content size, so the
    /// restore is title bar independent).
    private func saveSettingsWindowSize(_ window: NSWindow) {
        guard let size = window.contentView?.frame.size else { return }
        guard SettingsWindowSupport.isValidContentSize(width: Double(size.width),
                                                      height: Double(size.height)) else { return }
        UserDefaults.standard.set(Double(size.width), forKey: DefaultsKey.settingsWindowWidth)
        UserDefaults.standard.set(Double(size.height), forKey: DefaultsKey.settingsWindowHeight)
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        // Opened over a full-screen app, Settings leaves Vorssaint an accessory
        // app. In its own full screen it is no longer over that app.
        guard let window = notification.object as? NSWindow, window === settingsWindow,
              !settingsKeepsAppRegular else { return }
        settingsKeepsAppRegular = true
        WindowActivationPolicy.retain()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        // Covers size changes that end without a live resize (zoom).
        saveSettingsWindowSize(window)
        if settingsKeepsAppRegular {
            settingsKeepsAppRegular = false
            WindowActivationPolicy.release()
        }
        // Whatever page was showing, its own onDisappear does not always
        // run before the window finishes closing; stop the poll from
        // here too rather than let it run until the app quits.
        SecureInputMonitor.shared.setSettingsWindowOpen(false)
        SettingsWindowVisibility.shared.set(false)
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let transactionID = Notifier.whatsAppOrganizerTransactionID(from: response) {
            DispatchQueue.main.async {
                WhatsAppDownloadOrganizer.shared.undoLastRun(transactionID: transactionID)
            }
        }
        completionHandler()
    }
}
