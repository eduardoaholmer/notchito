//
//  ClaudeSession.swift
//  boringNotch
//
//  What the notch knows about each Claude Code session, built from the files that
//  Claude Code keeps in ~/.claude/sessions, one for each open session.
//

import Foundation

/// The fields the notch uses. The file has no conversation in it.
struct ClaudeSessionFile: Decodable, Equatable, Sendable {
    var pid: Int32
    var sessionId: String
    var cwd: String?
    var name: String?
    var entrypoint: String?
    var status: String?
    var waitingFor: String?
    var startedAt: Double?
    var statusUpdatedAt: Double?

    /// Scripts that call `claude -p` are not sessions anyone follows, and one without a status is still starting.
    var isFollowed: Bool { status != nil && entrypoint?.hasPrefix("sdk") != true }

    /// After a crash the file stays, and its pid can go to another program, which then started after the session.
    func belongs(toProcessStartedAt start: Date) -> Bool {
        guard let startedAt else { return true }
        return start.timeIntervalSince1970 <= startedAt / 1000 + 5
    }
}

struct ClaudeSession: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        case working
        case needsApproval(tool: String?)
        case asking
        /// Done, and not seen yet.
        case finished
    }

    let id: String
    let pid: Int32
    /// Where it runs.
    let place: ClaudePlace
    var name: String
    var folder: String
    var state: State
    var updatedAt: Date
    fileprivate var busySince: Date?

    var needsUser: Bool {
        switch state {
        case .needsApproval, .asking: return true
        default: return false
        }
    }
}

struct ClaudeSessionList: Equatable, Sendable {
    /// Closing a session and local commands look busy for a moment. Anything shorter than this is not a turn.
    static let shortestTurn: TimeInterval = 2

    private(set) var sessions: [ClaudeSession] = []

    /// Returns the sessions that have just finished a turn.
    @discardableResult
    mutating func update(
        _ files: [ClaudeSessionFile], now: Date = .now, place: (ClaudeSessionFile) -> ClaudePlace
    ) -> [ClaudeSession] {
        let known = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var finished: [ClaudeSession] = []
        sessions = files.filter(\.isFollowed).map { file in
            let changed = file.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
            let folder = file.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            var session = known[file.sessionId].flatMap { $0.pid == file.pid ? $0 : nil } ?? ClaudeSession(
                id: file.sessionId, pid: file.pid, place: place(file), name: "", folder: folder, state: .idle,
                updatedAt: changed)
            session.folder = folder
            session.name = [file.name, folder].compactMap { $0 }.first { !$0.isEmpty } ?? "Claude"

            let state = Self.nextState(of: session, file: file, changed: changed)
            switch state {
            case .working, .needsApproval, .asking: session.busySince = session.busySince ?? changed
            case .idle, .finished: session.busySince = nil
            }
            if state != session.state {
                session.state = state
                session.updatedAt = changed
                if state == .finished { finished.append(session) }
            }
            return session
        }
        return finished
    }

    private static func nextState(
        of session: ClaudeSession, file: ClaudeSessionFile, changed: Date
    ) -> ClaudeSession.State {
        switch file.status {
        case "busy":
            return .working
        case "waiting" where file.waitingFor == "permission prompt":
            // Keeps the name of the tool, which only the hook knows.
            if case .needsApproval = session.state { return session.state }
            return .needsApproval(tool: nil)
        case "waiting":
            return .asking
        default:
            // "idle", and whatever a later version may add: when in doubt, nothing is going on.
            guard let began = session.busySince else { return session.state == .finished ? .finished : .idle }
            return changed.timeIntervalSince(began) >= shortestTurn ? .finished : .idle
        }
    }

    mutating func setTool(_ tool: String?, of id: ClaudeSession.ID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }),
              case .needsApproval = sessions[index].state else { return }
        sessions[index].state = .needsApproval(tool: tool)
    }

    /// Only the notice of a finished turn goes away by being seen. A request stays until it is answered.
    mutating func markSeen(where matches: (ClaudeSession) -> Bool) {
        for index in sessions.indices where sessions[index].state == .finished && matches(sessions[index]) {
            sessions[index].state = .idle
        }
    }
}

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
