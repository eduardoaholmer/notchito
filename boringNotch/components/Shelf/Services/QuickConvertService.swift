//
//  QuickConvertService.swift
//  boringNotch
//
//  Handles images and PDFs dropped on a format tile. The app is sandboxed, so saving next to
//  the original needs the user to grant access to that folder; this is asked once per folder.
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

    @Published private(set) var status: [QuickConvertFormat: Status] = [:]
    private var resetTasks: [QuickConvertFormat: Task<Void, Never>] = [:]

    private init() {}

    func convert(_ providers: [NSItemProvider], to format: QuickConvertFormat) async {
        guard status[format] != .working else { return }
        resetTasks[format]?.cancel()
        status[format] = .working
        SharingStateManager.shared.beginInteraction()
        defer { SharingStateManager.shared.endInteraction() }

        var allSucceeded = !providers.isEmpty
        for provider in providers {
            do {
                guard let url = await provider.extractFileURL() else {
                    throw ImageFileConverterError.notAnImage
                }
                try await convert(url, to: format)
            } catch {
                NSLog("Quick convert failed: \(error.localizedDescription)")
                allSucceeded = false
            }
        }

        status[format] = allSucceeded ? .done : .failed
        resetTasks[format] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.status[format] = .idle
        }
    }

    private func convert(_ url: URL, to format: QuickConvertFormat) async throws {
        do {
            try await Self.run(url, to: format)
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            let folder = url.deletingLastPathComponent()
            guard let granted = savedAccess(to: folder) ?? requestAccess(to: folder) else { throw error }
            try await granted.accessSecurityScopedResource { _ in try await Self.run(url, to: format) }
        }
    }

    private nonisolated static func run(_ url: URL, to format: QuickConvertFormat) async throws {
        try await Task.detached(priority: .userInitiated) {
            _ = try url.accessSecurityScopedResource { try ImageFileConverter.convert($0, to: format) }
        }.value
    }

    // MARK: - Folder access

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
