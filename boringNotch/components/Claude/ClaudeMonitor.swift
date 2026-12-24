//
//  ClaudeMonitor.swift
//  boringNotch
//
//  Receives Claude Code hook events on a loopback-only port. Permission requests are only
//  ever answered by a click in the notch; without one, Claude Code asks in the terminal.
//

import AppKit
import Defaults
import Foundation
import Network
import SwiftUI

@MainActor
final class ClaudeMonitor: ObservableObject {
    static let shared = ClaudeMonitor()
    nonisolated static let port: UInt16 = 48219

    @Published private(set) var list = ClaudeSessionList()
    @Published private(set) var approvals: [ClaudeApproval] = []
    @Published private(set) var isListening = false
    @Published private var justFinished: ClaudeSession?

    /// How long the closed notch shows that a session finished.
    private static let finishedDuration: Duration = .seconds(6)

    /// How long a request waits for a click before the terminal takes over.
    private static let approvalTimeout: Duration = .seconds(60)
    private var answers: [UUID: CheckedContinuation<ClaudeApproval.Decision, Never>] = [:]

    private var listener: NWListener?
    private var expiryTask: Task<Void, Never>?
    private var finishedTask: Task<Void, Never>?

    private init() {}

    /// Something the user should see now, even over the music.
    var alert: ClaudeActivity? {
        for session in list.sessions {
            if case .needsApproval(let tool, _) = session.state {
                // MCP tools are named mcp__server__tool; only the last part fits.
                return .needsApproval(project: session.project, tool: tool?.components(separatedBy: "__").last)
            }
        }
        return justFinished.map { .finished(project: $0.project) }
    }

    var isWorking: Bool { list.sessions.contains { $0.state == .working } }

    func start() {
        guard listener == nil else { return }
        if Defaults[.claudeHookToken].isEmpty {
            Defaults[.claudeHookToken] = UUID().uuidString
        }
        let token = Defaults[.claudeHookToken]

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { return }

        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                self?.isListening = state == .ready
                if case .failed(let error) = state {
                    NSLog("Claude monitor could not listen: \(error)")
                    self?.stop()
                }
            }
        }
        listener.newConnectionHandler = { connection in
            HookConnection(connection, token: token).start()
        }
        listener.start(queue: .global(qos: .utility))
        self.listener = listener

        expiryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.list.removeExpired()
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        expiryTask?.cancel()
        expiryTask = nil
        isListening = false
        list = ClaudeSessionList()
        finishedTask?.cancel()
        justFinished = nil
        approvals.forEach { answer($0.id, .askInTerminal) }
    }

    fileprivate func receive(_ event: ClaudeHookEvent, terminal: String?) {
        guard listener != nil else { return }
        dropAnswered(by: event)
        let before = list.sessions.first { $0.id == event.sessionID }
        withAnimation(.smooth) { list.apply(event, terminal: terminal) }
        let after = list.sessions.first { $0.id == event.sessionID }

        if event.sessionID == justFinished?.id, after?.state != .finished {
            finishedTask?.cancel()
            withAnimation(.smooth) { justFinished = nil }
        }
        guard let after, after.state != before?.state else { return }
        if after.state == .finished {
            showFinished(after)
            playSound("Glass")
        } else if after.needsApproval {
            playSound("Ping")
        }
    }

    private func showFinished(_ session: ClaudeSession) {
        withAnimation(.smooth) { justFinished = session }
        finishedTask?.cancel()
        finishedTask = Task { [weak self] in
            try? await Task.sleep(for: Self.finishedDuration)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) { self?.justFinished = nil }
        }
    }

    // MARK: - Approvals

    /// Waits for a click on this request. `askInTerminal` when it can't be, or wasn't, answered here.
    fileprivate func decision(for event: ClaudeHookEvent, id: UUID) async -> ClaudeApproval.Decision {
        guard listener != nil, Defaults[.claudeApprovals],
              let project = list.sessions.first(where: { $0.id == event.sessionID })?.project,
              let approval = ClaudeApproval(id: id, event: event, project: project)
        else { return .askInTerminal }

        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.approvalTimeout)
            guard !Task.isCancelled else { return }
            self?.answer(id, .askInTerminal)
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { continuation in
            answers[id] = continuation
            withAnimation(.smooth) { approvals.append(approval) }
        }
    }

    func answer(_ id: UUID, _ decision: ClaudeApproval.Decision) {
        guard let continuation = answers.removeValue(forKey: id) else { return }
        let sessionID = approvals.first { $0.id == id }?.sessionID
        withAnimation(.smooth) {
            approvals.removeAll { $0.id == id }
            if decision != .askInTerminal, let sessionID { resumeIfAnswered(sessionID) }
        }
        continuation.resume(returning: decision)
    }

    /// Claude Code hung up, which means the question was answered in the terminal.
    fileprivate func hookClosed(_ id: UUID) {
        guard let sessionID = approvals.first(where: { $0.id == id })?.sessionID else { return }
        answer(id, .askInTerminal)
        withAnimation(.smooth) { resumeIfAnswered(sessionID) }
    }

    private func resumeIfAnswered(_ sessionID: String) {
        if !approvals.contains(where: { $0.sessionID == sessionID }) { list.resume(sessionID) }
    }

    /// Drops requests that this event shows are no longer waiting.
    private func dropAnswered(by event: ClaudeHookEvent) {
        for approval in approvals where approval.sessionID == event.sessionID {
            switch event.name {
            case "Stop", "Interrupt", "SessionEnd", "UserPromptSubmit":
                answer(approval.id, .askInTerminal)
            case "PostToolBatch" where approval.agentID == event.agentID:
                answer(approval.id, .askInTerminal)
            default:
                break
            }
        }
    }

    // MARK: - Terminal

    /// Brings the app a session runs in to the front.
    func openTerminal(of session: ClaudeSession) {
        guard let terminal = session.terminal,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: terminal).first,
              let url = app.bundleURL
        else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    func openFinishedTerminal() {
        guard let session = justFinished else { return }
        openTerminal(of: session)
        finishedTask?.cancel()
        withAnimation(.smooth) { justFinished = nil }
    }

    private func playSound(_ name: String) {
        guard Defaults[.claudeSounds] else { return }
        NSSound(named: name)?.play()
    }

    // MARK: - Hook configuration

    /// Events the notch listens to, in the format of ~/.claude/settings.json.
    nonisolated static func hookSettings(token: String) -> String {
        let send = "-H 'Expect:' -H 'Authorization: Bearer \(token)' "
            + "-H \"X-Notchito-Terminal: ${__CFBundleIdentifier:-$TERM_PROGRAM}\" "
            + "--data-binary @- http://127.0.0.1:\(port)/hook"
        func entry(_ command: String, timeout: Int) -> [[String: Any]] {
            [["hooks": [["type": "command", "command": command, "timeout": timeout]]]]
        }
        let notify = entry("curl -s -m 1 \(send) >/dev/null 2>&1 || true", timeout: 5)
        let events = ["SessionStart", "UserPromptSubmit", "PostToolBatch", "Stop", "Interrupt", "SessionEnd"]
        var hooks = Dictionary(uniqueKeysWithValues: events.map { ($0, notify) })
        // This one waits for a click and prints the answer. If the app is closed it fails at once.
        hooks["PermissionRequest"] = entry(
            "curl -s -m 65 -H 'X-Notchito-Wait: 1' \(send) 2>/dev/null || true", timeout: 70)
        let settings = ["hooks": hooks]
        let data = try? JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// Reads one request, replies, and closes. Everything runs on the connection's serial queue.
private final class HookConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let token: String
    private let queue = DispatchQueue(label: "claude-hook-connection", qos: .utility)
    private var buffer = Data()
    private var isWaitingForAnswer = false

    init(_ connection: NWConnection, token: String) {
        self.connection = connection
        self.token = token
    }

    func start() {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [self] in
            if !isWaitingForAnswer { connection.cancel() }
        }
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, isComplete, error in
            if let data { buffer.append(data) }
            switch HTTPRequest.parse(buffer) {
            case .complete(let request):
                handle(request)
            case .invalid:
                reply("400 Bad Request")
            case .incomplete:
                if isComplete || error != nil { connection.cancel() } else { receive() }
            }
        }
    }

    private func handle(_ request: HTTPRequest) {
        guard request.headers["authorization"] == "Bearer \(token)" else { return reply("401 Unauthorized") }
        guard request.method == "POST", request.path == "/hook" else { return reply("404 Not Found") }
        guard let event = try? JSONDecoder().decode(ClaudeHookEvent.self, from: request.body) else {
            return reply("400 Bad Request")
        }
        // Reply after the event is applied, so events keep the order Claude sent them in.
        let terminal = request.headers["x-notchito-terminal"].flatMap(Self.bundleID)
        let waits = event.name == "PermissionRequest" && request.headers["x-notchito-wait"] == "1"
        let id = UUID()
        if waits {
            isWaitingForAnswer = true
            noticeHangUp(id)
        }
        Task {
            await ClaudeMonitor.shared.receive(event, terminal: terminal)
            let decision = waits ? await ClaudeMonitor.shared.decision(for: event, id: id) : .askInTerminal
            if let body = ClaudeApproval.response(for: decision) {
                reply("200 OK", body: body)
            } else {
                reply("204 No Content")
            }
        }
    }

    /// The client sends nothing more, so anything that arrives here means it closed the connection.
    private func noticeHangUp(_ id: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
            Task { await ClaudeMonitor.shared.hookClosed(id) }
        }
    }

    /// Some terminals only give their name.
    static func bundleID(_ name: String) -> String? {
        let known = [
            "ghostty": "com.mitchellh.ghostty", "Apple_Terminal": "com.apple.Terminal",
            "iTerm.app": "com.googlecode.iterm2", "WezTerm": "com.github.wez.wezterm",
            "WarpTerminal": "dev.warp.Warp-Stable", "vscode": "com.microsoft.VSCode",
        ]
        return known[name] ?? (name.contains(".") ? name : nil)
    }

    private func reply(_ status: String, body: Data = Data()) {
        var response = Data("HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}
