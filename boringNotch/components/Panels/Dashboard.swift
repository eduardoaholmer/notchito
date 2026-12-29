//
//  Dashboard.swift
//  boringNotch
//
//  The first page: small readings and buttons the person picks, in sets that change with the hour or the Focus.
//

import AppIntents
import AppKit
import Combine
import Defaults
import SwiftUI
import Toolkit

enum DashboardWidget: String, CaseIterable, Codable, Identifiable {
    case clock, weather, music, agenda, tasks, day, timer, health, screenTime, launcher, toggles, windows, calculator, system, quote

    var id: String { rawValue }
    /// How many of the four columns it takes.
    var span: Int { switch self { case .music, .agenda, .tasks, .launcher, .day: 2; default: 1 } }

    var title: String {
        switch self {
        case .clock: return String(localized: "Clock")
        case .weather: return NotchViews.weather.title
        case .music: return NotchViews.home.title
        case .agenda: return NotchViews.calendar.title
        case .tasks: return NotchViews.tasks.title
        case .day: return String(localized: "My day")
        case .timer: return NotchViews.timer.title
        case .health: return NotchViews.health.title
        case .screenTime: return NotchViews.screenTime.title
        case .launcher: return String(localized: "Apps")
        case .toggles: return String(localized: "Switches")
        case .windows: return String(localized: "Windows")
        case .calculator: return String(localized: "Calculator")
        case .system: return NotchViews.system.title
        case .quote: return String(localized: "Saying")
        }
    }

    var symbol: String {
        switch self {
        case .clock: return "clock"
        case .weather: return "cloud.sun"
        case .music: return "music.note"
        case .agenda: return "calendar"
        case .tasks: return "checklist"
        case .day: return "calendar.day.timeline.left"
        case .timer: return "timer"
        case .health: return "heart"
        case .screenTime: return "hourglass"
        case .launcher: return "square.grid.3x3"
        case .toggles: return "switch.2"
        case .windows: return "rectangle.split.2x1"
        case .calculator: return "plus.forwardslash.minus"
        case .system: return "gauge.with.dots.needle.50percent"
        case .quote: return "quote.opening"
        }
    }
}

struct DashboardProfile: Codable, Identifiable, Equatable, Defaults.Serializable {
    struct Hours: Codable, Equatable {
        /// Minutes since midnight. An end before the start goes past midnight.
        var from = 9 * 60
        var to = 18 * 60
        /// 1 for Sunday, like the calendar.
        var weekdays: Set<Int> = [2, 3, 4, 5, 6]

        func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
            let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
            let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0), weekday = parts.weekday ?? 1
            if from <= to { return weekdays.contains(weekday) && minute >= from && minute < to }
            // After midnight it is still the turn of the day before.
            return minute >= from ? weekdays.contains(weekday) : minute < to && weekdays.contains(weekday == 1 ? 7 : weekday - 1)
        }
    }

    var id = UUID()
    var name: String
    var symbol: String
    var widgets: [DashboardWidget]
    var hours: Hours?

    static let starters: [DashboardProfile] = [
        .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: String(localized: "Day to day"), symbol: "house.fill",
              widgets: [.clock, .weather, .music, .agenda, .launcher]),
        .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: String(localized: "Work"), symbol: "briefcase.fill",
              widgets: [.agenda, .tasks, .day, .timer, .windows]),
        .init(id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, name: String(localized: "Rest"), symbol: "leaf.fill",
              widgets: [.music, .health, .weather, .quote, .clock, .toggles])
    ]
}

extension Defaults.Keys {
    static let dashboardProfiles = Key<[DashboardProfile]>("dashboardProfiles", default: DashboardProfile.starters)
    static let dashboardProfile = Key<String>("dashboardProfile", default: "")
    /// Bundle identifiers; empty for the ones in the Dock.
    static let launcherApps = Key<[String]>("launcherApps", default: [])
}

@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published var isChoosing = false
    @Published var isEditing = false
    private var timer: Timer?
    private var lastScheduled: UUID?

    var profiles: [DashboardProfile] { Defaults[.dashboardProfiles] }
    var current: DashboardProfile { profiles.first { $0.id.uuidString == Defaults[.dashboardProfile] } ?? profiles.first ?? DashboardProfile.starters[0] }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { ProfileStore.shared.followSchedule() } }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        followSchedule()
    }

    /// Only the start of a period changes the profile, so one chosen by hand meanwhile stays.
    func followSchedule(now: Date = .now) {
        let due = profiles.first { $0.hours?.contains(now) ?? false }?.id
        guard due != lastScheduled else { return }
        lastScheduled = due
        if let due { choose(due) }
    }

    func choose(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        withAnimation(.smooth(duration: 0.35)) {
            Defaults[.dashboardProfile] = id.uuidString
            isChoosing = false
            objectWillChange.send()
        }
    }

    func change(_ change: (inout DashboardProfile) -> Void) {
        var profiles = profiles
        guard let index = profiles.firstIndex(where: { $0.id == current.id }) else { return }
        change(&profiles[index])
        withAnimation(.smooth(duration: 0.3)) { Defaults[.dashboardProfiles] = profiles; objectWillChange.send() }
    }
}

// MARK: - With a Focus of the Mac

struct ProfileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Profile"
    static let defaultQuery = ProfileQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ProfileQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProfileEntity] { try await suggestedEntities().filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [ProfileEntity] { Defaults[.dashboardProfiles].map { ProfileEntity(id: $0.id.uuidString, name: $0.name) } }
}

/// Listed by the Mac in the settings of each Focus.
struct ProfileFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Change the Notchito profile"
    static let description: IntentDescription? = "Shows a profile of the Start page while this Focus is on."

    @Parameter(title: "Profile") var profile: ProfileEntity?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(profile?.name ?? "Notchito")") }

    func perform() async throws -> some IntentResult {
        if let id = profile.flatMap({ UUID(uuidString: $0.id) }) { await ProfileStore.shared.choose(id) }
        return .result()
    }
}

// MARK: - The page

struct DashboardPage: View {
    @ObservedObject private var store = ProfileStore.shared
    @Default(.compactPages) private var compactPages

    private var isCompact: Bool { compactPages.contains(NotchViews.dashboard.rawValue) }

    /// Fills rows of four in order. What does not fit waits for a taller page.
    static func rows(_ widgets: [DashboardWidget], limit: Int) -> [[DashboardWidget]] {
        var rows: [[DashboardWidget]] = [], row: [DashboardWidget] = [], used = 0
        for widget in widgets {
            if used + widget.span > 4 {
                rows.append(row)
                row = []
                used = 0
            }
            row.append(widget)
            used += widget.span
        }
        if !row.isEmpty { rows.append(row) }
        return Array(rows.prefix(limit))
    }

    var body: some View {
        ZStack {
            Group {
                if store.isEditing { DashboardEditor() } else { widgets }
            }
            .blur(radius: store.isChoosing ? 16 : 0)
            .opacity(store.isChoosing ? 0.3 : 1)
            .allowsHitTesting(!store.isChoosing)
            if store.isChoosing { ProfileChooser().transition(.opacity.combined(with: .scale(scale: 0.94))) }
        }
        .onDisappear { store.isChoosing = false; store.isEditing = false }
    }

    private var widgets: some View {
        let rows = Self.rows(store.current.widgets, limit: isCompact ? 1 : 2)
        return VStack(spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GeometryReader { geometry in
                    // A row that is not full shares what is left.
                    let columns = CGFloat(max(1, row.reduce(0) { $0 + $1.span })), unit = (geometry.size.width - 8 * (columns - 1)) / columns
                    HStack(spacing: 8) {
                        ForEach(row) { widget in
                            DashboardTile(widget: widget)
                                .frame(width: max(0, unit * CGFloat(widget.span) + 8 * CGFloat(widget.span - 1)), height: geometry.size.height)
                        }
                    }
                }
            }
            if rows.isEmpty {
                PanelMessage(symbol: "square.dashed", title: "This profile is empty", action: ("Choose what to show", { store.isEditing = true }))
            }
        }
        .id(store.current.id)
        .transition(.blurReplace)
    }
}

private struct ProfileChooser: View {
    @ObservedObject private var store = ProfileStore.shared

    var body: some View {
        HStack(spacing: 16) {
            ForEach(store.profiles) { profile in
                let isCurrent = profile.id == store.current.id
                Button { store.choose(profile.id) } label: {
                    VStack(spacing: 9) {
                        Image(systemName: profile.symbol)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(isCurrent ? .black : .white)
                            .frame(width: 62, height: 62)
                            .background(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: .circle)
                            .shadow(color: .white.opacity(isCurrent ? 0.35 : 0), radius: 14)
                        Text(verbatim: profile.name).font(.panel(12, .semibold)).foregroundStyle(.white).lineLimit(1)
                    }
                    .frame(width: 90)
                    .contentShape(.rect)
                }
                .buttonStyle(IslandPressStyle())
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .onTapGesture { withAnimation(.smooth(duration: 0.3)) { store.isChoosing = false } }
    }
}

private struct DashboardEditor: View {
    @ObservedObject private var store = ProfileStore.shared

    var body: some View {
        let chosen = store.current.widgets
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                PanelCaption("On this profile, in order")
                Spacer()
                PillButton(title: "Done", symbol: "checkmark", isFilled: true) { withAnimation(.smooth) { store.isEditing = false } }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                        ForEach(Array(chosen.enumerated()), id: \.element) { index, widget in
                            HStack(spacing: 6) {
                                label(widget)
                                Spacer(minLength: 0)
                                RoundIconButton(symbol: "chevron.left", title: "Move earlier", diameter: 19) { store.change { $0.widgets.swapAt(index, index - 1) } }
                                    .disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                                RoundIconButton(symbol: "minus", title: "Remove", tint: PanelColor.warning, diameter: 19) { store.change { $0.widgets.remove(at: index) } }
                            }
                            .padding(.horizontal, 9).frame(height: 32).panelCard(cornerRadius: 10)
                        }
                    }
                    PanelCaption("Add")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 7) {
                        ForEach(DashboardWidget.allCases.filter { !chosen.contains($0) }) { widget in
                            Button { store.change { $0.widgets.append(widget) } } label: {
                                HStack { label(widget); Spacer(minLength: 0); Image(systemName: "plus").font(.panel(10, .bold)).opacity(0.5) }
                                    .padding(.horizontal, 9).frame(height: 28).panelCard(cornerRadius: 9, opacity: 0.04).contentShape(.rect)
                            }
                            .buttonStyle(IslandPressStyle())
                        }
                    }
                }
                .padding(.bottom, 14)
            }
            .scrollIndicators(.never)
        }
    }

    private func label(_ widget: DashboardWidget) -> some View {
        HStack(spacing: 6) {
            Image(systemName: widget.symbol).frame(width: 15).foregroundStyle(.white.opacity(0.7))
            Text(verbatim: widget.title).lineLimit(1)
        }
        .font(.panel(11, .medium))
    }
}

// MARK: - The widgets

private struct DashboardTile: View {
    let widget: DashboardWidget

    var body: some View {
        content
            .padding(widget == .music || widget == .launcher ? 10 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .panelCard(cornerRadius: 16, opacity: 0.065)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        switch widget {
        case .clock: ClockWidget()
        case .weather: WeatherWidget()
        case .music: MusicWidget()
        case .agenda: AgendaWidget()
        case .tasks: TasksWidget()
        case .day: DayWidget()
        case .timer: TimerWidget()
        case .health: HealthWidget()
        case .screenTime: ScreenTimeWidget()
        case .launcher: LauncherWidget()
        case .toggles: TogglesWidget()
        case .windows: WindowsWidget()
        case .calculator: CalculatorWidget()
        case .system: SystemWidget()
        case .quote: QuoteWidget()
        }
    }
}

/// A widget that leads to its page.
private struct WidgetLink<Content: View>: View {
    let page: NotchViews
    @ViewBuilder let content: Content

    var body: some View {
        Button { IslandController.shared.show(page) } label: {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(.rect)
        }
        .buttonStyle(IslandPressStyle())
    }
}

private struct WidgetPrompt: View {
    let symbol: String
    let text: LocalizedStringKey
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 19)).foregroundStyle(tint)
            Text(text).font(.panel(11, .medium)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ClockWidget: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 2) {
                Text(context.date, format: .dateTime.hour().minute()).font(.reading(31, .bold)).minimumScaleFactor(0.7).lineLimit(1)
                Text(context.date, format: .dateTime.weekday(.wide)).font(.panel(12, .semibold)).foregroundStyle(PanelColor.focus)
                Text(context.date, format: .dateTime.day().month(.wide)).font(.panel(11)).foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
            }
        }
    }
}

private struct WeatherWidget: View {
    @ObservedObject private var store = WeatherStore.shared

    var body: some View {
        WidgetLink(page: .weather) {
            if let forecast = store.forecast {
                VStack(alignment: .leading, spacing: 1) {
                    SkySymbol(sky: forecast.sky, isDay: forecast.isDay).font(.system(size: 21)).frame(height: 25)
                    Text(verbatim: WeatherStore.degrees(forecast.temperature)).font(.reading(27, .bold))
                    Text(verbatim: forecast.sky.title).font(.panel(11, .semibold)).lineLimit(1)
                    Text(verbatim: store.placeName).font(.panel(10.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
            } else {
                WidgetPrompt(symbol: "cloud.sun.fill", text: "Set up the weather", tint: PanelColor.water)
            }
        }
        .onAppear(perform: store.refreshIfOld)
    }
}

private struct MusicWidget: View {
    @ObservedObject private var music = MusicManager.shared

    var body: some View {
        HStack(spacing: 12) {
            Button { IslandController.shared.show(.home) } label: {
                Image(nsImage: music.albumArt).resizable().aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(IslandPressStyle())
            .frame(maxWidth: 104)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: music.songTitle).font(.panel(13, .bold)).lineLimit(2)
                Text(verbatim: music.artistName).font(.panel(11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                Spacer(minLength: 4)
                if music.songDuration > 0 {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        MeterBar(value: music.estimatedPlaybackPosition(at: context.date) / music.songDuration, color: Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.6), height: 3)
                    }
                }
                HStack(spacing: 8) {
                    RoundIconButton(symbol: "backward.fill", title: "Previous", diameter: 25) { music.previousTrack() }
                    RoundIconButton(symbol: music.isPlaying ? "pause.fill" : "play.fill", title: "Play or pause", isOn: true, diameter: 29) { music.togglePlay() }
                    RoundIconButton(symbol: "forward.fill", title: "Next", diameter: 25) { music.nextTrack() }
                }
                .padding(.top, 5)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct AgendaWidget: View {
    @ObservedObject private var store = AgendaStore.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        if store.eventAccess != .granted {
            WidgetLink(page: .calendar) { WidgetPrompt(symbol: "calendar", text: "Show your calendar here", tint: PanelColor.event) }
        } else {
            TimelineView(.everyMinute) { context in
                let next = store.events(on: context.date).filter { !$0.isAllDay && $0.end > context.date }.prefix(3)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        PanelCaption("Next events")
                        Spacer()
                        if let meeting = next.first?.meeting { PillButton(title: "Join", symbol: "video.fill", tint: PanelColor.event) { openURL(meeting) } }
                    }
                    .frame(height: 16)
                    WidgetLink(page: .calendar) {
                        VStack(alignment: .leading, spacing: 7) {
                            if next.isEmpty { Text("Nothing else today").font(.panel(12.5, .semibold)).foregroundStyle(.white.opacity(0.6)) }
                            ForEach(next) { event in
                                HStack(spacing: 8) {
                                    Capsule().fill(event.color).frame(width: 3, height: 24)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(verbatim: event.title).font(.panel(12, .semibold))
                                        Text(verbatim: "\(PanelTime.hour(event.start)) – \(PanelTime.hour(event.end))").font(.reading(10, .medium)).foregroundStyle(.white.opacity(0.5))
                                    }
                                    .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct TasksWidget: View {
    @ObservedObject private var store = AgendaStore.shared

    var body: some View {
        if store.taskAccess != .granted {
            WidgetLink(page: .tasks) { WidgetPrompt(symbol: "checklist", text: "Show your reminders here", tint: PanelColor.move) }
        } else {
            let tasks = TasksPageModel.shared.tasks(.today)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    PanelCaption("For today")
                    Spacer()
                    RoundIconButton(symbol: "plus", title: "New task", diameter: 18) { TasksPageModel.shared.isAdding = true; IslandController.shared.show(.tasks) }
                }
                .frame(height: 16)
                if tasks.isEmpty { Text("All done for today").font(.panel(12.5, .semibold)).foregroundStyle(.white.opacity(0.6)) }
                ForEach(tasks.prefix(3)) { task in
                    HStack(spacing: 8) {
                        TaskCheck(task: task, diameter: 16)
                        Text(verbatim: task.title).font(.panel(12, .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if task.hasTime, let due = task.due { Text(verbatim: PanelTime.hour(due)).font(.reading(10, .medium)).foregroundStyle(task.isOverdue() ? PanelColor.warning : .white.opacity(0.5)) }
                    }
                    .frame(height: 21)
                }
            }
        }
    }
}

private struct DayWidget: View {
    @ObservedObject private var store = AgendaStore.shared
    @Default(.dayStartHour) private var startHour
    @Default(.dayEndHour) private var endHour

    var body: some View {
        TimelineView(.everyMinute) { context in
            let calendar = Calendar.current, day = calendar.startOfDay(for: context.date)
            let start = day.addingTimeInterval(Double(startHour) * 3600), length = Double(max(1, endHour - startHour)) * 3600
            let passed = min(1, max(0, context.date.timeIntervalSince(start) / length))
            let left = max(0, start.addingTimeInterval(length).timeIntervalSince(max(context.date, start)))
            WidgetLink(page: .calendar) {
                VStack(alignment: .leading, spacing: 5) {
                    PanelCaption("What is left of the day")
                    Text(verbatim: PanelTime.short(left)).font(.reading(25, .bold))
                    Spacer(minLength: 0)
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.1)).frame(height: 8)
                            Capsule().fill(.white.opacity(0.32)).frame(width: max(8, width * passed), height: 8)
                            ForEach(store.events(on: day).filter { !$0.isAllDay }) { event in
                                let from = min(1, max(0, event.start.timeIntervalSince(start) / length)), to = min(1, max(0, event.end.timeIntervalSince(start) / length))
                                if to > from { Capsule().fill(event.color).frame(width: max(5, width * (to - from)), height: 8).offset(x: width * from) }
                            }
                            Circle().fill(.white).frame(width: 13, height: 13).shadow(color: .white.opacity(0.6), radius: 5).offset(x: (width - 13) * passed)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 15)
                    HStack { Text(verbatim: "\(startHour) h"); Spacer(); Text(verbatim: "\(endHour) h") }.font(.reading(9.5, .medium)).foregroundStyle(.white.opacity(0.45))
                }
            }
        }
    }
}

private struct TimerWidget: View {
    @ObservedObject private var pomodoro = PomodoroTimer.shared
    @ObservedObject private var sleep = SleepTimer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelCaption("Timer")
            if let clock = pomodoro.clock {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: PanelTime.clock(clock.remaining(at: context.date))).font(.reading(27, .bold)).foregroundStyle(clock.phase == .focus ? PanelColor.focus : PanelColor.move)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    RoundIconButton(symbol: clock.isPaused ? "play.fill" : "pause.fill", title: "Play or pause", action: pomodoro.togglePause)
                    RoundIconButton(symbol: "stop.fill", title: "Stop", action: pomodoro.stop)
                }
            } else {
                Text(verbatim: "\(Defaults[.pomodoroFocusMinutes]) min").font(.reading(25, .bold))
                Spacer(minLength: 0)
                PillButton(title: "Focus", symbol: "play.fill", tint: PanelColor.focus, isFilled: true) {
                    pomodoro.start(focusMinutes: Defaults[.pomodoroFocusMinutes], breakMinutes: Defaults[.pomodoroBreakMinutes])
                }
            }
        }
    }
}

private struct HealthWidget: View {
    @ObservedObject private var store = WellbeingStore.shared
    @Default(.wellbeing) private var isOn

    var body: some View {
        WidgetLink(page: .health) {
            if isOn {
                HealthRings(rings: store.rings, lineWidth: 8).aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                WidgetPrompt(symbol: "heart.fill", text: "Breaks, water and breathing", tint: PanelColor.warning)
            }
        }
    }
}

private struct ScreenTimeWidget: View {
    @ObservedObject private var store = ScreenTimeStore.shared
    @Default(.screenTime) private var isOn

    var body: some View {
        WidgetLink(page: .screenTime) {
            if isOn {
                UsageDonut(parts: store.byCategory, total: store.today.total, lineWidth: 11).aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                WidgetPrompt(symbol: "hourglass", text: "See where your time goes", tint: PanelColor.mindful)
            }
        }
    }
}

/// Icons fanned out like cards. The one under the pointer comes forward.
private struct LauncherWidget: View {
    @Default(.launcherApps) private var chosen
    @State private var hovered: String?

    static func dockApps() -> [String] {
        let tiles = UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        return tiles.compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String }
    }

    var body: some View {
        let apps = Array((chosen.isEmpty ? Self.dockApps() : chosen).prefix(7)), middle = Double(apps.count - 1) / 2
        GeometryReader { geometry in
            let side = min(52, geometry.size.height * 0.5), step = min(side * 0.92, (geometry.size.width - side) / CGFloat(max(1, apps.count - 1)))
            ZStack {
                ForEach(Array(apps.enumerated()), id: \.element) { index, app in
                    let place = Double(index) - middle, isHovered = hovered == app
                    Button { open(app) } label: { Image(nsImage: AppIconCache.icon(app)).resizable().frame(width: side, height: side) }
                        .buttonStyle(IslandPressStyle())
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                        .rotationEffect(.degrees(isHovered ? 0 : place * 5))
                        .scaleEffect(isHovered ? 1.22 : 1)
                        .offset(x: place * step, y: place * place * 2.4 - (isHovered ? 10 : 0))
                        .zIndex(isHovered ? 10 : Double(index))
                        .onHover { inside in hovered = inside ? app : hovered == app ? nil : hovered }
                        .accessibilityLabel(Text(verbatim: ScreenTimeStore.shared.name(of: app)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if let hovered { Text(verbatim: ScreenTimeStore.shared.name(of: hovered)).font(.panel(10.5, .semibold)).foregroundStyle(.white.opacity(0.75)).transition(.opacity) }
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.25), value: hovered)
    }

    private func open(_ id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        IslandController.shared.close()
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}

private struct TogglesWidget: View {
    @ObservedObject private var keepAwake = KeepAwake.shared
    @ObservedObject private var microphone = MicrophoneMute.shared
    @ObservedObject private var sleep = SleepTimer.shared

    var body: some View {
        let isAwake = keepAwake.session != nil || Toolkit.isKeepingAwake, isMuted = microphone.state != .live || Toolkit.isMicrophoneMuted
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
            RoundIconButton(symbol: "cup.and.saucer.fill", title: "Keep awake", isOn: isAwake, tint: isAwake ? .yellow : .white, diameter: 44) { IslandAction.keepAwake.perform() }
            RoundIconButton(symbol: isMuted ? "mic.slash.fill" : "mic.fill", title: "Mute the microphone", isOn: isMuted, tint: isMuted ? PanelColor.warning : .white, diameter: 44) { IslandAction.muteMicrophone.perform() }
            RoundIconButton(symbol: "eyedropper", title: "Pick a color", diameter: 44) { IslandAction.pickColor.perform() }
            Menu {
                SleepTimerMenu()
            } label: {
                Image(systemName: "moon.zzz.fill").font(.system(size: 19, weight: .semibold)).foregroundStyle(sleep.endsAt == nil ? .white : .black)
                    .frame(width: 44, height: 44).background(sleep.endsAt == nil ? AnyShapeStyle(.white.opacity(0.1)) : AnyShapeStyle(PanelColor.mindful), in: .circle)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("Put the Mac to sleep later").accessibilityLabel("Put the Mac to sleep later")
        }
        .frame(maxHeight: .infinity)
    }
}

private struct WindowsWidget: View {
    private static let layouts: [(name: String, title: LocalizedStringKey, area: CGRect)] = SnapTile.all.map { ($0.action, $0.title, $0.area) }

    var body: some View {
        if Toolkit.canMoveWindows {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                ForEach(Self.layouts.prefix(9), id: \.name) { layout in
                    Button { Toolkit.moveFrontWindow(layout.name) } label: { SnapShape(area: layout.area, isLit: false).frame(height: 25) }
                        .buttonStyle(IslandPressStyle()).help(layout.title).accessibilityLabel(layout.title)
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            Button { Toolkit.askToMoveWindows() } label: { WidgetPrompt(symbol: "rectangle.split.2x1", text: "Allow Accessibility to arrange windows", tint: PanelColor.event) }.buttonStyle(IslandPressStyle())
        }
    }
}

private struct CalculatorWidget: View {
    @State private var text = ""
    @State private var wasCopied = false

    var body: some View {
        let result = Calculator.result(of: text)
        VStack(alignment: .leading, spacing: 5) {
            PanelCaption(wasCopied ? "Copied" : "Calculator")
            TextField("12,5 × 4", text: $text).textFieldStyle(.plain).font(.reading(14, .medium)).onSubmit(copy)
            FadingDivider(axis: .horizontal)
            Text(verbatim: result.map { Calculator.format($0) } ?? "0").font(.reading(24, .bold)).foregroundStyle(result == nil ? .white.opacity(0.25) : .white)
                .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
            Text("Return copies").font(.panel(10)).foregroundStyle(.white.opacity(0.4))
        }
    }

    private func copy() {
        guard let result = Calculator.result(of: text) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Calculator.format(result), forType: .string)
        wasCopied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); wasCopied = false }
    }
}

private struct SystemWidget: View {
    @State private var cpu = 0.0
    @State private var memory = 0.0

    var body: some View {
        WidgetLink(page: .system) {
            VStack(alignment: .leading, spacing: 10) {
                reading("CPU", cpu, PanelColor.event)
                reading("Memory", memory, PanelColor.mindful)
            }
            .frame(maxHeight: .infinity)
        }
        .task {
            var last = CPUTicks.read(), wait = Duration.milliseconds(500)
            while !Task.isCancelled {
                memory = MemoryUsage.read()?.fraction ?? 0
                try? await Task.sleep(for: wait)
                wait = .seconds(3)
                let now = CPUTicks.read()
                if let last, let now { cpu = now.usage(since: last) ?? cpu }
                last = now
            }
        }
    }

    private func reading(_ title: LocalizedStringKey, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { PanelCaption(title); Spacer(); Text(value, format: .percent.precision(.fractionLength(0))).font(.reading(13, .bold)) }
            MeterBar(value: value, color: color, height: 5)
        }
    }
}

private struct QuoteWidget: View {
    /// Popular sayings, which belong to nobody.
    private static let sayings: [LocalizedStringKey] = [
        "Slow and steady wins the race.", "Well begun is half done.", "Little by little, the bird builds its nest.", "After the storm comes the calm.",
        "Where there is a will, there is a way.", "Practice makes perfect.", "A fault confessed is half redressed.", "Water dripping day by day wears the hardest rock away.",
        "Many hands make light work.", "Better late than never."
    ]

    var body: some View {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: "quote.opening").font(.system(size: 15, weight: .bold)).foregroundStyle(PanelColor.focus)
            Text(Self.sayings[day % Self.sayings.count]).font(.system(size: 14, weight: .medium, design: .serif)).minimumScaleFactor(0.75)
        }
    }
}
