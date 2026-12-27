//
//  AppVolumeEngine.swift
//  boringNotch
//
//  Plays one app's sound at another volume. The app's own output is silenced while its sound is read,
//  scaled and sent to the same device.
//
//  Based on TapGainEngine and AtomicFloatBox from Vorssaint 3.4.7 (https://github.com/vorssaint/vorssaint-utils).
//  Changed for Notchito in December 2026: volume reduction only, on the default output, without boost or routing.
//
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreAudio
import Foundation

/// A float the audio thread reads while another thread replaces it, one whole value at a time and without a lock.
final class AtomicFloatBox: @unchecked Sendable {
    private var bits: Int32

    init(_ value: Float) {
        bits = Int32(bitPattern: value.bitPattern)
    }

    var value: Float {
        get { Float(bitPattern: UInt32(bitPattern: OSAtomicAdd32Barrier(0, &bits))) }
        set {
            let replacement = Int32(bitPattern: newValue.bitPattern)
            while true {
                let current = OSAtomicAdd32Barrier(0, &bits)
                if OSAtomicCompareAndSwap32Barrier(current, replacement, &bits) { return }
            }
        }
    }
}

@available(macOS 14.4, *)
final class AppVolumeEngine: @unchecked Sendable {
    private let gainBox: AtomicFloatBox
    private let signalBox = AtomicFloatBox(0)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    var gain: Float {
        get { gainBox.value }
        set { gainBox.value = min(1, max(0, newValue)) }
    }

    /// Whether any sound has come through since the engine was made.
    var hasCapturedSound: Bool { signalBox.value != 0 }

    /// Takes tens of milliseconds, so it should not run on the main thread.
    init?(processes: [AudioObjectID], deviceUID: String, gain: Float) {
        gainBox = AtomicFloatBox(min(1, max(0, gain)))

        // The Swift initializers of this class are missing from the first versions of Sonoma. These are the Objective-C ones.
        let description = CATapDescription(__stereoMixdownOfProcesses: processes.map { NSNumber(value: $0) })
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr, tapID != kAudioObjectUnknown else {
            tapID = AudioObjectID(kAudioObjectUnknown)
            return nil
        }
        var tapFormat = AudioStreamBasicDescription()
        guard AudioProperty.read(tapID, kAudioTapPropertyFormat, into: &tapFormat),
              let format = MixerTapFormat(tapFormat) else {
            stop()
            return nil
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notchito Volume",
            kAudioAggregateDeviceUIDKey: AudioProperty.ownDevicePrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: deviceUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
            // Waits for the app to play, so an idle app does not keep the speakers running.
            kAudioAggregateDeviceTapAutoStartKey: true,
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID) == noErr,
              aggregateID != kAudioObjectUnknown, Self.canRender(to: aggregateID) else {
            stop()
            return nil
        }

        let gainBox = gainBox, signalBox = signalBox
        let applied = MixerRender.AppliedGain()
        let tapChannels = format.channels
        // This block runs on the audio thread: no locks and no allocation.
        let created = AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregateID, nil) { _, input, _, output, _ in
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outputs = UnsafeMutableAudioBufferListPointer(output)
            guard let tap = MixerRender.tapBufferIndex(in: inputs, tapChannels: tapChannels) else {
                MixerRender.silence(outputs)
                applied.reset()
                return
            }
            let frames = MixerRender.render(source: inputs[tap], into: outputs, gain: gainBox.value, rampingFrom: applied)
            if frames == 0 {
                applied.reset()
            } else if signalBox.value == 0, MixerRender.containsSignal(inputs[tap], frames: frames) {
                signalBox.value = 1
            }
        }
        guard created == noErr, AudioDeviceStart(aggregateID, ioProc) == noErr else {
            stop()
            return nil
        }
    }

    deinit { stop() }

    /// Gives the sound back to the app.
    func stop() {
        let (tapID, aggregateID, ioProc) = (tapID, aggregateID, ioProc)
        self.tapID = AudioObjectID(kAudioObjectUnknown)
        self.aggregateID = AudioObjectID(kAudioObjectUnknown)
        self.ioProc = nil
        guard tapID != kAudioObjectUnknown else { return }
        // These calls can wait on the audio system.
        DispatchQueue.global(qos: .userInitiated).async {
            if aggregateID != kAudioObjectUnknown {
                if let ioProc {
                    AudioDeviceStop(aggregateID, ioProc)
                    AudioDeviceDestroyIOProcID(aggregateID, ioProc)
                }
                AudioHardwareDestroyAggregateDevice(aggregateID)
            }
            AudioHardwareDestroyProcessTap(tapID)
        }
    }

    /// The renderer writes Float32, so every stream of the device has to take it.
    private static func canRender(to device: AudioObjectID) -> Bool {
        let streams = AudioProperty.objects(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        return !streams.isEmpty && streams.allSatisfy { stream in
            var format = AudioStreamBasicDescription()
            return AudioProperty.read(stream, kAudioStreamPropertyVirtualFormat, into: &format)
                && MixerTapFormat(format, allowNonInterleaved: true) != nil
        }
    }
}
