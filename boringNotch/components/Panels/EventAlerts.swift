//
//  EventAlerts.swift
//  boringNotch
//
//  A card that comes down from the closed notch before an event or when a task is due.
//

import AppKit
import Combine
import Defaults
import SwiftUI

struct AgendaAlert: Identifiable, Equatable {
    enum Subject: Equatable { case event(AgendaEvent), task(TaskItem) }

    let subject: Subject
    let moment: Date

    var id: String { switch subject { case .event(let event): "e" + event.id; case .task(let task): "t" + task.id + "\(moment.timeIntervalSince1970)" } }
    var title: String { switch subject { case .event(let event): event.title; case .task(let task): task.title } }
    var color: Color { switch subject { case .event: PanelColor.event; case .task: PanelColor.focus } }
    var meeting: URL? { if case .event(let event) = subject { event.meeting } else { nil } }
}

@MainActor
final class EventAlerts: ObservableObject {
    static let shared = EventAlerts()

    @Published private(set) var current: AgendaAlert?
    /// The event the closed notch counts down to.
    @Published private(set) var countdown: AgendaEvent?

    private var waiting: Task<Void, Never>?
    private var hiding: Task<Void, Never>?
    private var shown: Set<String> = []
    private var snoozed: [AgendaAlert.ID: (alert: AgendaAlert, until: Date)] = [:]
    private var subscriptions = Set<AnyCancellable>()

    private init() {
        Defaults.publisher(keys: .agendaAlerts, .agendaAlertMinutes, .eventCountdown, options: [])
            .sink { [weak self] in Task { @MainActor in self?.schedule() } }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.schedule() } }.store(in: &subscriptions)
    }

    /// Every moment something should happen, soonest first.
    static func upcoming(events: [AgendaEvent], tasks: [TaskItem], lead: TimeInterval, now: Date) -> [AgendaAlert] {
        let fromEvents = events.filter { !$0.isAllDay && $0.start > now.addingTimeInterval(-60) }
            .map { AgendaAlert(subject: .event($0), moment: $0.start.addingTimeInterval(-lead)) }
        let fromTasks = tasks.filter { !$0.isDone && $0.hasTime }.compactMap { task in
            task.due.map { AgendaAlert(subject: .task(task), moment: $0) }
        }.filter { $0.moment > now.addingTimeInterval(-60) }
        return (fromEvents + fromTasks).sorted { $0.moment < $1.moment }
    }

    func schedule() {
        waiting?.cancel()
        let now = Date.now
        let store = AgendaStore.shared
        updateCountdown(now)
        // What was shown and then changed, or ticked, has nothing more to say.
        if case .task(let task)? = current?.subject, store.tasks.first(where: { $0.id == task.id })?.isDone != false { dismiss() }

        var moments: [Date] = []
        if Defaults[.agendaAlerts] {
            let lead = Double(Defaults[.agendaAlertMinutes]) * 60
            for alert in Self.upcoming(events: store.events, tasks: store.tasks, lead: lead, now: now) where !shown.contains(alert.id) {
                if alert.moment <= now { show(alert) } else { moments.append(alert.moment); break }
            }
            for (id, entry) in snoozed {
                if entry.until <= now { snoozed[id] = nil; show(entry.alert) } else { moments.append(entry.until) }
            }
        }
        if Defaults[.eventCountdown] {
            for event in store.events where !event.isAllDay && event.end > now {
                moments += [event.start.addingTimeInterval(-15 * 60), event.start.addingTimeInterval(60)].filter { $0 > now }
            }
        }
        guard let next = moments.min() else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow + 0.5)), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.schedule()
        }
    }

    private func updateCountdown(_ now: Date) {
        let next = Defaults[.eventCountdown] ? AgendaStore.shared.events.first {
            !$0.isAllDay && $0.start.timeIntervalSince(now) <= 15 * 60 && $0.start.timeIntervalSince(now) > -60
        } : nil
        if next != countdown { withAnimation(.smooth) { countdown = next } }
    }

    private func show(_ alert: AgendaAlert) {
        shown.insert(alert.id)
        guard !IslandSnooze.shared.isOn else { return }
        withAnimation(BoringViewModel.resizing) { current = alert }
        if Defaults[.agendaAlertSound] { NSSound(named: "Glass")?.play() }
        hiding?.cancel()
        // An event leaves the card a little after it begins; a task waits longer, since it asks for something.
        let until: Date = if case .event(let event) = alert.subject { max(event.start.addingTimeInterval(120), .now.addingTimeInterval(30)) } else { .now.addingTimeInterval(180) }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(until.timeIntervalSinceNow), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        hiding?.cancel()
        guard current != nil else { return }
        withAnimation(BoringViewModel.resizing) { current = nil }
    }

    func snooze(minutes: Int = 5) {
        guard let current else { return }
        snoozed[current.id] = (current, .now.addingTimeInterval(Double(minutes) * 60))
        dismiss()
        schedule()
    }

    #if DEBUG
    func showSample(_ alert: AgendaAlert?) { current = alert }
    #endif
}

struct AgendaAlertView: View {
    let alert: AgendaAlert
    let notchHeight: CGFloat
    @ObservedObject private var alerts = EventAlerts.shared
    @Environment(\.openURL) private var openURL

    static let width: CGFloat = 470

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(kind).foregroundStyle(.white.opacity(0.6))
                Spacer()
                TimelineView(.periodic(from: .now, by: 10)) { context in
                    Text(verbatim: reading(at: context.date)).foregroundStyle(alert.color)
                }
            }
            .font(.panel(11.5, .semibold))
            .padding(.horizontal, 6)
            .frame(height: notchHeight)
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: alert.color, radius: 14)
                    .frame(width: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: alert.title).font(.panel(15, .bold)).foregroundStyle(.white).lineLimit(2)
                    Text(verbatim: detail).font(.panel(11.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(spacing: 6) {
                    if let meeting = alert.meeting {
                        PillButton(title: "Join", symbol: "video.fill", tint: PanelColor.event, isFilled: true, isCompact: false) {
                            openURL(meeting)
                            alerts.dismiss()
                        }
                    } else if case .task(let task) = alert.subject {
                        PillButton(title: "Done", symbol: "checkmark", tint: PanelColor.move, isFilled: true, isCompact: false) {
                            AgendaStore.shared.setDone(task, true)
                            alerts.dismiss()
                        }
                    }
                    HStack(spacing: 6) {
                        if alert.meeting != nil {
                            RoundIconButton(symbol: "web.camera", title: "Check the camera") {
                                alerts.dismiss()
                                Defaults[.showMirror] = true
                                IslandAction.camera.perform()
                            }
                        }
                        RoundIconButton(symbol: "zzz", title: "In 5 minutes") { alerts.snooze() }
                        RoundIconButton(symbol: "xmark", title: "Dismiss") { alerts.dismiss() }
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 84)
        }
        .frame(width: Self.width)
    }

    private var kind: LocalizedStringKey { switch alert.subject { case .event: "Event"; case .task: "Task" } }
    private var symbol: String { switch alert.subject { case .event(let event): event.meeting == nil ? "calendar.badge.clock" : "video.fill"; case .task: "bell.badge.fill" } }

    private var detail: String {
        switch alert.subject {
        case .event(let event):
            let hours = "\(PanelTime.hour(event.start)) – \(PanelTime.hour(event.end))"
            return event.place.isEmpty || event.meeting != nil ? hours : "\(hours) · \(event.place)"
        case .task(let task): return task.notes.isEmpty ? task.list : task.notes
        }
    }

    private func reading(at now: Date) -> String {
        let moment: Date = switch alert.subject { case .event(let event): event.start; case .task(let task): task.due ?? now }
        if abs(moment.timeIntervalSince(now)) < 45 { return String(localized: "now") }
        return moment.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }
}

/// The minutes to the next event, on both sides of the closed notch.
struct EventCountdownView: View {
    let event: AgendaEvent
    let notchWidth: CGFloat
    let height: CGFloat
    static let sideWidth: CGFloat = 104

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Capsule().fill(event.color).frame(width: 3, height: 13)
                Text(verbatim: event.title).lineLimit(1)
            }
            .padding(.leading, 8)
            .frame(width: Self.sideWidth, alignment: .leading)
            Color.black.frame(width: notchWidth)
            TimelineView(.periodic(from: .now, by: 5)) { context in
                let minutes = Int((event.start.timeIntervalSince(context.date) / 60).rounded(.up))
                Text(verbatim: minutes > 0 ? "\(minutes) min" : String(localized: "now")).foregroundStyle(event.color)
            }
            .padding(.trailing, 8)
            .frame(width: Self.sideWidth, alignment: .trailing)
        }
        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .frame(height: height)
    }
}
