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
        case .needsApproval: return .orange
        case .finished: return .green
        }
    }

    var statusText: Text {
        switch state {
        case .idle: return Text("Waiting for a prompt")
        case .working: return Text("Working…")
        case .needsApproval(let tool?, _): return Text("Needs your approval: \(tool)")
        case .needsApproval(nil, _): return Text("Needs your approval")
        case .finished: return Text("Finished")
        }
    }
}

/// The Claude tab in the open notch.
struct ClaudeSessionsView: View {
    @ObservedObject private var monitor = ClaudeMonitor.shared

    private var sessions: [ClaudeSession] {
        monitor.list.sessions.sorted {
            $0.needsApproval == $1.needsApproval ? $0.updatedAt > $1.updatedAt : $0.needsApproval
        }
    }

    var body: some View {
        if sessions.isEmpty {
            VStack(spacing: 8) {
                ClaudeBurst().frame(width: 26, height: 26)
                Text("No Claude Code sessions")
                    .font(.system(.title3, design: .rounded).weight(.medium))
                Text("Set it up in Settings › Claude")
                    .font(.caption)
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
        }
    }

    private func row(_ session: ClaudeSession) -> some View {
        HStack(spacing: 10) {
            ClaudeBurst(color: session.color, animated: session.state == .working || session.needsApproval)
                .frame(width: 16, height: 16)
            Text(verbatim: session.project)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
            Spacer()
            session.statusText
                .font(.callout)
                .foregroundStyle(session.needsApproval ? .orange : .gray)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
        .accessibilityElement(children: .combine)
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
                LabeledContent {
                    monitor.isListening ? Text("Ready") : Text("Off")
                } label: {
                    Text("Status")
                }
            } footer: {
                Text("Session names and status stay on this Mac and are not saved. The notch never approves anything for you.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClaudeMonitor.hookSettings(token: token), forType: .string)
                    copied = true
                } label: {
                    copied ? Text("Copied") : Text("Copy hook configuration")
                }
                .disabled(!enabled || token.isEmpty)
            } footer: {
                Text("Add it to ~/.claude/settings.json, then restart your Claude Code sessions.")
                    .foregroundStyle(.secondary)
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Claude")
    }
}
