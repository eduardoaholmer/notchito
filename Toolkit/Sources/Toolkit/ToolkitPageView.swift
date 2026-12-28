// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import Combine
import SwiftUI

/// One of the module's pages, drawn inside the open island. The controls a
/// page offers sit in a row of their own above it.
public struct ToolkitPageView: View {
    private let page: ToolkitPage
    @ObservedObject private var l10n = L10n.shared

    public init(_ page: ToolkitPage) { self.page = page }

    private static let bandHeight: CGFloat = 30
    /// The notes keep their pads in a row of their own, and the song's words
    /// and queue have no controls to put there.
    private var hasBand: Bool {
        switch page {
        case .lyrics, .queue, .utilities, .controls: return false
        default: return true
        }
    }

    public var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: geometry.size.width,
                              height: max(0, geometry.size.height - (hasBand ? Self.bandHeight : 0)))
            content(size)
                .frame(width: size.width, height: size.height, alignment: .top)
                .padding(.top, hasBand ? Self.bandHeight : 0)
                .overlayPreferenceValue(NotchBandKey.self, alignment: .top) { band in
                    if hasBand {
                        HStack(spacing: 6) {
                            band.leading
                            Spacer(minLength: 6)
                            band.trailing
                        }
                        .frame(height: Self.bandHeight - 2)
                    }
                }
        }
        .environment(\.notchPresentation, true)
        .environment(\.colorScheme, .dark)
        .tint(.accentColor)
    }

    @ViewBuilder private func content(_ size: CGSize) -> some View {
        switch page {
        case .notifications:
            NotchNotificationsView(size: size).notchBand(trailing: { NotchClearNotificationsButton() })
        case .downloads: NotchDownloadsView(size: size)
        case .notes: NotchScratchpadView(service: NotchService.shared)
        case .agents: NotchAgentsView(size: size)
        case .captures: CapturesPage(size: size)
        case .tools: ScrollView { QuickLauncherView(notchSize: size) }.scrollIndicators(.never)
        case .mixer: NotchMixerView(size: size)
        case .watch: NotchWatchView(size: size)
        case .lyrics: SongPage(extra: .lyrics)
        case .queue: SongPage(extra: .queue)
        case .utilities: MenuPage(size: size) { UtilitiesPage() }
        case .controls: MenuPage(size: size) { QuickControlsSection(collapsible: false) }
        }
    }
}

/// One of the menu bar panel's lists, in the island.
private struct MenuPage<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content.frame(width: size.width).padding(.bottom, 4)
        }
        .scrollIndicators(.never)
        .notchScrollEdgeFade()
    }
}

private struct UtilitiesPage: View {
    @State private var mediaHost = MediaWorkspaceHost()

    var body: some View {
        UtilitiesSection(mediaHost: mediaHost, collapsible: false) {
            // The lock takes the whole screen.
            NotchService.shared.perform { CleaningModeManager.shared.activate() }
        }
    }
}

/// Starts a capture, and shows the last ones.
private struct CapturesPage: View {
    let size: CGSize
    @ObservedObject private var history = RecentCaptureService.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        RecentCapturesView(onClose: nil, notchSize: size)
            .notchBand(leading: {
                HStack(spacing: 6) {
                    if AppFeature.screenshot.isAvailable {
                        NotchPillButton(title: FeatureStrings.screenshot(l10n.language).pageTitle, prominent: true) {
                            NotchService.shared.perform { ScreenshotService.shared.capture() }
                        }
                    }
                    if AppFeature.screenRecorder.isAvailable {
                        NotchPillButton(title: FeatureStrings.recorder(l10n.language).pageTitle, prominent: true) {
                            NotchService.shared.perform { ScreenRecorderService.shared.toggle() }
                        }
                    }
                    if AppFeature.screenOCR.isAvailable {
                        NotchPillButton(title: AppFeature.screenOCR.hubTitle(l10n.s, hub: FeatureStrings.hub(l10n.language), language: l10n.language), prominent: true) {
                            NotchService.shared.perform { ScreenTextService.shared.capture() }
                        }
                    }
                }
            }, trailing: {
                NotchIconButton(symbol: "trash", title: FeatureStrings.recentCaptures(l10n.language).clear,
                                action: RecentCapturesView.confirmClearAboveIsland)
                    .disabled(RecentCapturesView.visible(history.entries).isEmpty)
            })
    }
}

/// The words of the song playing, or what comes after it.
private struct SongPage: View {
    enum Extra { case lyrics, queue }
    let extra: Extra
    @ObservedObject private var music = NotchMusicService.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        Group {
            if let playback = music.playback {
                switch extra {
                case .lyrics: NotchLyricsView(playback: playback)
                case .queue: NotchQueueView(playback: playback)
                }
            } else {
                NotchEmptyView(symbol: "music.note", message: FeatureStrings.radialMenu(l10n.language).mediaNothingPlaying) { EmptyView() }
            }
        }
        .onAppear(perform: sync)
        .onChange(of: music.playback) { sync() }
        .onDisappear {
            NotchLyricsService.shared.hide()
            music.setQueueVisible(false)
        }
    }

    private func sync() {
        NotchLyricsService.shared.update(playback: music.playback, visible: extra == .lyrics)
        music.setQueueVisible(extra == .queue)
    }
}

/// Bars that follow the sound of the song when the person turned that on, and
/// a plain wave otherwise.
public struct ToolkitEqualizerBars: View {
    private let isPlaying: Bool
    private let tint: Color

    public init(isPlaying: Bool, tint: Color) {
        self.isPlaying = isPlaying
        self.tint = tint
    }

    public static var isAvailable: Bool {
        AppFeature.notchLiveEqualizer.isAvailable && NotchAudioLevelSupport.isEnabled()
    }

    public var body: some View {
        NotchLiveEqualizerBars(isPlaying: isPlaying, bars: 5, barWidth: 2, height: 13, tint: tint)
    }
}
