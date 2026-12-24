//
//  ClaudeMonitor.swift
//  boringNotch
//
//  Receives Claude Code hook events on a loopback-only port. It only listens:
//  it never answers permission requests or changes what Claude does.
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
    @Published private(set) var isListening = false
    @Published private var justFinished: ClaudeSession?

    /// How long the closed notch shows that a session finished.
    private static let finishedDuration: Duration = .seconds(6)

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
            HookConnection(connection, token: token) { event in
                await ClaudeMonitor.shared.receive(event)
            }.start()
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
    }

    private func receive(_ event: ClaudeHookEvent) {
        guard listener != nil else { return }
        let before = list.sessions.first { $0.id == event.sessionID }
        withAnimation(.smooth) { list.apply(event) }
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

    private func playSound(_ name: String) {
        guard Defaults[.claudeSounds] else { return }
        NSSound(named: name)?.play()
    }

    // MARK: - Hook configuration

    /// Events the notch listens to, in the format of ~/.claude/settings.json.
    nonisolated static func hookSettings(token: String) -> String {
        let command = "curl -s -m 1 -H 'Expect:' -H 'Authorization: Bearer \(token)' "
            + "--data-binary @- http://127.0.0.1:\(port)/hook >/dev/null 2>&1 || true"
        let events = [
            "SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolBatch",
            "Stop", "Interrupt", "SessionEnd",
        ]
        let entry: [[String: Any]] = [["hooks": [["type": "command", "command": command, "timeout": 5]]]]
        let settings = ["hooks": Dictionary(uniqueKeysWithValues: events.map { ($0, entry) })]
        let data = try? JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// Reads one request, replies, and closes. Everything runs on the connection's serial queue.
private final class HookConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let token: String
    private let onEvent: @Sendable (ClaudeHookEvent) async -> Void
    private let queue = DispatchQueue(label: "claude-hook-connection", qos: .utility)
    private var buffer = Data()

    init(_ connection: NWConnection, token: String, onEvent: @escaping @Sendable (ClaudeHookEvent) async -> Void) {
        self.connection = connection
        self.token = token
        self.onEvent = onEvent
    }

    func start() {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [connection] in connection.cancel() }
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
        Task {
            await onEvent(event)
            reply("204 No Content")
        }
    }

    private func reply(_ status: String) {
        let response = Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        connection.send(content: response, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}
