//
//  HealthLink.swift
//  Notchito
//
//  What the iPhone and the Mac say to each other, and how. Both apps are built with this file.
//  They talk on the local network only, encrypted with a key that travels in the pairing code.
//

import Foundation
import Network
import Security

/// The readings of one day, from Apple Health.
struct HealthDay: Codable, Equatable, Sendable {
    struct Workout: Codable, Equatable, Sendable {
        var kind: String
        var start: Date
        var minutes: Int
        var calories: Int?
    }

    /// The day on the calendar of the iPhone, like 2026-12-28.
    var day: String
    var readAt: Date
    var move: Double?, moveGoal: Double?
    var exercise: Double?, exerciseGoal: Double?
    var stand: Double?, standGoal: Double?
    var steps: Int?
    var water: Int?
    var sleepMinutes: Int?
    var restingHeartRate: Int?
    var workouts: [Workout] = []

    static func key(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// Water logged on the Mac, to be written in Apple Health by the iPhone.
struct WaterChange: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var amount: Int
    var date: Date
    var isRemoval = false
}

/// Everything is optional, so an older app understands a newer one.
struct LinkMessage: Codable, Sendable {
    var health: HealthDay?
    /// Which waters of the Mac are in Apple Health at the moment of `health`.
    var known: [UUID]?
    var water: [WaterChange]?
    var unpair: Bool?
}

struct LinkPairing: Codable, Equatable, Sendable {
    static let service = "_notchito-health._tcp"
    /// The name on the network. It is random and says nothing about the Mac.
    var name: String
    var key: Data
    /// Only for the screen of the iPhone.
    var mac: String

    static func random(mac: String) -> LinkPairing? {
        var key = Data(count: 32), name = Data(count: 5)
        let isDone = [key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) },
                      name.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 5, $0.baseAddress!) }].allSatisfy { $0 == errSecSuccess }
        return isDone ? LinkPairing(name: "Notchito-" + name.map { String(format: "%02x", $0) }.joined(), key: key, mac: mac) : nil
    }

    init(name: String, key: Data, mac: String) { self.name = name; self.key = key; self.mac = mac }

    var code: String {
        var parts = URLComponents()
        parts.scheme = "notchito-health"
        parts.host = "pair"
        parts.queryItems = [.init(name: "n", value: name), .init(name: "k", value: key.map { String(format: "%02x", $0) }.joined()), .init(name: "m", value: mac)]
        return parts.string ?? ""
    }

    init?(code: String) {
        guard code.count < 1000, let parts = URLComponents(string: code), parts.scheme == "notchito-health", let items = parts.queryItems,
              let name = items.first(where: { $0.name == "n" })?.value, name.hasPrefix("Notchito-"), name.count < 40,
              let hex = items.first(where: { $0.name == "k" })?.value.map(Array.init), hex.count == 64 else { return nil }
        let bytes = stride(from: 0, to: 64, by: 2).compactMap { UInt8(String(hex[$0...$0 + 1]), radix: 16) }
        guard bytes.count == 32 else { return nil }
        self.init(name: name, key: Data(bytes), mac: String((items.first { $0.name == "m" }?.value ?? "Mac").prefix(60)))
    }

    /// TLS with the shared key: whoever does not have it cannot connect, listen or answer.
    var parameters: NWParameters {
        let tls = NWProtocolTLS.Options(), security = tls.securityProtocolOptions
        let key = key.withUnsafeBytes { DispatchData(bytes: $0) }, identity = Data("notchito-health".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(security, key as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(security, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_256_GCM_SHA384))!)
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 10
        let parameters = NWParameters(tls: tls, tcp: tcp)
        // Never through the mobile network.
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }
}

/// One conversation. Each message goes as its length in four bytes and then the JSON.
@MainActor
final class LinkConnection {
    enum State { case connecting, ready, closed }

    private(set) var state = State.connecting
    var onState: (State) -> Void = { _ in }
    var onMessage: (LinkMessage) -> Void = { _ in }
    private let connection: NWConnection
    private static let limit = 256 * 1024

    init(_ connection: NWConnection) { self.connection = connection }

    convenience init(to pairing: LinkPairing) {
        self.init(NWConnection(to: .service(name: pairing.name, type: LinkPairing.service, domain: "local.", interface: nil), using: pairing.parameters))
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.change(.ready); self?.receive()
                case .failed, .cancelled: self?.close()
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func change(_ new: State) {
        guard state != new, state != .closed else { return }
        state = new
        onState(new)
    }

    func close() {
        guard state != .closed else { return }
        change(.closed)
        connection.cancel()
        onState = { _ in }
        onMessage = { _ in }
    }

    func send(_ message: LinkMessage, then done: @escaping @MainActor () -> Void = {}) {
        guard state == .ready, let body = try? JSONEncoder().encode(message), body.count <= Self.limit else { return done() }
        let length = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        connection.send(content: length + body, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                if error != nil { self?.close() }
                done()
            }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .ready else { return }
                guard let data, data.count == 4 else { return self.close() }
                let length = data.reduce(0) { $0 << 8 | Int($1) }
                guard length > 0, length <= Self.limit else { return self.close() }
                self.connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                    MainActor.assumeIsolated {
                        guard let self, self.state == .ready else { return }
                        guard let body, body.count == length, let message = try? JSONDecoder().decode(LinkMessage.self, from: body) else { return self.close() }
                        self.onMessage(message)
                        self.receive()
                    }
                }
            }
        }
    }
}
