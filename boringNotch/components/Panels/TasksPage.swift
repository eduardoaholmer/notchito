//
//  TasksPage.swift
//  boringNotch
//
//  The Mac's reminders as a list to work through: add, tick, change, delete and bring back.
//

import SwiftUI

@MainActor
final class TasksPageModel: ObservableObject {
    static let shared = TasksPageModel()

    enum Filter: CaseIterable { case today, late, upcoming, undated, all, done, trash }

    @Published var filter = Filter.today
    @Published var editing: TaskItem?
    @Published var isAdding = false

    func tasks(_ filter: Filter, now: Date = .now) -> [TaskItem] {
        let all = AgendaStore.shared.tasks
        let calendar = Calendar.current
        switch filter {
        case .today: return all.filter { !$0.isDone && ($0.isOverdue(at: now) || $0.due.map(calendar.isDateInToday) ?? false) }
        case .late: return all.filter { $0.isOverdue(at: now) }
        case .upcoming: return all.filter { task in !task.isDone && !task.isOverdue(at: now) && task.due.map { !calendar.isDateInToday($0) } ?? false }
        case .undated: return all.filter { !$0.isDone && $0.due == nil }
        case .all: return all.filter { !$0.isDone }
        case .done: return all.filter(\.isDone).sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
        case .trash: return []
        }
    }
}

extension TasksPageModel.Filter {
    var title: String {
        switch self {
        case .today: return String(localized: "Today")
        case .late: return String(localized: "Late")
        case .upcoming: return String(localized: "Upcoming")
        case .undated: return String(localized: "No date")
        case .all: return String(localized: "All")
        case .done: return String(localized: "Completed")
        case .trash: return String(localized: "Trash")
        }
    }
}

struct TasksPage: View {
    @ObservedObject private var store = AgendaStore.shared
    @ObservedObject private var model = TasksPageModel.shared

    var body: some View {
        if store.taskAccess != .granted {
            PanelMessage(symbol: "checklist", title: "Your reminders, one hover away",
                         detail: "Notchito reads and changes the reminders of this Mac. Nothing leaves it.", tint: PanelColor.move,
                         action: (store.taskAccess == .denied ? "Open System Settings" : "Allow", { store.ask(for: .reminder) }))
        } else if let task = model.editing {
            TaskEditor(task: task) { withAnimation(.smooth(duration: 0.25)) { model.editing = nil } }.id(task.id)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                ScrollView(.horizontal) {
                    PillPicker(options: TasksPageModel.Filter.allCases.map { filter in
                        (filter, filter.title, filter == .trash ? store.trash.count : filter == .done ? nil : model.tasks(filter).count)
                    }, selection: $model.filter)
                }
                .scrollIndicators(.never)
                NewTaskField()
                list
            }
        }
    }

    @ViewBuilder private var list: some View {
        if model.filter == .trash {
            if store.trash.isEmpty {
                PanelMessage(symbol: "trash", title: "Nothing deleted", detail: "What you delete here stays for 30 days.", tint: .white.opacity(0.6))
            } else {
                rows { ForEach(store.trash) { DeletedTaskRow(task: $0) } }
            }
        } else {
            let tasks = model.tasks(model.filter)
            if tasks.isEmpty {
                PanelMessage(symbol: "checkmark.circle", title: model.filter == .today ? "All done for today" : "Nothing here", tint: PanelColor.move)
            } else {
                rows { ForEach(tasks) { TaskRow(task: $0) } }
            }
        }
    }

    private func rows<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        ScrollView { LazyVStack(spacing: 2, content: rows).padding(.vertical, 6) }.scrollIndicators(.never).fadingEdges(top: 6)
    }
}

/// Understands a day and an hour written at the end: "Pagar conta amanhã 15:00".
enum TaskPhrase {
    static func read(_ text: String, now: Date = .now) -> (title: String, due: Date?, hasTime: Bool) {
        let plain = (text.trimmingCharacters(in: .whitespacesAndNewlines), nil as Date?, false)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let date = match.date, let range = Range(match.range, in: text) else { return plain }
        var title = text
        title.removeSubrange(range)
        title = title.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;-\n"))
        guard !title.isEmpty else { return plain }
        // The detector answers noon when no hour was written.
        let written = text[range]
        let hasTime = written.contains(where: \.isNumber) && (written.contains(":") || written.range(of: #"\d\s?(h|am|pm)"#, options: [.regularExpression, .caseInsensitive]) != nil)
        return (title, date, hasTime)
    }
}

private struct NewTaskField: View {
    @ObservedObject private var model = TasksPageModel.shared
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let phrase = TaskPhrase.read(text)
        HStack(spacing: 8) {
            Image(systemName: "plus").font(.panel(11, .bold)).foregroundStyle(.white.opacity(0.5))
            TextField("New task, like “Call Ana tomorrow 15:00”", text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit(add)
            if let due = phrase.due {
                Label { Text(verbatim: TaskRow.dueText(due, hasTime: phrase.hasTime)) } icon: { Image(systemName: "calendar") }
                    .font(.panel(10.5, .semibold)).foregroundStyle(PanelColor.event).transition(.opacity)
            }
        }
        .font(.panel(12))
        .padding(.horizontal, 11)
        .frame(height: 29)
        .panelCard(cornerRadius: 10)
        .animation(.smooth(duration: 0.2), value: phrase.due)
        .onChange(of: model.isAdding, initial: true) { _, adding in
            guard adding else { return }
            isFocused = true
            model.isAdding = false
        }
    }

    private func add() {
        let phrase = TaskPhrase.read(text)
        let isForToday = phrase.due == nil && model.filter == .today
        let due = isForToday ? Calendar.current.startOfDay(for: .now) : phrase.due
        if AgendaStore.shared.add(title: phrase.title, due: due, hasTime: phrase.hasTime) != nil { text = "" }
        isFocused = true
    }
}

struct TaskCheck: View {
    let task: TaskItem
    var diameter: CGFloat = 18
    @State private var isHovering = false

    var body: some View {
        Button { AgendaStore.shared.setDone(task, !task.isDone) } label: {
            ZStack {
                Circle().strokeBorder(task.color.opacity(isHovering ? 1 : 0.8), lineWidth: 1.6)
                if task.isDone || isHovering {
                    Circle().fill(task.color.opacity(task.isDone ? 1 : 0.25)).padding(task.isDone ? 0 : 3)
                }
                if task.isDone { Image(systemName: "checkmark").font(.system(size: diameter * 0.5, weight: .bold)).foregroundStyle(.black) }
            }
            .frame(width: diameter, height: diameter)
            .contentShape(.circle)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .accessibilityLabel(task.isDone ? "Mark as not done" : "Mark as done")
    }
}

struct TaskRow: View {
    let task: TaskItem
    @ObservedObject private var model = TasksPageModel.shared
    @State private var isHovering = false

    static func dueText(_ due: Date, hasTime: Bool) -> String {
        let calendar = Calendar.current
        let day: String
        if calendar.isDateInToday(due) {
            day = String(localized: "Today")
        } else if calendar.isDateInTomorrow(due) {
            day = String(localized: "Tomorrow")
        } else if calendar.isDateInYesterday(due) {
            day = String(localized: "Yesterday")
        } else {
            day = due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return hasTime ? "\(day), \(PanelTime.hour(due))" : day
    }

    var body: some View {
        HStack(spacing: 11) {
            TaskCheck(task: task)
            Button { withAnimation(.smooth(duration: 0.25)) { model.editing = task } } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        if task.isImportant { Image(systemName: "exclamationmark").font(.panel(10, .heavy)).foregroundStyle(PanelColor.warning) }
                        Text(verbatim: task.title).font(.panel(12.5, .semibold)).strikethrough(task.isDone)
                    }
                    HStack(spacing: 5) {
                        if let due = task.due {
                            Text(verbatim: Self.dueText(due, hasTime: task.hasTime)).foregroundStyle(task.isOverdue() ? PanelColor.warning : .white.opacity(0.5))
                            Text(verbatim: "·")
                        }
                        Text(verbatim: task.list)
                        if !task.notes.isEmpty { Image(systemName: "text.alignleft").imageScale(.small) }
                    }
                    .font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isHovering {
                RoundIconButton(symbol: "sunrise", title: "Move to tomorrow", action: moveToTomorrow)
                RoundIconButton(symbol: "trash", title: "Delete") { AgendaStore.shared.delete(task) }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(.white.opacity(isHovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(task.isDone ? 0.55 : 1)
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
    }

    private func moveToTomorrow() {
        var changed = task
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now
        let time = calendar.dateComponents([.hour, .minute], from: task.due ?? .now)
        changed.due = task.hasTime ? calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: tomorrow) : tomorrow
        AgendaStore.shared.update(changed)
    }
}

private struct DeletedTaskRow: View {
    let task: DeletedTask

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "trash").font(.panel(11)).foregroundStyle(.white.opacity(0.4)).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: task.title).font(.panel(12.5, .semibold))
                Text("Deleted \(task.deletedAt, format: .relative(presentation: .named))").font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            Spacer()
            PillButton(title: "Restore", symbol: "arrow.uturn.backward") { AgendaStore.shared.restore(task) }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }
}

/// Everything about one task. What is changed is saved on the way out.
struct TaskEditor: View {
    @State private var task: TaskItem
    private let original: TaskItem
    private let close: (() -> Void)?
    @ObservedObject private var store = AgendaStore.shared
    @State private var wasDeleted = false

    init(task: TaskItem, close: (() -> Void)?) {
        _task = State(initialValue: task)
        original = task
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                if let close { PillButton(title: "Back", symbol: "chevron.left", action: close) }
                Spacer()
                RoundIconButton(symbol: "exclamationmark", title: "Important", isOn: task.isImportant, tint: PanelColor.warning) { task.isImportant.toggle() }
                RoundIconButton(symbol: "trash", title: "Delete") {
                    wasDeleted = true
                    store.delete(original)
                    close?()
                }
            }
            HStack(spacing: 11) {
                TaskCheck(task: store.tasks.first { $0.id == task.id } ?? task, diameter: 22)
                TextField("Title", text: $task.title).textFieldStyle(.plain).font(.panel(17, .bold))
            }
            HStack(spacing: 16) {
                field("Date", symbol: "calendar", tint: PanelColor.event) {
                    if let due = task.due {
                        DatePicker("", selection: Binding { due } set: { task.due = $0 },
                                   displayedComponents: task.hasTime ? [.date, .hourAndMinute] : [.date])
                            .datePickerStyle(.field).labelsHidden().fixedSize()
                        RoundIconButton(symbol: "clock", title: "Set a time", isOn: task.hasTime, diameter: 20) { task.hasTime.toggle() }
                        RoundIconButton(symbol: "xmark", title: "Remove the date", diameter: 20) { task.due = nil; task.hasTime = false }
                    } else {
                        PillButton(title: "Add a date", symbol: "plus") { task.due = Calendar.current.startOfDay(for: .now) }
                    }
                }
                field("List", symbol: "list.bullet", tint: task.color) {
                    Picker("", selection: $task.listID) { ForEach(store.lists) { Text(verbatim: $0.title).tag($0.id) } }
                        .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                }
                Spacer(minLength: 0)
            }
            TextEditor(text: $task.notes)
                .font(.panel(12))
                .scrollContentBackground(.hidden)
                .padding(8)
                .panelCard(cornerRadius: 12)
                .overlay(alignment: .topLeading) {
                    if task.notes.isEmpty { Text("Notes").font(.panel(12)).foregroundStyle(.white.opacity(0.35)).padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false) }
                }
        }
        .onDisappear {
            if !wasDeleted, task != original, !task.title.trimmingCharacters(in: .whitespaces).isEmpty { store.update(task) }
        }
    }

    private func field<Content: View>(_ title: LocalizedStringKey, symbol: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.panel(15, .semibold)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 3) {
                PanelCaption(title)
                HStack(spacing: 5, content: content).font(.panel(12, .medium)).frame(height: 22)
            }
        }
    }
}
