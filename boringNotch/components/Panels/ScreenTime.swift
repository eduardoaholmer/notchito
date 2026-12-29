//
//  ScreenTime.swift
//  boringNotch
//
//  How long each app was in front. It is counted and kept on this Mac, and only after the person turns it on.
//

import AppKit
import Combine
import Defaults
import IOKit.pwr_mgt
import SwiftUI

struct UsageDay: Codable, Equatable {
    var seconds: [String: Double] = [:]
    var switches = 0
    /// The longest time in one app without leaving it.
    var longest = 0.0

    var total: Double { seconds.values.reduce(0, +) }
}

enum UsageCategory: String, CaseIterable, Codable, Identifiable {
    case work, communication, browsing, creation, code, fun, system, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .work: return String(localized: "Work")
        case .communication: return String(localized: "Messages")
        case .browsing: return String(localized: "Browsing")
        case .creation: return String(localized: "Creation")
        case .code: return String(localized: "Code")
        case .fun: return String(localized: "Entertainment")
        case .system: return String(localized: "System")
        case .other: return String(localized: "Other")
        }
    }

    var color: Color {
        switch self {
        case .work: return Color(red: 0.35, green: 0.56, blue: 1)
        case .communication: return Color(red: 0.4, green: 0.86, blue: 0.56)
        case .browsing: return Color(red: 0.42, green: 0.8, blue: 0.97)
        case .creation: return Color(red: 1, green: 0.6, blue: 0.4)
        case .code: return Color(red: 0.62, green: 0.48, blue: 1)
        case .fun: return Color(red: 1, green: 0.45, blue: 0.65)
        case .system: return Color(white: 0.6)
        case .other: return Color(white: 0.42)
        }
    }

    private static let known: [(String, UsageCategory)] = [
        ("com.apple.Safari", .browsing), ("com.google.Chrome", .browsing), ("org.mozilla.firefox", .browsing), ("company.thebrowser", .browsing),
        ("com.brave", .browsing), ("com.microsoft.edgemac", .browsing), ("com.operasoftware", .browsing), ("com.vivaldi", .browsing),
        ("com.apple.MobileSMS", .communication), ("com.apple.mail", .communication), ("com.apple.FaceTime", .communication), ("net.whatsapp", .communication),
        ("ru.keepcoder.Telegram", .communication), ("com.tinyspeck.slackmacgap", .communication), ("com.hnc.Discord", .communication),
        ("us.zoom", .communication), ("com.microsoft.teams", .communication), ("com.microsoft.Outlook", .communication), ("com.readdle", .communication),
        ("com.apple.dt.Xcode", .code), ("com.microsoft.VSCode", .code), ("com.apple.Terminal", .code), ("com.googlecode.iterm2", .code),
        ("com.mitchellh.ghostty", .code), ("dev.warp", .code), ("dev.zed", .code), ("com.todesktop.230313mzl4w4u92", .code), ("com.jetbrains", .code),
        ("com.anthropic", .work), ("com.openai", .work), ("notion.id", .work), ("com.linear", .work), ("md.obsidian", .work), ("com.figma", .creation),
        ("com.canva", .creation), ("com.adobe", .creation), ("com.apple.FinalCut", .creation), ("com.blackmagic-design", .creation),
        ("com.spotify", .fun), ("com.apple.Music", .fun), ("com.apple.TV", .fun), ("com.valvesoftware", .fun), ("org.videolan", .fun),
        ("com.apple.finder", .system), ("com.apple.systempreferences", .system), ("com.apple.ActivityMonitor", .system)
    ]

    /// By the app's name first, then by the category it declares to the App Store.
    static func guess(bundleID: String, declared: String?) -> UsageCategory {
        if let match = known.first(where: { bundleID.lowercased().hasPrefix($0.0.lowercased()) }) { return match.1 }
        guard let declared = declared?.replacingOccurrences(of: "public.app-category.", with: "") else { return .other }
        if declared.contains("games") { return .fun }
        switch declared {
        case "productivity", "business", "finance", "education", "reference", "medical": return .work
        case "social-networking": return .communication
        case "graphics-design", "photography", "video": return .creation
        case "developer-tools": return .code
        case "music", "entertainment", "sports", "lifestyle", "news": return .fun
        case "utilities": return .system
        default: return .other
        }
    }
}

@MainActor
final class ScreenTimeStore: ObservableObject {
    static let shared = ScreenTimeStore()

    @Published private(set) var today = UsageDay()
    /// The app in front and since when.
    @Published private(set) var current: (bundleID: String, since: Date)?

    private(set) var days: [String: UsageDay] = [:]
    private var lastCount = Date.now
    private var isAway = false
    private var timer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private var categories: [String: UsageCategory] = [:]
    private var names: [String: String] = [:]
    /// After this long without a key or the mouse, nobody is counted as there, unless something is playing.
    static let idleLimit: TimeInterval = 180

    private init() {
        days = PanelFile.read([String: UsageDay].self, from: "screen-time") ?? [:]
        today = days[Self.key(.now)] ?? UsageDay()
        Defaults.publisher(.screenTime).sink { [weak self] change in
            Task { @MainActor in change.newValue ? self?.start() : self?.stop() }
        }.store(in: &subscriptions)
    }

    static func key(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private func start() {
        guard timer == nil else { return }
        lastCount = .now
        follow(NSWorkspace.shared.frontmostApplication)
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor @Sendable (Notification) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { note in MainActor.assumeIsolated { action(note) } }))
        }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] note in
            self?.count()
            self?.follow(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            on(workspace, name) { [weak self] _ in self?.leave() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            on(workspace, name) { [weak self] _ in self?.comeBack() }
        }
        let distributed = DistributedNotificationCenter.default()
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { [weak self] _ in self?.leave() }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { [weak self] _ in self?.comeBack() }
        on(.default, NSApplication.willTerminateNotification) { [weak self] _ in self?.count(); self?.save() }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.count(); self?.save() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        guard timer != nil else { return }
        count()
        save()
        timer?.invalidate()
        timer = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        current = nil
    }

    private func leave() { count(); isAway = true; current = nil; save() }

    private func comeBack() {
        guard isAway else { return }
        isAway = false
        lastCount = .now
        follow(NSWorkspace.shared.frontmostApplication)
    }

    private func follow(_ app: NSRunningApplication?) {
        guard !isAway, let id = app?.bundleIdentifier, id != "com.apple.loginwindow", id != "com.apple.ScreenSaver.Engine" else { return }
        guard current?.bundleID != id else { return }
        if let app, let name = app.localizedName { names[id] = name }
        if current != nil { today.switches += 1 }
        current = (id, .now)
    }

    private func count() {
        let now = Date.now
        defer { lastCount = now }
        guard !isAway, let current, !Defaults[.screenTimeExcluded].contains(current.bundleID) else { return }
        rollOver(now)
        var passed = min(now.timeIntervalSince(lastCount), 60)
        guard passed > 0 else { return }
        let idle = PresenceSensor.idleSeconds
        if idle > Self.idleLimit, !PresenceSensor.isDisplayHeldAwake { passed = 0 }
        guard passed > 0 else { self.current?.since = now; return }
        today.seconds[current.bundleID, default: 0] += passed
        today.longest = max(today.longest, now.timeIntervalSince(current.since))
    }

    private func rollOver(_ now: Date) {
        let key = Self.key(now)
        guard days[key] == nil else { return }
        // The first count of a new day: what was in memory belongs to the last one.
        if let last = lastKey, last != key { days[last] = today; today = UsageDay() }
        days[key] = today
        lastKey = key
        for old in days.keys.sorted().dropLast(90) { days[old] = nil }
    }
    private var lastKey: String? = ScreenTimeStore.key(.now)

    private func save() {
        guard let lastKey else { return }
        days[lastKey] = today
        PanelFile.write(days, to: "screen-time")
    }

    func erase() {
        days = [:]
        today = UsageDay()
        PanelFile.write(days, to: "screen-time")
    }

    // MARK: - What the page asks

    func category(of id: String) -> UsageCategory {
        if let chosen = Defaults[.screenTimeCategories][id].flatMap(UsageCategory.init) { return chosen }
        if let known = categories[id] { return known }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let declared = url.flatMap { Bundle(url: $0)?.infoDictionary?["LSApplicationCategoryType"] as? String }
        let guess = UsageCategory.guess(bundleID: id, declared: declared)
        categories[id] = guess
        return guess
    }

    func name(of id: String) -> String {
        if let name = names[id] { return name }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
        names[id] = name
        return name
    }

    var ranking: [(id: String, seconds: Double)] {
        today.seconds.filter { $0.value >= 1 }.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    var byCategory: [(category: UsageCategory, seconds: Double)] {
        Dictionary(grouping: today.seconds, by: { category(of: $0.key) })
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.value }) }
            .filter { $0.1 >= 1 }
            .sorted { $0.1 > $1.1 }
    }

    /// The last seven days, today last.
    var week: [(date: Date, seconds: Double)] {
        (0..<7).reversed().compactMap { back in
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: .now) else { return nil }
            return (date, back == 0 ? today.total : days[Self.key(date)]?.total ?? 0)
        }
    }

    #if DEBUG
    func showSample(_ day: UsageDay, days: [String: UsageDay], current: String) { today = day; self.days = days; self.current = (current, .now.addingTimeInterval(-320)) }
    #endif
}

/// Whether someone is at the Mac.
enum PresenceSensor {
    static var idleSeconds: TimeInterval {
        // Any kind of input: the constant for it has no name in Swift.
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// A video or a call keeps the display on without anyone touching the keys.
    @MainActor static var isDisplayHeldAwake: Bool {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess, let values = status?.takeRetainedValue() as? [String: Int] else { return false }
        // Notchito's own way of staying awake says nothing about someone watching.
        return (values["PreventUserIdleDisplaySleep"] ?? 0) > 0 && (MusicManager.shared.isPlaying || CallSensor.isMicrophoneInUse)
    }
}

// MARK: - The page

struct ScreenTimePage: View {
    @ObservedObject private var store = ScreenTimeStore.shared
    @Default(.screenTime) private var isOn
    @Default(.compactPages) private var compactPages
    @State private var showsApps = true

    var body: some View {
        if !isOn {
            PanelMessage(symbol: "hourglass", title: "See where your time goes",
                         detail: "Notchito counts how long each app is in front, from now on. The numbers stay on this Mac.",
                         tint: UsageCategory.code.color, action: ("Start counting", { isOn = true }))
        } else {
            let isCompact = compactPages.contains(NotchViews.screenTime.rawValue)
            HStack(spacing: 18) {
                VStack(spacing: 10) {
                    UsageDonut(parts: store.byCategory, total: store.today.total).frame(width: isCompact ? 116 : 138, height: isCompact ? 116 : 138)
                    if !isCompact { WeekBars(days: store.week).frame(width: 150) }
                }
                FadingDivider()
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        PillPicker(options: [(true, String(localized: "Apps"), nil), (false, String(localized: "Categories"), nil)], selection: $showsApps)
                        Spacer()
                        if let current = store.current { now(current) }
                    }
                    if showsApps { apps(columns: 2) } else { categories }
                }
            }
        }
    }

    private func now(_ current: (bundleID: String, since: Date)) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: AppIconCache.icon(current.bundleID)).resizable().frame(width: 17, height: 17)
            Text(verbatim: store.name(of: current.bundleID)).font(.panel(11, .semibold)).lineLimit(1)
            Text(current.since, style: .timer).font(.reading(11, .medium)).foregroundStyle(.white.opacity(0.55)).fixedSize()
        }
        .padding(.horizontal, 9).frame(height: 24).background(.white.opacity(0.08), in: .capsule)
        .frame(maxWidth: 210, alignment: .trailing)
    }

    private func apps(columns: Int) -> some View {
        let ranking = store.ranking, top = ranking.first?.seconds ?? 1
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), spacing: 9) {
                ForEach(Array(ranking.prefix(24)), id: \.id) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: AppIconCache.icon(app.id)).resizable().frame(width: 24, height: 24)
                        VStack(spacing: 4) {
                            HStack {
                                Text(verbatim: store.name(of: app.id)).font(.panel(11.5, .semibold)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(verbatim: PanelTime.short(app.seconds)).font(.reading(10.5, .medium)).foregroundStyle(.white.opacity(0.6)).fixedSize()
                            }
                            MeterBar(value: app.seconds / top, color: store.category(of: app.id).color, height: 3)
                        }
                    }
                    .contextMenu {
                        ForEach(UsageCategory.allCases) { category in
                            Button(category.title) { Defaults[.screenTimeCategories][app.id] = category.rawValue; store.objectWillChange.send() }
                        }
                        Divider()
                        Button("Don't count this app") { Defaults[.screenTimeExcluded].append(app.id) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
        .fadingEdges(top: 4)
    }

    private var categories: some View {
        let parts = store.byCategory, total = max(1, store.today.total)
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.category) { part in
                        RoundedRectangle(cornerRadius: 3).fill(part.category.color).frame(width: max(3, (geometry.size.width - CGFloat(parts.count) * 2) * part.seconds / total))
                    }
                }
            }
            .frame(height: 9)
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(parts, id: \.category) { part in
                        HStack(spacing: 8) {
                            Circle().fill(part.category.color).frame(width: 7, height: 7)
                            Text(verbatim: part.category.title).font(.panel(12, .medium))
                            Spacer()
                            Text(verbatim: PanelTime.short(part.seconds)).font(.reading(11.5, .medium)).foregroundStyle(.white.opacity(0.65))
                            Text(part.seconds / total, format: .percent.precision(.fractionLength(0))).font(.reading(10.5, .medium)).foregroundStyle(.white.opacity(0.4)).frame(width: 34, alignment: .trailing)
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
        }
    }
}

struct UsageDonut: View {
    let parts: [(category: UsageCategory, seconds: Double)]
    let total: Double
    var lineWidth: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(.white.opacity(0.08), lineWidth: lineWidth)
            ForEach(Array(slices.enumerated()), id: \.offset) { _, slice in
                Circle().inset(by: lineWidth / 2)
                    .trim(from: slice.from, to: slice.to)
                    .stroke(slice.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(verbatim: PanelTime.short(total)).font(.reading(16, .bold)).minimumScaleFactor(0.6).lineLimit(1)
                Text("today").font(.panel(10)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(lineWidth + 6)
        }
        .animation(.smooth(duration: 0.5), value: total)
    }

    private var slices: [(from: Double, to: Double, color: Color)] {
        let sum = parts.reduce(0) { $0 + $1.seconds }
        guard sum > 0 else { return [] }
        let gap = parts.count > 1 ? 0.007 : 0
        var start = 0.0
        return parts.map { part in
            let size = part.seconds / sum
            defer { start += size }
            return (start + gap / 2, max(start + gap / 2 + 0.002, start + size - gap / 2), part.category.color)
        }
    }
}

private struct WeekBars: View {
    let days: [(date: Date, seconds: Double)]

    var body: some View {
        let top = max(1, days.map(\.seconds).max() ?? 1)
        HStack(alignment: .bottom, spacing: 7) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                VStack(spacing: 4) {
                    Capsule().fill(index == days.count - 1 ? UsageCategory.code.color : .white.opacity(0.22))
                        .frame(height: max(4, 44 * day.seconds / top))
                    Text(day.date, format: .dateTime.weekday(.narrow)).font(.panel(9, .semibold)).foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity)
                .help(Text(verbatim: PanelTime.short(day.seconds)))
            }
        }
        .frame(height: 62, alignment: .bottom)
    }
}

/// Icons of apps by their identifier, read once.
@MainActor
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(_ bundleID: String) -> NSImage {
        if let icon = cache[bundleID] { return icon }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .applicationBundle)
        cache[bundleID] = icon
        return icon
    }
}
