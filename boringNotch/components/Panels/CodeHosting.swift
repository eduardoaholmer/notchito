//
//  CodeHosting.swift
//  boringNotch
//
//  What waits for the person's review on GitHub, GitLab and Bitbucket, how the builds went, and their issues in Jira.
//  Each service is only asked with the token typed for it, and only at its own address.
//

import AppKit
import Combine
import Defaults
import SwiftUI

enum CodeProvider: String, CaseIterable, Codable, Identifiable {
    case github, gitlab, bitbucket, jira

    var id: String { rawValue }
    var name: String { switch self { case .github: "GitHub"; case .gitlab: "GitLab"; case .bitbucket: "Bitbucket"; case .jira: "Jira" } }
    var secret: Secrets.Name { switch self { case .github: .github; case .gitlab: .gitlab; case .bitbucket: .bitbucket; case .jira: .jira } }
    var tint: Color {
        switch self {
        case .github: return .white
        case .gitlab: return Color(red: 1, green: 0.5, blue: 0.24)
        case .bitbucket: return Color(red: 0.35, green: 0.6, blue: 1)
        case .jira: return Color(red: 0.42, green: 0.62, blue: 1)
        }
    }
}

struct CodeReview: Identifiable, Equatable {
    let id: String
    let provider: CodeProvider
    let title: String, repository: String, author: String
    let number: Int
    let updated: Date
    let isMine: Bool, isDraft: Bool
    let page: URL
}

struct CodeBuild: Identifiable, Equatable {
    enum State { case running, passed, failed, other }
    let id: String
    let provider: CodeProvider
    let name: String, repository: String, branch: String
    let state: State
    let started: Date
    let length: TimeInterval?
    let page: URL
}

struct CodeIssue: Identifiable, Equatable {
    let id: String
    let title: String, status: String, kind: String, priority: String
    let updated: Date
    let page: URL
}

struct IssueMove: Identifiable, Equatable { let id: String; let name: String }

struct CodeSettings: Codable, Equatable, Defaults.Serializable {
    var gitlabAddress = "https://gitlab.com"
    var bitbucketAccount = ""
    /// "workspace/repository", one per line.
    var bitbucketRepositories = ""
    var jiraAddress = ""
    var jiraAccount = ""
    var jiraQuery = "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC"
    /// "owner/repository", one per line, whose builds are followed.
    var githubRepositories = ""
    var gitlabProjects = ""
    var showsMine = true

    static func list(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isNewline || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains("/") }
    }
}

enum CodeError: Error, Equatable {
    case notHTTPS, badToken, forbidden, server(Int), offline, unreadable

    var text: String {
        switch self {
        case .notHTTPS: return String(localized: "The address must start with https.")
        case .badToken: return String(localized: "The token was not accepted.")
        case .forbidden: return String(localized: "The token may not read this, or the limit was reached.")
        case .server(let status): return String(localized: "The server answered with error \(status).")
        case .offline: return String(localized: "Could not reach the server.")
        case .unreadable: return String(localized: "The answer could not be read.")
        }
    }
}

/// One request at a time, always over https, never following the token to another host.
struct CodeClient {
    let base: URL
    let authorization: (field: String, value: String)

    private final class SameHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            request.url?.host() == task.originalRequest?.url?.host() && request.url?.scheme == "https" ? request : nil
        }
    }

    func data(_ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil, accept: String = "application/json") async throws -> Data {
        guard base.scheme == "https" else { throw CodeError.notHTTPS }
        guard var parts = URLComponents(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { throw CodeError.unreadable }
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // A plus sign would arrive as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw CodeError.unreadable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue(authorization.value, forHTTPHeaderField: authorization.field)
        let answer: (Data, URLResponse)
        do { answer = try await URLSession.shared.data(for: request, delegate: SameHost()) } catch { throw CodeError.offline }
        switch (answer.1 as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return answer.0
        case 401: throw CodeError.badToken
        case 403, 429: throw CodeError.forbidden
        case let status: throw CodeError.server(status)
        }
    }

    func read<Value: Decodable>(_ type: Value.Type, _ path: String, query: [String: String] = [:], accept: String = "application/json") async throws -> Value {
        let data = try await data(path, query: query, accept: accept)
        do { return try CodeDates.decoder.decode(type, from: data) } catch { throw CodeError.unreadable }
    }
}

enum CodeDates {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = read(text) else { throw CodeError.unreadable }
            return date
        }
        return decoder
    }()

    /// The services write dates in three slightly different ways.
    static func read(_ text: String) -> Date? {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true), plain = Date.ISO8601FormatStyle()
        if let date = (try? fractional.parse(text)) ?? (try? plain.parse(text)) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

// MARK: - Each service

enum GitHubService {
    static func client(_ token: String) -> CodeClient { CodeClient(base: URL(string: "https://api.github.com")!, authorization: ("Authorization", "Bearer \(token)")) }

    private struct Search: Decodable {
        struct Item: Decodable {
            struct User: Decodable { let login: String }
            let id: Int, number: Int, title: String, html_url: URL, repository_url: URL, updated_at: Date, draft: Bool?, user: User?
        }
        let items: [Item]
    }

    static func reviews(_ client: CodeClient, mine: Bool) async throws -> [CodeReview] {
        func search(_ query: String, isMine: Bool) async throws -> [CodeReview] {
            let found = try await client.read(Search.self, "/search/issues", query: ["q": query, "sort": "updated", "per_page": "20"], accept: "application/vnd.github+json")
            return found.items.map {
                CodeReview(id: "gh\($0.id)", provider: .github, title: $0.title, repository: $0.repository_url.pathComponents.suffix(2).joined(separator: "/"),
                           author: $0.user?.login ?? "", number: $0.number, updated: $0.updated_at, isMine: isMine, isDraft: $0.draft ?? false, page: $0.html_url)
            }
        }
        let waiting = try await search("is:open is:pr archived:false review-requested:@me", isMine: false)
        return mine ? waiting + (try await search("is:open is:pr archived:false author:@me", isMine: true)) : waiting
    }

    private struct Runs: Decodable {
        struct Run: Decodable {
            let id: Int, name: String?, head_branch: String?, status: String, conclusion: String?, html_url: URL, run_started_at: Date?, created_at: Date, updated_at: Date
        }
        let workflow_runs: [Run]
    }

    static func builds(_ client: CodeClient, repositories: [String]) async throws -> [CodeBuild] {
        var builds: [CodeBuild] = []
        for repository in repositories.prefix(8) {
            let runs = try await client.read(Runs.self, "/repos/\(repository)/actions/runs", query: ["per_page": "4"], accept: "application/vnd.github+json").workflow_runs
            builds += runs.map { run in
                let started = run.run_started_at ?? run.created_at, isOver = run.status == "completed"
                let state: CodeBuild.State = !isOver ? .running : run.conclusion == "success" ? .passed : ["failure", "timed_out", "startup_failure"].contains(run.conclusion) ? .failed : .other
                return CodeBuild(id: "gh\(run.id)", provider: .github, name: run.name ?? "", repository: repository, branch: run.head_branch ?? "",
                                 state: state, started: started, length: isOver ? run.updated_at.timeIntervalSince(started) : nil, page: run.html_url)
            }
        }
        return builds
    }
}

enum GitLabService {
    static func client(_ token: String, address: String) -> CodeClient? {
        URL(string: address).map { CodeClient(base: $0, authorization: ("PRIVATE-TOKEN", token)) }
    }

    private struct Merge: Decodable {
        struct User: Decodable { let username: String }
        struct References: Decodable { let full: String }
        let id: Int, iid: Int, title: String, web_url: URL, updated_at: Date, draft: Bool?, author: User?, references: References?
    }

    static func reviews(_ client: CodeClient, mine: Bool) async throws -> [CodeReview] {
        func ask(_ query: [String: String], isMine: Bool) async throws -> [CodeReview] {
            try await client.read([Merge].self, "/api/v4/merge_requests", query: query.merging(["state": "opened", "per_page": "20", "order_by": "updated_at"]) { left, _ in left }).map {
                CodeReview(id: "gl\($0.id)", provider: .gitlab, title: $0.title, repository: $0.references?.full.components(separatedBy: "!").first ?? "",
                           author: $0.author?.username ?? "", number: $0.iid, updated: $0.updated_at, isMine: isMine, isDraft: $0.draft ?? false, page: $0.web_url)
            }
        }
        let me = try await client.read(Merge.User.self, "/api/v4/user")
        let waiting = try await ask(["scope": "all", "reviewer_username": me.username], isMine: false)
        return mine ? waiting + (try await ask(["scope": "created_by_me"], isMine: true)) : waiting
    }

    private struct Pipeline: Decodable { let id: Int, status: String, ref: String?, web_url: URL, created_at: Date, updated_at: Date?, source: String? }

    static func builds(_ client: CodeClient, projects: [String]) async throws -> [CodeBuild] {
        var builds: [CodeBuild] = []
        for project in projects.prefix(8) {
            // The project's path goes in the address as one piece, slashes included.
            let path = project.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))) ?? project
            builds += try await client.read([Pipeline].self, "/api/v4/projects/\(path)/pipelines", query: ["per_page": "4"]).map { pipeline in
                let state: CodeBuild.State = switch pipeline.status {
                case "success": .passed
                case "failed": .failed
                case "canceled", "skipped", "manual": .other
                default: .running
                }
                return CodeBuild(id: "gl\(pipeline.id)", provider: .gitlab, name: pipeline.source ?? "", repository: project, branch: pipeline.ref ?? "", state: state,
                                 started: pipeline.created_at, length: state == .running ? nil : pipeline.updated_at?.timeIntervalSince(pipeline.created_at), page: pipeline.web_url)
            }
        }
        return builds
    }
}

private func basic(_ account: String, _ token: String) -> String { "Basic " + Data("\(account):\(token)".utf8).base64EncodedString() }

enum BitbucketService {
    static func client(_ token: String, account: String) -> CodeClient {
        CodeClient(base: URL(string: "https://api.bitbucket.org/2.0")!, authorization: ("Authorization", account.isEmpty ? "Bearer \(token)" : basic(account, token)))
    }

    private struct Page<Value: Decodable>: Decodable { let values: [Value] }
    private struct User: Decodable { let uuid: String }
    private struct Pull: Decodable {
        struct Person: Decodable { let display_name: String?, uuid: String? }
        struct Links: Decodable { struct Link: Decodable { let href: URL }; let html: Link }
        let id: Int, title: String, updated_on: Date, draft: Bool?, author: Person?, links: Links
    }

    static func reviews(_ client: CodeClient, repositories: [String], mine: Bool) async throws -> [CodeReview] {
        let me = try await client.read(User.self, "/user").uuid
        var reviews: [CodeReview] = []
        for repository in repositories.prefix(8) {
            var filters = [("reviewers.uuid=\"\(me)\"", false)]
            if mine { filters.append(("author.uuid=\"\(me)\"", true)) }
            for (filter, isMine) in filters {
                let pulls = try await client.read(Page<Pull>.self, "/repositories/\(repository)/pullrequests", query: ["q": "state=\"OPEN\" AND \(filter)", "pagelen": "20"]).values
                reviews += pulls.map {
                    CodeReview(id: "bb\(repository)\($0.id)", provider: .bitbucket, title: $0.title, repository: repository, author: $0.author?.display_name ?? "",
                               number: $0.id, updated: $0.updated_on, isMine: isMine, isDraft: $0.draft ?? false, page: $0.links.html.href)
                }
            }
        }
        return reviews
    }

    private struct Pipeline: Decodable {
        struct State: Decodable { struct Result: Decodable { let name: String }; let name: String, result: Result? }
        struct Target: Decodable { let ref_name: String? }
        let uuid: String, build_number: Int, state: State, target: Target?, created_on: Date, duration_in_seconds: Double?
    }

    static func builds(_ client: CodeClient, repositories: [String]) async throws -> [CodeBuild] {
        var builds: [CodeBuild] = []
        for repository in repositories.prefix(8) {
            builds += try await client.read(Page<Pipeline>.self, "/repositories/\(repository)/pipelines/", query: ["sort": "-created_on", "pagelen": "4"]).values.compactMap { pipeline in
                guard let page = URL(string: "https://bitbucket.org/\(repository)/pipelines/results/\(pipeline.build_number)") else { return nil }
                let result = pipeline.state.result?.name
                return CodeBuild(id: "bb" + pipeline.uuid, provider: .bitbucket, name: "#\(pipeline.build_number)", repository: repository, branch: pipeline.target?.ref_name ?? "",
                                 state: result == nil ? .running : result == "SUCCESSFUL" ? .passed : result == "FAILED" || result == "ERROR" ? .failed : .other,
                                 started: pipeline.created_on, length: result == nil ? nil : pipeline.duration_in_seconds, page: page)
            }
        }
        return builds
    }
}

enum JiraService {
    static func client(_ token: String, address: String, account: String) -> CodeClient? {
        URL(string: address).map { CodeClient(base: $0, authorization: ("Authorization", basic(account, token))) }
    }

    private struct Named: Decodable { let name: String }
    private struct Found: Decodable {
        struct Issue: Decodable { struct Fields: Decodable { let summary: String, status: Named?, issuetype: Named?, priority: Named?, updated: Date }; let key: String, fields: Fields }
        let issues: [Issue]
    }

    static func issues(_ client: CodeClient, query: String) async throws -> [CodeIssue] {
        let found = try await client.read(Found.self, "/rest/api/3/search/jql", query: ["jql": query, "fields": "summary,status,issuetype,priority,updated", "maxResults": "30"])
        return found.issues.map { issue in
            CodeIssue(id: issue.key, title: issue.fields.summary, status: issue.fields.status?.name ?? "", kind: issue.fields.issuetype?.name ?? "",
                      priority: issue.fields.priority?.name ?? "", updated: issue.fields.updated, page: client.base.appendingPathComponent("browse/\(issue.key)"))
        }
    }

    static func moves(_ client: CodeClient, issue: String) async throws -> [IssueMove] {
        struct Answer: Decodable { struct Transition: Decodable { let id: String, name: String }; let transitions: [Transition] }
        return try await client.read(Answer.self, "/rest/api/3/issue/\(issue)/transitions").transitions.map { IssueMove(id: $0.id, name: $0.name) }
    }

    static func move(_ client: CodeClient, issue: String, to move: IssueMove) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["transition": ["id": move.id]])
        _ = try await client.data("/rest/api/3/issue/\(issue)/transitions", method: "POST", body: body)
    }
}

// MARK: - The store

@MainActor
final class CodeStore: ObservableObject {
    static let shared = CodeStore()

    enum Tab: CaseIterable { case reviews, builds, issues }

    @Published var tab = Tab.reviews
    @Published private(set) var reviews: [CodeReview] = []
    @Published private(set) var builds: [CodeBuild] = []
    @Published private(set) var issues: [CodeIssue] = []
    @Published private(set) var problems: [CodeProvider: CodeError] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var connected: Set<CodeProvider> = []
    private var readAt = Date.distantPast
    private var task: Task<Void, Never>?

    /// The keychain is only opened when the page is, or the settings are.
    func readConnections() {
        #if DEBUG
        if readAt > .now { return }
        #endif
        connected = Set(CodeProvider.allCases.filter { Secrets.read($0.secret) != nil })
    }

    func refreshIfOld() {
        readConnections()
        if readAt.timeIntervalSinceNow < -120 { refresh() }
    }

    func refresh() {
        readConnections()
        guard !connected.isEmpty else { return }
        task?.cancel()
        isLoading = true
        readAt = .now
        let settings = Defaults[.codeSettings], connected = connected
        task = Task {
            var reviews: [CodeReview] = [], builds: [CodeBuild] = [], issues: [CodeIssue] = [], problems: [CodeProvider: CodeError] = [:]
            await withTaskGroup(of: (CodeProvider, Result<([CodeReview], [CodeBuild], [CodeIssue]), CodeError>).self) { group in
                for provider in connected { group.addTask { (provider, await Self.ask(provider, settings)) } }
                for await (provider, result) in group {
                    switch result {
                    case .success(let found): reviews += found.0; builds += found.1; issues += found.2
                    case .failure(let error): problems[provider] = error
                    }
                }
            }
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) {
                self.reviews = reviews.sorted { ($0.isMine ? 1 : 0, $1.updated) < ($1.isMine ? 1 : 0, $0.updated) }
                self.builds = builds.sorted { $0.started > $1.started }
                self.issues = issues
                self.problems = problems
                isLoading = false
            }
        }
    }

    private nonisolated static func ask(_ provider: CodeProvider, _ settings: CodeSettings) async -> Result<([CodeReview], [CodeBuild], [CodeIssue]), CodeError> {
        guard let token = Secrets.read(provider.secret) else { return .success(([], [], [])) }
        do {
            switch provider {
            case .github:
                let client = GitHubService.client(token)
                async let reviews = GitHubService.reviews(client, mine: settings.showsMine)
                async let builds = GitHubService.builds(client, repositories: CodeSettings.list(settings.githubRepositories))
                return .success((try await reviews, try await builds, []))
            case .gitlab:
                guard let client = GitLabService.client(token, address: settings.gitlabAddress) else { return .failure(.unreadable) }
                async let reviews = GitLabService.reviews(client, mine: settings.showsMine)
                async let builds = GitLabService.builds(client, projects: CodeSettings.list(settings.gitlabProjects))
                return .success((try await reviews, try await builds, []))
            case .bitbucket:
                let client = BitbucketService.client(token, account: settings.bitbucketAccount), repositories = CodeSettings.list(settings.bitbucketRepositories)
                async let reviews = BitbucketService.reviews(client, repositories: repositories, mine: settings.showsMine)
                async let builds = BitbucketService.builds(client, repositories: repositories)
                return .success((try await reviews, try await builds, []))
            case .jira:
                guard let client = JiraService.client(token, address: settings.jiraAddress, account: settings.jiraAccount) else { return .failure(.unreadable) }
                return .success(([], [], try await JiraService.issues(client, query: settings.jiraQuery)))
            }
        } catch { return .failure(error as? CodeError ?? .offline) }
    }

    private var jira: CodeClient? {
        let settings = Defaults[.codeSettings]
        return Secrets.read(.jira).flatMap { JiraService.client($0, address: settings.jiraAddress, account: settings.jiraAccount) }
    }

    func moves(of issue: CodeIssue) async -> [IssueMove] {
        guard let jira else { return [] }
        return (try? await JiraService.moves(jira, issue: issue.id)) ?? []
    }

    func move(_ issue: CodeIssue, to move: IssueMove) async {
        guard let jira else { return }
        do { try await JiraService.move(jira, issue: issue.id, to: move); refresh() } catch { problems[.jira] = error as? CodeError ?? .offline }
    }

    #if DEBUG
    func showSample(reviews: [CodeReview], builds: [CodeBuild], issues: [CodeIssue]) {
        connected = Set(CodeProvider.allCases); readAt = .now.addingTimeInterval(9999)
        self.reviews = reviews; self.builds = builds; self.issues = issues
    }
    #endif
}

// MARK: - The page

struct CodePage: View {
    @ObservedObject private var store = CodeStore.shared

    var body: some View {
        Group {
            if store.connected.isEmpty {
                PanelMessage(symbol: "chevron.left.forwardslash.chevron.right", title: "Reviews, builds and issues",
                             detail: "Connect GitHub, GitLab, Bitbucket or Jira with a token of your own. It is kept in the Mac's keychain.",
                             tint: UsageCategory.code.color, action: ("Connect", { SettingsWindowController.shared.showWindow(tab: "Panels") }))
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        tab(.reviews, "arrow.triangle.pull", "Reviews", store.reviews.filter { !$0.isMine }.count)
                        tab(.builds, "hammer", "Builds", store.builds.filter { $0.state == .running }.count)
                        if store.connected.contains(.jira) { tab(.issues, "checklist", "Issues", store.issues.count) }
                        Spacer(minLength: 0)
                        ForEach(CodeProvider.allCases.filter { store.problems[$0] != nil }) { provider in
                            Text(verbatim: "\(provider.name): \(store.problems[provider]?.text ?? "")").font(.panel(9.5)).foregroundStyle(PanelColor.warning).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(width: 144)
                    FadingDivider()
                    list
                }
            }
        }
        .onAppear(perform: store.refreshIfOld)
    }

    private func tab(_ tab: CodeStore.Tab, _ symbol: String, _ title: LocalizedStringKey, _ count: Int) -> some View {
        let isSelected = store.tab == tab
        return Button { withAnimation(.smooth(duration: 0.2)) { store.tab = tab } } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 17)
                Text(title)
                Spacer()
                if count > 0 { Text(verbatim: "\(count)").font(.reading(11)).foregroundStyle(.white.opacity(0.55)) }
            }
            .font(.panel(12.5, .semibold))
            .foregroundStyle(.white.opacity(isSelected ? 1 : 0.6))
            .padding(.horizontal, 10).frame(height: 32)
            .background(.white.opacity(isSelected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(IslandPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var list: some View {
        let isEmpty = switch store.tab { case .reviews: store.reviews.isEmpty; case .builds: store.builds.isEmpty; case .issues: store.issues.isEmpty }
        if isEmpty {
            if store.isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PanelMessage(symbol: "checkmark.circle", title: store.tab == .builds ? "No builds to follow" : "Nothing waiting for you",
                             detail: store.tab == .builds ? "Say which repositories to follow in Settings, under Panels." : nil, tint: PanelColor.move)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 3) {
                    switch store.tab {
                    case .reviews: ForEach(store.reviews) { ReviewRow(review: $0) }
                    case .builds: ForEach(store.builds) { BuildRow(build: $0) }
                    case .issues: ForEach(store.issues) { IssueRow(issue: $0) }
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            .fadingEdges(top: 6)
        }
    }
}

private struct CodeRow<Leading: View, Detail: View, Trailing: View>: View {
    let title: String
    let page: URL
    @ViewBuilder let leading: Leading
    @ViewBuilder let detail: Detail
    @ViewBuilder let trailing: Trailing
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 11) {
            leading.frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.panel(12.5, .semibold))
                HStack(spacing: 5) { detail }.font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            trailing
            RoundIconButton(symbol: "arrow.up.right", title: "Open in the browser") {
                // The address came from a server, so only a web page may open.
                if page.scheme == "https" { NSWorkspace.shared.open(page) }
            }
        }
        .padding(.horizontal, 8).frame(height: 44)
        .background(.white.opacity(isHovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { isHovering = $0 }
    }
}

private struct ProviderTag: View {
    let provider: CodeProvider
    var body: some View {
        Text(verbatim: provider.name).font(.panel(9, .semibold)).foregroundStyle(provider.tint).padding(.horizontal, 6).padding(.vertical, 1.5).background(provider.tint.opacity(0.14), in: .capsule)
    }
}

private struct ReviewRow: View {
    let review: CodeReview
    var body: some View {
        CodeRow(title: review.title, page: review.page) {
            Image(systemName: review.isMine ? "person.crop.circle" : "eye.circle").font(.system(size: 19)).foregroundStyle(review.isMine ? .white.opacity(0.4) : PanelColor.event)
        } detail: {
            Text(verbatim: "\(review.repository) #\(review.number)")
            ProviderTag(provider: review.provider)
            if review.isDraft { Text("draft") }
            Text(verbatim: "· \(review.author) ·")
            Text(review.updated, format: .relative(presentation: .named))
        } trailing: { EmptyView() }
    }
}

private struct BuildRow: View {
    let build: CodeBuild
    var body: some View {
        CodeRow(title: build.repository, page: build.page) {
            switch build.state {
            case .running: ProgressView().controlSize(.small)
            case .passed: Image(systemName: "checkmark.circle.fill").font(.system(size: 19)).foregroundStyle(PanelColor.move)
            case .failed: Image(systemName: "xmark.circle.fill").font(.system(size: 19)).foregroundStyle(PanelColor.warning)
            case .other: Image(systemName: "minus.circle").font(.system(size: 19)).foregroundStyle(.white.opacity(0.4))
            }
        } detail: {
            ProviderTag(provider: build.provider)
            Text(verbatim: [build.name, build.branch].filter { !$0.isEmpty }.joined(separator: " · "))
            Text(verbatim: "·")
            Text(build.started, format: .relative(presentation: .named))
        } trailing: {
            if let length = build.length { Text(verbatim: PanelTime.clock(length)).font(.reading(11, .medium)).foregroundStyle(.white.opacity(0.5)) }
        }
    }
}

private struct IssueRow: View {
    let issue: CodeIssue
    @State private var moves: [IssueMove] = []

    var body: some View {
        CodeRow(title: issue.title, page: issue.page) {
            Image(systemName: "bookmark.fill").font(.system(size: 15)).foregroundStyle(CodeProvider.jira.tint)
        } detail: {
            Text(verbatim: [issue.id, issue.kind, issue.priority].filter { !$0.isEmpty }.joined(separator: " · "))
        } trailing: {
            Menu {
                if moves.isEmpty { Text("Loading…") }
                ForEach(moves) { move in Button(move.name) { Task { await CodeStore.shared.move(issue, to: move) } } }
            } label: {
                HStack(spacing: 4) { Text(verbatim: issue.status); Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)) }
                    .font(.panel(10.5, .semibold)).padding(.horizontal, 9).frame(height: 22).background(.white.opacity(0.12), in: .capsule)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .onHover { inside in if inside, moves.isEmpty { Task { moves = await CodeStore.shared.moves(of: issue) } } }
        }
    }
}
