//
//  ClaudeViews.swift
//  boringNotch
//

import AppKit
import Defaults
import SwiftUI

extension ClaudeSession {
    var color: Color {
        switch state {
        case .idle: return .gray
        case .working: return ClaudeBurst.coral
        case .needsApproval, .asking: return .orange
        case .finished: return .green
        }
    }

    var statusText: Text {
        switch state {
        case .idle: return Text("Waiting for a prompt")
        case .working: return Text("Working…")
        case .needsApproval(let tool?): return Text("Needs your approval: \(tool)")
        case .needsApproval(nil): return Text("Needs your approval")
        case .asking: return Text("Has a question")
        case .finished: return Text("Finished")
        }
    }
}

/// The Claude tab in the open notch.
struct ClaudeSessionsView: View {
    @ObservedObject private var monitor = ClaudeMonitor.shared

    private var sessions: [ClaudeSession] {
        monitor.list.sessions.sorted {
            $0.needsUser == $1.needsUser ? $0.updatedAt > $1.updatedAt : $0.needsUser
        }
    }

    var body: some View {
        if let approval = monitor.approvals.first {
            ClaudeApprovalView(approval: approval, waiting: monitor.approvals.count - 1)
        } else if sessions.isEmpty {
            VStack(spacing: 8) {
                ClaudeBurst().frame(width: 26, height: 26)
                Text("No Claude Code sessions")
                    .font(.system(.title3, design: .rounded).weight(.medium))
            }
            .foregroundStyle(.gray)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(sessions, content: row)
                }
            }
            .scrollIndicators(.never)
            .onAppear { monitor.refreshHerdrTabs() }
        }
    }

    private func row(_ session: ClaudeSession) -> some View {
        Button { monitor.openTerminal(of: session) } label: { rowLabel(session) }
            .buttonStyle(.plain)
            .disabled(session.place.bundleID == nil)
            .help(session.place.name.map { Text("Go to \($0)") } ?? Text(verbatim: ""))
    }

    /// Where it runs, with the tab when Herdr tells it.
    private func placeText(_ session: ClaudeSession) -> String {
        var parts = [session.place.name].compactMap { $0 }
        if case .herdr(let terminal?) = session.place { parts.append(monitor.herdrTabs[terminal] ?? terminal) }
        if session.folder != session.name { parts.append(session.folder) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func rowLabel(_ session: ClaudeSession) -> some View {
        HStack(spacing: 10) {
            ClaudeBurst(color: session.color, animated: session.state == .working || session.needsUser)
                .frame(width: 16, height: 16)
            Text(verbatim: session.name)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
            Text(verbatim: placeText(session))
                .font(.caption)
                .foregroundStyle(.gray)
            Spacer()
            session.statusText
                .layoutPriority(1)
                .font(.callout)
                .foregroundStyle(session.needsUser ? .orange : .gray)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// A permission request with everything the tool was asked to do.
struct ClaudeApprovalView: View {
    let approval: ClaudeApproval
    let waiting: Int
    /// A request can appear under the pointer, so clicks don't count at first.
    @State private var readyID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ClaudeBurst(color: .orange).frame(width: 16, height: 16)
                Text(verbatim: approval.project).fontWeight(.semibold).foregroundStyle(.white)
                    .help(Text(verbatim: approval.folder ?? ""))
                Text(verbatim: approval.tool).foregroundStyle(.orange)
                Spacer()
                if waiting > 0 { Text("\(waiting) more waiting").font(.caption).foregroundStyle(.gray) }
            }
            .font(.system(.body, design: .rounded))
            .lineLimit(1)

            ScrollView {
                Text(verbatim: approval.detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .id(approval.id)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.07)))

            HStack(spacing: 8) {
                button(Text("Answer in the terminal"), .gray, .askInTerminal)
                if approval.isTooLong {
                    Text("Too long to show here in full").font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                button(Text("Deny"), .red, .deny)
                if !approval.isTooLong { button(Text("Allow"), .green, .allow) }
            }
            .disabled(readyID != approval.id)
            .opacity(readyID == approval.id ? 1 : 0.4)
        }
        .task(id: approval.id) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { readyID = approval.id }
        }
    }

    private func button(_ title: Text, _ color: Color, _ decision: ClaudeApproval.Decision) -> some View {
        Button { ClaudeMonitor.shared.answer(approval.id, decision) } label: {
            title.font(.system(.callout, design: .rounded).weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 16).padding(.vertical, 5)
                .background(Capsule().fill(color.opacity(0.18)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ClaudeSettings: View {
    @ObservedObject private var monitor = ClaudeMonitor.shared
    @Default(.claudeIntegration) private var enabled
    @Default(.claudeHookToken) private var token
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .claudeIntegration) {
                    Text("Show Claude Code sessions")
                }
                Defaults.Toggle(key: .claudeSounds) {
                    Text("Play a sound when Claude finishes or needs approval")
                }
                .disabled(!enabled)
                Defaults.Toggle(key: .claudeApprovals) {
                    Text("Allow or deny requests from the notch")
                }
                .disabled(!enabled)
            } footer: {
                Text("Sessions and requests stay on this Mac and are not saved. Nothing is allowed without your click; after a minute the question goes to the terminal.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Defaults.Toggle(key: .claudeLight) {
                    Text("Blink the Caps Lock light when Claude needs you or finishes")
                }
                LabeledContent {
                    HStack {
                        testButton(Text("Needs you"), .needsUser)
                        testButton(Text("Finished"), .finished)
                    }
                } label: {
                    Text("Test the light")
                }
            } footer: {
                Text("Two quick blinks: it needs you. One short blink: it finished and you have not seen it. Caps Lock itself is never turned on. Only the built-in keyboard.")
                    .foregroundStyle(.secondary)
            }
            .disabled(!enabled)
            Section {
                LabeledContent {
                    monitor.isListening ? Text("Ready") : Text("Off")
                } label: {
                    Text("Status")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClaudeMonitor.hookSettings(token: token), forType: .string)
                    // It has the token, so clipboard histories should skip it.
                    NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType"))
                    copied = true
                } label: {
                    copied ? Text("Copied") : Text("Copy hook configuration")
                }
                .disabled(!enabled || token.isEmpty)
            } footer: {
                Text("Only needed to answer requests from the notch. Add it to ~/.claude/settings.json, then restart your Claude Code sessions.")
                    .foregroundStyle(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Claude")
    }

    private func testButton(_ title: Text, _ signal: ClaudeSignal) -> some View {
        Button { monitor.testLight(signal) } label: { title }
            .foregroundStyle(monitor.testedSignal == signal ? Color.effectiveAccent : .primary)
    }
}
