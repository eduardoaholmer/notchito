//
//  KeepAwake.swift
//  boringNotch
//
//  Stops the Mac from sleeping on its own. macOS drops the request by itself if the app quits.
//

import Defaults
import IOKit.pwr_mgt
import SwiftUI
import Toolkit

@MainActor
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()

    enum Session: Equatable {
        case untilTurnedOff
        case until(Date)

        var endsAt: Date? {
            if case .until(let date) = self { date } else { nil }
        }
    }

    @Published private(set) var session: Session?

    private var assertion: IOPMAssertionID?
    private var endTask: Task<Void, Never>?

    private init() {}

    /// Pass nil to stay awake until turned off.
    func start(minutes: Int?) {
        guard hold() else { return }
        endTask?.cancel()
        let session = minutes.map { Session.until(.now + Double($0) * 60) } ?? .untilTurnedOff
        withAnimation(.smooth) { self.session = session }

        guard let endsAt = session.endsAt else { return }
        endTask = Task { [weak self] in
            // This clock keeps counting if the Mac sleeps anyway, as when the lid is closed.
            try? await Task.sleep(for: .seconds(endsAt.timeIntervalSinceNow), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func toggle() {
        if Toolkit.runs(.keepAwake) { Toolkit.toggleKeepAwake() } else if session == nil { start(minutes: nil) } else { stop() }
    }

    func stop() {
        endTask?.cancel()
        endTask = nil
        release()
        withAnimation(.smooth) { session = nil }
    }

    func setKeepsDisplayOn(_ keepsDisplayOn: Bool) {
        Defaults[.keepAwakeDisplay] = keepsDisplayOn
        if session != nil { hold() }
    }

    /// Takes the new assertion before dropping the old one, so there is no gap between them.
    @discardableResult
    private func hold() -> Bool {
        let type = Defaults[.keepAwakeDisplay] ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
        var new = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Notchito: Keep awake" as CFString, &new)
        guard result == kIOReturnSuccess else {
            NSLog("Keep awake: the assertion failed with code \(result)")
            return false
        }
        release()
        assertion = new
        return true
    }

    private func release() {
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
    }
}

/// The time left, or nothing when there is no end.
private struct KeepAwakeTimeText: View {
    let endsAt: Date

    var body: some View {
        Text(timerInterval: Date.now...max(.now, endsAt), countsDown: true)
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// The cup beside the closed notch, with the time left on the other side.
struct KeepAwakeActivityView: View {
    let session: KeepAwake.Session
    let notchWidth: CGFloat
    let height: CGFloat

    static func sideWidth(for session: KeepAwake.Session) -> CGFloat {
        session.endsAt == nil ? 32 : 64
    }

    var body: some View {
        let sideWidth = Self.sideWidth(for: session)
        HStack(spacing: 0) {
            Image(systemName: "cup.and.saucer.fill")
                .padding(.leading, 8)
                .frame(width: sideWidth, alignment: .leading)
                .accessibilityLabel(Text("Keep awake"))
            Color.black.frame(width: notchWidth)
            Group {
                if let endsAt = session.endsAt {
                    KeepAwakeTimeText(endsAt: endsAt)
                        .multilineTextAlignment(.trailing)
                        .minimumScaleFactor(0.8)
                } else {
                    Color.clear
                }
            }
            .padding(.trailing, 8)
            .frame(width: sideWidth, alignment: .trailing)
        }
        .font(.system(.subheadline, design: .rounded).weight(.semibold))
        .foregroundStyle(.yellow)
        .frame(height: height)
    }
}

/// The controls at the bottom of the system tab.
struct KeepAwakeRow: View {
    @ObservedObject private var keepAwake = KeepAwake.shared
    @Default(.keepAwakeDisplay) private var keepsDisplayOn

    private static let durations: [(label: String, minutes: Int)] = [("30 min", 30), ("1 h", 60), ("2 h", 120), ("4 h", 240)]

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: keepAwake.session == nil ? "cup.and.saucer" : "cup.and.saucer.fill")
                .foregroundStyle(keepAwake.session == nil ? .gray : .yellow)
                .frame(width: 24)
            title
            Spacer(minLength: 8)
            if keepAwake.session == nil {
                ForEach(Self.durations, id: \.minutes) { duration in
                    pill(Text(verbatim: duration.label)) { keepAwake.start(minutes: duration.minutes) }
                }
                pill(Text("No limit")) { keepAwake.start(minutes: nil) }
            } else {
                pill(Text("Turn off"), color: .yellow, action: keepAwake.stop)
            }
            displayToggle
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)))
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Keep awake")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
            switch keepAwake.session {
            case .until(let endsAt):
                KeepAwakeTimeText(endsAt: endsAt).font(.caption).foregroundStyle(.yellow)
            case .untilTurnedOff:
                Text("On until you turn it off").font(.caption).foregroundStyle(.yellow)
            case nil:
                EmptyView()
            }
        }
    }

    private var displayToggle: some View {
        Button {
            keepAwake.setKeepsDisplayOn(!keepsDisplayOn)
        } label: {
            Image(systemName: keepsDisplayOn ? "display" : "moon.zzz")
                .foregroundStyle(keepsDisplayOn ? .white : .gray)
                .frame(width: 34, height: 28)
                .background(Capsule().fill(.white.opacity(keepsDisplayOn ? 0.16 : 0.06)))
                .contentShape(Capsule())
        }
        .help(keepsDisplayOn ? Text("The screen stays on too") : Text("The screen can turn off"))
        .accessibilityLabel(Text("Keep the screen on"))
        .accessibilityAddTraits(keepsDisplayOn ? .isSelected : [])
    }

    private func pill(_ title: Text, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.system(.callout, design: .rounded).weight(.medium))
                .foregroundStyle(color)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(color.opacity(0.14)))
                .contentShape(Capsule())
        }
    }
}
