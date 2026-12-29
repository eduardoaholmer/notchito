//
//  ContentView.swift
//  boringNotchApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect
import Toolkit

@MainActor
struct ContentView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var webcamManager = WebcamManager.shared

    @ObservedObject var coordinator = BoringViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var brightnessManager = BrightnessManager.shared
    @ObservedObject var volumeManager = VolumeManager.shared
    @ObservedObject var claudeMonitor = ClaudeMonitor.shared
    @ObservedObject var pomodoro = PomodoroTimer.shared
    @ObservedObject var keepAwake = KeepAwake.shared
    @ObservedObject var microphone = MicrophoneMute.shared
    @ObservedObject var colorPicker = ScreenColorPicker.shared
    @ObservedObject var controller = IslandController.shared
    @ObservedObject var notices = IslandNotices.shared
    @ObservedObject var activities = ToolkitActivityCenter.shared
    @ObservedObject var agendaAlerts = EventAlerts.shared
    @ObservedObject var breakReminder = BreakReminder.shared
    @ObservedObject var rotation = ClosedRotation.shared
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering: Bool = false
    @State private var anyDropDebounceTask: Task<Void, Never>?

    @State private var gestureProgress: CGFloat = .zero

    @State private var haptics: Bool = false

    @Namespace var albumArtNamespace

    @Default(.useMusicVisualizer) var useMusicVisualizer

    @Default(.showNotHumanFace) var showNotHumanFace

    // Shared interactive spring for movement/resizing to avoid conflicting animations
    private let animationSpring = Animation.interactiveSpring(response: 0.38, dampingFraction: 0.8, blendDuration: 0)

    private let extendedHoverPadding: CGFloat = 30
    private let zeroHeightHoverPadding: CGFloat = 10

    private var topCornerRadius: CGFloat {
       ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.top
                : cornerRadiusInsets.closed.top
    }

    private var currentNotchShape: NotchShape {
        NotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.bottom
                : cornerRadiusInsets.closed.bottom
        )
    }

    private var computedChinWidth: CGFloat {
        var chinWidth: CGFloat = vm.closedNotchSize.width

        if coordinator.expandingView.type == .battery && coordinator.expandingView.show
            && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
        {
            chinWidth = 640
        } else if notice != nil {
            chinWidth = IslandNoticeView.width
        } else if agendaAlert != nil {
            chinWidth = AgendaAlertView.width
        } else if sittingTooLong != nil {
            chinWidth = BreakReminderView.width
        } else if !coordinator.expandingView.show && vm.notchState == .closed
            && claudeMonitor.alert != nil && !vm.hideOnClosed
        {
            chinWidth += 2 * ClaudeActivityView.textWidth
        } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed && colorPicker.picked != nil {
            chinWidth += 2 * PickedColorActivityView.sideWidth
        } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed
            && (pomodoro.clock != nil || pomodoro.justEnded != nil)
        {
            chinWidth += 2 * (pomodoro.justEnded == nil ? PomodoroActivityView.sideWidth : PomodoroActivityView.noticeWidth)
        } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed && microphone.notice != nil {
            chinWidth += 2 * MicrophoneActivityView.sideWidth
        } else if urgentActivity != nil {
            chinWidth += 2 * IslandActivityView.sideWidth
        } else if let quietInformation {
            chinWidth += 2 * quietInformation.sideWidth
        } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && vm.notchState == .closed && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed
            && !claudeMonitor.isWorking, quietActivity == nil, let session = keepAwake.session
        {
            chinWidth += 2 * KeepAwakeActivityView.sideWidth(for: session)
        } else if !claudeMonitor.isWorking, quietActivity != nil {
            chinWidth += 2 * IslandActivityView.sideWidth
        } else if !coordinator.expandingView.show && vm.notchState == .closed
            && ((!musicManager.isPlaying && musicManager.isPlayerIdle && Defaults[.showNotHumanFace])
                || claudeMonitor.isWorking)
            && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        }

        return chinWidth
    }

    private var isClosedAndShown: Bool { vm.notchState == .closed && !vm.hideOnClosed }
    private var agendaAlert: AgendaAlert? { isClosedAndShown ? agendaAlerts.current : nil }
    private var sittingTooLong: TimeInterval? { isClosedAndShown && agendaAlert == nil ? breakReminder.sitting : nil }

    /// When hovering does not open the notch, it offers the buttons of the song instead.
    private var showsMusicButtons: Bool {
        isClosedAndShown && isHovering && !Defaults[.openNotchOnHover] && !IslandSnooze.shared.isOn && !coordinator.sneakPeek.show
            && !coordinator.expandingView.show && notice == nil && agendaAlert == nil && sittingTooLong == nil && claudeMonitor.alert == nil
            && (musicManager.isPlaying || !musicManager.isPlayerIdle) && coordinator.musicLiveActivityEnabled
    }

    /// The next event or the weather, when it is their turn.
    private var quietInformation: ClosedRotation.Item? {
        guard isClosedAndShown, !coordinator.expandingView.show, !claudeMonitor.isWorking else { return nil }
        let hasMusic = (musicManager.isPlaying || !musicManager.isPlayerIdle) && coordinator.musicLiveActivityEnabled
        return rotation.item(hasMusic: hasMusic)
    }

    /// What the closed notch is telling now.
    private var notice: ToolkitNotice? {
        vm.notchState == .closed && !vm.hideOnClosed ? notices.current : nil
    }

    private var activity: ToolkitActivity? {
        vm.notchState == .closed && !vm.hideOnClosed && !coordinator.expandingView.show ? activities.current : nil
    }

    /// A download or a watched window comes before the music, which an agent at work does not.
    private var urgentActivity: ToolkitActivity? { activity?.page == .agents ? nil : activity }
    private var quietActivity: ToolkitActivity? { activity?.page == .agents ? activity : nil }

    var body: some View {
        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            let scaleFactor = 1.0 + gestureProgress * 0.01
            return max(0.6, scaleFactor)
        }()
        
        ZStack(alignment: .top) {
            // Behind the island, which they come out of.
            IslandButtonsView()
            VStack(spacing: 0) {
                let mainLayout = NotchLayout()
                    .frame(
                        maxWidth: vm.notchState == .open ? .infinity : nil,
                        maxHeight: vm.notchState == .open ? .infinity : nil,
                        alignment: .top
                    )
                    .padding(
                        .horizontal,
                        vm.notchState == .open
                        ? Defaults[.cornerRadiusScaling]
                        ? (cornerRadiusInsets.opened.top) : (cornerRadiusInsets.opened.bottom)
                        : cornerRadiusInsets.closed.bottom
                    )
                    .padding([.horizontal, .bottom], vm.notchState == .open ? 12 : 0)
                    .background {
                        IslandBackdrop(isOpen: vm.notchState == .open, page: coordinator.currentView, sideInset: topCornerRadius,
                                       bottomRadius: Defaults[.cornerRadiusScaling] ? cornerRadiusInsets.opened.bottom : cornerRadiusInsets.closed.bottom)
                    }
                    .clipShape(currentNotchShape)
                    .overlay { IslandRim(shape: currentNotchShape, isOpen: vm.notchState == .open) }
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(.black)
                            .frame(height: 1)
                            .padding(.horizontal, topCornerRadius)
                    }
                    .shadow(
                        color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                            ? .black.opacity(0.7) : .clear, radius: Defaults[.cornerRadiusScaling] ? 6 : 4
                    )
                    .padding(
                        .bottom,
                        vm.effectiveClosedNotchHeight == 0 ? 10 : 0
                    )
                
                mainLayout
                    .frame(
                        width: vm.notchState == .open ? vm.notchSize.width : nil,
                        height: vm.notchState == .open ? vm.notchSize.height : nil
                    )
                    .conditionalModifier(true) { view in
                        let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
                        let closeAnimation = Animation.spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)
                        
                        return view
                            .animation(vm.notchState == .open ? openAnimation : closeAnimation, value: vm.notchState)
                            .animation(.smooth, value: gestureProgress)
                    }
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onTapGesture {
                        if let notice {
                            notices.dismiss()
                            notice.activate()
                        } else if isShowingFinishedSession {
                            claudeMonitor.openFinishedTerminal()
                        } else {
                            doOpen()
                        }
                    }
                    .conditionalModifier(Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .down) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.closeGestureEnabled] && Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .up) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        if vm.notchState == .open && !isHovering && !vm.isBatteryPopoverActive {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if self.vm.notchState == .open && !self.isHovering && !self.vm.isBatteryPopoverActive && !self.controller.staysOpen && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: vm.notchState) { _, newState in
                        if newState == .closed && isHovering {
                            withAnimation {
                                isHovering = false
                            }
                        }
                    }
                    .onChange(of: vm.isBatteryPopoverActive) {
                        if !vm.isBatteryPopoverActive && !isHovering && vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if !self.vm.isBatteryPopoverActive && !self.isHovering && !self.controller.staysOpen && self.vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .sensoryFeedback(.alignment, trigger: haptics)
                    .contextMenu {
                        Button("Settings") {
                            DispatchQueue.main.async {
                                SettingsWindowController.shared.showWindow()
                            }
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        IslandSnoozeMenu()
                        Menu("Put the Mac to sleep later") { SleepTimerMenu() }
                        //                    Button("Edit") { // Doesnt work....
                        //                        let dn = DynamicNotch(content: EditPanelView())
                        //                        dn.toggle()
                        //                    }
                        //                    .keyboardShortcut("E", modifiers: .command)
                    }
                if vm.chinHeight > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.01))
                        .frame(width: computedChinWidth, height: vm.chinHeight)
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .compositingGroup()
        .scaleEffect(
            x: gestureScale,
            y: gestureScale,
            anchor: .top
        )
        .animation(.smooth, value: gestureProgress)
        .background(dragDetector)
        .preferredColorScheme(.dark)
        .environmentObject(vm)
        .onChange(of: vm.anyDropZoneTargeting) { _, isTargeted in
            anyDropDebounceTask?.cancel()

            if isTargeted {
                if vm.notchState == .closed {
                    coordinator.currentView = .shelf
                    doOpen()
                }
                return
            }

            anyDropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }

                if vm.dropEvent {
                    vm.dropEvent = false
                    return
                }

                vm.dropEvent = false
                if !SharingStateManager.shared.preventNotchClose {
                    vm.close()
                }
            }
        }
    }

    @ViewBuilder
    func NotchLayout() -> some View {
        VStack(alignment: .leading) {
            VStack(alignment: .leading) {
                if coordinator.helloAnimationRunning {
                    Spacer()
                    HelloAnimation(onFinish: {
                        vm.closeHello()
                    }).frame(
                        width: getClosedNotchSize().width,
                        height: 80
                    )
                    .padding(.top, 40)
                    Spacer()
                } else {
                    if coordinator.expandingView.type == .battery && coordinator.expandingView.show
                        && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
                    {
                        HStack(spacing: 0) {
                            HStack {
                                Text(batteryModel.statusText)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                            }

                            Rectangle()
                                .fill(.black)
                                .frame(width: vm.closedNotchSize.width + 10)

                            HStack {
                                BoringBatteryView(
                                    batteryWidth: 30,
                                    isCharging: batteryModel.isCharging,
                                    isInLowPowerMode: batteryModel.isInLowPowerMode,
                                    isPluggedIn: batteryModel.isPluggedIn,
                                    levelBattery: batteryModel.levelBattery,
                                    isForNotification: true
                                )
                            }
                            .frame(width: 76, alignment: .trailing)
                        }
                        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
                      } else if let notice {
                          IslandNoticeView(notice: notice, notchHeight: vm.effectiveClosedNotchHeight)
                              .transition(.opacity)
                      } else if let agendaAlert {
                          AgendaAlertView(alert: agendaAlert, notchHeight: vm.effectiveClosedNotchHeight)
                              .transition(.opacity)
                      } else if let sittingTooLong {
                          BreakReminderView(sitting: sittingTooLong, notchHeight: vm.effectiveClosedNotchHeight)
                              .transition(.opacity)
                      } else if coordinator.sneakPeek.show && Defaults[.inlineHUD] && (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && vm.notchState == .closed {
                          InlineHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon, hoverAnimation: $isHovering, gestureProgress: $gestureProgress)
                              .transition(.opacity)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed, let alert = claudeMonitor.alert, !vm.hideOnClosed {
                          claudeActivity(alert)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed, let picked = colorPicker.picked {
                          PickedColorActivityView(
                              picked: picked,
                              notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
                              height: vm.effectiveClosedNotchHeight)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed && (pomodoro.clock != nil || pomodoro.justEnded != nil) {
                          PomodoroActivityView(
                              clock: pomodoro.clock, justEnded: pomodoro.justEnded,
                              isClaudeWorking: claudeMonitor.isWorking,
                              notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
                              height: vm.effectiveClosedNotchHeight)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && !vm.hideOnClosed, let microphoneNotice = microphone.notice {
                          MicrophoneActivityView(
                              state: microphoneNotice,
                              isClaudeWorking: claudeMonitor.isWorking, isKeptAwake: keepAwake.session != nil,
                              notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
                              height: vm.effectiveClosedNotchHeight)
                      } else if let urgentActivity {
                          islandActivity(urgentActivity)
                      } else if let quietInformation {
                          QuietInformationView(
                              item: quietInformation,
                              notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
                              height: vm.effectiveClosedNotchHeight)
                      } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music) && vm.notchState == .closed && (musicManager.isPlaying || !musicManager.isPlayerIdle) && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed {
                          MusicLiveActivity()
                              .frame(alignment: .center)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && claudeMonitor.isWorking && !vm.hideOnClosed {
                          claudeActivity(.working)
                      } else if let quietActivity {
                          islandActivity(quietActivity)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed, let session = keepAwake.session, !vm.hideOnClosed {
                          KeepAwakeActivityView(
                              session: session,
                              notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
                              height: vm.effectiveClosedNotchHeight)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.showNotHumanFace] && !vm.hideOnClosed  {
                          BoringFaceAnimation()
                       } else if vm.notchState == .open {
                           BoringHeader()
                               .frame(height: max(24, vm.effectiveClosedNotchHeight))
                               .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
                       } else {
                           Rectangle().fill(.clear).frame(width: vm.closedNotchSize.width - 20, height: vm.effectiveClosedNotchHeight)
                       }

                      if showsMusicButtons { ClosedMusicButtons().transition(.opacity) }

                      if coordinator.sneakPeek.show && notice == nil && agendaAlert == nil && sittingTooLong == nil {
                          if (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && !Defaults[.inlineHUD] && vm.notchState == .closed {
                              SystemEventIndicatorModifier(
                                  eventType: $coordinator.sneakPeek.type,
                                  value: $coordinator.sneakPeek.value,
                                  icon: $coordinator.sneakPeek.icon,
                                  sendEventBack: { newVal in
                                      switch coordinator.sneakPeek.type {
                                      case .volume:
                                          VolumeManager.shared.setAbsolute(Float32(newVal))
                                      case .brightness:
                                          BrightnessManager.shared.setAbsolute(value: Float32(newVal))
                                      default:
                                          break
                                      }
                                  }
                              )
                              .padding(.bottom, 10)
                              .padding(.leading, 4)
                              .padding(.trailing, 8)
                          }
                          // Old sneak peek music
                          else if coordinator.sneakPeek.type == .music {
                              if vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard {
                                  HStack(alignment: .center) {
                                      Image(systemName: "music.note")
                                      GeometryReader { geo in
                                          MarqueeText(.constant(musicManager.songTitle + " - " + musicManager.artistName),  textColor: Defaults[.playerColorTinting] ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6) : .gray, minDuration: 1, frameWidth: geo.size.width)
                                      }
                                  }
                                  .foregroundStyle(.gray)
                                  .padding(.bottom, 10)
                              }
                          }
                      }
                  }
              }
              .conditionalModifier((coordinator.sneakPeek.show && (coordinator.sneakPeek.type == .music) && vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard) || (coordinator.sneakPeek.show && (coordinator.sneakPeek.type != .music) && (vm.notchState == .closed))) { view in
                  view
                      .fixedSize()
              }
              .zIndex(2)
            if vm.notchState == .open {
                Group {
                    switch coordinator.currentView {
                    case .home:
                        NotchHomeView(albumArtNamespace: albumArtNamespace)
                    case .sections:
                        IslandSectionsView()
                    case .dashboard:
                        DashboardPage()
                    case .calendar:
                        CalendarPage()
                    case .tasks:
                        TasksPage()
                    case .weather:
                        WeatherPage()
                    case .screenTime:
                        ScreenTimePage()
                    case .health:
                        WellbeingPage()
                    case .translation:
                        TranslationPage()
                    case .code:
                        CodePage()
                    case .shelf:
                        ShelfView()
                    case .claude:
                        ClaudeSessionsView()
                    case .clipboard:
                        ClipboardView()
                    case .timer:
                        PomodoroView()
                    case .system:
                        SystemMonitorView()
                    case .sound:
                        // One engine at a time holds the sound of the apps.
                        if ToolkitPage.mixer.isAvailable { ToolkitPageView(.mixer) } else { SoundView() }
                    case .lyrics, .queue, .notes, .agents, .notifications, .downloads, .captures, .tools, .watch, .utilities, .controls:
                        if let page = coordinator.currentView.toolkitPage { ToolkitPageView(page) }
                    }
                }
                .id(coordinator.currentView)
                .transition(.blurReplace.animation(.smooth(duration: 0.25)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(
                    .scale(scale: 0.8, anchor: .top)
                    .combined(with: .opacity)
                    .animation(.smooth(duration: 0.35))
                )
                .zIndex(1)
                .allowsHitTesting(vm.notchState == .open)
                .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
            }
        }
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
    }

    private func islandActivity(_ activity: ToolkitActivity) -> some View {
        IslandActivityView(
            activity: activity,
            notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
            height: vm.effectiveClosedNotchHeight)
    }

    private func claudeActivity(_ activity: ClaudeActivity) -> some View {
        ClaudeActivityView(
            activity: activity,
            notchWidth: vm.closedNotchSize.width - cornerRadiusInsets.closed.top,
            height: vm.effectiveClosedNotchHeight)
    }

    @ViewBuilder
    func BoringFaceAnimation() -> some View {
        HStack {
            HStack {
                Rectangle()
                    .fill(.clear)
                    .frame(
                        width: max(0, vm.effectiveClosedNotchHeight - 12),
                        height: max(0, vm.effectiveClosedNotchHeight - 12)
                    )
                Rectangle()
                    .fill(.black)
                    .frame(width: vm.closedNotchSize.width - 20)
                MinimalFaceFeatures()
            }
        }.frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    func MusicLiveActivity() -> some View {
        HStack {
            Image(nsImage: musicManager.albumArt)
                .resizable()
                .clipped()
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.closed)
                )
                .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                .frame(
                    width: max(0, vm.effectiveClosedNotchHeight - 12),
                    height: max(0, vm.effectiveClosedNotchHeight - 12)
                )

            Rectangle()
                .fill(.black)
                .overlay(
                    HStack(alignment: .top) {
                        if coordinator.expandingView.show
                            && coordinator.expandingView.type == .music
                        {
                            MarqueeText(
                                .constant(musicManager.songTitle),
                                textColor: Defaults[.coloredSpectrogram]
                                    ? Color(nsColor: musicManager.avgColor) : Color.gray,
                                minDuration: 0.4,
                                frameWidth: 100
                            )
                            .opacity(
                                (coordinator.expandingView.show
                                    && Defaults[.sneakPeekStyles] == .inline)
                                    ? 1 : 0
                            )
                            Spacer(minLength: vm.closedNotchSize.width)
                            // Song Artist
                            Text(musicManager.artistName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(
                                    Defaults[.coloredSpectrogram]
                                        ? Color(nsColor: musicManager.avgColor)
                                        : Color.gray
                                )
                                .opacity(
                                    (coordinator.expandingView.show
                                        && coordinator.expandingView.type == .music
                                        && Defaults[.sneakPeekStyles] == .inline)
                                        ? 1 : 0
                                )
                        }
                    }
                )
                .frame(
                    width: (coordinator.expandingView.show
                        && coordinator.expandingView.type == .music
                        && Defaults[.sneakPeekStyles] == .inline)
                        ? 380
                        : vm.closedNotchSize.width
                            + -cornerRadiusInsets.closed.top
                )

            HStack {
                if useMusicVisualizer, ToolkitEqualizerBars.isAvailable {
                    ToolkitEqualizerBars(
                        isPlaying: musicManager.isPlaying,
                        tint: Defaults[.coloredSpectrogram] ? Color(nsColor: musicManager.avgColor) : .gray)
                        .matchedGeometryEffect(id: "spectrum", in: albumArtNamespace)
                } else if useMusicVisualizer {
                    Rectangle()
                        .fill(
                            Defaults[.coloredSpectrogram]
                                ? Color(nsColor: musicManager.avgColor).gradient
                                : Color.gray.gradient
                        )
                        .frame(width: 50, alignment: .center)
                        .matchedGeometryEffect(id: "spectrum", in: albumArtNamespace)
                        .mask {
                            AudioSpectrumView(isPlaying: $musicManager.isPlaying)
                                .frame(width: 16, height: 12)
                        }
                } else {
                    LottieAnimationContainer()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(
                width: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                        + gestureProgress / 2
                ),
                height: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                ),
                alignment: .center
            )
        }
        .frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    var dragDetector: some View {
        if Defaults[.boringShelf] && vm.notchState == .closed {
            Color.clear
                .frame(width: openNotchSize.width, height: openNotchSize.height)
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
            vm.dropEvent = true
            ShelfStateViewModel.shared.load(providers)
            return true
        }
        } else {
            EmptyView()
        }
    }

    /// While this notice shows, a click goes to the terminal, so hovering must not open the notch.
    private var isShowingFinishedSession: Bool {
        if vm.notchState == .closed, !vm.hideOnClosed, case .finished? = claudeMonitor.alert { return true }
        return false
    }

    private func doOpen() {
        if vm.notchState == .closed, !vm.anyDropZoneTargeting, case .needsApproval? = claudeMonitor.alert {
            coordinator.currentView = .claude
        }
        withAnimation(animationSpring) {
            vm.open()
        }
    }

    // MARK: - Hover Management

    private func handleHover(_ hovering: Bool) {
        if coordinator.firstLaunch { return }
        notices.isHovered = hovering && notice != nil
        let hasCard = agendaAlert != nil || sittingTooLong != nil
        hoverTask?.cancel()
        
        if hovering {
            withAnimation(animationSpring) {
                isHovering = true
            }
            
            if vm.notchState == .closed && Defaults[.enableHaptics] {
                haptics.toggle()
            }
            
            guard vm.notchState == .closed,
                  !IslandSnooze.shared.isOn,
                  !isShowingFinishedSession,
                  notice == nil,
                  !hasCard,
                  !coordinator.sneakPeek.show,
                  Defaults[.openNotchOnHover] else { return }
            
            hoverTask = Task {
                try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    guard self.vm.notchState == .closed,
                          self.isHovering,
                          self.notice == nil, self.agendaAlert == nil, self.sittingTooLong == nil,
                          !self.coordinator.sneakPeek.show else { return }
                    
                    self.doOpen()
                }
            }
        } else {
            hoverTask = Task {
                // A menu, or a page smaller than the last one, leaves a still pointer outside the notch.
                repeat {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                } while vm.notchState == .open && (controller.isMenuOpen || isPointerWhereThePageChanged || vm.isMouseNearButtons())
                
                await MainActor.run {
                    withAnimation(animationSpring) {
                        self.isHovering = false
                    }
                    
                    if self.vm.notchState == .open && !self.vm.isBatteryPopoverActive && !self.controller.staysOpen && !SharingStateManager.shared.preventNotchClose {
                        self.vm.close()
                    }
                }
            }
        }
    }

    private var isPointerWhereThePageChanged: Bool {
        guard let point = vm.pointerAtPageChange else { return false }
        let pointer = NSEvent.mouseLocation
        if hypot(pointer.x - point.x, pointer.y - point.y) < 40 { return true }
        vm.pointerAtPageChange = nil
        return false
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .closed else { return }

        if phase == .ended {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * 20
        }

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .open && !vm.isHoveringCalendar else { return }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * -20
        }

        if phase == .ended {
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
        }

        if translation > Defaults[.gestureSensitivity] {
            withAnimation(animationSpring) {
                isHovering = false
            }
            if !SharingStateManager.shared.preventNotchClose { 
                gestureProgress = .zero
                vm.close()
            }

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }
}

struct FullScreenDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: () -> Void

    func dropEntered(info _: DropInfo) {
        isTargeted = true
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info _: DropInfo) -> Bool {
        isTargeted = false
        onDrop()
        return true
    }

}

struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        return false
    }
}

#Preview {
    let vm = BoringViewModel()
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: vm.notchSize.width, height: vm.notchSize.height)
}
