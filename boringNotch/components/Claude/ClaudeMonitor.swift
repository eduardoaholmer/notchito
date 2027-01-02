//
//  ClaudeMonitor.swift
//  boringNotch
//
//  Follows the files of the open Claude Code sessions, and receives its hook events on a
//  loopback-only port to answer permission requests. Those are only ever answered by a click
//  in the notch; without one, Claude Code asks in the terminal.
//

import AppKit
import Combine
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
    /// Names of the Herdr tabs, by terminal.
    @Published private(set) var herdrTabs: [String: String] = [:]
    @Published private(set) var testedSignal: ClaudeSignal?

    /// How long the closed notch shows that a session finished.
    private static let finishedDuration: Duration = .seconds(6)

    /// How long a request waits for a click before the terminal takes over.
    private static let approvalTimeout: Duration = .seconds(60)
    private var answers: [UUID: CheckedContinuation<ClaudeApproval.Decision, Never>] = [:]

    private static let folder = NSHomeDirectory() + "/.claude/sessions"
    /// An interrupted turn ends like a finished one, and the hook that tells them apart comes a moment later.
    private static let interruptDelay: Duration = .milliseconds(400)

    private let light = CapsLockLight()
    private var isRunning = false
    private var stream: FSEventStreamRef?
    private var refreshTask: Task<Void, Never>?
    private var announcements: [ClaudeSession.ID: Task<Void, Never>] = [:]
    private var askedTabs: Set<String> = []
    /// Terminals Herdr gave no answer about, so they are not asked about every second.
    private var unansweredTabs: Set<String> = []
    private var testTask: Task<Void, Never>?
    private var lightSettings: AnyCancellable?

    private var listener: NWListener?
    private var finishedTask: Task<Void, Never>?

    private init() {}

    /// Something the user should see now, even over the music.
    var alert: ClaudeActivity? {
        for session in list.sessions {
            switch session.state {
            case .needsApproval(let tool):
                // MCP tools are named mcp__server__tool; only the last part fits.
                return .needsApproval(project: session.name, tool: tool?.components(separatedBy: "__").last)
            case .asking:
                return .asking(project: session.name)
            default:
                continue
            }
        }
        return justFinished.map { .finished(project: $0.name) }
    }

    var isWorking: Bool { list.sessions.contains { $0.state == .working } }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        listen()
        watch()
        // For what file events don't tell: crashed sessions, the app in front and tabs seen in Herdr.
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
            }
        }
        lightSettings = Defaults.publisher(.claudeLight)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateLight() }
            }
    }

    private func listen() {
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
                    self?.stopListening()
                }
            }
        }
        listener.newConnectionHandler = { connection in
            HookConnection(connection, token: token).start()
        }
        listener.start(queue: .global(qos: .utility))
        self.listener = listener
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
        isListening = false
        approvals.forEach { answer($0.id, .askInTerminal) }
    }

    func stop() {
        isRunning = false
        stopListening()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        refreshTask?.cancel()
        refreshTask = nil
        lightSettings = nil
        announcements.values.forEach { $0.cancel() }
        announcements = [:]
        list = ClaudeSessionList()
        finishedTask?.cancel()
        justFinished = nil
        testTask?.cancel()
        testedSignal = nil
        light.release()
    }

    // MARK: - Sessions

    private func watch() {
        let callback: FSEventStreamCallback = { _, _, _, _, _, _ in
            MainActor.assumeIsolated { ClaudeMonitor.shared.refresh() }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            nil, callback, nil, [Self.folder] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags)
        else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private static func readFiles() -> [ClaudeSessionFile] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { $0.hasSuffix(".json") }.compactMap { name in
            guard let data = FileManager.default.contents(atPath: folder + "/" + name),
                  let file = try? JSONDecoder().decode(ClaudeSessionFile.self, from: data),
                  let process = ClaudeProcess.info(file.pid), file.belongs(toProcessStartedAt: process.started)
            else { return nil }
            return file
        }
    }

    private func refresh() {
        guard isRunning else { return }
        let before = Dictionary(list.sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var next = list
        let finished = next.update(Self.readFiles(), place: ClaudePlace.find)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        next.markSeen { session in
            // Herdr tells which tab was seen. Elsewhere, all there is to go by is the app in front.
            if case .herdr(let terminal?) = session.place, herdrTabs[terminal] != nil { return false }
            return session.place.bundleID != nil && session.place.bundleID == front
        }
        if next != list { withAnimation(.smooth) { list = next } }

        finished.forEach(announce)
        for session in list.sessions {
            if session.state == .working || session.needsUser { withdraw(session.id) }
            if session.needsUser, before[session.id]?.needsUser != true { playSound("Ping") }
        }
        for session in list.sessions {
            guard case .herdr(let terminal?) = session.place else { continue }
            let isUnseen = session.state == .finished && front == ClaudePlace.herdrID && Self.isSettled(session)
            if isUnseen || (herdrTabs[terminal] == nil && !unansweredTabs.contains(terminal)) { askHerdr(about: terminal) }
        }
        updateLight()
    }

    /// Right after a turn, Herdr has not counted it yet and would say it was seen.
    private static func isSettled(_ session: ClaudeSession) -> Bool {
        Date.now.timeIntervalSince(session.updatedAt) > 1.5
    }

    func refreshHerdrTabs() {
        for case .herdr(let terminal?) in list.sessions.map(\.place) { askHerdr(about: terminal) }
    }

    private func askHerdr(about terminal: String) {
        guard askedTabs.insert(terminal).inserted else { return }
        Task {
            let status = await Task.detached(priority: .utility) { HerdrTab.status(of: terminal) }.value
            askedTabs.remove(terminal)
            if status == nil { unansweredTabs.insert(terminal) } else { unansweredTabs.remove(terminal) }
            let label = status.map { $0.label ?? terminal }
            if herdrTabs[terminal] != label { herdrTabs[terminal] = label }
            if status?.isSeen == true {
                markSeen { $0.place == .herdr(terminal: terminal) && Self.isSettled($0) }
            }
        }
    }

    private func markSeen(where matches: (ClaudeSession) -> Bool) {
        var next = list
        next.markSeen(where: matches)
        guard next != list else { return }
        withAnimation(.smooth) { list = next }
        updateLight()
    }

    private func announce(_ session: ClaudeSession) {
        announcements[session.id] = Task { [weak self] in
            try? await Task.sleep(for: Self.interruptDelay)
            guard !Task.isCancelled else { return }
            self?.announcements[session.id] = nil
            self?.showFinished(session)
            self?.playSound("Glass")
        }
    }

    /// The session went on, so it is no longer news that it finished.
    private func withdraw(_ id: ClaudeSession.ID) {
        announcements.removeValue(forKey: id)?.cancel()
        guard justFinished?.id == id else { return }
        finishedTask?.cancel()
        withAnimation(.smooth) { justFinished = nil }
    }

    fileprivate func receive(_ event: ClaudeHookEvent) {
        guard isRunning else { return }
        dropAnswered(by: event)
        refresh()
        switch event.name {
        case "PermissionRequest":
            withAnimation(.smooth) { list.setTool(event.toolName, of: event.sessionID) }
        case "Interrupt":
            withdraw(event.sessionID)
            markSeen { $0.id == event.sessionID }
        default:
            break
        }
    }

    // MARK: - Caps Lock light

    private func updateLight() {
        light.show(testedSignal ?? (Defaults[.claudeLight] ? list.signal : .off))
    }

    func testLight(_ signal: ClaudeSignal) {
        testTask?.cancel()
        testedSignal = signal
        updateLight()
        testTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.testedSignal = nil
            self?.updateLight()
        }
    }

    // MARK: - Finished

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
              let approval = ClaudeApproval(
                id: id, event: event,
                project: list.sessions.first { $0.id == event.sessionID }?.name
                    ?? event.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude")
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
        withAnimation(.smooth) { approvals.removeAll { $0.id == id } }
        continuation.resume(returning: decision)
    }

    /// Claude Code hung up, which means the question was answered in the terminal.
    fileprivate func hookClosed(_ id: UUID) {
        answer(id, .askInTerminal)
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
        markSeen { $0.id == session.id }
        guard let terminal = session.place.bundleID,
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
            + "--data-binary @- http://127.0.0.1:\(port)/hook"
        func entry(_ command: String, timeout: Int) -> [[String: Any]] {
            [["hooks": [["type": "command", "command": command, "timeout": timeout]]]]
        }
        let notify = entry("curl -s -m 1 \(send) >/dev/null 2>&1 || true", timeout: 5)
        let events = ["UserPromptSubmit", "PostToolBatch", "Stop", "Interrupt", "SessionEnd"]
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
        let waits = event.name == "PermissionRequest" && request.headers["x-notchito-wait"] == "1"
        let id = UUID()
        if waits {
            isWaitingForAnswer = true
            noticeHangUp(id)
        }
        Task {
            await ClaudeMonitor.shared.receive(event)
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

    private func reply(_ status: String, body: Data = Data()) {
        var response = Data("HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}
