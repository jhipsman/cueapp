import AVKit
import SwiftUI

// A channel full screen, in the Apple TV's own player: the provider's HLS
// stream first, then the same stream through Cue if that fails.
@MainActor
struct PlayerScreen: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let channel: Channel
    @State private var switched: Channel?
    @State private var pausedInBackground = false
    private var shown: Channel { switched ?? channel }
    @StateObject private var playback = LivePlayback()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player = playback.player {
                SystemPlayer(player: player).ignoresSafeArea()
            }
            if !playback.problem.isEmpty {
                VStack(spacing: 24) {
                    Text(shown.name).font(.title2.bold())
                    Text(playback.problem).multilineTextAlignment(.center)
                    HStack {
                        Button("Retry") { playback.start(shown, cue: cue) }
                        Button("Back") { dismiss() }
                    }
                }
                .padding(60)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            } else if playback.player == nil {
                LoadingMark()
            }
            PinnedScoreView()
        }
        .onAppear {
            cue.liveOpen += 1
            if phase == .active { playback.start(shown, cue: cue) }
        }
        .onDisappear {
            cue.liveOpen -= 1
            playback.stop()
        }
        .onChange(of: phase) { _, phase in
            if phase == .background {
                if let player = playback.player { pausedInBackground = player.timeControlStatus == .paused }
                playback.stop()
            }
            if phase == .active, playback.idle {
                playback.start(shown, cue: cue, paused: pausedInBackground)
            }
        }
        .onChange(of: cue.liveSwitch) { _, ch in
            guard let ch else { return }
            cue.liveSwitch = nil
            guard ch.id != shown.id else { return }
            switched = ch
            pausedInBackground = false
            if phase == .active { playback.start(ch, cue: cue) } else { playback.stop() }
        }
        .cueNotices()
    }
}

@MainActor
private final class LivePlayback: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var problem = "" {
        didSet { if !problem.isEmpty { CueTrace.note(.failed) } }
    }
    private var tune: Task<Void, Never>?
    private let monitor = PlayerMonitor()
    private var resumeObserver: NSKeyValueObservation?
    private var keepPaused = false
    var idle: Bool { tune == nil && player == nil && problem.isEmpty }

    func start(_ channel: Channel, cue: Cue, paused: Bool = false) {
        stop()
        let sessionID = cue.sessionID
        tune = Task { [weak self] in
            guard !Task.isCancelled, cue.sessionID == sessionID else { return }
            do {
                let play = try await cue.play(channel.id)
                guard !Task.isCancelled, cue.sessionID == sessionID, let self else { return }
                self.tune = nil
                var urls: [URL] = []
                if let direct = play.direct, let url = URL(string: direct), url.host != nil {
                    urls.append(url)
                }
                if !play.url.isEmpty, let url = cue.url(play.url), !urls.contains(url) {
                    urls.append(url)
                }
                self.attempt(urls, channel: channel, cue: cue, paused: paused)
            } catch {
                guard !Task.isCancelled, cue.sessionID == sessionID else { return }
                self?.tune = nil
                self?.problem = error.localizedDescription
            }
        }
    }

    func stop() {
        tune?.cancel()
        tune = nil
        resumeObserver?.invalidate()
        resumeObserver = nil
        monitor.stop()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        problem = ""
    }

    // A failed AVPlayer can no longer accept items. Give the proxy a clean
    // player and never cycle back to a URL already tried on this tune.
    private func attempt(_ urls: [URL], channel: Channel, cue: Cue, paused: Bool) {
        guard let first = urls.first else {
            problem = "This channel won't play right now."
            return
        }
        let item = AVPlayerItem(asset: SystemPlayer.asset(first, cue: cue))
        item.externalMetadata = metadata(channel)
        let p = AVPlayer(playerItem: item)
        player = p
        keepPaused = paused
        if paused {
            // The native Play button may resume a paused return. Once the
            // viewer asks to play, a later proxy fallback should play too.
            resumeObserver = p.observe(\.timeControlStatus, options: [.new]) { [weak self] p, change in
                guard let status = change.newValue, status != .paused else { return }
                Task { @MainActor [weak p] in
                    guard let self, let p, self.player === p else { return }
                    self.keepPaused = false
                    self.resumeObserver?.invalidate()
                    self.resumeObserver = nil
                }
            }
        }
        monitor.start(p, item: item, live: true) { [weak self, sessionID = cue.sessionID] in
            guard let self else { return }
            let keepPaused = self.keepPaused && self.player?.timeControlStatus == .paused
            self.stop()
            guard cue.sessionID == sessionID else { return }
            self.attempt(Array(urls.dropFirst()), channel: channel, cue: cue, paused: keepPaused)
        }
        if !paused { p.play() }
    }

    private func metadata(_ shown: Channel) -> [AVMetadataItem] {
        func item(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m.copy() as! AVMetadataItem
        }
        let title = shown.num > 0 ? "\(shown.num)  \(shown.name)" : shown.name
        var out = [item(.commonIdentifierTitle, title)]
        if let now = shown.now {
            out.append(item(.iTunesMetadataTrackSubTitle, "\(now.title)  ·  \(now.times)"))
            if let d = now.desc, !d.isEmpty { out.append(item(.commonIdentifierDescription, d)) }
        }
        return out
    }
}

// Observe exactly one item. A stale KVO callback or a duplicate notification
// must never skip a version or switch the viewer back to an earlier channel.
@MainActor
final class PlayerMonitor {
    private weak var current: AVPlayerItem?
    private var observation: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var watchdog: Task<Void, Never>?

    func start(_ player: AVPlayer, item: AVPlayerItem, live: Bool, converted: Bool = false, failed: @escaping @MainActor () -> Void) {
        stop()
        current = item
        let fail: @MainActor () -> Void = { [weak self, weak player, weak item] in
            guard let self, let item, item === self.current, item === player?.currentItem else { return }
            CueTrace.note(.failed)
            self.stop()
            failed()
        }
        observation = item.observe(\.status, options: [.initial, .new]) { item, _ in
            if item.status == .failed { Task { @MainActor in fail() } }
        }
        var events = [AVPlayerItem.failedToPlayToEndTimeNotification]
        if live { events.append(AVPlayerItem.didPlayToEndTimeNotification) }
        notifications = events.map { name in
            NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { _ in
                Task { @MainActor in fail() }
            }
        }
        // Some stalled streams emit neither failure signal. Give AVPlayer time
        // to recover on its own. A deliberate pause can last indefinitely.
        watchdog = Task { [weak player, weak item] in
            var previous = 0.0
            var stalled = 0
            var started = false
            // Cue can spend 30 seconds waiting for the first HLS segment
            // after probing the stream. Allow that only on initial load.
            var timeout = converted ? 60 : (live ? 18 : 30)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let player, let item, item === player.currentItem else { return }
                if player.status == .failed { fail(); return }
                let now = player.currentTime().seconds
                if now.isFinite && abs(now - previous) > 0.05 {
                    stalled = 0
                    if !started || stalled >= 6 { CueTrace.note(.playing) }
                    started = true
                    timeout = live ? 18 : 30
                } else if player.timeControlStatus == .paused {
                    stalled = 0
                } else {
                    stalled += 3
                    if stalled == 6 { CueTrace.note(.stalled) }
                    if stalled >= timeout { fail(); return }
                }
                if now.isFinite { previous = now }
            }
        }
    }

    func stop() {
        current = nil
        observation?.invalidate()
        observation = nil
        for observer in notifications { NotificationCenter.default.removeObserver(observer) }
        notifications.removeAll()
        watchdog?.cancel()
        watchdog = nil
    }
}

@MainActor
struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    var configure: ((AVPlayerViewController) -> Void)? = nil

    // Scope the profile and cookies to the configured Cue origin only.
    static func asset(_ url: URL, cue: Cue) -> AVURLAsset {
        var options: [String: Any] = [:]
        if let server = URL(string: cue.server), let host = server.host,
           host.lowercased() == url.host?.lowercased(), server.scheme == url.scheme,
           server.port == url.port {
            options[AVURLAssetHTTPCookiesKey] = HTTPCookieStorage.shared.cookies(for: url) ?? []
            options["AVURLAssetHTTPHeaderFieldsKey"] = cue.headers
        }
        return AVURLAsset(url: url, options: options)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.appliesPreferredDisplayCriteriaAutomatically = true
        configure?(vc)
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }

    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: ()) {
        vc.delegate = nil
        vc.player = nil
    }
}
