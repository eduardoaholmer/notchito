// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import Combine
import SwiftUI

/// Something under way that the closed island keeps in sight: a sign on one
/// side of the camera and a reading on the other.
public struct ToolkitActivity: Equatable {
    public enum Reading: Equatable {
        case text(String)
        /// Counted up from this moment, by the view that shows it.
        case since(Date)
        /// From 0 to 1.
        case progress(Double)
    }

    public let page: ToolkitPage
    public let symbol: String
    public let tint: Color
    public let title: String
    public let reading: Reading
}

public final class ToolkitActivityCenter: ObservableObject {
    public static let shared = ToolkitActivityCenter()

    @Published public private(set) var current: ToolkitActivity?
    private var subscriptions = Set<AnyCancellable>()
    private var clock: Timer?

    private init() {}

    /// Follows only the services that are on, so nothing else comes to life.
    func sync() {
        subscriptions.removeAll()
        clock?.invalidate()
        clock = nil
        let changed = { [weak self] in
            // The services publish before their value changes.
            DispatchQueue.main.async { self?.refresh() }
        }
        if ToolkitPage.watch.isAvailable {
            NotchWatchService.shared.objectWillChange.sink { _ in changed() }.store(in: &subscriptions)
        }
        if ToolkitPage.downloads.isAvailable {
            NotchDownloadService.shared.$items.sink { _ in changed() }.store(in: &subscriptions)
        }
        if ToolkitPage.agents.isAvailable, Self.followsAgents {
            AgentUsageService.shared.$snapshot.sink { _ in changed() }.store(in: &subscriptions)
        }
        refresh()
    }

    func stop() {
        subscriptions.removeAll()
        current = nil
    }

    private static var followsAgents: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.notchAgentsLiveActivity)
    }

    private func refresh() {
        guard !subscriptions.isEmpty else {
            if current != nil { current = nil }
            return
        }
        let next = watch ?? download ?? agents
        if current != next { current = next }
    }

    private var watch: ToolkitActivity? {
        guard ToolkitPage.watch.isAvailable else { return nil }
        let service = NotchWatchService.shared
        switch service.state {
        case .watching, .hidden:
            return ToolkitActivity(page: .watch, symbol: service.state == .hidden ? "eye.slash" : "eye", tint: .purple,
                                   title: ToolkitPage.watch.title, reading: .text(service.headline))
        case .idle, .finished: return nil
        }
    }

    private var download: ToolkitActivity? {
        guard ToolkitPage.downloads.isAvailable,
              let item = NotchDownloadService.shared.items.first(where: { $0.active && !$0.completed }) else { return nil }
        let reading: ToolkitActivity.Reading
        if let fraction = item.fraction {
            reading = .progress(fraction)
        } else {
            reading = .text(item.receivedBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
        }
        return ToolkitActivity(page: .downloads, symbol: "arrow.down.circle.fill", tint: .white, title: item.name, reading: reading)
    }

    /// Claude has its own sign in Notchito's island.
    private var agents: ToolkitActivity? {
        guard ToolkitPage.agents.isAvailable, Self.followsAgents else { return nil }
        let live = AgentUsageService.shared.snapshot.live.filter { !ToolkitHost.showsClaude() || $0.provider != .claude }
        guard let session = live.min(by: { $0.started < $1.started }) else { return nil }
        return ToolkitActivity(page: .agents, symbol: session.provider.symbol, tint: session.provider.tint,
                               title: session.provider.displayName, reading: .since(session.started))
    }
}
