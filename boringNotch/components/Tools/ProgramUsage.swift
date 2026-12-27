//
//  ProgramUsage.swift
//  boringNotch
//
//  How much processor and memory each open program uses, with its helper processes added to it.
//

import AppKit

/// One reading of one process. The counters come from the helper, because the sandbox hides other processes.
struct ProcessReading: Decodable, Equatable, Sendable {
    var pid: pid_t
    /// The process that macOS holds responsible for this one, such as Safari for its web pages.
    var owner: pid_t
    /// The executable of the owner.
    var ownerPath: String
    /// Tells two processes apart when a number is used again.
    var startedAt: UInt64
    var cpuNanoseconds: UInt64
    var memory: UInt64

    static func decode(_ data: Data) -> [ProcessReading] {
        (try? PropertyListDecoder().decode([ProcessReading].self, from: data)) ?? []
    }
}

struct ProgramUsage: Identifiable, Equatable, Sendable {
    enum Metric: Sendable {
        case cpu, memory
    }

    /// The process number of the program, or 0 for macOS.
    let id: pid_t
    var name: String
    /// The share of the whole processor, from 0 to 1. Nil until there are two readings.
    var cpu: Double?
    var memory: UInt64

    static let systemID: pid_t = 0

    /// The same programs in the order that they already had, with the new ones at the end.
    static func keepingOrder(of old: [ProgramUsage], in new: [ProgramUsage]) -> [ProgramUsage] {
        let positions = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1.id, $0) })
        return new.enumerated()
            .sorted { (positions[$0.element.id] ?? .max, $0.offset) < (positions[$1.element.id] ?? .max, $1.offset) }
            .map(\.element)
    }

    static func sorted(_ programs: [ProgramUsage], by metric: Metric) -> [ProgramUsage] {
        programs.sorted {
            switch metric {
            case .cpu: ($1.cpu ?? 0, $1.memory, $0.id) < ($0.cpu ?? 0, $0.memory, $1.id)
            case .memory: ($1.memory, $0.id) < ($0.memory, $1.id)
            }
        }
    }
}

/// Turns readings into programs. Keeps the last reading, since processor use is the difference between two.
struct ProgramUsageSampler: Sendable {
    struct Program: Equatable, Sendable {
        let pid: pid_t
        let name: String
    }

    private struct Key: Hashable {
        let pid: pid_t
        let startedAt: UInt64
    }

    private var lastCPU: [Key: UInt64] = [:]
    private var lastTicks: CPUTicks?
    private var lastReadAt: ContinuousClock.Instant?
    /// Looking a program up is slow, and the answer does not change. Nil means that it belongs to macOS.
    private var programs: [Key: Program?] = [:]

    mutating func sample() async -> [ProgramUsage] {
        guard let data = await XPCHelperClient.shared.processUsage() else { return [] }
        return programs(
            from: ProcessReading.decode(data), ticks: .read(), memory: .read(), at: .now,
            processors: ProcessInfo.processInfo.activeProcessorCount, lookUp: Self.program)
    }

    mutating func programs(
        from readings: [ProcessReading], ticks: CPUTicks?, memory: MemoryUsage?, at now: ContinuousClock.Instant,
        processors: Int, lookUp: (ProcessReading) -> Program?
    ) -> [ProgramUsage] {
        guard !readings.isEmpty else { return [] }
        let available = lastReadAt.map { (now - $0) / .nanoseconds(1) * Double(processors) }
        var usage: [pid_t: ProgramUsage] = [:]
        var cpu: [Key: UInt64] = [:]
        var known: [Key: Program?] = [:]

        for reading in readings {
            let key = Key(pid: reading.pid, startedAt: reading.startedAt)
            cpu[key] = reading.cpuNanoseconds
            let program = programs[key] ?? lookUp(reading)
            known.updateValue(program, forKey: key)
            guard let program else { continue }

            var entry = usage[program.pid] ?? ProgramUsage(
                id: program.pid, name: program.name, cpu: available == nil ? nil : 0, memory: 0)
            entry.memory += reading.memory
            // A process that has just started has no earlier reading, so it counts from the next one on.
            if let available, available > 0, let before = lastCPU[key], reading.cpuNanoseconds >= before {
                entry.cpu = (entry.cpu ?? 0) + Double(reading.cpuNanoseconds - before) / available
            }
            usage[program.pid] = entry
        }

        // macOS does not let its own processes be read, so they get what the programs leave of the total.
        if let memory {
            let programs = usage.values
            let used = programs.reduce(0) { $0 + $1.memory }
            var system = ProgramUsage(id: ProgramUsage.systemID, name: "macOS", cpu: nil, memory: memory.used > used ? memory.used - used : 0)
            if let ticks, let lastTicks, let total = ticks.usage(since: lastTicks), available != nil {
                system.cpu = max(0, total - programs.reduce(0) { $0 + ($1.cpu ?? 0) })
            }
            usage[ProgramUsage.systemID] = system
        }
        (lastCPU, lastTicks, lastReadAt, programs) = (cpu, ticks, now, known)
        return Array(usage.values)
    }

    /// An app with a Dock icon answers for itself, even when another one opened it. Otherwise it is the responsible one.
    private static func program(for reading: ProcessReading) -> Program? {
        if let itself = NSRunningApplication(processIdentifier: reading.pid), itself.activationPolicy == .regular {
            return Program(pid: reading.pid, name: name(itself))
        }
        let owner = NSRunningApplication(processIdentifier: reading.owner)
        if let owner, owner.activationPolicy == .regular { return Program(pid: reading.owner, name: name(owner)) }
        guard !isPartOfSystem(reading.ownerPath) else { return nil }
        return Program(pid: reading.owner, name: owner.map(name) ?? name(path: reading.ownerPath))
    }

    static func isPartOfSystem(_ path: String) -> Bool {
        if path.hasPrefix("/usr/local/") { return false }
        return path.isEmpty || ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    /// The name of the app that holds the executable, or of the executable itself.
    static func name(path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) } ?? parts.last.map(String.init) ?? "–"
    }

    private static func name(_ app: NSRunningApplication) -> String {
        // Some names start with an invisible direction mark.
        let name = (app.localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return name.isEmpty ? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "–" : name
    }
}
