//
//  AudioApp.swift
//  boringNotch
//
//  An open app that uses sound, with all of its audio processes. Browsers, for example, play from helpers.
//

import AppKit
import CoreAudio

struct AudioApp: Identifiable, Equatable, Sendable {
    /// The bundle identifier, or the name of an app without one. Volumes are saved under it.
    let id: String
    let name: String
    let pid: pid_t
    var processes: [AudioObjectID]
    var isPlaying: Bool

    /// Meeting apps leave their own sound out of a shared screen, which stops working if Notchito plays it for them.
    /// Music production apps need the exact timing of the device.
    var canChangeVolume: Bool { Self.canChangeVolume(id) }

    static func canChangeVolume(_ id: String) -> Bool {
        let id = id.lowercased()
        return !untouched.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    private static let untouched = [
        "us.zoom", "com.hnc.discord", "com.hnc.discordptb", "com.hnc.discordcanary", "com.hnc.discorddevelopment",
        "com.microsoft.teams", "com.microsoft.teams2",
        "com.apple.logic10", "com.apple.logic", "com.apple.garageband", "com.apple.garageband10", "com.apple.mainstage", "com.apple.mainstage3",
        "com.ableton", "com.avid", "com.cockos.reaper", "com.steinberg", "com.presonus", "com.bitwig", "com.image-line", "com.motu",
    ]

    /// The app that macOS holds responsible for a process, as when Safari plays from a WebKit helper.
    private static let responsiblePid = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }

    static func running() -> [AudioApp] {
        var apps: [pid_t: AudioApp] = [:]
        for process in AudioProperty.objects(AudioProperty.system, kAudioHardwarePropertyProcessObjectList) {
            var pid: pid_t = -1
            guard AudioProperty.read(process, kAudioProcessPropertyPID, into: &pid), pid > 0,
                  pid != ProcessInfo.processInfo.processIdentifier, let (owner, app) = owner(of: pid) else { continue }
            var running: UInt32 = 0
            _ = AudioProperty.read(process, kAudioProcessPropertyIsRunningOutput, into: &running)

            if apps[owner] == nil {
                // Some names start with an invisible direction mark.
                let name = (app.localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
                guard let id = app.bundleIdentifier ?? (name.isEmpty ? nil : name) else { continue }
                apps[owner] = AudioApp(id: id, name: name.isEmpty ? id : name, pid: owner, processes: [], isPlaying: false)
            }
            apps[owner]?.processes.append(process)
            if running != 0 { apps[owner]?.isPlaying = true }
        }

        // Two copies of one app share a volume, so they share a row too.
        var rows: [String: AudioApp] = [:]
        for app in apps.values.sorted(by: { $0.pid < $1.pid }) {
            rows[app.id, default: AudioApp(id: app.id, name: app.name, pid: app.pid, processes: [], isPlaying: false)]
                .processes += app.processes
            if app.isPlaying { rows[app.id]?.isPlaying = true }
        }
        return rows.values.map { app in
            var app = app
            app.processes.sort()
            return app
        }
        .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// Only apps with a Dock icon. An app playing its own sound comes before the one that opened it.
    private static func owner(of pid: pid_t) -> (pid_t, NSRunningApplication)? {
        for candidate in [pid, responsiblePid?(pid) ?? -1] where candidate > 0 {
            if let app = NSRunningApplication(processIdentifier: candidate), app.activationPolicy == .regular {
                return (candidate, app)
            }
        }
        return nil
    }
}
