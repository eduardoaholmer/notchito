//
//  PanelWindows.swift
//  boringNotch
//
//  Panels taken out of the notch: floating windows of glass that stay where the person leaves them.
//

import AppKit
import AVFoundation
import Charts
import Defaults
import MediaPlayer
import SwiftUI
import Toolkit

enum PanelWindow: String, CaseIterable {
    case calendar, tasks, notes, translation, lyrics, health, library

    init?(_ page: NotchViews) {
        switch page {
        case .calendar: self = .calendar
        case .tasks: self = .tasks
        case .translation: self = .translation
        case .health where Defaults[.wellbeing]: self = .health
        case .notes: self = .notes
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .calendar: return NotchViews.calendar.title
        case .tasks: return NotchViews.tasks.title
        case .notes: return NotchViews.notes.title
        case .translation: return NotchViews.translation.title
        case .lyrics: return String(localized: "Lyrics")
        case .health: return String(localized: "Wellbeing history")
        case .library: return String(localized: "Music on this Mac")
        }
    }

    var size: CGSize {
        switch self {
        case .calendar: return CGSize(width: 720, height: 460)
        case .tasks: return CGSize(width: 460, height: 560)
        case .notes: return CGSize(width: 460, height: 460)
        case .translation: return CGSize(width: 760, height: 400)
        case .lyrics: return CGSize(width: 440, height: 560)
        case .health: return CGSize(width: 640, height: 470)
        case .library: return CGSize(width: 520, height: 560)
        }
    }

    @MainActor @ViewBuilder var content: some View {
        switch self {
        case .calendar: CalendarPage()
        case .tasks: TasksPage()
        case .notes: ToolkitPageView(.notes)
        case .translation: TranslationPage(isWindow: true)
        case .lyrics: LyricsWindowView()
        case .health: WellbeingHistory()
        case .library: LibraryView()
        }
    }
}

private struct IsPanelWindowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// A window always has room for the larger layout.
    var isPanelWindow: Bool {
        get { self[IsPanelWindowKey.self] }
        set { self[IsPanelWindowKey.self] = newValue }
    }
}

@MainActor
final class PanelWindows: NSObject, NSWindowDelegate {
    static let shared = PanelWindows()
    private var windows: [PanelWindow: NSWindow] = [:]

    func open(_ panel: PanelWindow) {
        IslandController.shared.close()
        let window = windows[panel] ?? make(panel)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func make(_ panel: PanelWindow) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: panel.size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = panel.title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.minSize = NSSize(width: min(panel.size.width, 380), height: 300)
        window.contentView = NSHostingView(rootView: PanelWindowFrame(panel: panel) { [weak window] isPinned in
            window?.level = isPinned ? .floating : .normal
        })
        window.center()
        window.setFrameAutosaveName("panel-\(panel.rawValue)")
        window.delegate = self
        windows[panel] = window
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let panel = windows.first(where: { $0.value === window })?.key else { return }
        // Its views go with it, so nothing keeps drawing behind.
        window.contentView = nil
        windows[panel] = nil
    }
}

private struct PanelWindowFrame: View {
    let panel: PanelWindow
    let pin: (Bool) -> Void
    @State private var isPinned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: panel.title).font(.panel(13, .semibold)).padding(.leading, 66)
                Spacer()
                RoundIconButton(symbol: isPinned ? "pin.fill" : "pin", title: "Keep above the other windows", isOn: isPinned) {
                    isPinned.toggle()
                    pin(isPinned)
                }
            }
            .frame(height: 24)
            panel.content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(EdgeInsets(top: 8, leading: 18, bottom: 18, trailing: 14))
        .foregroundStyle(.white)
        .background { ZStack { BehindWindowBlur(material: .hudWindow); Color.black.opacity(0.42) } }
        .ignoresSafeArea()
        .environment(\.isPanelWindow, true)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Lyrics

struct LyricsWindowView: View {
    @ObservedObject private var music = MusicManager.shared
    @Default(.enableLyrics) private var isOn

    var body: some View {
        if !isOn {
            PanelMessage(symbol: "quote.bubble.fill", title: "Follow the lyrics",
                         detail: "They come from LRCLIB, which is told the song's title and artist.", tint: .pink,
                         action: ("Show lyrics", { isOn = true; music.reloadLyrics() }))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 11) {
                    Image(nsImage: music.albumArt).resizable().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: music.songTitle).font(.panel(13.5, .bold))
                        Text(verbatim: music.artistName).font(.panel(11.5)).foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1)
                    Spacer()
                    RoundIconButton(symbol: "backward.fill", title: "Previous", diameter: 28) { music.previousTrack() }
                    RoundIconButton(symbol: music.isPlaying ? "pause.fill" : "play.fill", title: "Play or pause", isOn: true, diameter: 32) { music.togglePlay() }
                    RoundIconButton(symbol: "forward.fill", title: "Next", diameter: 28) { music.nextTrack() }
                }
                if !music.syncedLyrics.isEmpty {
                    SyncedLyrics(lines: music.syncedLyrics, tint: Color(nsColor: music.avgColor).ensureMinimumBrightness(factor: 0.75))
                } else if music.isFetchingLyrics {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if music.currentLyrics.isEmpty {
                    PanelMessage(symbol: "music.mic", title: "No lyrics for this song", tint: .white.opacity(0.6))
                } else {
                    ScrollView { Text(verbatim: music.currentLyrics).font(.panel(17, .semibold)).lineSpacing(7).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12) }
                        .scrollIndicators(.never).fadingEdges(top: 26, bottom: 60)
                }
            }
        }
    }
}

/// The line being sung stays near the top, with its words lighting up as it goes.
struct SyncedLyrics: View {
    let lines: [(time: Double, text: String)]
    let tint: Color
    @ObservedObject private var music = MusicManager.shared

    static func line(at position: Double, in times: [Double]) -> Int { (times.firstIndex { $0 > position } ?? times.count) - 1 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !music.isPlaying)) { context in
            let position = music.estimatedPlaybackPosition(at: context.date) + 0.15, current = Self.line(at: position, in: lines.map(\.time))
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Button { music.seek(to: line.time) } label: { text(line.text, index: index, current: current, position: position) }
                                .buttonStyle(.plain)
                                .id(index)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 60).padding(.bottom, 260)
                }
                .scrollIndicators(.never)
                .onChange(of: current, initial: true) { _, line in
                    withAnimation(.smooth(duration: 0.55)) { reader.scrollTo(max(0, line), anchor: UnitPoint(x: 0, y: 0.28)) }
                }
            }
            .fadingEdges(top: 40, bottom: 130)
        }
    }

    private func text(_ line: String, index: Int, current: Int, position: Double) -> some View {
        let words = (line.isEmpty ? "♪" : line).components(separatedBy: " ")
        let end = index + 1 < lines.count ? lines[index + 1].time : lines[index].time + 5
        // The words of a line are taken as equally long: the service only gives the start of each line.
        let length = min(max(0.5, (end - lines[index].time) * 0.9), 7)
        let sung = index == current ? (position - lines[index].time) / length * Double(words.count) : index < current ? .infinity : 0
        let distance = abs(index - current)
        return words.enumerated().reduce(Text(verbatim: "")) { result, word in
            let isLit = index == current && Double(word.offset) < sung
            return result + Text(verbatim: (word.offset == 0 ? "" : " ") + word.element).foregroundColor(isLit ? tint : .white.opacity(index == current ? 0.55 : 0.3))
        }
        .font(.system(size: index == current ? 25 : 21, weight: .bold, design: .rounded))
        .multilineTextAlignment(.leading)
        .blur(radius: index == current ? 0 : min(2.4, Double(distance) * 0.45))
        .animation(.smooth(duration: 0.35), value: current)
    }
}

// MARK: - On the lock screen

/// The song and its buttons while the screen is locked. Off until the person asks for it.
@MainActor
final class LockScreenPlayer {
    static let shared = LockScreenPlayer()
    private var window: BoringNotchSkyLightWindow?
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let center = DistributedNotificationCenter.default()
        observers = [
            center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { LockScreenPlayer.shared.show() } },
            center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { LockScreenPlayer.shared.hide() } }
        ]
    }

    private func show() {
        hide()
        guard Defaults[.lockScreenPlayer], !MusicManager.shared.isPlayerIdle || MusicManager.shared.isPlaying, let screen = NSScreen.main else { return }
        let size = CGSize(width: 380, height: Defaults[.enableLyrics] ? 186 : 140)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.2, width: size.width, height: size.height)
        let window = BoringNotchSkyLightWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: LockScreenPlayerView())
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        window.enableSkyLight()
        self.window = window
    }

    private func hide() {
        window?.disableSkyLight()
        window?.orderOut(nil)
        window = nil
    }
}

struct LockScreenPlayerView: View {
    @ObservedObject private var music = MusicManager.shared

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 13) {
                Image(nsImage: music.albumArt).resizable().frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: music.songTitle).font(.panel(15, .bold))
                    Text(verbatim: music.artistName).font(.panel(12.5)).foregroundStyle(.white.opacity(0.65))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let position = music.estimatedPlaybackPosition(at: context.date)
                VStack(spacing: 9) {
                    if Defaults[.enableLyrics], !music.syncedLyrics.isEmpty {
                        Text(verbatim: music.lyricLine(at: position)).font(.panel(14, .semibold)).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    MeterBar(value: music.songDuration > 0 ? position / music.songDuration : 0, color: .white)
                }
            }
            HStack(spacing: 22) {
                RoundIconButton(symbol: "backward.fill", title: "Previous", diameter: 28) { music.previousTrack() }
                RoundIconButton(symbol: music.isPlaying ? "pause.fill" : "play.fill", title: "Play or pause", isOn: true, diameter: 34) { music.togglePlay() }
                RoundIconButton(symbol: "forward.fill", title: "Next", diameter: 28) { music.nextTrack() }
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.75) }
    }
}

extension Defaults.Keys {
    static let lockScreenPlayer = Key<Bool>("lockScreenPlayer", default: false)
    static let libraryFolder = Key<Data?>("libraryFolder", default: nil)
}

// MARK: - Wellbeing history

struct WellbeingHistory: View {
    @ObservedObject private var store = WellbeingStore.shared
    @State private var span = 7

    private struct Bar: Identifiable { let date: Date; let day: WellbeingDay; var id: Date { date } }

    private var bars: [Bar] {
        (0..<span).reversed().compactMap { back in
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: Calendar.current.startOfDay(for: .now)) else { return nil }
            return Bar(date: date, day: back == 0 ? store.today : store.days[ScreenTimeStore.key(date)] ?? WellbeingDay())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                PillPicker(options: [(7, String(localized: "7 days"), nil), (30, String(localized: "30 days"), nil)], selection: $span)
                Spacer()
                Label { Text("\(store.streak) days in a row") } icon: { Image(systemName: "flame.fill") }.font(.panel(12, .semibold)).foregroundStyle(PanelColor.focus)
            }
            chart("Breaks", PanelColor.move, goal: Double(store.goals.breaks)) { Double($0.breaks) }
            chart("Water, in liters", PanelColor.water, goal: Double(store.goals.water) / 1000) { Double($0.water) / 1000 }
            chart("Breathing, in minutes", PanelColor.mindful, goal: Double(store.goals.mindfulMinutes)) { $0.mindful / 60 }
        }
    }

    private func chart(_ title: LocalizedStringKey, _ color: Color, goal: Double, value: @escaping (WellbeingDay) -> Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            PanelCaption(title)
            Chart {
                ForEach(bars) { bar in
                    BarMark(x: .value("Day", bar.date, unit: .day), y: .value("Amount", value(bar.day)), width: .ratio(0.55))
                        .foregroundStyle(color.opacity(value(bar.day) >= goal ? 1 : 0.5)).cornerRadius(4)
                }
                RuleMark(y: .value("Goal", goal)).foregroundStyle(.white.opacity(0.3)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            .chartYScale(domain: 0...max(goal * 1.25, bars.map { value($0.day) }.max() ?? 0))
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisValueLabel().foregroundStyle(.white.opacity(0.4)) } }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: span == 7 ? 1 : 5)) { _ in
                    AxisValueLabel(format: span == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated), centered: true).foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Music on this Mac

struct LibraryTrack: Identifiable, Equatable {
    let url: URL
    let title: String, artist: String, album: String
    let length: TimeInterval
    var id: URL { url }
}

/// Plays the audio files of a folder. The Mac sees it like any other player, so its keys and the notch work with it.
@MainActor
final class LibraryPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = LibraryPlayer()

    @Published private(set) var tracks: [LibraryTrack] = []
    @Published private(set) var current: LibraryTrack?
    @Published private(set) var isPlaying = false
    @Published private(set) var isReading = false
    @Published private(set) var folder: URL?
    private var player: AVAudioPlayer?
    private var artwork: NSImage?
    private var reading: Task<Void, Never>?
    private var hasCommands = false

    private override init() {
        super.init()
        if let data = Defaults[.libraryFolder], let url = Bookmark(data: data).resolveURL() { read(url) }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = String(localized: "Choose the folder with your music.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Defaults[.libraryFolder] = try? Bookmark(url: url).data
        read(url)
    }

    private func read(_ url: URL) {
        folder = url
        reading?.cancel()
        isReading = true
        tracks = []
        reading = Task {
            let files = await Task.detached { Self.audioFiles(in: url) }.value
            for batch in stride(from: 0, to: files.count, by: 40) {
                guard !Task.isCancelled else { return }
                var found: [LibraryTrack] = []
                for file in files[batch..<min(batch + 40, files.count)] { found.append(await Self.track(file)) }
                guard !Task.isCancelled else { return }
                tracks += found
            }
            isReading = false
        }
    }

    private nonisolated static func audioFiles(in folder: URL) -> [URL] {
        let types: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "alac"]
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var files: [URL] = []
        while let file = all?.nextObject() as? URL, files.count < 5000 { if types.contains(file.pathExtension.lowercased()) { files.append(file) } }
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private nonisolated static func track(_ file: URL) async -> LibraryTrack {
        let asset = AVURLAsset(url: file)
        let (length, items) = (try? await asset.load(.duration, .commonMetadata)) ?? (.zero, [])
        func value(_ key: AVMetadataIdentifier) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: key).first else { return nil }
            return try? await item.load(.stringValue)
        }
        return LibraryTrack(url: file, title: await value(.commonIdentifierTitle) ?? file.deletingPathExtension().lastPathComponent,
                            artist: await value(.commonIdentifierArtist) ?? "", album: await value(.commonIdentifierAlbumName) ?? "",
                            length: length.seconds.isFinite ? length.seconds : 0)
    }

    var elapsed: TimeInterval { player?.currentTime ?? 0 }

    func play(_ track: LibraryTrack) {
        guard let player = try? AVAudioPlayer(contentsOf: track.url) else { return NSSound.beep() }
        self.player?.stop()
        player.delegate = self
        self.player = player
        current = track
        isPlaying = player.play()
        listenToKeys()
        artwork = nil
        tell()
        Task {
            let items = (try? await AVURLAsset(url: track.url).load(.commonMetadata)) ?? []
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
                  let data = try? await item.load(.dataValue), current == track else { return }
            artwork = NSImage(data: data)
            tell()
        }
    }

    func toggle() {
        guard let player else { if let first = tracks.first { play(first) }; return }
        if player.isPlaying { player.pause() } else { player.play() }
        isPlaying = player.isPlaying
        tell()
    }

    func step(_ count: Int) {
        guard let current, let index = tracks.firstIndex(of: current) else { return }
        if count < 0, elapsed > 4 { player?.currentTime = 0; return tell() }
        if tracks.indices.contains(index + count) { play(tracks[index + count]) } else { player?.stop(); isPlaying = false; tell() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.step(1) }
    }

    private func tell() {
        guard let current else { return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: current.title, MPMediaItemPropertyArtist: current.artist, MPMediaItemPropertyAlbumTitle: current.album,
                                   MPMediaItemPropertyPlaybackDuration: current.length, MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
                                   MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0]
        if let artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    /// Only once something is played, so that the keys stay with the other players until then.
    private func listenToKeys() {
        guard !hasCommands else { return }
        hasCommands = true
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> Void) {
            command.addTarget { _ in Task { @MainActor in action() }; return .success }
        }
        on(center.playCommand) { [weak self] in if self?.isPlaying == false { self?.toggle() } }
        on(center.pauseCommand) { [weak self] in if self?.isPlaying == true { self?.toggle() } }
        on(center.togglePlayPauseCommand) { [weak self] in self?.toggle() }
        on(center.nextTrackCommand) { [weak self] in self?.step(1) }
        on(center.previousTrackCommand) { [weak self] in self?.step(-1) }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in LibraryPlayer.shared.player?.currentTime = position; LibraryPlayer.shared.tell() }
            return .success
        }
    }
}

struct LibraryView: View {
    @ObservedObject private var player = LibraryPlayer.shared
    @State private var query = ""

    private var found: [LibraryTrack] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? player.tracks : player.tracks.filter { track in [track.title, track.artist, track.album].contains { $0.localizedStandardContains(words) } }
    }

    var body: some View {
        if player.folder == nil {
            PanelMessage(symbol: "music.note.house.fill", title: "Play the files you have", detail: "Choose a folder with music. Notchito only reads it.", tint: .pink,
                         action: ("Choose a folder", player.chooseFolder))
        } else {
            VStack(spacing: 11) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                        TextField("Search", text: $query).textFieldStyle(.plain)
                    }
                    .font(.panel(12)).padding(.horizontal, 11).frame(height: 28).background(.white.opacity(0.09), in: .capsule)
                    if player.isReading { ProgressView().controlSize(.small) }
                    RoundIconButton(symbol: "folder", title: "Choose another folder", diameter: 28, action: player.chooseFolder)
                }
                ScrollView {
                    LazyVStack(spacing: 1) { ForEach(found) { row($0) } }.padding(.vertical, 6)
                }
                .scrollIndicators(.never).fadingEdges(top: 6)
                if let current = player.current { controls(current) }
            }
        }
    }

    private func row(_ track: LibraryTrack) -> some View {
        let isCurrent = track == player.current
        return Button { player.play(track) } label: {
            HStack(spacing: 11) {
                Image(systemName: isCurrent && player.isPlaying ? "speaker.wave.2.fill" : "music.note").foregroundStyle(isCurrent ? .pink : .white.opacity(0.35)).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: track.title).font(.panel(12.5, .semibold))
                    Text(verbatim: [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.panel(10.5)).foregroundStyle(.white.opacity(0.5))
                }
                .lineLimit(1)
                Spacer()
                Text(verbatim: PanelTime.clock(track.length)).font(.reading(11, .medium)).foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 9).frame(height: 42)
            .background(.white.opacity(isCurrent ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func controls(_ track: LibraryTrack) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: track.title).font(.panel(12.5, .bold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { _ in MeterBar(value: track.length > 0 ? player.elapsed / track.length : 0, color: .pink) }
            }
            RoundIconButton(symbol: "backward.fill", title: "Previous", diameter: 28) { player.step(-1) }
            RoundIconButton(symbol: player.isPlaying ? "pause.fill" : "play.fill", title: "Play or pause", isOn: true, diameter: 34, action: player.toggle)
            RoundIconButton(symbol: "forward.fill", title: "Next", diameter: 28) { player.step(1) }
        }
        .padding(12)
        .panelCard(cornerRadius: 16)
    }
}
