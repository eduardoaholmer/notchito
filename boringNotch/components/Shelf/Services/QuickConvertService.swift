//
//  QuickConvertService.swift
//  boringNotch
//
//  Handles files dropped on a tile in the shelf. When macOS does not
//  allow saving next to the original, access to that folder is asked for, once per folder.
//

import AppKit
import Defaults
import Foundation

@MainActor
final class QuickConvertService: ObservableObject {
    static let shared = QuickConvertService()

    enum Status: Equatable {
        case idle, working, done, failed
    }

    @Published private(set) var status: [FileAction: Status] = [:]
    private var resetTasks: [FileAction: Task<Void, Never>] = [:]

    private init() {}

    func perform(_ action: FileAction, on providers: [NSItemProvider]) async {
        guard status[action] != .working else { return }
        resetTasks[action]?.cancel()
        status[action] = .working
        SharingStateManager.shared.beginInteraction()
        defer { SharingStateManager.shared.endInteraction() }

        var allSucceeded = !providers.isEmpty
        var urls: [URL] = []
        for provider in providers {
            if let url = await provider.extractFileURL() { urls.append(url) } else { allSucceeded = false }
        }
        // These take all the files at once. The others go one by one, so one bad file doesn't stop the rest.
        var folder: URL?
        if action == .move || action == .copy {
            folder = urls.isEmpty ? nil : chooseFolder(for: action)
            if folder == nil {
                status[action] = .idle
                return
            }
        }
        let batches = action.isForAll ? [urls] : urls.map { [$0] }
        for batch in batches where !batch.isEmpty {
            do {
                if let folder {
                    try await Self.withAccess(to: batch) {
                        if action == .move { try FileActions.move(batch[0], to: folder) } else { try FileActions.copy(batch[0], to: folder) }
                    }
                } else {
                    try await perform(action, on: batch)
                }
            } catch {
                NSLog("File action failed: \(error)")
                allSucceeded = false
            }
        }

        status[action] = allSucceeded ? .done : .failed
        resetTasks[action] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.status[action] = .idle
        }
    }

    private func perform(_ action: FileAction, on urls: [URL]) async throws {
        if action == .copyText {
            let text = try await Self.withAccess(to: urls) { try FileActions.text(in: urls) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return
        }
        let work: @Sendable () throws -> Void = {
            if action == .mergePDF { _ = try FileActions.mergePDF(urls) } else if action == .zip { try FileActions.zip(urls) } else { try FileActions.run(action, on: urls[0]) }
        }
        do {
            try await Self.withAccess(to: urls, work)
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            // A merged file goes beside the first one by name, which can be in any of these folders.
            var granted: [URL] = []
            for folder in Set(urls.map { $0.deletingLastPathComponent() }) {
                guard let access = savedAccess(to: folder) ?? requestAccess(to: folder) else { throw error }
                granted.append(access)
            }
            try await Self.withAccess(to: urls + granted, work)
        }
    }

    private nonisolated static func withAccess<T: Sendable>(
        to urls: [URL], _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
            return try work()
        }.value
    }

    // MARK: - Folder access

    private func chooseFolder(for action: FileAction) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = action == .move ? String(localized: "Where should the files be moved to?") : String(localized: "Where should the files be copied to?")
        panel.prompt = action == .move ? String(localized: "Move") : String(localized: "Copy")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func savedAccess(to folder: URL) -> URL? {
        Defaults[.convertFolderBookmarks].lazy
            .compactMap { Bookmark(data: $0).resolveURL() }
            .first { Self.contains($0, folder) }
    }

    private func requestAccess(to folder: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.message = String(localized: "Allow saving converted files in this folder. You only need to do this once per folder.")
        panel.prompt = String(localized: "Allow")
        NSApp.activate(ignoringOtherApps: true)

        guard panel.runModal() == .OK, let chosen = panel.url, Self.contains(chosen, folder) else { return nil }
        if let bookmark = try? Bookmark(url: chosen) {
            Defaults[.convertFolderBookmarks].append(bookmark.data)
        }
        return chosen
    }

    private static func contains(_ parent: URL, _ child: URL) -> Bool {
        let parentParts = parent.resolvingSymlinksInPath().pathComponents
        return child.resolvingSymlinksInPath().pathComponents.starts(with: parentParts)
    }
}
