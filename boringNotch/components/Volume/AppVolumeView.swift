//
//  AppVolumeView.swift
//  boringNotch
//
//  One slider for each open app that uses sound, in the sound tab.
//

import AppKit
import SwiftUI

@available(macOS 14.4, *)
struct AppVolumeView: View {
    @ObservedObject private var mixer = AppVolumeMixer.shared

    var body: some View {
        Group {
            switch mixer.permission {
            case .granted:
                if mixer.apps.isEmpty {
                    message(Text("No app is using sound"), Text("Apps show up here once they use sound."))
                } else {
                    sliders
                }
            case .undetermined:
                message(Text("A volume for each app"), Text("macOS calls this recording the system audio. Notchito only changes the volume: nothing is saved or sent.")) {
                    Button(action: mixer.askPermission) { capsule(Text("Allow")) }
                }
            case .denied:
                message(Text("Notchito can't change the volume of apps"), Text("Allow it under System Audio Recording, in Privacy & Security.")) {
                    Button(action: openSettings) { capsule(Text("Open System Settings")) }
                }
            case .unavailable:
                message(Text("Not available on this version of macOS"), Text(verbatim: ""))
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { mixer.tabOpened() }
        .onDisappear { mixer.tabClosed() }
    }

    private var sliders: some View {
        ScrollView(.horizontal) {
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(42), spacing: 6), count: 2), spacing: 8) {
                ForEach(mixer.apps) { app in
                    AppVolumeRow(app: app, volume: mixer.volume(of: app)) {
                        mixer.setVolume($0, for: app)
                    } toggleMute: {
                        mixer.toggleMute(app)
                    }
                    .frame(width: 325)
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func message(_ title: Text, _ detail: Text, @ViewBuilder button: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 4) {
            title.font(.system(.title3, design: .rounded).weight(.medium)).foregroundStyle(.white)
            detail.font(.caption).foregroundStyle(.gray).multilineTextAlignment(.center)
            button().padding(.top, 4)
        }
    }

    private func capsule(_ title: Text) -> some View {
        title.font(.system(.callout, design: .rounded).weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(0.14)))
            .contentShape(Capsule())
    }

    private func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}

struct AppVolumeRow: View {
    let app: AudioApp
    let volume: Double
    let setVolume: (Double) -> Void
    let toggleMute: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            icon
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .opacity(app.isPlaying ? 1 : 0.6)
                .accessibilityHidden(true)
            if app.canChangeVolume {
                VStack(alignment: .leading, spacing: 1) {
                    name
                    Slider(value: Binding(get: { volume }, set: setVolume), in: 0...1)
                        .controlSize(.mini)
                        .tint(.white)
                        .accessibilityLabel(Text(verbatim: app.name))
                }
                Text(verbatim: volume.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.gray)
                    .frame(width: 36, alignment: .trailing)
                Button(action: toggleMute) {
                    Image(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(volume == 0 ? .red : .white.opacity(0.8))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .help(volume == 0 ? Text("Unmute") : Text("Mute"))
                .accessibilityLabel(volume == 0 ? Text("Unmute") : Text("Mute"))
            } else {
                name
                Spacer(minLength: 8)
                Text("Set it in the app").font(.caption).foregroundStyle(.gray)
            }
        }
        .lineLimit(1)
        .padding(.leading, 8)
        .padding(.trailing, app.canChangeVolume ? 4 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.06)))
    }

    private var name: some View {
        Text(verbatim: app.name)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(app.isPlaying ? .white : .gray)
    }

    private var icon: Image {
        Image(nsImage: NSRunningApplication(processIdentifier: app.pid)?.icon ?? NSWorkspace.shared.icon(for: .application))
    }
}
