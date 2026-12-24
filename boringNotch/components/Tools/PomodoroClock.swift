//
//  PomodoroClock.swift
//  boringNotch
//
//  The state of the study timer, kept as an end date so that it stays right while the Mac sleeps.
//

import Foundation

struct PomodoroClock: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case focus, rest
    }

    private(set) var phase: Phase
    private(set) var duration: TimeInterval
    /// Nil while paused.
    private(set) var endsAt: Date?
    private var pausedRemaining: TimeInterval = 0
    private let restDuration: TimeInterval

    init(focus: TimeInterval, rest: TimeInterval, at now: Date) {
        phase = .focus
        duration = focus
        restDuration = rest
        endsAt = now + focus
    }

    var isPaused: Bool { endsAt == nil }

    func remaining(at now: Date) -> TimeInterval {
        endsAt.map { max(0, $0.timeIntervalSince(now)) } ?? pausedRemaining
    }

    mutating func pause(at now: Date) {
        guard !isPaused else { return }
        pausedRemaining = remaining(at: now)
        endsAt = nil
    }

    mutating func resume(at now: Date) {
        guard isPaused else { return }
        endsAt = now + pausedRemaining
    }

    /// The break that follows focus, or nil after a break.
    func next(at now: Date) -> PomodoroClock? {
        guard phase == .focus, restDuration > 0 else { return nil }
        var clock = self
        clock.phase = .rest
        clock.duration = restDuration
        clock.endsAt = now + restDuration
        return clock
    }
}
