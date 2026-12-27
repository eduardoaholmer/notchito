//
//  OutputDevices.swift
//  boringNotch
//
//  The devices that can play the sound of the Mac, and which one is in use.
//

import CoreAudio
import SwiftUI

struct OutputDevice: Identifiable, Equatable, Sendable {
    /// Stays the same when the device is connected again, unlike its Core Audio number.
    let id: String
    let object: AudioObjectID
    let name: String
    let icon: String

    static func connected() -> [OutputDevice] {
        AudioProperty.objects(AudioProperty.system, kAudioHardwarePropertyDevices).compactMap { device in
            let scope = kAudioObjectPropertyScopeOutput
            var canBeDefault: UInt32 = 0, isHidden: UInt32 = 0, transport: UInt32 = 0, source: UInt32 = 0
            _ = AudioProperty.read(device, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: scope, into: &canBeDefault)
            _ = AudioProperty.read(device, kAudioDevicePropertyIsHidden, into: &isHidden)
            guard canBeDefault != 0, isHidden == 0,
                  !AudioProperty.objects(device, kAudioDevicePropertyStreams, scope: scope).isEmpty,
                  let id = AudioProperty.string(device, kAudioDevicePropertyDeviceUID),
                  !id.hasPrefix(AudioProperty.ownDevicePrefix),
                  let name = AudioProperty.string(device, kAudioObjectPropertyName) else { return nil }
            _ = AudioProperty.read(device, kAudioDevicePropertyTransportType, into: &transport)
            _ = AudioProperty.read(device, kAudioDevicePropertyDataSource, scope: scope, into: &source)
            return OutputDevice(id: id, object: device, name: name, icon: icon(transport: transport, source: source))
        }
        .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    static func icon(transport: UInt32, source: UInt32) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            source == 0x6864_706E /* 'hdpn' */ ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "display"
        case kAudioDeviceTransportTypeAirPlay: "airplayaudio"
        default: "hifispeaker.fill"
        }
    }
}

@MainActor
final class OutputDevices: ObservableObject {
    @Published private(set) var devices: [OutputDevice] = []
    @Published private(set) var currentID: String?

    private var observers: [AudioPropertyObserver] = []

    /// Only while the tab is open.
    func start() {
        observers = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].map { selector in
            AudioPropertyObserver(AudioProperty.system, selector) { [weak self] in self?.refresh() }
        }
        refresh()
    }

    func stop() {
        observers = []
    }

    func select(_ device: OutputDevice) {
        Task.detached(priority: .userInitiated) {
            AudioProperty.write(AudioProperty.system, kAudioHardwarePropertyDefaultOutputDevice, device.object)
            await self.refresh()
        }
    }

    private func refresh() {
        Task {
            // The list and the device in use come from macOS each time, so a choice it refused is not shown as made.
            let (devices, current) = await Task.detached(priority: .userInitiated) {
                (OutputDevice.connected(), AudioProperty.defaultOutputDevice().flatMap { AudioProperty.string($0, kAudioDevicePropertyDeviceUID) })
            }.value
            if self.devices != devices { self.devices = devices }
            withAnimation(.smooth(duration: 0.2)) { currentID = current }
        }
    }
}
