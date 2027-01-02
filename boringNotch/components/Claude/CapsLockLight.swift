//
//  CapsLockLight.swift
//  boringNotch
//
//  Tells with the Caps Lock light of the built-in keyboard that Claude Code needs you or finished.
//  It never turns Caps Lock itself on. The way to control the light comes from
//  pi-caps-blink (MIT), see THIRD_PARTY_LICENSES.
//

import CoreGraphics
import Foundation
import IOKit.hidsystem

/// In order of priority.
enum ClaudeSignal: Int, Comparable, CaseIterable, Sendable {
    case off, finished, needsUser

    static func < (first: ClaudeSignal, second: ClaudeSignal) -> Bool { first.rawValue < second.rawValue }

    /// Seconds on, off, on, off…, repeated. The light has no brightness, so only the rhythm changes.
    var rhythm: [Double] {
        switch self {
        case .off: return []
        case .finished: return [0.12, 2.4]
        case .needsUser: return [0.12, 0.12, 0.12, 0.8]
        }
    }
}

extension ClaudeSessionList {
    var signal: ClaudeSignal {
        sessions.map { session in
            switch session.state {
            case .idle, .working: return .off
            case .finished: return .finished
            case .needsApproval, .asking: return .needsUser
            }
        }.max() ?? .off
    }
}

// Exported by IOKit but missing from the public headers. Type 2 is a passive client: it can set
// properties of the keyboard and gets no keystrokes.
@_silgen_name("IOHIDEventSystemClientCreateWithType")
private func createPassiveClient(
    _ allocator: CFAllocator?, _ type: UInt32, _ options: CFDictionary?
) -> IOHIDEventSystemClient?

final class CapsLockLight: @unchecked Sendable {
    private enum Mode: String { case on = "On", off = "Off", system = "Auto" }

    private let queue = DispatchQueue(label: "caps-lock-light", qos: .userInteractive)
    private lazy var client = createPassiveClient(kCFAllocatorDefault, 2, nil)
    private var signal = ClaudeSignal.off
    private var playing = 0 // Changes with each signal, so the one before stops.

    init() {
        queue.async { self.set(.system) } // Clears what a crash may have left on.
    }

    func show(_ new: ClaudeSignal) {
        queue.async {
            guard new != self.signal else { return }
            self.signal = new
            self.playing += 1
            if new == .off { self.set(.system) } else { self.step(0, of: self.playing) }
        }
    }

    /// Gives the light back to macOS before returning.
    func release() {
        queue.sync {
            signal = .off
            playing += 1
            set(.system)
        }
    }

    private func step(_ index: Int, of number: Int) {
        guard number == playing else { return }
        let rhythm = signal.rhythm
        // While Caps Lock is really on, the light says only that.
        let isCapsLockOn = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
        set(isCapsLockOn ? .system : index.isMultiple(of: 2) ? .on : .off)
        queue.asyncAfter(deadline: .now() + rhythm[index]) { self.step((index + 1) % rhythm.count, of: number) }
    }

    private func set(_ mode: Mode) {
        guard let client, let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient]
        else { return }
        for service in services where IOHIDServiceClientConformsTo(service, 0x01, 0x06) != 0 {
            let isBuiltIn = IOHIDServiceClientCopyProperty(service, "Built-In" as CFString) as? NSNumber
            guard isBuiltIn?.boolValue == true else { continue }
            _ = IOHIDServiceClientSetProperty(service, "HIDCapsLockLED" as CFString, mode.rawValue as NSString)
        }
    }
}
