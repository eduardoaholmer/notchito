//
//  AudioCapturePermission.swift
//  boringNotch
//
//  The "System Audio Recording" permission. macOS has no public way to check it, and without it a captured
//  app goes silent instead of failing, so nothing is captured until the system says that it was granted.
//

import Foundation

enum AudioCapturePermission {
    case granted, denied, undetermined
    /// The check is missing from this version of macOS.
    case unavailable

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let preflight = dlsym(framework, "TCCAccessPreflight").map { unsafeBitCast($0, to: Preflight.self) }
    private static let request = dlsym(framework, "TCCAccessRequest").map { unsafeBitCast($0, to: Request.self) }

    static var current: AudioCapturePermission {
        guard framework != nil, let preflight, request != nil else { return .unavailable }
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .undetermined
        }
    }

    static func ask() async -> AudioCapturePermission {
        guard framework != nil, let request else { return .unavailable }
        await withCheckedContinuation { continuation in
            request(service, nil) { _ in continuation.resume() }
        }
        return current
    }
}
