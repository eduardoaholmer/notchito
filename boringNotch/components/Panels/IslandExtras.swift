//
//  IslandExtras.swift
//  boringNotch
//
//  What the panels add around the pages: the header's readings and buttons, the bar of modules, what the closed
//  notch tells in quiet moments, the timer that puts the Mac to sleep and a rest from the notch itself.
//

import AppKit
import Combine
import Defaults
import SwiftUI
import Toolkit

// MARK: - Header

struct IslandSubtitle: View {
    let page: NotchViews
    @ObservedObject private var agenda = AgendaStore.shared
    @ObservedObject private var weather = WeatherStore.shared
    @ObservedObject private var wellbeing = WellbeingStore.shared
    @ObservedObject private var code = CodeStore.shared
    @ObservedObject private var profiles = ProfileStore.shared
    @Default(.wellbeing) private var countsWellbeing

    private var text: String? {
        switch page {
        case .dashboard: return profiles.current.name
        case .calendar:
            guard agenda.eventAccess == .granted else { return nil }
            let count = agenda.events(on: .now).count
            return count == 0 ? String(localized: "free today") : String(localized: "\(count) today")
        case .tasks: return agenda.taskAccess == .granted ? String(localized: "\(agenda.openTasks.count) open") : nil
        case .weather: return weather.forecast == nil ? nil : weather.placeName
        case .health: return countsWellbeing && wellbeing.streak > 0 ? String(localized: "\(wellbeing.streak) days in a row") : nil
        case .code: return code.reviews.isEmpty ? nil : String(localized: "\(code.reviews.filter { !$0.isMine }.count) to review")
        default: return nil
        }
    }

    var body: some View {
        if let text { Text(verbatim: text).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)) }
    }
}

struct IslandHeaderActions: View {
    let page: NotchViews
    @ObservedObject private var profiles = ProfileStore.shared
    @ObservedObject private var calendar = CalendarPageModel.shared
    @ObservedObject private var agenda = AgendaStore.shared
    @ObservedObject private var tasks = TasksPageModel.shared
    @ObservedObject private var code = CodeStore.shared
    @ObservedObject private var phone = PhoneHealth.shared
    @Default(.compactPages) private var compactPages
    @Default(.wellbeing) private var countsWellbeing

    var body: some View {
        HStack(spacing: 5) {
            switch page {
            case .dashboard:
                RoundIconButton(symbol: "person.crop.circle", title: "Change the profile", isOn: profiles.isChoosing, diameter: 22) {
                    withAnimation(.smooth(duration: 0.3)) { profiles.isChoosing.toggle(); profiles.isEditing = false }
                }
                RoundIconButton(symbol: "slider.horizontal.3", title: "Choose what to show", isOn: profiles.isEditing, diameter: 22) {
                    withAnimation(.smooth(duration: 0.3)) { profiles.isEditing.toggle(); profiles.isChoosing = false }
                    if profiles.isEditing { compactPages.remove(page.rawValue) }
                }
            case .calendar where agenda.eventAccess == .granted:
                RoundIconButton(symbol: "magnifyingglass", title: "Search", isOn: calendar.isSearching, diameter: 22) {
                    compactPages.remove(page.rawValue)
                    withAnimation(.smooth(duration: 0.25)) { calendar.isSearching.toggle(); calendar.query = "" }
                }
                RoundIconButton(symbol: calendar.mode == .day ? "calendar" : "calendar.day.timeline.left", title: calendar.mode == .day ? "Month" : "Day", diameter: 22) {
                    compactPages.remove(page.rawValue)
                    withAnimation(.smooth(duration: 0.3)) { calendar.mode = calendar.mode == .day ? .month : .day }
                }
            case .tasks where tasks.filter == .trash && !agenda.trash.isEmpty:
                RoundIconButton(symbol: "trash.slash", title: "Empty the trash", tint: PanelColor.warning, diameter: 22, action: agenda.emptyTrash)
            case .weather where WeatherStore.shared.isSetUp:
                RoundIconButton(symbol: "mappin.and.ellipse", title: "Change the place", diameter: 22) { WeatherStore.shared.forgetPlace() }
            case .code where !code.connected.isEmpty:
                RoundIconButton(symbol: "arrow.clockwise", title: "Update", diameter: 22, action: code.refresh)
                RoundIconButton(symbol: "gearshape", title: "Settings", diameter: 22) { SettingsWindowController.shared.showWindow(tab: "Panels") }
            case .health where phone.isPaired && countsWellbeing:
                RoundIconButton(symbol: phone.isShowingBody ? "desktopcomputer" : "figure", title: phone.isShowingBody ? "At the desk" : "Apple Health", diameter: 22) {
                    withAnimation(.smooth(duration: 0.3)) { phone.isShowingBody.toggle() }
                }
            case .translation:
                RoundIconButton(symbol: "gearshape", title: "Settings", diameter: 22) { SettingsWindowController.shared.showWindow(tab: "Panels") }
            case .home:
                RoundIconButton(symbol: "quote.bubble", title: "Lyrics in a window", diameter: 22) { PanelWindows.shared.open(.lyrics) }
                RoundIconButton(symbol: "music.note.house", title: "Music on this Mac", diameter: 22) { PanelWindows.shared.open(.library) }
            default: EmptyView()
            }
            if let window = PanelWindow(page) {
                RoundIconButton(symbol: "macwindow", title: "Open in a window", diameter: 22) { PanelWindows.shared.open(window) }
            }
            if page.hasCompactSize {
                let isCompact = compactPages.contains(page.rawValue)
                RoundIconButton(symbol: isCompact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                                title: isCompact ? "Show more" : "Show less", diameter: 22) {
                    if isCompact { compactPages.remove(page.rawValue) } else { compactPages.insert(page.rawValue) }
                }
            }
        }
        .padding(.trailing, 4)
    }
}

/// The sky behind the whole island, which gets dark at the top to meet the camera.
struct WeatherBackdrop: View {
    @ObservedObject private var store = WeatherStore.shared

    var body: some View {
        if store.isSetUp, let forecast = store.forecast {
            SkyView(sky: forecast.sky, isDay: forecast.isDay)
                .mask {
                    // The line of the camera stays black, whatever the height of the page.
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 38)
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 90)
                        Color.black
                    }
                }
        }
    }
}

// MARK: - Modules

/// The person's pages in one bar under the island, in place of the three round buttons.
struct ModuleBar: View {
    @ObservedObject private var coordinator = BoringViewCoordinator.shared
    @Default(.modules) private var modules
    static let height: CGFloat = 42
    private static let cell: CGFloat = 40

    static var pages: [NotchViews] { Defaults[.modules].prefix(10).compactMap(NotchViews.init(rawValue:)).filter { $0 != .sections && $0.isAvailable } }
    static var width: CGFloat { CGFloat(pages.count) * cell + 10 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.pages) { page in
                ModuleButton(page: page, isSelected: coordinator.currentView == page).frame(width: Self.cell, height: Self.height)
            }
        }
        .padding(.horizontal, 5)
        .background(.black, in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75) }
    }
}

private struct ModuleButton: View {
    let page: NotchViews
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        Button { IslandController.shared.show(page) } label: {
            Image(systemName: page.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(isSelected || isHovering ? 1 : 0.6))
                .frame(width: 34, height: 34)
                .background(.white.opacity(isSelected ? 0.2 : isHovering ? 0.12 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .help(Text(verbatim: page.title)).accessibilityLabel(Text(verbatim: page.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - The closed notch

/// The next event or the weather in the closed notch, taking turns with the music when asked to.
@MainActor
final class ClosedRotation: ObservableObject {
    static let shared = ClosedRotation()

    enum Item: Equatable {
        case event(AgendaEvent), weather(Forecast)
        @MainActor var sideWidth: CGFloat { if case .event = self { EventCountdownView.sideWidth } else { 58 } }
    }

    @Published private var turn = 0
    private var timer: Timer?
    private var subscriptions = Set<AnyCancellable>()

    private init() {
        Defaults.publisher(keys: .rotateActivities, .closedWeather).sink { [weak self] in Task { @MainActor in self?.update() } }.store(in: &subscriptions)
        EventAlerts.shared.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
    }

    private func update() {
        objectWillChange.send()
        if Defaults[.closedWeather] { WeatherStore.shared.refreshIfOld() }
        timer?.invalidate()
        timer = nil
        guard Defaults[.rotateActivities] else { return }
        let timer = Timer(timeInterval: 9, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { withAnimation(.smooth(duration: 0.4)) { self?.turn += 1 } }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Nil leaves the notch to the music, or to itself.
    func item(hasMusic: Bool) -> Item? {
        var items: [Item] = []
        if let event = EventAlerts.shared.countdown { items.append(.event(event)) }
        let rotates = Defaults[.rotateActivities]
        if Defaults[.closedWeather], WeatherStore.shared.isSetUp, let forecast = WeatherStore.shared.forecast, rotates || (items.isEmpty && !hasMusic) { items.append(.weather(forecast)) }
        guard !items.isEmpty else { return nil }
        // An event that is about to begin is worth more than the song's name.
        guard rotates else { return items[0] }
        let count = items.count + (hasMusic ? 1 : 0), index = turn % count
        return index < items.count ? items[index] : nil
    }
}

struct QuietInformationView: View {
    let item: ClosedRotation.Item
    let notchWidth: CGFloat
    let height: CGFloat

    var body: some View {
        switch item {
        case .event(let event): EventCountdownView(event: event, notchWidth: notchWidth, height: height)
        case .weather(let forecast):
            HStack(spacing: 0) {
                SkySymbol(sky: forecast.sky, isDay: forecast.isDay)
                    .padding(.leading, 8).frame(width: item.sideWidth, alignment: .leading)
                Color.black.frame(width: notchWidth)
                Text(verbatim: WeatherStore.degrees(forecast.temperature)).padding(.trailing, 8).frame(width: item.sideWidth, alignment: .trailing)
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(height: height)
        }
    }
}

struct ClosedMusicButtons: View {
    @ObservedObject private var music = MusicManager.shared

    var body: some View {
        HStack(spacing: 14) {
            RoundIconButton(symbol: "backward.fill", title: "Previous") { music.previousTrack() }
            RoundIconButton(symbol: music.isPlaying ? "pause.fill" : "play.fill", title: "Play or pause", isOn: true, diameter: 28) { music.togglePlay() }
            RoundIconButton(symbol: "forward.fill", title: "Next") { music.nextTrack() }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 10)
    }
}

// MARK: - Rests

/// Puts the Mac to sleep after a while, like a radio's timer.
@MainActor
final class SleepTimer: ObservableObject {
    static let shared = SleepTimer()
    @Published private(set) var endsAt: Date?
    private var task: Task<Void, Never>?

    func start(minutes: Int) {
        stop()
        let end = Date.now.addingTimeInterval(Double(minutes) * 60)
        endsAt = end
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.endsAt = nil
            // Waking up late, after the lid was closed meanwhile, is no time to sleep again.
            guard end.timeIntervalSinceNow > -60 else { return }
            let sleep = Process()
            sleep.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            sleep.arguments = ["sleepnow"]
            try? sleep.run()
        }
    }

    func stop() { task?.cancel(); task = nil; endsAt = nil }
}

struct SleepTimerMenu: View {
    @ObservedObject private var timer = SleepTimer.shared

    var body: some View {
        if let end = timer.endsAt {
            Text("The Mac sleeps at \(PanelTime.hour(end))")
            Button("Cancel") { timer.stop() }
            Divider()
        }
        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
            Button("Sleep in \(PanelTime.short(Double(minutes) * 60))") { timer.start(minutes: minutes) }
        }
    }
}

/// For a while the notch does not open under the pointer nor bring cards down.
@MainActor
final class IslandSnooze: ObservableObject {
    static let shared = IslandSnooze()
    @Published private(set) var until: Date?
    private var task: Task<Void, Never>?

    var isOn: Bool { (until ?? .distantPast) > .now }

    func start(minutes: Int) {
        IslandController.shared.close()
        EventAlerts.shared.dismiss()
        BreakReminder.shared.dismiss()
        until = .now.addingTimeInterval(Double(minutes) * 60)
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes) * 60), clock: .continuous)
            if !Task.isCancelled { self?.until = nil }
        }
    }

    func stop() { task?.cancel(); until = nil }
}

struct IslandSnoozeMenu: View {
    @ObservedObject private var snooze = IslandSnooze.shared

    var body: some View {
        if snooze.isOn, let until = snooze.until {
            Button("Wake the notch, resting until \(PanelTime.hour(until))") { snooze.stop() }
        } else {
            Menu("Let the notch rest") {
                ForEach([15, 60, 240], id: \.self) { minutes in Button("For \(PanelTime.short(Double(minutes) * 60))") { snooze.start(minutes: minutes) } }
            }
        }
    }
}
