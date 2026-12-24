//
//  ClaudeSession.swift
//  boringNotch
//
//  What the notch knows about each Claude Code session, built from hook events.
//

import Foundation

/// The few hook fields the notch uses. Prompts and tool output are never decoded, and the tool
/// input only for a permission request, to show what is being asked.
struct ClaudeHookEvent: Decodable, Equatable, Sendable {
    let sessionID: String
    let name: String
    let cwd: String?
    let toolName: String?
    let agentID: String?
    let toolInput: JSONValue?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case name = "hook_event_name"
        case cwd
        case toolName = "tool_name"
        case agentID = "agent_id"
        case toolInput = "tool_input"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try container.decode(String.self, forKey: .sessionID)
        name = try container.decode(String.self, forKey: .name)
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
        toolName = try container.decodeIfPresent(String.self, forKey: .toolName)
        agentID = try container.decodeIfPresent(String.self, forKey: .agentID)
        toolInput = name == "PermissionRequest"
            ? try container.decodeIfPresent(JSONValue.self, forKey: .toolInput) : nil
    }
}

struct ClaudeSession: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        case working
        case needsApproval(tool: String?, agentID: String?)
        case finished
    }

    let id: String
    var project: String
    var state: State
    var updatedAt: Date
    /// Bundle identifier of the app the session runs in.
    var terminal: String?

    var needsApproval: Bool {
        if case .needsApproval = state { return true }
        return false
    }
}

struct ClaudeSessionList: Equatable, Sendable {
    /// A session killed without a SessionEnd event is dropped after this long in silence.
    static let expiry: TimeInterval = 2 * 60 * 60

    private(set) var sessions: [ClaudeSession] = []

    mutating func apply(_ event: ClaudeHookEvent, terminal: String? = nil, at now: Date = .now) {
        if event.name == "SessionEnd" {
            sessions.removeAll { $0.id == event.sessionID }
            return
        }

        let index = sessions.firstIndex { $0.id == event.sessionID }
        let current = index.map { sessions[$0].state }
        guard let state = Self.nextState(from: current, event: event) else { return }

        if let index {
            sessions[index].state = state
            sessions[index].updatedAt = now
            sessions[index].terminal = terminal ?? sessions[index].terminal
        } else {
            let folder = event.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            sessions.append(ClaudeSession(
                id: event.sessionID, project: folder.isEmpty ? "Claude" : folder, state: state, updatedAt: now,
                terminal: terminal))
        }
    }

    /// The request was answered, so the session goes on until its next event.
    mutating func resume(_ id: ClaudeSession.ID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }), sessions[index].needsApproval else { return }
        sessions[index].state = .working
    }

    mutating func removeExpired(at now: Date = .now) {
        sessions.removeAll { now.timeIntervalSince($0.updatedAt) > Self.expiry }
    }

    private static func nextState(
        from current: ClaudeSession.State?, event: ClaudeHookEvent
    ) -> ClaudeSession.State? {
        switch event.name {
        case "SessionStart":
            // Also sent after compaction, in the middle of a turn.
            return current ?? .idle
        case "UserPromptSubmit":
            return .working
        case "PermissionRequest":
            return .needsApproval(tool: event.toolName, agentID: event.agentID)
        case "PostToolBatch":
            // Another agent finishing its tools does not answer this request.
            if case .needsApproval(_, let agentID)? = current, agentID != event.agentID { return current }
            return .working
        case "Stop":
            return .finished
        case "Interrupt":
            return .idle
        default:
            return nil
        }
    }
}
