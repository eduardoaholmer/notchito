//
//  Wellbeing.swift
//  boringNotch
//
//  Breaks, water and slow breathing during a day at the desk. Counted and kept on this Mac.
//

import AppKit
import Combine
import CoreAudio
import Defaults
import SwiftUI

struct WellbeingDay: Codable, Equatable {
    var breaks = 0
    var water = 0          // milliliters
    var mindful = 0.0      // seconds
    var active = 0.0       // seconds
    var longestSit = 0.0   // seconds
}

struct WellbeingGoals: Codable, Equatable, Defaults.Serializable {
    var breaks = 6
    var water = 2000
    var mindfulMinutes = 2
}

enum BreathPattern: String, CaseIterable, Defaults.Serializable, Identifiable {
    case box, relax, even

    var id: String { rawValue }
    /// In, hold, out, hold.
    var seconds: [Double] { switch self { case .box: [4, 4, 4, 4]; case .relax: [4, 7, 8, 0]; case .even: [5, 0, 5, 0] } }
    var cycle: Double { seconds.reduce(0, +) }
    var name: String { seconds.filter { $0 > 0 }.map { String(Int($0)) }.joined(separator: "-") }
    static let cycles = 6

    /// Where a breath is after this many seconds: which step, how long is left of it, and how full the lungs are.
    func moment(at elapsed: Double) -> (step: Int, left: Double, fullness: Double) {
        var time = elapsed.truncatingRemainder(dividingBy: cycle)
        for (step, length) in seconds.enumerated() where length > 0 {
            if time < length {
                let part = time / length, eased = part * part * (3 - 2 * part)
                return (step, length - time, step == 0 ? eased : step == 1 ? 1 : step == 2 ? 1 - eased : 0)
            }
            time -= length
        }
        return (0, 0, 0)
    }
}

struct Stretch: Identifiable {
    let id: Int
    let title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String
    static let seconds = 25.0

    static let routine: [Stretch] = [
        .init(id: 0, title: "Neck", detail: "Bring an ear towards the shoulder. Halfway through, change sides.", symbol: "figure.mind.and.body"),
        .init(id: 1, title: "Shoulders", detail: "Roll them back slowly, in wide circles.", symbol: "figure.arms.open"),
        .init(id: 2, title: "Chest", detail: "Join your hands behind you and open the chest.", symbol: "figure.cooldown"),
        .init(id: 3, title: "Wrists", detail: "Stretch an arm out and pull the fingers back gently. Change sides.", symbol: "hand.raised.fingers.spread"),
        .init(id: 4, title: "Back", detail: "Sit tall, turn to one side, then to the other.", symbol: "figure.flexibility"),
        .init(id: 5, title: "Legs", detail: "Stand up and rise on your toes, slowly.", symbol: "figure.stand")
    ]
}

@MainActor
final class WellbeingStore: ObservableObject {
    static let shared = WellbeingStore()

    enum Exercise: Equatable { case move, breathe, stretch, eyes }

    struct Session: Equatable {
        let exercise: Exercise
        var startedAt: Date
        let length: TimeInterval
        func elapsed(at date: Date) -> Double { max(0, date.timeIntervalSince(startedAt)) }
    }

    @Published private(set) var today = WellbeingDay()
    @Published private(set) var session: Session?
    /// Since when the person has been at the Mac without a break.
    @Published private(set) var sittingSince: Date?
    private(set) var days: [String: WellbeingDay] = [:]

    private var lastTick = Date.now
    private var remindedAt: Date?
    private var dayKey = ScreenTimeStore.key(.now)
    private var timer: Timer?
    private var ending: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    /// Being away this long counts as a break.
    private static let breakLength: TimeInterval = 180
    static let moveLength: TimeInterval = 180
    static let eyesLength: TimeInterval = 20

    private init() {
        days = PanelFile.read([String: WellbeingDay].self, from: "wellbeing") ?? [:]
        today = days[dayKey] ?? WellbeingDay()
        Defaults.publisher(.wellbeing).sink { [weak self] change in
            Task { @MainActor in change.newValue ? self?.start() : self?.stop() }
        }.store(in: &subscriptions)
    }

    var goals: WellbeingGoals { Defaults[.wellbeingGoals] }
    var rings: [Double] { Self.rings(today, goals: goals) }

    static func rings(_ day: WellbeingDay, goals: WellbeingGoals) -> [Double] {
        [Double(day.breaks) / Double(max(1, goals.breaks)), Double(day.water) / Double(max(1, goals.water)),
         day.mindful / 60 / Double(max(1, goals.mindfulMinutes))]
    }

    /// Days in a row, up to today, with every ring closed. Today only adds to it.
    var streak: Int {
        var count = rings.allSatisfy { $0 >= 1 } ? 1 : 0
        for back in 1..<400 {
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: .now), let day = days[ScreenTimeStore.key(date)],
                  Self.rings(day, goals: goals).allSatisfy({ $0 >= 1 }) else { break }
            count += 1
        }
        return count
    }

    // MARK: - Sitting

    private func start() {
        guard timer == nil else { return }
        lastTick = .now
        sittingSince = .now
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 4
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        sittingSince = nil
        endSession(completed: false)
    }

    private func tick(now: Date = .now) {
        let passed = now.timeIntervalSince(lastTick)
        lastTick = now
        turnDay(now)
        // The Mac slept, or nobody touched it for a while: they got up.
        let away = max(PresenceSensor.idleSeconds, passed > 120 ? passed : 0)
        if away >= Self.breakLength, !CallSensor.isMicrophoneInUse, !PresenceSensor.isDisplayHeldAwake {
            if let since = sittingSince, now.timeIntervalSince(since) > 15 * 60 { today.breaks += 1 }
            if sittingSince != nil { sittingSince = nil; save() }
            return
        }
        if sittingSince == nil { sittingSince = now; remindedAt = nil }
        today.active += min(passed, 30)
        let sitting = now.timeIntervalSince(sittingSince ?? now)
        today.longestSit = max(today.longestSit, sitting)
        save()
        remindIfNeeded(sitting: sitting, now: now)
    }

    private func turnDay(_ now: Date) {
        let key = ScreenTimeStore.key(now)
        guard key != dayKey else { return }
        days[dayKey] = today
        dayKey = key
        today = WellbeingDay()
        sittingSince = sittingSince.map { max($0, Calendar.current.startOfDay(for: now)) }
        for old in days.keys.sorted().dropLast(400) { days[old] = nil }
    }

    private func remindIfNeeded(sitting: TimeInterval, now: Date) {
        let interval = Double(Defaults[.breakReminderMinutes]) * 60
        guard interval > 0, sitting >= interval, session == nil, !CallSensor.isMicrophoneInUse,
              now.timeIntervalSince(remindedAt ?? .distantPast) >= min(interval, 15 * 60) else { return }
        remindedAt = now
        BreakReminder.shared.show(sitting: sitting)
    }

    private func save() {
        days[dayKey] = today
        PanelFile.write(days, to: "wellbeing")
    }

    // MARK: - What the person does

    func addWater(_ amount: Int) {
        turnDay(.now)
        if PhoneHealth.shared.isPaired {
            PhoneHealth.shared.addWater(amount)
            return waterChanged()
        }
        withAnimation(.smooth) { today.water = max(0, today.water + amount) }
        save()
    }

    /// With an iPhone, the water is the one in Apple Health.
    func waterChanged() {
        guard PhoneHealth.shared.isPaired else { return }
        turnDay(.now)
        withAnimation(.smooth) { today.water = PhoneHealth.shared.water }
        save()
    }

    func begin(_ exercise: Exercise) {
        endSession(completed: false)
        let length: TimeInterval = switch exercise {
        case .move: Self.moveLength
        case .breathe: Defaults[.breathPattern].cycle * Double(BreathPattern.cycles)
        case .stretch: Stretch.seconds * Double(Stretch.routine.count)
        case .eyes: Self.eyesLength
        }
        withAnimation(.smooth) { session = Session(exercise: exercise, startedAt: .now, length: length) }
        if exercise == .eyes { EyeRest.shared.show() }
        waitForEnd()
    }

    private func waitForEnd() {
        ending?.cancel()
        guard let session else { return }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(session.length - session.elapsed(at: .now)), clock: .continuous)
            guard !Task.isCancelled else { return }
            NSSound(named: "Purr")?.play()
            self?.endSession(completed: true)
        }
    }

    /// Goes to the next stretch by pretending more time has passed.
    func skipStretch() {
        guard var session, session.exercise == .stretch else { return }
        let step = Int(session.elapsed(at: .now) / Stretch.seconds)
        guard step + 1 < Stretch.routine.count else { return endSession(completed: true) }
        session.startedAt = .now.addingTimeInterval(-Double(step + 1) * Stretch.seconds)
        withAnimation(.smooth) { self.session = session }
        waitForEnd()
    }

    func endSession(completed: Bool) {
        ending?.cancel()
        guard let session else { return }
        turnDay(.now)
        let elapsed = min(session.length, session.elapsed(at: .now))
        withAnimation(.smooth) {
            switch session.exercise {
            // What was breathed counts, even when it stops early.
            case .breathe: if elapsed >= 20 { today.mindful += elapsed }
            case .move, .stretch: if completed { today.breaks += 1; if sittingSince != nil { sittingSince = .now } }
            case .eyes: break
            }
            self.session = nil
        }
        if session.exercise == .eyes { EyeRest.shared.hide() }
        save()
    }

    func erase() { days = [:]; today = WellbeingDay(); save() }

    #if DEBUG
    func showSample(_ day: WellbeingDay, days: [String: WellbeingDay], sitting: TimeInterval) { today = day; self.days = days; sittingSince = .now.addingTimeInterval(-sitting) }
    #endif
}

enum CallSensor {
    /// Some app is listening to the microphone, which is what a call looks like from outside.
    static var isMicrophoneInUse: Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return false }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        address.mScope = kAudioObjectPropertyScopeInput
        var isRunning = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &isRunning) == noErr && isRunning != 0
    }
}

/// The card that says it is time to get up.
@MainActor
final class BreakReminder: ObservableObject {
    static let shared = BreakReminder()
    @Published private(set) var sitting: TimeInterval?
    private var hiding: Task<Void, Never>?

    func show(sitting: TimeInterval) {
        guard !IslandSnooze.shared.isOn else { return }
        withAnimation(BoringViewModel.resizing) { self.sitting = sitting }
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(40))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        hiding?.cancel()
        guard sitting != nil else { return }
        withAnimation(BoringViewModel.resizing) { sitting = nil }
    }
}

struct BreakReminderView: View {
    let sitting: TimeInterval
    let notchHeight: CGFloat
    static let width: CGFloat = 430

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 13) {
                Image(systemName: "figure.walk").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    .shadow(color: PanelColor.move, radius: 13).frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Time to get up a little").font(.panel(14, .bold)).foregroundStyle(.white)
                    Text("\(PanelTime.short(sitting)) without a break").font(.panel(11.5)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
                PillButton(title: "Start", symbol: "figure.walk", tint: PanelColor.move, isFilled: true) { start(.move) }
                RoundIconButton(symbol: "eye", title: "Rest the eyes") { start(.eyes) }
                RoundIconButton(symbol: "xmark", title: "Dismiss") { BreakReminder.shared.dismiss() }
            }
            .padding(.horizontal, 10)
            .frame(height: 62)
        }
        .frame(width: Self.width)
    }

    private func start(_ exercise: WellbeingStore.Exercise) {
        BreakReminder.shared.dismiss()
        if exercise != .eyes { IslandController.shared.open(.health, keepsOpen: false) }
        WellbeingStore.shared.begin(exercise)
    }
}

// MARK: - Resting the eyes

/// Darkens every display for twenty seconds. Escape, or the button, ends it.
@MainActor
final class EyeRest {
    static let shared = EyeRest()
    private(set) var windows: [NSWindow] = []
    private var monitor: Any?

    private final class Cover: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    func show() {
        hide()
        IslandController.shared.close()
        for screen in NSScreen.screens {
            let window = Cover(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .clear
            window.isOpaque = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = NSHostingView(rootView: EyeRestView())
            window.setFrame(screen.frame, display: true)
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.7; window.animator().alphaValue = 1 }
            windows.append(window)
        }
        windows.first?.makeKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { WellbeingStore.shared.endSession(completed: false) }
            return nil
        }
    }

    func hide() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let closing = windows
        windows = []
        guard !closing.isEmpty else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.5
            closing.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: { MainActor.assumeIsolated { closing.forEach { $0.orderOut(nil) } } }
    }
}

private struct EyeRestView: View {
    @ObservedObject private var store = WellbeingStore.shared

    var body: some View {
        ZStack {
            Color.black.opacity(0.93)
            TimelineView(.animation(minimumInterval: 1 / 20)) { context in
                let left = store.session.map { max(0, $0.length - $0.elapsed(at: context.date)) } ?? 0
                VStack(spacing: 22) {
                    ZStack {
                        RingView(progress: 1 - left / WellbeingStore.eyesLength, color: PanelColor.water, lineWidth: 5)
                        Text(verbatim: "\(Int(left.rounded(.up)))").font(.reading(58, .semibold))
                    }
                    .frame(width: 170, height: 170)
                    VStack(spacing: 7) {
                        Text("Rest your eyes").font(.panel(24, .bold))
                        Text("Look at something at least six meters away.").font(.panel(15)).foregroundStyle(.white.opacity(0.55))
                    }
                    PillButton(title: "Skip", isCompact: false) { store.endSession(completed: false) }
                }
            }
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - The page

struct WellbeingPage: View {
    @ObservedObject private var store = WellbeingStore.shared
    @Default(.wellbeing) private var isOn
    @Default(.compactPages) private var compactPages
    @ObservedObject private var phone = PhoneHealth.shared

    var body: some View {
        if !isOn {
            PanelMessage(symbol: "heart.fill", title: "Look after yourself at the desk",
                         detail: "Breaks, water and slow breathing, in three rings. Notchito notices when you get up. Everything stays on this Mac.",
                         tint: PanelColor.move, action: ("Begin", { isOn = true }))
        } else if let session = store.session, session.exercise != .eyes {
            switch session.exercise {
            case .move: MoveSession(session: session)
            case .breathe: BreatheSession(session: session)
            default: StretchSession(session: session)
            }
        } else if phone.isPaired, phone.isShowingBody {
            BodyView()
        } else {
            HStack(spacing: 18) {
                HealthRings(rings: store.rings).frame(width: 128, height: 128)
                VStack(alignment: .leading, spacing: 10) {
                    legend("figure.walk", "Breaks", "\(store.today.breaks)/\(store.goals.breaks)", PanelColor.move)
                    legend("drop.fill", "Water", "\(store.today.water)/\(store.goals.water) ml", PanelColor.water)
                    legend("wind", "Breathing", "\(Int(store.today.mindful / 60))/\(store.goals.mindfulMinutes) min", PanelColor.mindful)
                    HStack(spacing: 5) {
                        RoundIconButton(symbol: "minus", title: "Remove a glass", tint: PanelColor.water) { store.addWater(-250) }
                            .disabled(phone.isPaired && !phone.canRemoveWater)
                        PillButton(title: "250 ml", symbol: "cup.and.saucer.fill", tint: PanelColor.water) { store.addWater(250) }
                        PillButton(title: "500 ml", symbol: "waterbottle.fill", tint: PanelColor.water) { store.addWater(500) }
                    }
                    if !compactPages.contains(NotchViews.health.rawValue) { sitting }
                }
                .frame(width: 208)
                FadingDivider()
                VStack(alignment: .leading, spacing: 6) {
                    PanelCaption("Take a break")
                    ExerciseButton(symbol: "figure.walk", title: "Walk a little", detail: "3 min", color: PanelColor.move) { store.begin(.move) }
                    ExerciseButton(symbol: "wind", title: "Breathe", detail: Defaults[.breathPattern].name, color: PanelColor.mindful) { store.begin(.breathe) }
                        .contextMenu { ForEach(BreathPattern.allCases) { pattern in Button(pattern.name) { Defaults[.breathPattern] = pattern; store.objectWillChange.send() } } }
                    ExerciseButton(symbol: "figure.flexibility", title: "Stretch", detail: "2 min 30", color: PanelColor.focus) { store.begin(.stretch) }
                    ExerciseButton(symbol: "eye", title: "Rest the eyes", detail: "20 s", color: PanelColor.water) { store.begin(.eyes) }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var sitting: some View {
        HStack(spacing: 14) {
            if let since = store.sittingSince {
                TimelineView(.everyMinute) { context in reading("Without a break", PanelTime.short(context.date.timeIntervalSince(since))) }
            }
            reading("Longest today", PanelTime.short(store.today.longestSit))
        }
        .padding(.top, 3)
    }

    private func reading(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: value).font(.reading(14, .bold))
            Text(title).font(.panel(10)).foregroundStyle(.white.opacity(0.5))
        }
    }

    private func legend(_ symbol: String, _ title: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 16)
            Text(title)
            Spacer()
            Text(verbatim: value).font(.reading(12)).foregroundStyle(.white.opacity(0.7))
        }
        .font(.panel(12, .medium))
    }
}

struct HealthRings: View {
    let rings: [Double]
    var lineWidth: CGFloat = 12
    static let colors = [PanelColor.move, PanelColor.water, PanelColor.mindful]

    var body: some View {
        ZStack {
            ForEach(Array(rings.enumerated()), id: \.offset) { index, value in
                RingView(progress: value, color: Self.colors[index % 3], lineWidth: lineWidth).padding(CGFloat(index) * (lineWidth + 3))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ExerciseButton: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: String
    let color: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 18)
                Text(title).font(.panel(12.5, .semibold)).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                Text(verbatim: detail).font(.reading(10.5, .medium)).foregroundStyle(.white.opacity(0.5))
                Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(isHovering ? color : .white.opacity(0.3))
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(isHovering ? color.opacity(0.18) : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
    }
}

private struct MoveSession: View {
    let session: WellbeingStore.Session

    var body: some View {
        HStack(spacing: 30) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let left = session.length - session.elapsed(at: context.date)
                ZStack {
                    RingView(progress: 1 - left / session.length, color: PanelColor.move, lineWidth: 9)
                    VStack(spacing: 2) {
                        Text(verbatim: PanelTime.clock(left)).font(.reading(26, .bold))
                        Image(systemName: "figure.walk.motion").foregroundStyle(PanelColor.move)
                    }
                }
                .frame(width: 128, height: 128)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Get up and walk a little").font(.panel(17, .bold))
                Text("Fetch some water, look out of the window.").font(.panel(12)).foregroundStyle(.white.opacity(0.55))
                HStack {
                    PillButton(title: "Done", symbol: "checkmark", tint: PanelColor.move, isFilled: true, isCompact: false) { WellbeingStore.shared.endSession(completed: true) }
                    PillButton(title: "Stop", isCompact: false) { WellbeingStore.shared.endSession(completed: false) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BreatheSession: View {
    let session: WellbeingStore.Session
    @Default(.breathPattern) private var pattern
    private static let words: [LocalizedStringKey] = ["Breathe in", "Hold", "Breathe out", "Hold"]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40)) { context in
            let elapsed = session.elapsed(at: context.date), moment = pattern.moment(at: elapsed)
            HStack(spacing: 34) {
                ZStack {
                    ForEach(0..<3, id: \.self) { layer in
                        Circle()
                            .fill(RadialGradient(colors: [PanelColor.mindful.opacity(0.75), PanelColor.mindful.opacity(0.12)], center: .center, startRadius: 2, endRadius: 76))
                            .scaleEffect(0.42 + moment.fullness * (0.58 - Double(layer) * 0.13))
                            .opacity(0.4 + Double(layer) * 0.18)
                    }
                    Text(verbatim: "\(Int(moment.left.rounded(.up)))").font(.reading(24, .bold))
                }
                .frame(width: 150, height: 150)
                VStack(alignment: .leading, spacing: 9) {
                    Text(Self.words[moment.step]).font(.panel(21, .bold)).contentTransition(.opacity).animation(.smooth, value: moment.step)
                    Text("Breath \(min(BreathPattern.cycles, Int(elapsed / pattern.cycle) + 1)) of \(BreathPattern.cycles)").font(.panel(12)).foregroundStyle(.white.opacity(0.55))
                    PillButton(title: "Stop", isCompact: false) { WellbeingStore.shared.endSession(completed: false) }
                }
                .frame(width: 190, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct StretchSession: View {
    let session: WellbeingStore.Session

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let elapsed = session.elapsed(at: context.date)
            let step = min(Stretch.routine.count - 1, Int(elapsed / Stretch.seconds)), part = elapsed / Stretch.seconds - Double(step)
            let stretch = Stretch.routine[step]
            VStack(spacing: 18) {
                HStack(spacing: 20) {
                    Image(systemName: stretch.symbol).font(.system(size: 46)).foregroundStyle(PanelColor.focus).frame(width: 76)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stretch.title).font(.panel(18, .bold))
                        Text(stretch.detail).font(.panel(12.5)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: PanelTime.clock(Stretch.seconds * (1 - part))).font(.reading(15, .bold)).foregroundStyle(PanelColor.focus)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 5) {
                    ForEach(Stretch.routine) { item in MeterBar(value: item.id < step ? 1 : item.id == step ? part : 0, color: PanelColor.focus) }
                }
                HStack {
                    PillButton(title: "Next", symbol: "forward.fill", tint: PanelColor.focus, isFilled: true, isCompact: false) { WellbeingStore.shared.skipStretch() }
                    PillButton(title: "Stop", isCompact: false) { WellbeingStore.shared.endSession(completed: false) }
                }
            }
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
