//
//  PomodoroTimer.swift
//  boringNotch
//

import AppKit
import Defaults
import SwiftUI

@MainActor
final class PomodoroTimer: ObservableObject {
    static let shared = PomodoroTimer()

    @Published private(set) var clock: PomodoroClock?
    /// The phase that has just ended, shown for a moment in the closed notch.
    @Published private(set) var justEnded: PomodoroClock.Phase?

    private var endTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?

    private init() {}

    func start(focusMinutes: Int, breakMinutes: Int) {
        clearNotice()
        clock = PomodoroClock(focus: Double(focusMinutes) * 60, rest: Double(breakMinutes) * 60, at: .now)
        scheduleEnd()
    }

    func togglePause() {
        if clock?.isPaused == true { clock?.resume(at: .now) } else { clock?.pause(at: .now) }
        scheduleEnd()
    }

    func stop() {
        endTask?.cancel()
        clearNotice()
        withAnimation(.smooth) { clock = nil }
    }

    private func scheduleEnd() {
        endTask?.cancel()
        guard let clock, !clock.isPaused else { return }
        endTask = Task { [weak self] in
            // This clock keeps counting while the Mac sleeps.
            try? await Task.sleep(for: .seconds(clock.remaining(at: .now)), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.finishPhase()
        }
    }

    private func finishPhase() {
        guard let ended = clock else { return }
        withAnimation(.smooth) {
            clock = ended.next(at: .now)
            justEnded = ended.phase
        }
        NSSound(named: ended.phase == .focus ? "Hero" : "Submarine")?.play()
        scheduleEnd()

        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) { self?.justEnded = nil }
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        justEnded = nil
    }
}

private extension PomodoroClock.Phase {
    var color: Color { self == .focus ? .orange : .mint }
    var icon: String { self == .focus ? "timer" : "cup.and.saucer.fill" }
    var title: LocalizedStringKey { self == .focus ? "Focus" : "Break" }
}

private struct PomodoroTimeText: View {
    let clock: PomodoroClock

    var body: some View {
        Group {
            if let endsAt = clock.endsAt {
                Text(timerInterval: Date.now...max(.now, endsAt), countsDown: true, showsHours: false)
            } else {
                Text(verbatim: Duration.seconds(clock.remaining(at: .now)).formatted(.time(pattern: .minuteSecond)))
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// The countdown on both sides of the closed notch.
struct PomodoroActivityView: View {
    static let sideWidth: CGFloat = 58
    static let noticeWidth: CGFloat = 125

    let clock: PomodoroClock?
    let justEnded: PomodoroClock.Phase?
    let isClaudeWorking: Bool
    let notchWidth: CGFloat
    let height: CGFloat

    private var iconSize: CGFloat { max(0, height - 14) }

    var body: some View {
        HStack(spacing: 0) {
            if let justEnded {
                Image(systemName: justEnded == .focus ? "checkmark.circle.fill" : "bell.fill")
                    .foregroundStyle(justEnded.color)
                    .padding(.leading, 8)
                    .frame(width: Self.noticeWidth, alignment: .leading)
                notch
                (justEnded == .focus ? Text("Time for a break") : Text("Break is over"))
                    .foregroundStyle(justEnded.color)
                    .minimumScaleFactor(0.8)
                    .padding(.trailing, 8)
                    .frame(width: Self.noticeWidth, alignment: .trailing)
            } else if let clock {
                Group {
                    if isClaudeWorking {
                        ClaudeBurst(animated: true).frame(width: iconSize, height: iconSize)
                    } else {
                        Image(systemName: clock.isPaused ? "pause.fill" : clock.phase.icon)
                            .foregroundStyle(clock.phase.color)
                    }
                }
                .padding(.leading, 8)
                .frame(width: Self.sideWidth, alignment: .leading)
                notch
                PomodoroTimeText(clock: clock)
                    .foregroundStyle(clock.isPaused ? .gray : clock.phase.color)
                    .multilineTextAlignment(.trailing)
                    .padding(.trailing, 8)
                    .frame(width: Self.sideWidth, alignment: .trailing)
            }
        }
        .font(.system(.subheadline, design: .rounded).weight(.semibold))
        .lineLimit(1)
        .frame(height: height)
    }

    private var notch: some View {
        Color.black.frame(width: notchWidth)
    }
}

/// The timer tab in the open notch.
struct PomodoroView: View {
    @ObservedObject private var timer = PomodoroTimer.shared
    @Default(.pomodoroFocusMinutes) private var focusMinutes
    @Default(.pomodoroBreakMinutes) private var breakMinutes

    private static let presets = [(15, 3), (25, 5), (50, 10)]

    var body: some View {
        Group {
            if let clock = timer.clock { running(clock) } else { setup }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var setup: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(Self.presets, id: \.0) { focus, rest in
                    let isSelected = focus == focusMinutes && rest == breakMinutes
                    Button {
                        focusMinutes = focus
                        breakMinutes = rest
                    } label: {
                        VStack(spacing: 1) {
                            Text(verbatim: "\(focus) min").font(.system(.title3, design: .rounded).weight(.semibold))
                            Text("\(rest) min break").font(.caption).opacity(0.7)
                        }
                        .foregroundStyle(isSelected ? .white : .gray)
                        .frame(width: 116, height: 48)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(isSelected ? 0.16 : 0.06)))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            pill(Text("Start"), icon: "play.fill", color: .orange) {
                timer.start(focusMinutes: focusMinutes, breakMinutes: breakMinutes)
            }
        }
    }

    private func running(_ clock: PomodoroClock) -> some View {
        HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                Label(clock.phase.title, systemImage: clock.phase.icon)
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .foregroundStyle(clock.phase.color)
                PomodoroTimeText(clock: clock)
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .foregroundStyle(clock.isPaused ? .gray : .white)
                    .frame(width: 180, alignment: .leading)
            }
            VStack(spacing: 8) {
                pill(clock.isPaused ? Text("Resume") : Text("Pause"),
                     icon: clock.isPaused ? "play.fill" : "pause.fill", color: clock.phase.color, action: timer.togglePause)
                pill(clock.phase == .focus ? Text("Stop") : Text("Skip break"),
                     icon: "stop.fill", color: .gray, action: timer.stop)
            }
        }
    }

    private func pill(_ title: Text, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: icon); title }
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 140, height: 34)
                .background(Capsule().fill(color.opacity(0.18)))
                .contentShape(Capsule())
        }
    }
}
