import AVKit
import Combine
import SwiftUI

// Playing on iPhone uses Apple's own full-screen player: scrubbing,
// AirPlay, picture in picture, subtitles and audio tracks, the lock
// screen and Control Center all come with it.
//
// A film or episode plays the way it does on Apple TV: the file as it is
// when Apple's player opens it (MP4, or Premiumize's MP4 copy), otherwise
// Cue converts it as it plays (the server's Apple mode: picture and sound
// copied, not remade). It carries on where you left off, saves where you
// are every 15 seconds and when you close it, tries the next version if one
// won't play, and goes on to the next episode at the end.

@MainActor
final class PhonePlayback: ObservableObject {
    enum Source {
        case title(PlayRequest)
        case live(Channel)
    }

    @Published private(set) var player: AVPlayer?
    @Published private(set) var status = "Finding a version…"
    @Published private(set) var problem = ""
    @Published private(set) var source: Source

    private weak var cue: Cue?
    private let onClose: () -> Void
    private let autoNext = UserDefaults.standard.object(forKey: "autoNext") as? Bool ?? true
    private var option = 1
    private var options = 1
    private var offset = 0.0
    private var knownDuration = 0.0
    private var resumeAt: Double?
    private var lastSave = 0.0
    private var retries = 0
    private var liveSources: [URL] = []
    private var loading: Task<Void, Never>?
    private var ticker: Any?
    private var tickerPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private(set) var closed = false

    init(_ source: Source, cue: Cue, onClose: @escaping () -> Void) {
        self.source = source
        self.cue = cue
        self.onClose = onClose
    }

    var heading: String {
        switch source {
        case .title(let r): return r.title
        case .live(let ch): return ch.name
        }
    }

    var subheading: String {
        switch source {
        case .title(let r): return r.subtitle
        case .live(let ch): return ch.now?.title ?? ""
        }
    }

    func start() {
        switch source {
        case .title: load()
        case .live(let ch): tune(ch)
        }
    }

    // Saves where you are and lets the player go. Called once, when the
    // player closes.
    func close() {
        guard !closed else { return }
        save(refresh: true)
        closed = true
        loading?.cancel()
        release()
        onClose()
    }

    // ---- Films and episodes ----

    private var request: PlayRequest? {
        if case .title(let r) = source { return r }
        return nil
    }

    private func load() {
        guard !closed, let cue, let request else { return }
        loading?.cancel()
        release()
        problem = ""
        status = retries == 0 ? "Finding a version…" : "Trying another version…"
        loading = Task { [weak self] in
            guard let self else { return }
            if self.resumeAt == nil {
                // The version is asked for while the resume point is looked up.
                if self.option == 1 {
                    cue.lookAhead(kind: request.kind, tmdbId: request.tmdbId, season: request.season, episode: request.episode)
                }
                let start = await Self.resume(request, cue: cue)
                guard !Task.isCancelled else { return }
                self.resumeAt = start
            }
            await self.open(request, at: self.resumeAt ?? 0)
        }
    }

    // Progress is optional: a slow lookup never holds up Play for long.
    private static func resume(_ request: PlayRequest, cue: Cue) async -> Double {
        if request.start >= 0 { return request.start }
        return await withTaskGroup(of: Double.self) { group in
            group.addTask {
                guard let p = await cue.progress(request), !p.finished,
                      p.position > 30, p.duration - p.position > 60 else { return 0 }
                return p.position
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return 0
            }
            let start = await group.next() ?? 0
            group.cancelAll()
            return start
        }
    }

    private func open(_ request: PlayRequest, at start: Double) async {
        guard let cue, !closed else { return }
        do {
            let a = try await cue.playAnswer(request, option: option)
            guard !Task.isCancelled, !closed else { return }
            option = max(option, a.option ?? option)
            options = max(option, a.options ?? 1)
            if a.youtube != nil {
                tryNext("That version is a YouTube video.")
                return
            }
            var url: URL?
            var converted = false
            offset = 0
            knownDuration = 0
            if Self.applePlays(a.url) {
                url = URL(string: a.url)
            } else if let s = a.streamUrl, let u = URL(string: s), u.host != nil {
                url = u
            } else if let token = a.convert, !token.isEmpty {
                status = "Getting it ready…"
                let info = try await cue.convertInfo(token)
                guard !Task.isCancelled, !closed else { return }
                converted = true
                knownDuration = info.duration
                var hls = info.hls + "&apple=1"
                if start > 1, let seconds = Int(exactly: start.rounded(.down)) {
                    hls += "&t=\(seconds)"
                    offset = await cue.convertStart(token, seconds: seconds)
                    guard !Task.isCancelled, !closed else { return }
                }
                url = cue.url(hls)
            }
            guard let url, url.host != nil else {
                tryNext("This version can’t play on iPhone.")
                return
            }
            let item = AVPlayerItem(asset: Self.asset(url, cue: cue))
            item.externalMetadata = metadata(title: request.title, subtitle: request.subtitle)
            let p = AVPlayer(playerItem: item)
            lastSave = start
            watch(p, item: item)
            if !converted && start > 1 {
                p.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
            }
            player = p
            status = ""
            p.play()
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, !closed else { return }
            problem = error.localizedDescription
        }
    }

    // A version that won't play: try the next one, a few times at most.
    private func tryNext(_ message: String) {
        if case .live = source {
            if !liveSources.isEmpty { liveSources.removeFirst() }
            if liveSources.isEmpty { problem = message } else { playLive() }
            return
        }
        guard option < options, retries < 3 else {
            problem = message
            return
        }
        retries += 1
        option += 1
        load()
    }

    // The Try Again button after a problem.
    func retry() {
        problem = ""
        retries = 0
        switch source {
        case .title:
            option = 1
            load()
        case .live(let ch):
            tune(ch)
        }
    }

    var position: Double {
        guard let t = player?.currentTime().seconds, t.isFinite, t > 0 else { return resumeAt ?? 0 }
        return offset + t
    }

    var duration: Double {
        if knownDuration > 0 { return knownDuration }
        if let d = player?.currentItem?.duration.seconds, d.isFinite, d > 0 { return d + offset }
        return 0
    }

    private func save(finished: Bool = false, refresh: Bool = false) {
        guard let cue, let request, player?.currentItem?.status == .readyToPlay, !closed else { return }
        let total = duration
        guard total > 0 else { return }
        let at = finished ? total : min(position, total)
        lastSave = at
        cue.saveProgress(request, position: at, duration: total, refresh: refresh)
    }

    private func ended() {
        guard let cue, let request, !closed else { return }
        save(finished: true, refresh: true)
        guard request.kind == "tv", autoNext else {
            close()
            return
        }
        release()
        status = "Finding the next episode…"
        loading = Task { [weak self] in
            let next = try? await cue.next(request.tmdbId, season: request.season, episode: request.episode)
            guard let self, !Task.isCancelled, !self.closed else { return }
            guard let n = next, n.aired != false, n.season != request.season || n.episode != request.episode else {
                self.close()
                return
            }
            self.source = .title(PlayRequest(kind: "tv", tmdbId: request.tmdbId, season: n.season, episode: n.episode,
                                             title: request.title, subtitle: "S\(n.season):E\(n.episode) · \(n.title)", start: 0))
            self.option = 1
            self.options = 1
            self.retries = 0
            self.resumeAt = nil
            self.load()
        }
    }

    static func applePlays(_ link: String) -> Bool {
        guard let path = URL(string: link)?.path.lowercased() else { return false }
        return path.hasSuffix(".mp4") || path.hasSuffix(".m4v") || path.hasSuffix(".mov")
    }

    // ---- Live channels ----

    private func tune(_ ch: Channel) {
        guard let cue, !closed else { return }
        loading?.cancel()
        release()
        problem = ""
        status = "Tuning…"
        loading = Task { [weak self] in
            do {
                let play = try await cue.play(ch.id)
                guard let self, !Task.isCancelled, !self.closed else { return }
                self.liveSources = play.sources(server: cue.server)
                if self.liveSources.isEmpty {
                    self.problem = "This channel won’t play right now."
                } else {
                    self.playLive()
                }
            } catch is CancellationError {
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.problem = error.localizedDescription
            }
        }
    }

    private func playLive() {
        guard let cue, case .live(let ch) = source, let url = liveSources.first else { return }
        release()
        let item = AVPlayerItem(asset: Self.asset(url, cue: cue))
        item.externalMetadata = metadata(title: ch.name, subtitle: ch.now?.title ?? "")
        let p = AVPlayer(playerItem: item)
        watch(p, item: item)
        player = p
        status = ""
        p.play()
    }

    // ---- Shared ----

    private func watch(_ p: AVPlayer, item: AVPlayerItem) {
        tickerPlayer = p
        ticker = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.closed, self.request != nil else { return }
                if abs(self.position - self.lastSave) >= 15 { self.save() }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ended() }
        }
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, !self.closed, self.player?.currentItem === item else { return }
                self.tryNext("This won’t play right now.")
            }
        }
    }

    private func release() {
        if let ticker, let tickerPlayer { tickerPlayer.removeTimeObserver(ticker) }
        ticker = nil
        tickerPlayer = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    // Cue's own addresses carry the sign-in and profile; others go as they are.
    static func asset(_ url: URL, cue: Cue) -> AVURLAsset {
        var options: [String: Any] = [:]
        if let server = URL(string: cue.server), let host = server.host,
           host.lowercased() == url.host?.lowercased(), server.scheme == url.scheme, server.port == url.port {
            options[AVURLAssetHTTPCookiesKey] = HTTPCookieStorage.shared.cookies(for: url) ?? []
            options["AVURLAssetHTTPHeaderFieldsKey"] = cue.headers
        }
        return AVURLAsset(url: url, options: options)
    }

    // The name on the lock screen, in Control Center and over AirPlay.
    private func metadata(title: String, subtitle: String) -> [AVMetadataItem] {
        func item(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m
        }
        var out = [item(.commonIdentifierTitle, title)]
        if !subtitle.isEmpty { out.append(item(.iTunesMetadataTrackSubTitle, subtitle)) }
        return out
    }
}

// Shows a PhonePlayback in Apple's player, presented full screen over the
// app, and closes it when you tap ✕ or swipe it down. Picture in picture
// keeps it playing over other apps; tapping back in returns to it.
@MainActor
final class PlayerHost: NSObject, AVPlayerViewControllerDelegate {
    static let shared = PlayerHost()

    private var controller: AVPlayerViewController?
    private var playback: PhonePlayback?
    private var overlay: UIHostingController<PlayerOverlay>?
    private var watching: AnyCancellable?
    private var touchable: AnyCancellable?
    private var check: Timer?
    private var inPicture = false
    private var presenting = false

    func show(_ next: PhonePlayback) {
        finish()
        let vc = AVPlayerViewController()
        vc.delegate = self
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.updatesNowPlayingInfoCenter = true
        vc.modalPresentationStyle = .fullScreen
        vc.view.backgroundColor = .black

        // Finding a version, or what went wrong, shown under the controls.
        let host = UIHostingController(rootView: PlayerOverlay(playback: next, close: { [weak self] in self?.dismiss() }))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        vc.addChild(host)
        vc.view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor),
        ])
        host.didMove(toParent: vc)

        controller = vc
        playback = next
        overlay = host
        watching = next.$player.sink { [weak vc] p in vc?.player = p }
        // The note under the controls only takes touches when it has buttons.
        host.view.isUserInteractionEnabled = false
        touchable = next.$problem.sink { [weak host] p in host?.view.isUserInteractionEnabled = !p.isEmpty }
        next.start()
        present(vc)
        check = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.closeIfGone() }
        }
    }

    private func present(_ vc: AVPlayerViewController) {
        guard let top = Self.top(), top !== vc else { return }
        presenting = true
        top.present(vc, animated: true) { [weak self] in self?.presenting = false }
    }

    private func dismiss() {
        guard let vc = controller else { return }
        if vc.presentingViewController != nil {
            vc.dismiss(animated: true) { [weak self] in self?.finish() }
        } else {
            finish()
        }
    }

    // The player was swiped away or closed with ✕ (and isn't in picture in
    // picture): save and let it go.
    private func closeIfGone() {
        guard let vc = controller, !presenting, !inPicture else { return }
        if playback?.closed == true {
            dismiss()
        } else if vc.presentingViewController == nil {
            finish()
        }
    }

    private func finish() {
        check?.invalidate()
        check = nil
        watching = nil
        touchable = nil
        if let vc = controller, vc.presentingViewController != nil { vc.dismiss(animated: false) }
        playback?.close()
        playback = nil
        controller?.player = nil
        controller = nil
        overlay = nil
        inPicture = false
    }

    static func top() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let shown = vc?.presentedViewController { vc = shown }
        return vc
    }

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
                                          willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        _ = coordinator.animate(alongsideTransition: nil) { context in
            guard !context.isCancelled else { return }
            Task { @MainActor [weak self] in self?.closeIfGone() }
        }
    }

    nonisolated func playerViewControllerDidStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        Task { @MainActor [weak self] in self?.inPicture = true }
    }

    nonisolated func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.inPicture = false
            // Closed from the picture-in-picture window rather than returned to.
            try? await Task.sleep(for: .milliseconds(600))
            self.closeIfGone()
        }
    }

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
                                          restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor [weak self] in
            if let self, let vc = self.controller, vc.presentingViewController == nil {
                self.present(vc)
            }
            completionHandler(true)
        }
    }
}

// Under the player's controls: the title while a version is found, and
// what went wrong with Try Again and Close.
@MainActor
struct PlayerOverlay: View {
    @ObservedObject var playback: PhonePlayback
    let close: () -> Void

    var body: some View {
        ZStack {
            if !playback.problem.isEmpty {
                VStack(spacing: 14) {
                    Text(playback.heading).font(.title3.bold())
                    Text(playback.problem)
                        .font(.subheadline)
                        .foregroundStyle(Color.cueDim)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("Try Again") { playback.retry() }.buttonStyle(PhonePill(primary: true))
                        Button("Close", action: close).buttonStyle(PhonePill())
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            } else if playback.player == nil || !playback.status.isEmpty {
                VStack(spacing: 12) {
                    ProgressView().tint(.white).controlSize(.large)
                    Text(playback.heading).font(.headline)
                    if !playback.subheading.isEmpty {
                        Text(playback.subheading).font(.subheadline).foregroundStyle(Color.cueDim)
                    }
                    Text(playback.status).font(.footnote).foregroundStyle(Color.cueDim)
                }
                .multilineTextAlignment(.center)
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
        }
        .foregroundStyle(Color.cueWhite)
        .preferredColorScheme(.dark)
    }
}

// Opens Cue.playing in the player (Home, title pages, Continue Watching).
@MainActor
struct PlayRequests: ViewModifier {
    @EnvironmentObject var cue: Cue

    func body(content: Content) -> some View {
        content.onChange(of: cue.playing?.id) { _, id in
            guard let request = cue.playing, request.id == id else { return }
            let owner = cue
            PlayerHost.shared.show(PhonePlayback(.title(request), cue: owner) { [weak owner] in
                if owner?.playing?.id == id { owner?.playing = nil }
            })
        }
    }
}
