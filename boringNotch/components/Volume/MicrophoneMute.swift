//
//  MicrophoneMute.swift
//  boringNotch
//
//  Mutes every microphone that allows it, because apps can pick one that is not the default.
//  The mute switch alone does not cut the sound on many Macs, so the input level goes to zero with it.
//

import CoreAudio
import Defaults
import SwiftUI
import Toolkit

/// How a microphone was before it was muted. Saved, so that it can be put back even after a crash.
struct MicrophoneLevels: Codable, Equatable, Sendable {
    var mute: UInt32?
    /// By channel, where 0 is the whole device.
    var volumes: [UInt32: Float]
}

@MainActor
final class MicrophoneMute: ObservableObject {
    static let shared = MicrophoneMute()

    enum State: Equatable {
        case live, muted
        /// Mute is on, but the microphone in use, such as an iPhone, has no mute control.
        case notCovered(String)
    }

    @Published private(set) var state = State.live
    /// The microphone that could not be muted, shown for a moment.
    @Published private(set) var failedName: String?

    /// What the closed notch shows. A failure shows up there too, since the shortcut works with the notch closed.
    var notice: State? {
        if let failedName { return .notCovered(failedName) }
        return state == .live ? nil : state
    }

    private var isWanted = false
    private var generation = 0
    private var observers: [AudioPropertyObserver] = []
    private var levelObservers: [AudioPropertyObserver] = []
    private var sweepTask: Task<Void, Never>?
    private var failureTask: Task<Void, Never>?

    /// Core Audio can take long to answer while a device connects, and two sweeps must never overlap.
    private nonisolated static let queue = DispatchQueue(label: "notchito.microphone", qos: .userInitiated)

    private init() {}

    /// Puts back what a crash left muted.
    func restoreAfterCrash() {
        if !Defaults[.mutedMicrophones].isEmpty { sweep() }
    }

    func toggle() {
        guard !Toolkit.runs(.microphone) else { return Toolkit.toggleMicrophone() }
        isWanted.toggle()
        failedName = nil
        sweep(isRequest: true)
    }

    /// The Toolkit's mute is taking over.
    func standDown() {
        guard isWanted else { return }
        isWanted = false
        sweep()
    }

    /// The app is about to quit, and nobody would know why the microphone is silent.
    func restoreBeforeQuitting() {
        generation += 1
        isWanted = false
        let done = DispatchSemaphore(value: 0)
        Self.queue.async {
            _ = Self.apply(muted: false)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    // MARK: - Applying

    private struct Result: Sendable {
        var devices: [AudioObjectID]
        var defaultName: String?
        var isDefaultSilent: Bool
        var hasPendingDevices: Bool
    }

    private func sweep(isRequest: Bool = false) {
        generation += 1
        let (generation, muted) = (generation, isWanted)
        Self.queue.async {
            let result = Self.apply(muted: muted)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finish(result, generation: generation, isRequest: isRequest) }
            }
        }
    }

    private func finish(_ result: Result, generation: Int, isRequest: Bool) {
        guard generation == self.generation else { return }
        if isWanted, isRequest, !result.isDefaultSilent {
            // Better to say no than to look muted while the microphone is open.
            isWanted = false
            showFailure(result.defaultName ?? "")
            sweep()
            return
        }
        withAnimation(.smooth) {
            state = !isWanted ? .live : result.isDefaultSilent ? .muted : .notCovered(result.defaultName ?? "")
        }
        observe(result)
    }

    private func showFailure(_ name: String) {
        failedName = name
        failureTask?.cancel()
        failureTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.failedName = nil
        }
    }

    /// While muted, follows microphones that come and go and apps that raise the level again.
    private func observe(_ result: Result) {
        guard isWanted || result.hasPendingDevices else {
            observers = []
            levelObservers = []
            return
        }
        if observers.isEmpty {
            observers = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map { selector in
                AudioPropertyObserver(AudioProperty.system, selector) { [weak self] in self?.scheduleSweep() }
            }
        }
        levelObservers = !isWanted ? [] : result.devices.flatMap { device in
            [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar].map { selector in
                AudioPropertyObserver(device, selector, scope: kAudioObjectPropertyScopeInput) { [weak self] in self?.scheduleSweep() }
            }
        }
    }

    private func scheduleSweep() {
        sweepTask?.cancel()
        sweepTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.sweep()
        }
    }

    // MARK: - On the audio queue

    private nonisolated static func apply(muted: Bool) -> Result {
        var saved = Defaults[.mutedMicrophones]
        let devices = AudioProperty.objects(AudioProperty.system, kAudioHardwarePropertyDevices).filter {
            !AudioProperty.objects($0, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty
        }
        for device in devices {
            guard let uid = AudioProperty.string(device, kAudioDevicePropertyDeviceUID) else { continue }
            if muted {
                let levels = levels(of: device)
                guard levels.mute != nil || !levels.volumes.isEmpty else { continue }
                if saved[uid] == nil {
                    saved[uid] = levels
                    // Saved before the change, so that a crash in between can still be undone.
                    Defaults[.mutedMicrophones] = saved
                }
                silence(device, levels)
            } else if let levels = saved[uid] {
                restore(device, levels)
                saved[uid] = nil
            }
        }
        // What is left belongs to microphones that are unplugged now. They are put back when they return.
        Defaults[.mutedMicrophones] = saved

        var input = AudioObjectID(kAudioObjectUnknown)
        _ = AudioProperty.read(AudioProperty.system, kAudioHardwarePropertyDefaultInputDevice, into: &input)
        let current = input == kAudioObjectUnknown ? nil : levels(of: input)
        return Result(
            devices: devices,
            defaultName: AudioProperty.string(input, kAudioObjectPropertyName),
            isDefaultSilent: current.map(isSilent) ?? false,
            hasPendingDevices: !saved.isEmpty)
    }

    /// Only the controls that can be changed.
    nonisolated static func levels(of device: AudioObjectID) -> MicrophoneLevels {
        let scope = kAudioObjectPropertyScopeInput
        var levels = MicrophoneLevels(volumes: [:])
        var mute: UInt32 = 0
        if AudioProperty.isSettable(device, kAudioDevicePropertyMute, scope: scope),
           AudioProperty.read(device, kAudioDevicePropertyMute, scope: scope, into: &mute) { levels.mute = mute }
        // Devices have one level for everything or one for each channel.
        for elements in [[kAudioObjectPropertyElementMain], Array(1...8)] where levels.volumes.isEmpty {
            for element in elements {
                var volume: Float = 0
                if AudioProperty.isSettable(device, kAudioDevicePropertyVolumeScalar, scope: scope, element: element),
                   AudioProperty.read(device, kAudioDevicePropertyVolumeScalar, scope: scope, element: element, into: &volume) {
                    levels.volumes[element] = volume
                }
            }
        }
        return levels
    }

    /// Every control the microphone has must agree.
    nonisolated static func isSilent(_ levels: MicrophoneLevels) -> Bool {
        guard levels.mute != nil || !levels.volumes.isEmpty else { return false }
        return levels.mute != 0 && levels.volumes.values.allSatisfy { $0 == 0 }
    }

    private nonisolated static func silence(_ device: AudioObjectID, _ current: MicrophoneLevels) {
        if current.mute == 0 { set(device, kAudioDevicePropertyMute, UInt32(1)) }
        for (element, volume) in current.volumes where volume != 0 {
            set(device, kAudioDevicePropertyVolumeScalar, Float(0), element: element)
        }
    }

    private nonisolated static func restore(_ device: AudioObjectID, _ levels: MicrophoneLevels) {
        for (element, volume) in levels.volumes { set(device, kAudioDevicePropertyVolumeScalar, volume, element: element) }
        if let mute = levels.mute { set(device, kAudioDevicePropertyMute, mute) }
    }

    private nonisolated static func set<T>(
        _ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) {
        AudioProperty.write(device, selector, scope: kAudioObjectPropertyScopeInput, element: element, value)
    }
}

/// The muted microphone beside the closed notch. The other side keeps what it would cover.
struct MicrophoneActivityView: View {
    static let sideWidth: CGFloat = 32

    let state: MicrophoneMute.State
    let isClaudeWorking: Bool
    let isKeptAwake: Bool
    let notchWidth: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: state == .muted ? "mic.slash.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(state == .muted ? .red : .orange)
                .padding(.leading, 8)
                .frame(width: Self.sideWidth, alignment: .leading)
                .accessibilityLabel(state == .muted ? Text("Microphone muted") : Text("This microphone can't be muted"))
            Color.black.frame(width: notchWidth)
            Group {
                if isClaudeWorking {
                    ClaudeBurst(animated: true).frame(width: max(0, height - 14), height: max(0, height - 14))
                } else if isKeptAwake {
                    Image(systemName: "cup.and.saucer.fill").foregroundStyle(.yellow)
                } else {
                    Color.clear
                }
            }
            .padding(.trailing, 8)
            .frame(width: Self.sideWidth, alignment: .trailing)
        }
        .font(.system(.subheadline, design: .rounded).weight(.semibold))
        .frame(height: height)
    }
}
