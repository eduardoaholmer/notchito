//
//  CalendarPage.swift
//  boringNotch
//
//  The month and its events, and the day drawn as a line.
//

import Defaults
import SwiftUI

@MainActor
final class CalendarPageModel: ObservableObject {
    static let shared = CalendarPageModel()

    enum Mode: String { case month, day }

    @Published var mode = Mode.month
    @Published var day = Calendar.current.startOfDay(for: .now)
    /// The first day of the month on show.
    @Published private(set) var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @Published var isSearching = false
    @Published var query = ""

    func select(_ date: Date) {
        withAnimation(.smooth(duration: 0.25)) {
            day = Calendar.current.startOfDay(for: date)
            setMonth(date)
        }
    }

    func moveMonth(by count: Int) {
        guard let date = Calendar.current.date(byAdding: .month, value: count, to: month) else { return }
        withAnimation(.smooth(duration: 0.25)) { setMonth(date) }
    }

    func moveDay(by count: Int) {
        guard let date = Calendar.current.date(byAdding: .day, value: count, to: day) else { return }
        select(date)
    }

    private func setMonth(_ date: Date) {
        guard let start = Calendar.current.dateInterval(of: .month, for: date)?.start, start != month else { return }
        month = start
        AgendaStore.shared.show(month: start)
    }

    /// Search looks at what is loaded: the month on show and the days around it.
    var found: [AgendaEvent] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return [] }
        return AgendaStore.shared.events.filter { event in
            [event.title, event.place, event.notes, event.calendar].contains { $0.localizedStandardContains(words) }
        }
    }
}

struct CalendarPage: View {
    @ObservedObject private var store = AgendaStore.shared
    @ObservedObject private var model = CalendarPageModel.shared
    @Default(.compactPages) private var compactPages
    @Environment(\.isPanelWindow) private var isWindow

    var body: some View {
        if store.eventAccess != .granted {
            PanelMessage(symbol: "calendar", title: "See your day here",
                         detail: "Notchito reads the calendars of this Mac. Nothing leaves it.", tint: PanelColor.event,
                         action: (store.eventAccess == .denied ? "Open System Settings" : "Allow", { store.ask(for: .event) }))
        } else {
            VStack(spacing: 8) {
                if model.isSearching { searchField }
                if model.isSearching, !model.query.isEmpty {
                    EventList(events: model.found, day: nil)
                } else if model.mode == .day {
                    DayTimeline(day: model.day)
                } else {
                    HStack(spacing: 14) {
                        if (compactPages.contains(NotchViews.calendar.rawValue) && !isWindow) {
                            WeekStrip().frame(width: 300)
                        } else {
                            MonthGrid().frame(width: 292)
                        }
                        FadingDivider()
                        EventList(events: store.events(on: model.day), day: model.day)
                    }
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
            TextField("Title, place, notes or calendar", text: $model.query).textFieldStyle(.plain)
        }
        .font(.panel(12))
        .padding(.horizontal, 11)
        .frame(height: 27)
        .background(.white.opacity(0.09), in: .capsule)
    }
}

/// The days of a month as the person's calendar lays them out.
enum MonthLayout {
    static func days(of month: Date, calendar: Calendar = .current) -> [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let blank = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: blank) + days
    }

    static func weekdays(calendar: Calendar = .current) -> [String] {
        let names = calendar.shortStandaloneWeekdaySymbols
        return (0..<7).map { names[($0 + calendar.firstWeekday - 1) % 7].replacingOccurrences(of: ".", with: "") }
    }
}

private struct MonthGrid: View {
    @ObservedObject private var store = AgendaStore.shared
    @ObservedObject private var model = CalendarPageModel.shared
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        let days = MonthLayout.days(of: model.month)
        VStack(spacing: 5) {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(Array(MonthLayout.weekdays().enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name.uppercased()).font(.panel(8.5, .semibold)).foregroundStyle(.white.opacity(0.4))
                }
            }
            LazyVGrid(columns: columns, spacing: days.count > 35 ? 0 : 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day { DayCell(day: day, colors: colors(on: day)) } else { Color.clear.frame(height: 32) }
                }
            }
            .id(model.month)
            .transition(.blurReplace)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .panGesture(direction: .left) { distance, phase in if phase == .ended, distance > 40 { model.moveMonth(by: 1) } }
        .panGesture(direction: .right) { distance, phase in if phase == .ended, distance > 40 { model.moveMonth(by: -1) } }
    }

    private func colors(on day: Date) -> [Color] {
        var colors: [Color] = []
        for event in store.events(on: day) where !colors.contains(event.color) && colors.count < 3 { colors.append(event.color) }
        return colors
    }
}

private struct DayCell: View {
    let day: Date
    let colors: [Color]
    @ObservedObject private var model = CalendarPageModel.shared
    @State private var isHovering = false

    var body: some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: model.day)
        let isToday = Calendar.current.isDateInToday(day)
        Button { model.select(day) } label: {
            VStack(spacing: 1) {
                Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                    .font(.reading(13, isToday || isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? .black : isToday ? PanelColor.event : .white.opacity(0.9))
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(isSelected ? 0.95 : isHovering ? 0.14 : 0), in: .circle)
                HStack(spacing: 2) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, color in Circle().fill(color).frame(width: 4, height: 4) }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .contentShape(.rect)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Seven days around the chosen one, which is the largest.
private struct WeekStrip: View {
    @ObservedObject private var store = AgendaStore.shared
    @ObservedObject private var model = CalendarPageModel.shared

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.day, format: .dateTime.month(.abbreviated)).font(.panel(24, .bold)).textCase(.none)
                Text(model.day, format: .dateTime.year()).font(.reading(12, .medium)).foregroundStyle(.white.opacity(0.5))
            }
            .fixedSize()
            HStack(spacing: 0) {
                ForEach(-3..<4, id: \.self) { offset in
                    if let day = Calendar.current.date(byAdding: .day, value: offset, to: model.day) { cell(day, isSelected: offset == 0) }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .panGesture(direction: .left) { distance, phase in if phase == .ended, distance > 30 { model.moveDay(by: 1) } }
        .panGesture(direction: .right) { distance, phase in if phase == .ended, distance > 30 { model.moveDay(by: -1) } }
    }

    private func cell(_ day: Date, isSelected: Bool) -> some View {
        Button { model.select(day) } label: {
            VStack(spacing: 3) {
                Text(day, format: .dateTime.weekday(.abbreviated)).font(.panel(9, .semibold)).textCase(.uppercase)
                    .foregroundStyle(isSelected ? PanelColor.event : .white.opacity(0.45))
                Text(day, format: .dateTime.day()).font(.reading(isSelected ? 25 : 16, isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? PanelColor.event : .white.opacity(0.85))
                    .frame(height: 28)
                Circle().fill(store.events(on: day).first?.color ?? .clear).frame(width: 4, height: 4)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(IslandPressStyle())
    }
}

/// The events of one day, or the ones a search found.
struct EventList: View {
    let events: [AgendaEvent]
    /// Nil when they come from several days.
    let day: Date?

    var body: some View {
        if events.isEmpty {
            PanelMessage(symbol: day == nil ? "magnifyingglass" : "sun.max", title: day == nil ? "Nothing found" : "Nothing on this day",
                         tint: .white.opacity(0.6))
        } else {
            ScrollView {
                LazyVStack(spacing: 3) { ForEach(events) { EventRow(event: $0, showsDay: day == nil) } }
                    .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
            .fadingEdges()
        }
    }
}

struct EventRow: View {
    let event: AgendaEvent
    var showsDay = false
    @Environment(\.openURL) private var openURL
    @State private var isHovering = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let isOver = event.end < context.date
            let isNow = event.start <= context.date && !isOver && !event.isAllDay
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 1) {
                    if event.isAllDay {
                        Text("all day").font(.panel(10.5, .semibold)).foregroundStyle(event.color)
                    } else {
                        Text(verbatim: PanelTime.hour(event.start)).font(.reading(11.5)).foregroundStyle(event.color)
                        Text(verbatim: PanelTime.hour(event.end)).font(.reading(10.5, .medium)).foregroundStyle(.white.opacity(0.45))
                    }
                }
                .frame(width: 48, alignment: .trailing)
                Capsule().fill(event.color).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: event.title).font(.panel(12.5, .semibold)).foregroundStyle(.white)
                    if showsDay {
                        Text(event.start, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated)).font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
                    } else if !event.place.isEmpty, event.meeting?.absoluteString != event.place {
                        Label { Text(verbatim: event.place.replacingOccurrences(of: "\n", with: ", ")) } icon: { Image(systemName: "mappin") }
                            .labelStyle(.titleAndIcon)
                            .font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
                    } else {
                        Text(verbatim: event.calendar).font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if isNow { Text("now").font(.panel(9.5, .bold)).foregroundStyle(event.color) }
                if let meeting = event.meeting, !isOver {
                    PillButton(title: "Join", symbol: "video.fill", tint: PanelColor.event) { openURL(meeting) }
                }
            }
            .padding(.vertical, 5)
            .padding(.trailing, 6)
            .background(.white.opacity(isHovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(isOver ? 0.5 : 1)
        }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The day as a line

/// Events and tasks with an hour, in the order they happen.
struct DayStep: Identifiable, Equatable {
    enum Kind: Equatable { case event(AgendaEvent), task(TaskItem) }
    let id: String
    let kind: Kind
    let start: Date
    let end: Date
    var overlapsPrevious = false

    /// The gap before this one, when there is time to breathe.
    var gap: TimeInterval = 0

    static func steps(events: [AgendaEvent], tasks: [TaskItem]) -> [DayStep] {
        var steps = events.filter { !$0.isAllDay }.map { DayStep(id: "e" + $0.id, kind: .event($0), start: $0.start, end: $0.end) }
        steps += tasks.filter(\.hasTime).compactMap { task in
            task.due.map { DayStep(id: "t" + task.id, kind: .task(task), start: $0, end: $0.addingTimeInterval(15 * 60)) }
        }
        steps.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        var latest: Date?
        for index in steps.indices {
            if let latest {
                steps[index].overlapsPrevious = steps[index].start < latest
                steps[index].gap = max(0, steps[index].start.timeIntervalSince(latest))
            }
            latest = max(latest ?? .distantPast, steps[index].end)
        }
        return steps
    }
}

private struct DayTimeline: View {
    let day: Date
    @ObservedObject private var store = AgendaStore.shared
    @Default(.dayStartHour) private var startHour
    @Default(.dayEndHour) private var endHour

    var body: some View {
        let events = store.events(on: day), tasks = store.tasks(on: day)
        let steps = DayStep.steps(events: events, tasks: tasks)
        HStack(spacing: 14) {
            summary(events: events, tasks: tasks, steps: steps).frame(width: 178)
            FadingDivider()
            if steps.isEmpty {
                PanelMessage(symbol: "sun.max", title: "Nothing on this day", tint: .white.opacity(0.6))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) { ForEach(steps) { DayStepRow(step: $0).id($0.id) } }.padding(.vertical, 8)
                    }
                    .scrollIndicators(.never)
                    .fadingEdges()
                    .onAppear {
                        if let next = steps.first(where: { $0.end > .now }) { proxy.scrollTo(next.id, anchor: .top) }
                    }
                }
            }
        }
    }

    private func summary(events: [AgendaEvent], tasks: [TaskItem], steps: [DayStep]) -> some View {
        let done = events.filter { $0.end < .now }.count + tasks.filter(\.isDone).count
        let total = events.count + tasks.count
        return VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(day, format: .dateTime.weekday(.wide)).font(.panel(15, .bold)).textCase(.none)
                Text(day, format: .dateTime.day().month(.wide)).font(.panel(11)).foregroundStyle(.white.opacity(0.5))
            }
            if Calendar.current.isDateInToday(day) { DayMeter(startHour: startHour, endHour: endHour) }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("\(done) of \(total) done")
                    Spacer()
                    Text(total == 0 ? 0 : Double(done) / Double(total), format: .percent.precision(.fractionLength(0)))
                }
                .font(.reading(10.5, .medium)).foregroundStyle(.white.opacity(0.6))
                MeterBar(value: total == 0 ? 0 : Double(done) / Double(total))
            }
            count("calendar", "Events", events.count)
            count("checklist", "Tasks", tasks.count)
            if let free = longestGap(steps) { count("cup.and.saucer", "Longest gap", text: PanelTime.short(free)) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func longestGap(_ steps: [DayStep]) -> TimeInterval? { steps.map(\.gap).max().flatMap { $0 >= 900 ? $0 : nil } }

    private func count(_ symbol: String, _ title: LocalizedStringKey, _ value: Int) -> some View { count(symbol, title, text: "\(value)") }

    private func count(_ symbol: String, _ title: LocalizedStringKey, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).frame(width: 15).foregroundStyle(.white.opacity(0.5))
            Text(title)
            Spacer()
            Text(verbatim: text).font(.reading(11)).foregroundStyle(.white.opacity(0.6))
        }
        .font(.panel(11.5, .medium))
    }
}

/// How much of the person's day is left.
struct DayMeter: View {
    let startHour: Int
    let endHour: Int

    static func reading(at now: Date, startHour: Int, endHour: Int) -> (left: TimeInterval, fraction: Double) {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .hour, value: startHour, to: today) ?? today
        let end = calendar.date(byAdding: .hour, value: max(endHour, startHour + 1), to: today) ?? now
        let fraction = now.timeIntervalSince(start) / max(1, end.timeIntervalSince(start))
        return (max(0, end.timeIntervalSince(max(now, start))), min(1, max(0, fraction)))
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let reading = Self.reading(at: context.date, startHour: startHour, endHour: endHour)
            VStack(alignment: .leading, spacing: 5) {
                if reading.left > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: PanelTime.short(reading.left)).font(.reading(17, .bold))
                        Text("left today").font(.panel(11)).foregroundStyle(.white.opacity(0.5))
                    }
                } else {
                    Text("Day is over").font(.panel(14, .semibold))
                }
                MeterBar(value: reading.fraction, color: PanelColor.focus, height: 5)
            }
        }
    }
}

private struct DayStepRow: View {
    let step: DayStep
    @ObservedObject private var store = AgendaStore.shared
    @Environment(\.openURL) private var openURL

    private var color: Color {
        switch step.kind { case .event(let event): event.color; case .task(let task): task.color }
    }

    /// Longer things take more room, up to a point.
    private var height: CGFloat { min(74, 40 + step.end.timeIntervalSince(step.start) / 60 * 0.32) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if step.gap >= 900 {
                HStack(spacing: 11) {
                    Color.clear.frame(width: 44, height: 1)
                    VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(.white.opacity(0.22)).frame(width: 2, height: 4) } }
                        .frame(width: 26)
                    Text("\(PanelTime.short(step.gap)) free").font(.panel(10)).foregroundStyle(.white.opacity(0.38))
                }
                .frame(height: 24)
            }
            HStack(alignment: .top, spacing: 11) {
                VStack(alignment: .trailing) {
                    Text(verbatim: PanelTime.hour(step.start)).foregroundStyle(.white.opacity(0.75))
                    Spacer(minLength: 0)
                    if case .event = step.kind { Text(verbatim: PanelTime.hour(step.end)).foregroundStyle(.white.opacity(0.4)) }
                }
                .font(.reading(10.5, .medium))
                .frame(width: 44, alignment: .trailing)
                Capsule()
                    .fill(LinearGradient(colors: [color, color.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 26)
                    .overlay { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }
                content
            }
            .frame(height: height)
            .padding(.vertical, 2)
        }
        .opacity(step.end < .now ? 0.5 : 1)
    }

    private var symbol: String {
        switch step.kind {
        case .event(let event): return event.meeting == nil ? "calendar" : "video.fill"
        case .task: return "checklist"
        }
    }

    @ViewBuilder private var content: some View {
        switch step.kind {
        case .event(let event):
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: event.title).font(.panel(12.5, .semibold))
                    HStack(spacing: 5) {
                        Text(verbatim: PanelTime.short(event.end.timeIntervalSince(event.start)))
                        if step.overlapsPrevious { Text("· overlaps the one before").foregroundStyle(PanelColor.focus) }
                    }
                    .font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if let meeting = event.meeting, event.end > .now {
                    PillButton(title: "Join", symbol: "video.fill", tint: PanelColor.event) { openURL(meeting) }
                }
            }
            .padding(.top, 3)
        case .task(let task):
            HStack {
                Text(verbatim: task.title).font(.panel(12.5, .semibold)).strikethrough(task.isDone).lineLimit(2)
                Spacer(minLength: 4)
                TaskCheck(task: task)
            }
            .padding(.top, 3)
        }
    }
}
