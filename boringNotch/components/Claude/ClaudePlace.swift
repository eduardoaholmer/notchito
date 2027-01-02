//
//  ClaudePlace.swift
//  boringNotch
//
//  Where a Claude Code session runs: Herdr, a terminal or editor, or the Claude app.
//

import AppKit
import Darwin

enum ClaudePlace: Hashable, Sendable {
    case herdr(terminal: String?)
    case claudeApp
    case app(bundleID: String, name: String)
    case unknown

    static let herdrID = "dev.herdr.app"
    static let claudeID = "com.anthropic.claudefordesktop"

    var bundleID: String? {
        switch self {
        case .herdr: return Self.herdrID
        case .claudeApp: return Self.claudeID
        case .app(let bundleID, _): return bundleID
        case .unknown: return nil
        }
    }

    var name: String? {
        switch self {
        case .herdr: return "Herdr"
        case .claudeApp: return "Claude"
        case .app(_, let name): return name
        case .unknown: return nil
        }
    }

    /// Goes by the processes above the session, nearest first. The environment alone misleads: Herdr calls
    /// itself "ghostty", and an editor opened from inside it inherits its variables.
    static func find(
        entrypoint: String?, ancestors: [String], herdrTerminal: String?,
        app: (_ bundlePath: String) -> (bundleID: String, name: String)?
    ) -> ClaudePlace {
        if entrypoint == "claude-desktop" { return .claudeApp }
        for path in ancestors {
            let program = (path as NSString).lastPathComponent
            if program == "herdr-core" || program == "hc" { return .herdr(terminal: herdrTerminal) }
            // Claude Code itself comes in a claude.app, with a small c.
            guard program != "claude", let end = path.range(of: ".app/"),
                  let found = app(path[..<end.lowerBound] + ".app") else { continue }
            return found.bundleID == claudeID ? .claudeApp : .app(bundleID: found.bundleID, name: found.name)
        }
        return .unknown
    }

    static func find(_ file: ClaudeSessionFile) -> ClaudePlace {
        find(
            entrypoint: file.entrypoint, ancestors: ClaudeProcess.ancestors(of: file.pid),
            herdrTerminal: ClaudeProcess.variable("HC_TERMINAL_ID", of: file.pid)
        ) { path in
            guard let bundleID = Bundle(path: path)?.bundleIdentifier else { return nil }
            let name = FileManager.default.displayName(atPath: path)
            return (bundleID, name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
        }
    }
}

enum ClaudeProcess {
    static func info(_ pid: pid_t) -> (parent: pid_t, started: Date)? {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_starttime
        return (info.kp_eproc.e_ppid,
                Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000))
    }

    static func ancestors(of pid: pid_t) -> [String] {
        var paths: [String] = []
        var next = info(pid)?.parent ?? 0
        while next > 1, paths.count < 30 {
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            if proc_pidpath(next, &buffer, UInt32(buffer.count)) > 0 { paths.append(String(cString: buffer)) }
            next = info(next)?.parent ?? 0
        }
        return paths
    }

    /// One variable of its environment. The others can hold secrets, so they never become text.
    static func variable(_ variable: String, of pid: pid_t) -> String? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        let prefix = Array("\(variable)=".utf8)
        return bytes[4..<size].split(separator: 0).first { $0.starts(with: prefix) }
            .map { String(decoding: $0.dropFirst(prefix.count), as: UTF8.self) }
    }
}

/// Herdr knows the name of each of its tabs and whether you have looked at it.
enum HerdrTab {
    struct Status: Sendable {
        var label: String?
        var isSeen: Bool
    }

    private struct Answer: Decodable {
        struct Report: Decodable { var state: String }
        var turn: Int?
        var labels: [String: String]?
        var status: Report?
    }

    private static let program = [".local/bin/herdr-core", ".local/share/herdr-core/current/Contents/MacOS/herdr-core"]
        .map { NSHomeDirectory() + "/" + $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }

    /// Nil when Herdr does not answer. It blocks, so never call it from the main thread.
    static func status(of terminal: String) -> Status? {
        guard let program, terminal.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["get", terminal, "--json"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { process.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let answer = try? JSONDecoder().decode(Answer.self, from: data)
        else { return nil }
        let isSeen = answer.turn.map { answer.labels?["herdr.seen"] == String($0) } ?? false
        return Status(label: answer.labels?["where"], isSeen: isSeen && answer.status?.state != "working")
    }
}
