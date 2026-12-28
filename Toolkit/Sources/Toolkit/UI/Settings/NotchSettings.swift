// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Notchito contributors
// Changed in December 2026: the island's shape and behavior are Notchito's own
// settings, so only the extensions are left here.

import SwiftUI

/// What the pages and notices this module adds to the island do.
struct NotchSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(DefaultsKey.notchNotificationsEnabled) private var notificationsEnabled = true
    @AppStorage(DefaultsKey.notchDismissNativeNotifications) private var dismissNativeNotifications = false
    @AppStorage(DefaultsKey.notchDownloadsEnabled) private var downloadsEnabled = true
    @AppStorage(DefaultsKey.notchAccessoriesEnabled) private var accessoriesEnabled = true
    @AppStorage(DefaultsKey.notchAgentsEnabled) private var agentsEnabled = false
    @AppStorage(DefaultsKey.notchWatchEnabled) private var watchEnabled = true
    @AppStorage(DefaultsKey.notchLyricsEnabled) private var lyricsEnabled = true
    @AppStorage(DefaultsKey.notchLyricsOnline) private var lyricsOnline = false
    @AppStorage(DefaultsKey.notchQueueEnabled) private var queueEnabled = true
    @AppStorage(DefaultsKey.notchLiveEqualizer) private var liveEqualizer = false
    @AppStorage(DefaultsKey.notchIncludeOtherPlayers) private var includeOtherPlayers = true
    @AppStorage(DefaultsKey.notchVolume) private var volume = true
    @AppStorage(DefaultsKey.notchBrightness) private var brightness = true
    @AppStorage(DefaultsKey.notchKeyboardLight) private var keyboardLight = true
    private var text: NotchStrings { FeatureStrings.notch(l10n.language) }

    private var configuration: [Bool] {
        [notificationsEnabled, dismissNativeNotifications, downloadsEnabled, accessoriesEnabled, agentsEnabled,
         watchEnabled, lyricsEnabled, lyricsOnline, queueEnabled, liveEqualizer, includeOtherPlayers,
         volume, brightness, keyboardLight]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                notifications
                downloads
                music
                activity
                watch
                agents
            }
            .padding(22)
        }
        .onChange(of: configuration) { sync() }
    }

    private var notifications: some View {
        let strings = FeatureStrings.notchNotifications(l10n.language)
        return SettingsCard(title: strings.title) {
            SettingsFeatureSwitchRow(symbol: "bell", title: strings.title,
                                     isOn: $notificationsEnabled, feature: .notchNotifications)
            if notificationsEnabled, AppFeature.notchNotifications.isAvailable {
                switchRow(symbol: "bell.slash", title: strings.hideSystemBanner,
                                  caption: strings.hideSystemBannerHint, isOn: $dismissNativeNotifications)
                if !permissions.accessibility { PermissionRow(kind: .accessibility) }
            }
        }
    }

    private var downloads: some View {
        let strings = FeatureStrings.notchFiles(l10n.language)
        return SettingsCard(title: strings.downloadsTitle) {
            SettingsFeatureSwitchRow(symbol: "arrow.down.circle", title: strings.downloadsTitle,
                                     isOn: $downloadsEnabled, feature: .notchDownloads)
            if downloadsEnabled, AppFeature.notchDownloads.isAvailable { NotchDownloadsSettingsControls() }
        }
    }

    private var music: some View {
        let strings = FeatureStrings.notchMusicExtras(l10n.language)
        return SettingsCard(title: NotchModule.music.title(l10n.language)) {
            switchRow(symbol: "play.rectangle", title: strings.includeOtherPlayers, isOn: $includeOtherPlayers)
            SettingsFeatureSwitchRow(symbol: "text.quote", title: strings.enableLyrics,
                                     isOn: $lyricsEnabled, feature: .notchLyrics)
            if lyricsEnabled, AppFeature.notchLyrics.isAvailable {
                switchRow(symbol: "globe", title: strings.online, caption: strings.onlineHint, isOn: $lyricsOnline)
                    .padding(.leading, settingsRowTextInset)
            }
            SettingsFeatureSwitchRow(symbol: "list.bullet", title: strings.enableQueue, caption: strings.queueDescription,
                                     isOn: $queueEnabled, feature: .notchQueue)
            SettingsFeatureSwitchRow(symbol: "waveform", title: strings.liveEqualizer,
                                     caption: NotchAudioLevelSupport.isSupported
                                         ? strings.liveEqualizerHint : strings.liveEqualizerUnavailable,
                                     isOn: $liveEqualizer, feature: .notchLiveEqualizer,
                                     enabled: NotchAudioLevelSupport.isSupported)
        }
    }

    private var activity: some View {
        let strings = FeatureStrings.notchActivities(l10n.language)
        return SettingsCard(title: FeatureStrings.notchEditor(l10n.language).feedback) {
            SettingsFeatureSwitchRow(symbol: "battery.25percent", title: strings.accessories,
                                     isOn: $accessoriesEnabled, feature: .notchAccessories)
            SettingsFeatureSwitchRow(symbol: "speaker.wave.2", title: text.volume, isOn: $volume, feature: .mixer)
            SettingsFeatureSwitchRow(symbol: "sun.max", title: text.brightness, isOn: $brightness, feature: .brightness)
            if BrightnessService.keyboardLightIsSupported {
                SettingsFeatureSwitchRow(symbol: "light.max",
                                         title: FeatureStrings.brightness(l10n.language).keyboardLight,
                                         isOn: $keyboardLight, feature: .brightness)
            }
        }
    }

    private var watch: some View {
        SettingsCard(title: NotchModule.watch.title(l10n.language)) {
            SettingsFeatureSwitchRow(symbol: "eye", title: NotchModule.watch.title(l10n.language),
                                     isOn: $watchEnabled, feature: .notchWatch)
        }
    }

    private var agents: some View {
        SettingsCard(title: NotchModule.agents.title(l10n.language)) {
            SettingsFeatureSwitchRow(symbol: "sparkles", title: NotchModule.agents.title(l10n.language),
                                     isOn: $agentsEnabled, feature: .notchAgents)
            if agentsEnabled, AppFeature.notchAgents.isAvailable { NotchAgentsSettingsControls() }
        }
    }

    private func switchRow(symbol: String, title: String, caption: String? = nil, isOn: Binding<Bool>) -> some View {
        SettingsRow(symbol: symbol, title: title, caption: caption) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    private func sync() {
        NotchService.shared.syncWithPreferences()
        NotchMusicService.shared.syncQueuePreference()
        if AppFeature.brightness.isAvailable { BrightnessService.shared.syncWithPreferences() }
    }
}
