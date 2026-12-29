//
//  PhoneHealth.swift
//  boringNotch
//
//  Apple Health on the Mac, sent by the Notchito app of the iPhone over the local network.
//

import AppKit
import CoreImage.CIFilterBuiltins
import Defaults
import Network
import SwiftUI

extension Defaults.Keys {
    /// An iPhone is paired. The key itself is in the keychain.
    static let phoneHealth = Key<Bool>("phoneHealth", default: false)
}

@MainActor
final class PhoneHealth: ObservableObject {
    static let shared = PhoneHealth()

    /// Water logged on this Mac. It stays here until Apple Health has it.
    struct Entry: Codable, Equatable {
        var change: WaterChange
        var isSaved = false
        var isRemoved = false
    }

    private struct Stored: Codable { var health: HealthDay?; var entries: [Entry]; var updatedAt: Date? }

    @Published private(set) var health: HealthDay?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var isConnected = false
    @Published private(set) var isPaired = Defaults[.phoneHealth]
    /// The code on the screen, while waiting for the iPhone.
    @Published private(set) var offer: LinkPairing?
    @Published var isShowingBody = true
    @Published private var entries: [Entry] = []
    private var listener: NWListener?
    private var connection: LinkConnection?
    private var retry: Task<Void, Never>?
    private var expiry: Task<Void, Never>?

    private init() {}

    /// Listens only when there is an iPhone paired.
    func start() {
        guard isPaired, let text = Secrets.read(.phone), let pairing = LinkPairing(code: text) else { return }
        if let stored = PanelFile.read(Stored.self, from: "phone") { health = stored.health; entries = stored.entries; updatedAt = stored.updatedAt }
        listen(pairing)
    }

    // MARK: - Pairing

    func beginPairing() {
        guard !isPaired, let pairing = LinkPairing.random(mac: Host.current().localizedName ?? "Mac") else { return }
        offer = pairing
        listen(pairing)
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.cancelPairing() }
        }
    }

    func cancelPairing() {
        guard offer != nil else { return }
        offer = nil
        silence()
    }

    private func finishPairing(_ pairing: LinkPairing) {
        expiry?.cancel()
        guard Secrets.save(pairing.code, as: .phone) else { return cancelPairing() }
        offer = nil
        isPaired = true
        Defaults[.phoneHealth] = true
        // What was drunk today before pairing still counts, and goes to Apple Health too.
        let water = WellbeingStore.shared.today.water
        entries = water > 0 ? [Entry(change: WaterChange(amount: water, date: .now))] : []
        save()
    }

    func unpair() {
        if let connection { connection.send(LinkMessage(unpair: true)) { [weak self] in self?.forget() } } else { forget() }
    }

    private func forget() {
        Secrets.save("", as: .phone)
        Defaults[.phoneHealth] = false
        isPaired = false
        health = nil
        updatedAt = nil
        entries = []
        save()
        silence()
    }

    // MARK: - Network

    private func silence() {
        retry?.cancel()
        listener?.cancel()
        listener = nil
        connection?.close()
        connection = nil
        isConnected = false
    }

    private func listen(_ pairing: LinkPairing) {
        silence()
        guard let listener = try? NWListener(using: pairing.parameters) else { return tryLater(pairing) }
        listener.service = .init(name: pairing.name, type: LinkPairing.service)
        listener.newConnectionHandler = { [weak self] new in MainActor.assumeIsolated { self?.accept(new, pairing) } }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state { MainActor.assumeIsolated { self?.tryLater(pairing) } }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func tryLater(_ pairing: LinkPairing) {
        listener?.cancel()
        listener = nil
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { self?.listen(pairing) }
        }
    }

    private func accept(_ new: NWConnection, _ pairing: LinkPairing) {
        let link = LinkConnection(new)
        link.onState = { [weak self, weak link] state in
            guard let self, let link else { return }
            switch state {
            // Only now it has shown that it has the key, so it may take the place of the last one.
            case .ready:
                let last = connection
                connection = link
                last?.close()
                isConnected = true
                if offer == pairing { finishPairing(pairing) }
                sendWater()
            case .closed: if connection === link { connection = nil; isConnected = false }
            case .connecting: break
            }
        }
        // The connection keeps itself alive until it closes.
        link.onMessage = { [weak self] message in
            _ = link
            self?.receive(message)
        }
        link.start()
        Task { [weak link] in
            try? await Task.sleep(for: .seconds(15))
            if let link, link.state == .connecting { link.close() }
        }
    }

    private func receive(_ message: LinkMessage) {
        guard isPaired else { return }
        if message.unpair == true { return forget() }
        if let known = message.known.map(Set.init) {
            entries = Self.settle(entries, known: known)
            sendWater()
        }
        if let health = message.health { withAnimation(.smooth) { self.health = health }; updatedAt = .now }
        save()
        WellbeingStore.shared.waterChanged()
    }

    /// Which entries still have something to say, now that these are in Apple Health.
    static func settle(_ entries: [Entry], known: Set<UUID>, now: Date = .now) -> [Entry] {
        entries.compactMap { entry in
            var entry = entry
            let isKnown = known.contains(entry.change.id)
            if entry.isRemoved { return isKnown ? entry : nil }
            // It was there and is not any more: someone deleted it on the iPhone.
            if entry.isSaved, !isKnown { return nil }
            entry.isSaved = isKnown
            return entry.change.date > now.addingTimeInterval(-7 * 86400) ? entry : nil
        }
    }

    /// Only what Apple Health does not have yet. It can go twice: the iPhone knows each one by its id.
    private func sendWater() {
        let changes = entries.filter { $0.isRemoved || !$0.isSaved }.map { entry in
            var change = entry.change
            change.isRemoval = entry.isRemoved
            return change
        }
        if !changes.isEmpty { connection?.send(LinkMessage(water: changes)) }
    }

    private func save() { PanelFile.write(Stored(health: health, entries: entries, updatedAt: updatedAt), to: "phone") }

    // MARK: - Water

    /// What Apple Health says, corrected by what it does not know yet.
    static func water(_ health: HealthDay?, _ entries: [Entry], now: Date = .now) -> Int {
        let key = HealthDay.key(now), ours = entries.filter { HealthDay.key($0.change.date) == key }
        let base = health?.day == key ? health?.water ?? 0 : ours.filter { $0.isSaved && !$0.isRemoved }.reduce(0) { $0 + $1.change.amount }
        let missing = ours.filter { !$0.isSaved && !$0.isRemoved }.reduce(0) { $0 + $1.change.amount }
        let extra = health?.day == key ? ours.filter { $0.isSaved && $0.isRemoved }.reduce(0) { $0 + $1.change.amount } : 0
        return max(0, base + missing - extra)
    }

    var water: Int { Self.water(health, entries) }
    /// The Mac can only take back what was logged on it.
    var canRemoveWater: Bool { lastEntry != nil }
    private var lastEntry: Int? { entries.lastIndex { !$0.isRemoved && Calendar.current.isDateInToday($0.change.date) } }

    func addWater(_ amount: Int) {
        if amount > 0 { entries.append(Entry(change: WaterChange(amount: amount, date: .now))) } else if let last = lastEntry { entries[last].isRemoved = true }
        save()
        sendWater()
    }

    var today: HealthDay? { health?.day == HealthDay.key(.now) ? health : nil }

    #if DEBUG
    func showSample(_ health: HealthDay) { self.health = health; isPaired = true; isConnected = true; updatedAt = .now }
    #endif
}

// MARK: - The page

/// The readings of the body, beside the ones of the desk.
struct BodyView: View {
    @ObservedObject private var phone = PhoneHealth.shared
    @Default(.compactPages) private var compactPages

    var body: some View {
        if let day = phone.today {
            HStack(spacing: 18) {
                ActivityRings(day: day).frame(width: 128, height: 128)
                VStack(alignment: .leading, spacing: 9) {
                    ring("Movement", day.move, day.moveGoal, "kcal", ActivityRings.colors[0])
                    ring("Exercise", day.exercise, day.exerciseGoal, "min", ActivityRings.colors[1])
                    ring("Stand", day.stand, day.standGoal, "h", ActivityRings.colors[2])
                    status
                }
                .frame(width: 160)
                FadingDivider()
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 10) {
                        reading("shoeprints.fill", "Steps", day.steps.map { $0.formatted() }, PanelColor.move)
                        reading("drop.fill", "Water", "\(phone.water.formatted()) ml", PanelColor.water)
                        reading("bed.double.fill", "Sleep", day.sleepMinutes.map { PanelTime.short(Double($0) * 60) }, PanelColor.mindful)
                        reading("heart.fill", "Resting", day.restingHeartRate.map { "\($0) bpm" }, PanelColor.warning)
                    }
                    if !compactPages.contains(NotchViews.health.rawValue) { workouts(day) }
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            PanelMessage(symbol: "iphone", title: "Waiting for the iPhone", detail: "Open Notchito on the iPhone, on the same Wi-Fi as this Mac.", tint: PanelColor.water)
        }
    }

    private func ring(_ title: LocalizedStringKey, _ value: Double?, _ goal: Double?, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.panel(10.5, .medium)).foregroundStyle(.white.opacity(0.55))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value.map { "\(Int($0.rounded()))" } ?? "–").font(.reading(16, .bold)).foregroundStyle(color)
                if let goal, goal > 0 { Text(verbatim: "/\(Int(goal.rounded())) \(unit)").font(.reading(11)).foregroundStyle(.white.opacity(0.5)) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var status: some View {
        HStack(spacing: 5) {
            Circle().fill(phone.isConnected ? PanelColor.move : .white.opacity(0.3)).frame(width: 6, height: 6)
            if phone.isConnected { Text("iPhone connected") } else if let date = phone.updatedAt { Text(date, format: .relative(presentation: .named)) }
        }
        .font(.panel(10)).foregroundStyle(.white.opacity(0.5))
    }

    private func reading(_ symbol: String, _ title: LocalizedStringKey, _ value: String?, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: value ?? "–").font(.reading(14, .bold)).lineLimit(1)
                Text(title).font(.panel(10)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func workouts(_ day: HealthDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelCaption("Workouts")
            if day.workouts.isEmpty { Text("None today").font(.panel(11.5)).foregroundStyle(.white.opacity(0.5)) }
            ForEach(Array(day.workouts.suffix(2).enumerated()), id: \.offset) { _, workout in
                let kind = WorkoutKind(rawValue: workout.kind) ?? .other
                HStack(spacing: 8) {
                    Image(systemName: kind.symbol).foregroundStyle(PanelColor.focus).frame(width: 18)
                    Text(kind.title).lineLimit(1)
                    Spacer()
                    Text(verbatim: ["\(workout.minutes) min", workout.calories.map { "\($0) kcal" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.reading(11)).foregroundStyle(.white.opacity(0.6))
                }
                .font(.panel(12, .medium))
            }
        }
    }
}

struct ActivityRings: View {
    let day: HealthDay
    static let colors = [Color(red: 1, green: 0.36, blue: 0.44), Color(red: 0.7, green: 0.92, blue: 0.3), Color(red: 0.36, green: 0.88, blue: 0.9)]

    var body: some View {
        let parts = [(day.move, day.moveGoal), (day.exercise, day.exerciseGoal), (day.stand, day.standGoal)]
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                RingView(progress: (parts[index].0 ?? 0) / max(1, parts[index].1 ?? 1), color: Self.colors[index], lineWidth: 12).padding(CGFloat(index) * 15)
            }
        }
        .accessibilityHidden(true)
    }
}

enum WorkoutKind: String {
    case walking, running, cycling, strength, core, yoga, pilates, swimming, hiit, dance, soccer, tennis, hiking, rowing, elliptical, stairs, other

    var title: LocalizedStringKey {
        switch self {
        case .walking: "Walking"; case .running: "Run"; case .cycling: "Cycling"; case .strength: "Strength training"; case .core: "Core training"
        case .yoga: "Yoga"; case .pilates: "Pilates"; case .swimming: "Swimming"; case .hiit: "Interval training"; case .dance: "Dance"; case .soccer: "Soccer"
        case .tennis: "Tennis"; case .hiking: "Hiking"; case .rowing: "Rowing"; case .elliptical: "Elliptical"; case .stairs: "Stairs"; case .other: "Workout"
        }
    }
    var symbol: String {
        switch self {
        case .walking: "figure.walk"; case .running: "figure.run"; case .cycling: "figure.outdoor.cycle"; case .strength: "figure.strengthtraining.traditional"
        case .core: "figure.core.training"; case .yoga: "figure.yoga"; case .pilates: "figure.pilates"; case .swimming: "figure.pool.swim"
        case .hiit: "figure.highintensity.intervaltraining"; case .dance: "figure.dance"; case .soccer: "figure.outdoor.soccer"; case .tennis: "figure.tennis"
        case .hiking: "figure.hiking"; case .rowing: "figure.rower"; case .elliptical: "figure.elliptical"; case .stairs: "figure.stairs"; case .other: "figure.mixed.cardio"
        }
    }
}

// MARK: - Settings

struct PhoneHealthSettings: View {
    @ObservedObject private var phone = PhoneHealth.shared
    @State private var isPairing = false
    @State private var isUnpairing = false

    var body: some View {
        Section {
            if phone.isPaired {
                LabeledContent("iPhone") {
                    if phone.isConnected { Text("Connected") } else if let date = phone.updatedAt { Text(date, format: .relative(presentation: .named)) } else { Text("Not connected") }
                }
                Button("Unpair…", role: .destructive) { isUnpairing = true }
                    .confirmationDialog("Stop getting Apple Health from this iPhone?", isPresented: $isUnpairing) { Button("Unpair", role: .destructive) { phone.unpair() } }
            } else {
                Button("Pair an iPhone…") { phone.beginPairing(); isPairing = true }
                    .sheet(isPresented: $isPairing, onDismiss: phone.cancelPairing) { PairingSheet() }
            }
        } header: { Text("Apple Health") } footer: {
            Text("Needs the Notchito app on the iPhone. The two talk only on your local network, encrypted with the key in the pairing code. There is no account and no server.")
        }
    }
}

struct PairingSheet: View {
    @ObservedObject private var phone = PhoneHealth.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            if let offer = phone.offer, let image = Self.image(offer.code) {
                Text("Pair an iPhone").font(.title2.bold())
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 220, height: 220).padding(12).background(.white, in: .rect(cornerRadius: 16))
                    .accessibilityLabel("Pairing code")
                Text("On the iPhone, open Notchito and point the camera at this code. It works for five minutes and only once.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ProgressView().controlSize(.small)
            } else if phone.isPaired {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
                Text("The iPhone is paired").font(.title2.bold())
                Text("Its readings are in the Wellbeing page.").foregroundStyle(.secondary)
            } else {
                Image(systemName: "clock.badge.xmark").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("The code expired").font(.title2.bold())
                Button("Show another code") { phone.beginPairing() }
            }
            Button(phone.isPaired ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(phone.isPaired ? .defaultAction : .cancelAction)
        }
        .padding(28)
        .frame(width: 340)
    }

    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}
