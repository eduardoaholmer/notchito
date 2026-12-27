//
//  SoundView.swift
//  boringNotch
//
//  The sound tab: where the sound plays, the microphone, and the volume of each app.
//

import SwiftUI

struct SoundView: View {
    @StateObject private var outputs = OutputDevices()
    @ObservedObject private var microphone = MicrophoneMute.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let name = microphone.failedName {
                    Label {
                        name.isEmpty ? Text("No microphone to mute") : Text("\(name) can't be muted")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    outputPicker
                }
                microphoneButton
            }
            .lineLimit(1)
            .frame(height: 28)

            if #available(macOS 14.4, *) {
                AppVolumeView()
            } else {
                Text("The volume of each app needs macOS 14.4.")
                    .font(.caption).foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .buttonStyle(.plain)
        .onAppear { outputs.start() }
        .onDisappear { outputs.stop() }
    }

    private var outputPicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(outputs.devices) { device in
                    let isCurrent = device.id == outputs.currentID
                    Button { outputs.select(device) } label: {
                        pill(Text(verbatim: device.name), icon: device.icon, color: isCurrent ? .white : .gray, isFilled: isCurrent)
                    }
                    .help(Text("Play sound here"))
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var microphoneButton: some View {
        Button(action: microphone.toggle) {
            switch microphone.state {
            case .live: pill(Text("Mute microphone"), icon: "mic.fill", color: .white, isFilled: true)
            case .muted: pill(Text("Microphone muted"), icon: "mic.slash.fill", color: .red, isFilled: true)
            case .notCovered: pill(Text("This microphone can't be muted"), icon: "exclamationmark.triangle.fill", color: .orange, isFilled: true)
            }
        }
        .fixedSize()
    }

    private func pill(_ title: Text, icon: String, color: Color, isFilled: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11))
            title
        }
        .font(.system(.callout, design: .rounded).weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(Capsule().fill(color.opacity(isFilled ? 0.16 : 0.08)))
        .contentShape(Capsule())
    }
}
