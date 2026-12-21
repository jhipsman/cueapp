import AVKit
import SwiftUI

// The failed player or loading indicator has no focusable descendants.
// Give the remote a consistent landing point across all three players.
@MainActor
struct PlaybackFailure: View {
    private enum Choice { case retry, version, back }
    @Environment(\.dismiss) private var dismiss
    @FocusState private var choice: Choice?
    @Namespace private var scope
    let title: String
    let message: String
    let retry: () -> Void
    var otherVersion: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 28) {
            Text(title).font(.title2.bold()).lineLimit(2)
            Text(message).lineLimit(5)
            HStack(spacing: 24) {
                Button("Retry", action: retry)
                    .buttonStyle(PillStyle(primary: true))
                    .accessibilityIdentifier("player.retry")
                    .focused($choice, equals: .retry)
                    .prefersDefaultFocus(in: scope)
                if let otherVersion {
                    Button("Other Version", action: otherVersion).buttonStyle(PillStyle())
                        .focused($choice, equals: .version)
                }
                Button("Back") { dismiss() }.buttonStyle(PillStyle())
                    .accessibilityIdentifier("player.back")
                    .focused($choice, equals: .back)
            }
            .onMoveCommand { direction in
                switch (choice, direction) {
                case (.retry, .right): choice = otherVersion == nil ? .back : .version
                case (.version, .right): choice = .back
                case (.back, .left): choice = otherVersion == nil ? .retry : .version
                case (.version, .left): choice = .retry
                default: break
                }
            }
            .padding(.top, 10)
        }
        .multilineTextAlignment(.center)
        .padding(60)
        .frame(maxWidth: 1180)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .focusScope(scope)
        .task {
            await Task.yield()
            if !Task.isCancelled, choice == nil { choice = .retry }
        }
    }
}

// A channel full screen, in the Apple TV's own player: the provider's HLS
// stream first, then the same stream through Cue if that fails.
@MainActor
struct PlayerScreen: View {
    @EnvironmentObject var cue: Cue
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
                PlaybackFailure(title: shown.name, message: playback.problem,
                                retry: { playback.start(shown, cue: cue) })
            } else if playback.player == nil {
                LoadingMark()
            }
            PinnedScoreView(playing: true)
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
        .cueNotices(playing: true)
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
                let urls = play.sources(server: cue.server)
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

    func start(_ player: AVPlayer, item: AVPlayerItem, live: Bool, converted: Bool = false,
               ready: (@MainActor () -> Void)? = nil, failed: @escaping @MainActor () -> Void) {
        stop()
        current = item
        let fail: @MainActor () -> Void = { [weak self, weak player, weak item] in
            guard let self, let item, item === self.current, item === player?.currentItem else { return }
            CueTrace.note(.failed)
            self.stop()
            failed()
        }
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak item] in
                guard let self, let item, item === self.current else { return }
                if item.status == .failed { fail() }
                else if item.status == .readyToPlay { ready?() }
            }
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
            var progress = PlaybackWatchdog(live: live, converted: converted)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let player, let item, item === player.currentItem else { return }
                if player.status == .failed { fail(); return }
                switch progress.sample(time: player.currentTime().seconds, paused: player.timeControlStatus == .paused) {
                case .playing: CueTrace.note(.playing)
                case .stalled: CueTrace.note(.stalled)
                case .timeout: fail(); return
                case nil: break
                }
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
    // How the picture fills the player (Fit, Zoom, Stretch), when Cue sets it.
    var gravity: AVLayerVideoGravity? = nil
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
        if let gravity { vc.videoGravity = gravity }
        configure?(vc)
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
        if let gravity, vc.videoGravity != gravity { vc.videoGravity = gravity }
    }

    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: ()) {
        vc.delegate = nil
        vc.player = nil
    }
}
