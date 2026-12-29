//
//  AgendaStore.swift
//  boringNotch
//
//  The Mac's calendars and reminders, for the calendar and tasks pages. Nothing is asked for until the person asks.
//

import AppKit
import Combine
import Defaults
@preconcurrency import EventKit
import SwiftUI

struct AgendaEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let place: String
    let notes: String
    let calendar: String
    let color: Color
    let meeting: URL?

    func overlaps(_ day: DateInterval) -> Bool { start < day.end && (end > day.start || start >= day.start) }
}

struct TaskItem: Identifiable, Equatable, Sendable {
    let id: String
    var title: String
    var notes: String
    var due: Date?
    var hasTime: Bool
    var isDone: Bool
    var doneAt: Date?
    var isImportant: Bool
    var listID: String
    var list: String
    var color: Color

    /// A day without an hour is only over when the day is.
    func isOverdue(at now: Date = .now) -> Bool {
        guard !isDone, let due else { return false }
        return hasTime ? due < now : Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: now)
    }
}

struct TaskList: Identifiable, Hashable { let id: String; let title: String }

/// A task that was deleted here, kept so it can come back.
struct DeletedTask: Codable, Identifiable, Equatable {
    var id = UUID()
    let title: String
    let notes: String
    let due: Date?
    let hasTime: Bool
    let isImportant: Bool
    let listID: String
    let deletedAt: Date
}

@MainActor
final class AgendaStore: ObservableObject {
    static let shared = AgendaStore()

    enum Access { case unknown, granted, denied }

    @Published private(set) var eventAccess = Access.unknown
    @Published private(set) var taskAccess = Access.unknown
    @Published private(set) var events: [AgendaEvent] = []
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var lists: [TaskList] = []
    @Published private(set) var trash: [DeletedTask] = []

    private var store = EKEventStore()
    private var loaded = DateInterval(start: .now, duration: 0)
    private var reloadTask: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private static let trashDays = 30.0

    private init() {
        readAccess()
        NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &subscriptions)
        Defaults.publisher(.calendarSelectionState, options: []).sink { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }.store(in: &subscriptions)
        trash = PanelFile.read([DeletedTask].self, from: "deleted-tasks")?
            .filter { $0.deletedAt.timeIntervalSinceNow > -Self.trashDays * 86_400 } ?? []
        show(month: .now)
    }

    // MARK: - Access

    private func readAccess() {
        func access(_ type: EKEntityType) -> Access {
            switch EKEventStore.authorizationStatus(for: type) {
            case .fullAccess: return .granted
            case .notDetermined: return .unknown
            default: return .denied
            }
        }
        eventAccess = access(.event)
        taskAccess = access(.reminder)
    }

    func ask(for type: EKEntityType) {
        let access = type == .event ? eventAccess : taskAccess
        guard access != .denied else {
            let pane = type == .event ? "Privacy_Calendars" : "Privacy_Reminders"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
            return
        }
        Task {
            _ = type == .event ? try? await store.requestFullAccessToEvents() : try? await store.requestFullAccessToReminders()
            // The store made before the answer goes on returning nothing.
            store = EKEventStore()
            readAccess()
            reload()
            await CalendarManager.shared.reloadCalendarAndReminderLists()
        }
    }

    // MARK: - Reading

    /// Makes sure the month around this day is loaded, with the week before and after it.
    func show(month date: Date) {
        guard let month = Calendar.current.dateInterval(of: .month, for: date) else { return }
        let wanted = DateInterval(start: month.start.addingTimeInterval(-8 * 86_400), end: month.end.addingTimeInterval(8 * 86_400))
        if loaded.duration > 0, loaded.start <= wanted.start, loaded.end >= wanted.end { return }
        // Today stays loaded, since other places read it.
        let today = Calendar.current.startOfDay(for: .now)
        loaded = DateInterval(start: min(wanted.start, today), end: max(wanted.end, today.addingTimeInterval(8 * 86_400)))
        reload()
    }

    func reload() {
        reloadTask?.cancel()
        let store = store, range = loaded
        let chosen: Set<String>? = if case .selected(let ids) = Defaults[.calendarSelectionState], !ids.isEmpty { ids } else { nil }
        let wantsEvents = eventAccess == .granted, wantsTasks = taskAccess == .granted
        reloadTask = Task {
            async let events = wantsEvents ? Self.events(in: store, range: range, chosen: chosen) : []
            async let tasks = wantsTasks ? Self.tasks(in: store, chosen: chosen) : []
            let result = await (events, tasks)
            guard !Task.isCancelled else { return }
            if self.events != result.0 { self.events = result.0 }
            if self.tasks != result.1 { self.tasks = result.1 }
            if wantsTasks {
                self.lists = store.calendars(for: .reminder).filter(\.allowsContentModifications)
                    .map { TaskList(id: $0.calendarIdentifier, title: $0.title) }
            }
            EventAlerts.shared.schedule()
        }
    }

    private nonisolated static func events(in store: EKEventStore, range: DateInterval, chosen: Set<String>?) async -> [AgendaEvent] {
        let calendars = store.calendars(for: .event).filter { chosen?.contains($0.calendarIdentifier) ?? true }
        guard !calendars.isEmpty else { return [] }
        let found = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: calendars))
        return found.compactMap { event in
            guard let start = event.startDate, let end = event.endDate,
                  event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
            let place = event.location ?? "", notes = event.notes ?? ""
            return AgendaEvent(
                id: "\(event.calendarItemIdentifier)-\(start.timeIntervalSinceReferenceDate)", title: event.title ?? "",
                start: start, end: end, isAllDay: event.isAllDay, place: place, notes: notes,
                calendar: event.calendar?.title ?? "", color: event.calendar.map { Color(nsColor: $0.color) } ?? PanelColor.event,
                meeting: MeetingLink.find(in: [event.url?.absoluteString ?? "", place, notes]))
        }
        .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    private nonisolated static func tasks(in store: EKEventStore, chosen: Set<String>?) async -> [TaskItem] {
        let calendars = store.calendars(for: .reminder).filter { chosen?.contains($0.calendarIdentifier) ?? true }
        guard !calendars.isEmpty else { return [] }
        let recent = Date.now.addingTimeInterval(-14 * 86_400)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: store.predicateForReminders(in: calendars)) { reminders in
                let items = (reminders ?? [])
                    .filter { !$0.isCompleted || ($0.completionDate ?? .distantPast) > recent }
                    .map { reminder in
                        TaskItem(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", notes: reminder.notes ?? "",
                                 due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                                 hasTime: reminder.dueDateComponents?.hour != nil,
                                 isDone: reminder.isCompleted, doneAt: reminder.completionDate,
                                 isImportant: (1...4).contains(reminder.priority),
                                 listID: reminder.calendar?.calendarIdentifier ?? "", list: reminder.calendar?.title ?? "",
                                 color: reminder.calendar.map { Color(nsColor: $0.color) } ?? PanelColor.event)
                    }
                continuation.resume(returning: items.sorted { left, right in
                    (left.due ?? .distantFuture, left.title) < (right.due ?? .distantFuture, right.title)
                })
            }
        }
    }

    // MARK: - What the pages ask

    func events(on day: Date) -> [AgendaEvent] {
        guard let interval = Calendar.current.dateInterval(of: .day, for: day) else { return [] }
        return events.filter { $0.overlaps(interval) && !($0.isAllDay && Defaults[.hideAllDayEvents]) }
    }

    func tasks(on day: Date) -> [TaskItem] {
        tasks.filter { $0.due.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false }
    }

    /// Today's next event, or the one under way.
    func nextEvent(after now: Date = .now) -> AgendaEvent? {
        events(on: now).first { !$0.isAllDay && $0.end > now }
    }

    var openTasks: [TaskItem] { tasks.filter { !$0.isDone } }

    // MARK: - Changing tasks

    private func reminder(_ id: String) -> EKReminder? { store.calendarItem(withIdentifier: id) as? EKReminder }

    private func save(_ reminder: EKReminder) {
        do { try store.save(reminder, commit: true) } catch { NSSound.beep() }
        reload()
    }

    func setDone(_ task: TaskItem, _ done: Bool) {
        guard let reminder = reminder(task.id) else { return }
        // Shown at once; the store takes a moment to answer.
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            withAnimation(.smooth) { tasks[index].isDone = done; tasks[index].doneAt = done ? .now : nil }
        }
        reminder.isCompleted = done
        save(reminder)
    }

    @discardableResult
    func add(title: String, due: Date? = nil, hasTime: Bool = false, notes: String = "", isImportant: Bool = false, listID: String? = nil) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, taskAccess == .granted else { return nil }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = listID.flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewReminders()
            ?? store.calendars(for: .reminder).first(where: \.allowsContentModifications)
        guard reminder.calendar != nil else { NSSound.beep(); return nil }
        fill(reminder, title: title, notes: notes, due: due, hasTime: hasTime, isImportant: isImportant)
        save(reminder)
        return reminder.calendarItemIdentifier
    }

    func update(_ task: TaskItem) {
        guard let reminder = reminder(task.id) else { return }
        fill(reminder, title: task.title, notes: task.notes, due: task.due, hasTime: task.hasTime, isImportant: task.isImportant)
        if reminder.calendar?.calendarIdentifier != task.listID, let list = store.calendar(withIdentifier: task.listID) { reminder.calendar = list }
        save(reminder)
    }

    private func fill(_ reminder: EKReminder, title: String, notes: String, due: Date?, hasTime: Bool, isImportant: Bool) {
        reminder.title = title
        reminder.notes = notes.isEmpty ? nil : notes
        if isImportant != (1...4).contains(reminder.priority) { reminder.priority = isImportant ? 1 : 0 }
        let old = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
        guard old != due || (reminder.dueDateComponents?.hour != nil) != hasTime else { return }
        // An alert of the old date would ring at the wrong time; the ones by place stay.
        reminder.alarms?.filter { $0.structuredLocation == nil }.forEach(reminder.removeAlarm)
        reminder.dueDateComponents = due.map {
            Calendar.current.dateComponents(hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: $0)
        }
        if let due, hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due)) }
    }

    func delete(_ task: TaskItem) {
        guard let reminder = reminder(task.id) else { return }
        do {
            try store.remove(reminder, commit: true)
            withAnimation(.smooth) {
                trash.insert(DeletedTask(title: task.title, notes: task.notes, due: task.due, hasTime: task.hasTime,
                                         isImportant: task.isImportant, listID: task.listID, deletedAt: .now), at: 0)
                tasks.removeAll { $0.id == task.id }
            }
            saveTrash()
        } catch { NSSound.beep() }
        reload()
    }

    func restore(_ task: DeletedTask) {
        guard add(title: task.title, due: task.due, hasTime: task.hasTime, notes: task.notes,
                  isImportant: task.isImportant, listID: task.listID) != nil else { return }
        withAnimation(.smooth) { trash.removeAll { $0.id == task.id } }
        saveTrash()
    }

    func emptyTrash() {
        withAnimation(.smooth) { trash = [] }
        saveTrash()
    }

    private func saveTrash() { PanelFile.write(trash, to: "deleted-tasks") }

    #if DEBUG
    /// For pictures and previews.
    func showSamples(events: [AgendaEvent], tasks: [TaskItem]) {
        reloadTask?.cancel()
        loaded = DateInterval(start: .distantPast, end: .distantFuture)
        eventAccess = .granted; taskAccess = .granted
        self.events = events; self.tasks = tasks
        EventAlerts.shared.schedule()
    }
    #endif
}

/// Finds the address of a call in what people write in an event.
enum MeetingLink {
    private static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com",
                                "meet.jit.si", "chime.aws", "gotomeeting.com", "bluejeans.com", "facetime.apple.com", "discord.gg",
                                "around.co", "slack.com"]

    static func find(in texts: [String]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts where !text.isEmpty {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme == "https", let host = url.host()?.lowercased() else { continue }
                if hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
                   host != "slack.com", !host.hasSuffix(".slack.com") || url.path().contains("huddle") { return url }
            }
        }
        return nil
    }
}

/// Small files of the panels, in Application Support. Only this Mac's user can read them.
enum PanelFile {
    private static let folder: URL? = {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        else { return nil }
        let folder = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Notchito").appendingPathComponent("Panels")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }()

    static func read<Value: Decodable>(_ type: Value.Type, from name: String) -> Value? {
        guard let url = folder?.appendingPathComponent(name + ".json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func write<Value: Encodable>(_ value: Value, to name: String) {
        guard let url = folder?.appendingPathComponent(name + ".json"), let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
