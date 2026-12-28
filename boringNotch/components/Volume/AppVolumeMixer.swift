//
//  AppVolumeMixer.swift
//  boringNotch
//
//  Keeps the volume of each app and runs an engine for the ones below 100%. Apps at 100% are never touched.
//

import AppKit
import CoreAudio
import Defaults
import Toolkit

@available(macOS 14.4, *)
@MainActor
final class AppVolumeMixer: ObservableObject {
    static let shared = AppVolumeMixer()

    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var permission = AudioCapturePermission.current
    /// From 0 to 1, by app. Apps at full volume are left out.
    @Published private(set) var volumes = Defaults[.appVolumes]

    private struct Configuration: Equatable {
        let processes: [AudioObjectID]
        let deviceUID: String
        let deviceFormat: DeviceFormat
    }

    private struct DeviceFormat: Equatable {
        var sampleRate = 0.0
        var channels: [UInt32] = []

        static func read(_ device: AudioObjectID) -> DeviceFormat {
            var format = DeviceFormat()
            _ = AudioProperty.read(device, kAudioDevicePropertyNominalSampleRate, into: &format.sampleRate)
            for stream in AudioProperty.objects(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput) {
                var description = AudioStreamBasicDescription()
                _ = AudioProperty.read(stream, kAudioStreamPropertyVirtualFormat, into: &description)
                format.channels.append(description.mChannelsPerFrame)
            }
            return format
        }
    }

    private struct Running {
        let engine: AppVolumeEngine
        let configuration: Configuration
    }

    private var running: [String: Running] = [:]
    private var building: [String: (token: UUID, configuration: Configuration)] = [:]
    private var failed: [String: Configuration] = [:]
    private var restTasks: [String: Task<Void, Never>] = [:]
    private var volumesBeforeMute: [String: Double] = [:]

    private var isStarted = false
    private var isTabOpen = false
    private var systemObservers: [AudioPropertyObserver] = []
    private var deviceObservers: [AudioPropertyObserver] = []
    private var processObservers: [AudioObjectID: AudioPropertyObserver] = [:]
    private var observedDevice: AudioObjectID?
    private var deviceUID: String?
    private var deviceFormat = DeviceFormat()
    private var refreshTask: Task<Void, Never>?

    private init() {}

    // MARK: - Lifecycle

    /// Applies the volumes saved earlier. Does nothing when there are none.
    func restore() {
        if !volumes.isEmpty { start() }
    }

    /// The Toolkit's mixer is taking over. The volumes stay saved for when it is switched off again.
    func standDown() {
        for id in Set(running.keys).union(building.keys) { discard(id) }
    }

    func tabOpened() {
        isTabOpen = true
        permission = .current
        start()
        refresh()
    }

    func tabClosed() {
        isTabOpen = false
        stopIfUnused()
    }

    private func start() {
        guard !isStarted else { return }
        isStarted = true
        systemObservers = [
            AudioPropertyObserver(AudioProperty.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refresh() },
            AudioPropertyObserver(AudioProperty.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.refresh() },
        ]
        refresh()
    }

    private func stopIfUnused() {
        guard isStarted, !isTabOpen, volumes.isEmpty, running.isEmpty, building.isEmpty else { return }
        isStarted = false
        refreshTask?.cancel()
        systemObservers = []
        deviceObservers = []
        processObservers = [:]
        observedDevice = nil
    }

    // MARK: - Actions

    func volume(of app: AudioApp) -> Double {
        volumes[app.id] ?? 1
    }

    func setVolume(_ volume: Double, for app: AudioApp) {
        guard app.canChangeVolume else { return }
        // The end of the slider counts as full volume.
        volumes[app.id] = volume > 0.99 ? nil : max(0, volume)
        Defaults[.appVolumes] = volumes
        reconcile()
    }

    func toggleMute(_ app: AudioApp) {
        let current = volume(of: app)
        if current > 0 {
            volumesBeforeMute[app.id] = current
            setVolume(0, for: app)
        } else {
            setVolume(volumesBeforeMute.removeValue(forKey: app.id) ?? 1, for: app)
        }
    }

    func askPermission() {
        Task {
            permission = await AudioCapturePermission.ask()
            reconcile()
        }
    }

    // MARK: - What is playing

    /// Several changes tend to arrive together, so this waits a moment for the last one.
    private func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let apps = await Task.detached(priority: .userInitiated) { AudioApp.running() }.value
            guard !Task.isCancelled, let self, self.isStarted else { return }
            self.apply(apps)
        }
    }

    private func apply(_ apps: [AudioApp]) {
        if self.apps != apps { self.apps = apps }
        observeDevice()

        let processes = Set(apps.flatMap(\.processes))
        processObservers = processObservers.filter { processes.contains($0.key) }
        for process in processes where processObservers[process] == nil {
            processObservers[process] = AudioPropertyObserver(process, kAudioProcessPropertyIsRunningOutput) { [weak self] in
                self?.refresh()
            }
        }
        reconcile()
    }

    private func observeDevice() {
        let device = AudioProperty.defaultOutputDevice()
        guard device != observedDevice || deviceUID == nil else { return }
        observedDevice = device
        deviceUID = device.flatMap { AudioProperty.string($0, kAudioDevicePropertyDeviceUID) }
        guard let device else { return deviceObservers = [] }
        deviceFormat = .read(device)
        // A Bluetooth headset, for example, changes its format when a call starts.
        let changed: @MainActor () -> Void = { [weak self] in
            guard let self, self.observedDevice == device else { return }
            let format = DeviceFormat.read(device)
            guard format != self.deviceFormat else { return }
            self.deviceFormat = format
            self.reconcile()
        }
        deviceObservers = [
            AudioPropertyObserver(device, kAudioDevicePropertyNominalSampleRate, onChange: changed),
            AudioPropertyObserver(device, kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeOutput, onChange: changed),
        ]
    }

    // MARK: - Engines

    /// Loudness is not linear, so half of the slider is a quarter of the level.
    private func gain(for id: String) -> Float {
        let volume = volumes[id] ?? 1
        return Float(volume * volume)
    }

    private func reconcile() {
        let byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        for id in Set(running.keys).union(building.keys) where !needsEngine(byID[id]) { discard(id) }

        for app in apps where needsEngine(app) {
            guard let deviceUID else { continue }
            let configuration = Configuration(processes: app.processes, deviceUID: deviceUID, deviceFormat: deviceFormat)
            running[app.id]?.engine.gain = gain(for: app.id)
            if running[app.id]?.configuration == configuration {
                // A newer build was on its way for a change that has been undone.
                building[app.id] = nil
                scheduleRest(app)
            } else if building[app.id]?.configuration != configuration, failed[app.id] != configuration {
                build(app.id, configuration)
            }
        }
        failed = failed.filter { byID[$0.key] != nil }
        stopIfUnused()
    }

    private func needsEngine(_ app: AudioApp?) -> Bool {
        guard let app, permission == .granted, app.canChangeVolume, !Toolkit.runs(.appVolumes) else { return false }
        // Back at 100%, the engine stays until the sound ends, because taking it away can click.
        return volumes[app.id] != nil || (app.isPlaying && running[app.id] != nil)
    }

    private func build(_ id: String, _ configuration: Configuration) {
        let token = UUID()
        building[id] = (token, configuration)
        let gain = gain(for: id)
        DispatchQueue.global(qos: .userInitiated).async {
            let engine = AppVolumeEngine(processes: configuration.processes, deviceUID: configuration.deviceUID, gain: gain)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.install(engine, for: id, token: token, configuration) }
            }
        }
    }

    private func install(_ engine: AppVolumeEngine?, for id: String, token: UUID, _ configuration: Configuration) {
        guard building[id]?.token == token else {
            engine?.stop()
            return
        }
        building[id] = nil
        // The new engine is already playing, so the app never jumps back to full volume in between.
        running.removeValue(forKey: id)?.engine.stop()
        if let engine {
            engine.gain = gain(for: id)
            running[id] = Running(engine: engine, configuration: configuration)
            failed[id] = nil
        } else {
            NSLog("App volume: could not take over the sound of \(id)")
            failed[id] = configuration
        }
        reconcile()
    }

    private func discard(_ id: String) {
        building[id] = nil
        restTasks.removeValue(forKey: id)?.cancel()
        running.removeValue(forKey: id)?.engine.stop()
    }

    /// An engine that has played keeps the speakers running, which also keeps the Mac awake.
    /// Once the app has been quiet for a while, a new one takes its place and waits for the next sound.
    private func scheduleRest(_ app: AudioApp) {
        guard !app.isPlaying, let current = running[app.id], current.engine.hasCapturedSound else {
            if app.isPlaying { restTasks.removeValue(forKey: app.id)?.cancel() }
            return
        }
        guard restTasks[app.id] == nil else { return }
        restTasks[app.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.restTasks[app.id] = nil
            guard let latest = self.running[app.id], latest.engine === current.engine, self.building[app.id] == nil else { return }
            self.build(app.id, latest.configuration)
        }
    }
}
