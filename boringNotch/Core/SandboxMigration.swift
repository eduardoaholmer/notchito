//
//  SandboxMigration.swift
//  boringNotch
//
//  Notchito used to run in the sandbox, where macOS keeps the settings and files of an app in a
//  folder of its own. This brings them along the first time that it runs outside of it.
//

import Foundation

enum SandboxMigration {
    static let doneKey = "movedOutOfSandbox"

    static func run() {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil,
              let bundleID = Bundle.main.bundleIdentifier,
              let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        let old = library.appendingPathComponent("Containers/\(bundleID)/Data/Library", isDirectory: true)
        do {
            try move(from: old, to: library, bundleID: bundleID, defaults: .standard)
        } catch {
            // Without the mark it tries again at the next launch.
            NSLog("Could not bring the settings out of the sandbox: \(error)")
        }
    }

    /// Copies what the new places do not have yet. The old folder stays as it is.
    static func move(from old: URL, to library: URL, bundleID: String, defaults: UserDefaults) throws {
        guard !defaults.bool(forKey: doneKey) else { return }

        if let data = try contents(of: old.appendingPathComponent("Preferences/\(bundleID).plist")) {
            let settings = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
            let current = defaults.persistentDomain(forName: bundleID) ?? [:]
            for (key, value) in settings where current[key] == nil {
                defaults.set(value, forKey: key)
            }
        }

        let shelf = "Application Support/boringNotch/Shelf/items.json"
        let newShelf = library.appendingPathComponent(shelf)
        if !FileManager.default.fileExists(atPath: newShelf.path), let data = try contents(of: old.appendingPathComponent(shelf)) {
            try FileManager.default.createDirectory(at: newShelf.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: newShelf, options: .atomic)
        }

        defaults.set(true, forKey: doneKey)
    }

    /// Nil when there is no such file. Throws when it is there but could not be read.
    private static func contents(of file: URL) throws -> Data? {
        do {
            return try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }
}
