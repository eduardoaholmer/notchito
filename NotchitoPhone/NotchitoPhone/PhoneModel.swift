//
//  PhoneModel.swift
//  NotchitoPhone
//
//  Keeps the pairing, finds the Mac while the app is open and sends it the day.
//

import Foundation
import Observation
import Security

@MainActor
@Observable
final class PhoneModel {
    static let shared = PhoneModel()

    enum Link { case off, searching, connected }

    struct Sync: Codable, Identifiable, Equatable {
        enum Kind: String, Codable { case sent, water }
        var id = UUID()
        var date: Date
        var kind: Kind
    }

    private(set) var pairing: LinkPairing?
    private(set) var link = Link.off
    private(set) var day: HealthDay?
    private(set) var history: [Sync] = []
    private(set) var isPairing = false
    var pairingFailed = false
    private(set) var waterFailed = false

    private let reader = HealthReader()
    @ObservationIgnored private var connection: LinkConnection?
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var visit: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var isWatching = false
    private static let historyKey = "history", askedKey = "askedForHealth"

    private init() {
        pairing = Keychain.read().flatMap(LinkPairing.init(code:))
        history = UserDefaults.standard.data(forKey: Self.historyKey).flatMap { try? JSONDecoder().decode([Sync].self, from: $0) } ?? []
    }

    /// Also runs when iOS wakes the app because something new was recorded.
    func start() {
        #if DEBUG
        // Where there is no camera.
        if Sample.isOn, let code = ProcessInfo.processInfo.environment["NOTCHITO_PAIR"] { pair(code) }
        #endif
        if pairing != nil, UserDefaults.standard.bool(forKey: Self.askedKey) { watch() }
    }

    private func watch() {
        guard !isWatching, HealthReader.isAvailable else { return }
        isWatching = true
        reader.watch { [weak self] in await self?.healthChanged() }
    }

    private func healthChanged() async {
        guard pairing != nil else { return }
        if isActive { return await refresh() }
        // In the background: find the Mac, tell it, hear what it has and leave. Several changes at once are one visit.
        guard visit == nil else { return await visit!.value }
        let new = Task {
            defer { visit = nil }
            guard await connect(patience: 8) else { return }
            await refresh()
            try? await Task.sleep(for: .seconds(1))
            await work?.value
            if !isActive { connection?.close() }
        }
        visit = new
        await new.value
    }

    // MARK: - While the app is open

    func becameActive() {
        isActive = true
        guard pairing != nil else { return }
        keepLooking()
        Task {
            if HealthReader.isAvailable { try? await reader.ask() }
            UserDefaults.standard.set(true, forKey: Self.askedKey)
            watch()
            await refresh()
        }
    }

    func wentAway() {
        isActive = false
        search?.cancel()
        connection?.close()
        connection = nil
        link = .off
    }

    private func keepLooking() {
        search?.cancel()
        search = Task { [weak self] in
            while !Task.isCancelled, let self, isActive, pairing != nil {
                if connection?.state != .ready {
                    link = .searching
                    if await connect(patience: 12) { await refresh() }
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func connect(patience: Double) async -> Bool {
        if connection?.state == .ready { return true }
        guard let pairing else { return false }
        return await open(pairing, patience: patience)
    }

    private func open(_ pairing: LinkPairing, patience: Double) async -> Bool {
        connection?.close()
        let new = LinkConnection(to: pairing)
        connection = new
        new.onMessage = { [weak self] in self?.receive($0) }
        new.start()
        let end = Date.now.addingTimeInterval(patience)
        while new.state == .connecting, .now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        guard new.state == .ready, connection === new else { new.close(); return false }
        link = .connected
        new.onState = { [weak self, weak new] state in
            guard let self, state == .closed, connection === new else { return }
            connection = nil
            link = isActive && self.pairing != nil ? .searching : .off
        }
        return true
    }

    // MARK: - Pairing

    func pair(_ code: String) {
        guard !isPairing, let new = LinkPairing(code: code) else { return }
        isPairing = true
        pairingFailed = false
        Task {
            defer { isPairing = false }
            guard await open(new, patience: 20), Keychain.save(new.code) else {
                connection?.close()
                link = .off
                pairingFailed = true
                return
            }
            pairing = new
            becameActive()
        }
    }

    func unpair() {
        if let connection, connection.state == .ready { connection.send(LinkMessage(unpair: true)) { [weak self] in self?.forget() } } else { forget() }
    }

    private func forget() {
        search?.cancel()
        Keychain.save("")
        pairing = nil
        connection?.close()
        connection = nil
        link = .off
        history = []
        UserDefaults.standard.removeObject(forKey: Self.historyKey)
    }

    // MARK: - The day

    private func receive(_ message: LinkMessage) {
        guard pairing != nil || isPairing else { return }
        if message.unpair == true { return forget() }
        guard let changes = message.water, !changes.isEmpty else { return }
        let last = work
        work = Task {
            await last?.value
            #if DEBUG
            Sample.current?.apply(changes)
            #endif
            if HealthReader.isAvailable { await reader.apply(changes) }
            record(.water)
            await sendDay()
        }
    }

    /// One at a time and in order, so that what the Mac hears last is what is true.
    func refresh() async {
        // One is about to begin, and will read everything anyway.
        guard !isRefreshing else { await work?.value; return }
        isRefreshing = true
        let last = work
        let new = Task {
            await last?.value
            try? await Task.sleep(for: .milliseconds(200))
            isRefreshing = false
            await sendDay()
        }
        work = new
        await new.value
    }

    private func sendDay() async {
        guard let day = await read() else { return }
        self.day = day.health
        guard let connection, connection.state == .ready, pairing != nil else { return }
        await withCheckedContinuation { sent in connection.send(LinkMessage(health: day.health, known: day.known)) { sent.resume() } }
        if connection.state == .ready { record(.sent) }
    }

    private func read() async -> (health: HealthDay, known: [UUID]?)? {
        #if DEBUG
        if let sample = Sample.current { return (sample.day, sample.known) }
        #endif
        // Read before the total, so the Mac never takes as counted a water that is not in it.
        guard HealthReader.isAvailable, let known = await reader.macWater(), let health = await reader.today() else { return nil }
        return (health, known)
    }

    func addWater(_ amount: Int) {
        Task {
            do { try await reader.addWater(amount); waterFailed = false } catch { waterFailed = true }
            await refresh()
        }
    }

    private func record(_ kind: Sync.Kind) {
        // Readings go often: the last one is enough.
        if kind == .sent, history.first?.kind == .sent { history[0].date = .now } else { history.insert(Sync(date: .now, kind: kind), at: 0) }
        history = Array(history.prefix(12))
        UserDefaults.standard.set(try? JSONEncoder().encode(history), forKey: Self.historyKey)
    }
}

/// The pairing code, which holds the key. It never leaves this iPhone, not even in a backup.
enum Keychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "notchito.pairing", kSecAttrAccount as String: "mac"]

    static func read() -> String? {
        var query = query, result: CFTypeRef?
        query[kSecReturnData as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ value: String) -> Bool {
        #if DEBUG
        if Sample.isOn { return true }
        #endif
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return true }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

#if DEBUG
/// A made-up day, to see the screens where there is no Apple Health. Only with NOTCHITO_SAMPLE set.
@MainActor
final class Sample {
    nonisolated static let isOn = ProcessInfo.processInfo.environment["NOTCHITO_SAMPLE"] != nil
    static let current = isOn ? Sample() : nil
    private var water: [WaterChange] = []
    var known: [UUID] { water.map(\.id) }
    /// Does what Apple Health does with the water of the Mac.
    func apply(_ changes: [WaterChange]) {
        for change in changes {
            water.removeAll { $0.id == change.id }
            if !change.isRemoval { water.append(change) }
        }
    }
    var day: HealthDay {
        var day = HealthDay(day: HealthDay.key(.now), readAt: .now)
        (day.move, day.moveGoal, day.exercise, day.exerciseGoal, day.stand, day.standGoal) = (412, 560, 34, 30, 8, 12)
        (day.steps, day.water, day.sleepMinutes, day.restingHeartRate) = (7342, 1250 + water.reduce(0) { $0 + $1.amount }, 433, 58)
        day.workouts = [.init(kind: "running", start: .now.addingTimeInterval(-30000), minutes: 32, calories: 318)]
        return day
    }
}
#endif
