import AVKit
import MediaPlayer
import SwiftUI

// Cue's own player on iPhone, as on Apple TV and Fire TV: Cue's controls
// over the picture (PlayerScreen.swift), with Skip Intro, Next Episode,
// Episodes, Audio & Subtitles, speed and other versions.
//
// A film or episode plays the way it does on Apple TV: the file as it is
// when iOS can open it (MP4, or Premiumize's MP4 copy), otherwise Cue
// converts it as it plays (the server's Apple mode: picture and sound
// copied, not remade). A converted film can still be moved anywhere: past
// what's been converted, it opens again from there. It carries on where
// you left off, saves where you are every 15 seconds and when you close
// it, tries the next version if one won't play, and goes on to the next
// episode at the end.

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
    @Published private(set) var position = 0.0 // title time, in seconds
    @Published private(set) var playing = false
    @Published private(set) var buffering = false
    @Published private(set) var skips: Skips?
    @Published private(set) var options = 1
    @Published private(set) var option = 1
    @Published private(set) var quality = ""
    @Published var speed: Float = 1 {
        didSet { player?.defaultRate = speed; if playing { player?.rate = speed } }
    }
    @Published var fill = false

    private(set) weak var cue: Cue?
    let channels: [Channel]
    private let onClose: () -> Void
    private var offset = 0.0
    private var knownDuration = 0.0
    private var resumeAt: Double?
    private var lastSave = 0.0
    private var retries = 0
    private var liveSources: [URL] = []
    private var convertToken = ""
    private var convertHLS = ""
    private var skipLookup = SkipLookup()
    private var skipped: Double = -1
    private var loading: Task<Void, Never>?
    private var ticker: Any?
    private var tickerPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var rateObserver: NSKeyValueObservation?
    private var waitObserver: NSKeyValueObservation?
    private(set) var closed = false

    init(_ source: Source, cue: Cue, channels: [Channel] = [], onClose: @escaping () -> Void) {
        self.source = source
        self.cue = cue
        self.channels = channels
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

    var request: PlayRequest? {
        if case .title(let r) = source { return r }
        return nil
    }

    var isLive: Bool { request == nil }

    var timeline: PlayerTimeline { PlayerTimeline(position: position, duration: duration, offset: offset) }

    var duration: Double {
        if knownDuration > 0 { return knownDuration }
        if let d = player?.currentItem?.duration.seconds, d.isFinite, d > 0 { return d + offset }
        return 0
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
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        onClose()
    }

    // ---- Controls ----

    func togglePlay() {
        guard let p = player else { return }
        if p.timeControlStatus == .paused {
            if duration > 0, position >= duration - 1 { seek(to: 0) }
            p.playImmediately(atRate: speed)
        } else {
            p.pause()
            save()
        }
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    // Moves to a time in the film. A converted film opens again from there
    // when it's outside what's been converted so far.
    func seek(to time: Double) {
        guard let p = player, request != nil else { return }
        let target = timeline.target(time)
        position = target
        if convertHLS.isEmpty {
            p.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
            return
        }
        let itemTime = target - offset
        let ready = p.currentItem?.seekableTimeRanges.last.map { CMTimeRangeGetEnd($0.timeRangeValue).seconds } ?? 0
        if itemTime >= 0, ready.isFinite, itemTime <= ready - 2 {
            p.seek(to: CMTime(seconds: itemTime, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
        } else {
            reopenConverted(at: target)
        }
    }

    // Skip Intro or Recap.
    func skipPrompt() {
        guard let prompt = timeline.prompt(skips) else { return }
        skipped = prompt.end
        seek(to: prompt.end)
    }

    // Another version of the same film, from where you are.
    func otherVersion() {
        guard request != nil, options > 1 else { return }
        resumeAt = position
        option = option >= options ? 1 : option + 1
        retries = 0
        load()
    }

    // Plays another episode of this show in the same player.
    func playEpisode(season: Int, episode: Int, title: String, start: Double = -1) {
        guard let r = request else { return }
        save(refresh: true)
        source = .title(PlayRequest(kind: "tv", tmdbId: r.tmdbId, season: season, episode: episode,
                                    title: r.title, subtitle: "S\(season):E\(episode)" + (title.isEmpty ? "" : " · \(title)"), start: start))
        option = 1
        options = 1
        retries = 0
        resumeAt = nil
        skips = nil
        skipLookup = SkipLookup()
        position = 0
        load()
    }

    // The next episode, from the Next Episode button.
    func nextEpisode() {
        guard let cue, let r = request, r.kind == "tv" else { return }
        save(finished: true, refresh: true)
        status = "Finding the next episode…"
        release()
        loading = Task { [weak self] in
            let next = try? await cue.next(r.tmdbId, season: r.season, episode: r.episode)
            guard let self, !Task.isCancelled, !self.closed else { return }
            guard let n = next, n.aired != false, n.season != r.season || n.episode != r.episode else {
                self.close()
                return
            }
            self.playEpisode(season: n.season, episode: n.episode, title: n.title, start: 0)
        }
    }

    // Another channel, from the channel buttons or the Channels list.
    func tune(to ch: Channel) {
        guard isLive else { return }
        source = .live(ch)
        tune(ch)
    }

    func neighbour(_ step: Int) -> Channel? {
        guard case .live(let ch) = source, !channels.isEmpty,
              let i = channels.firstIndex(where: { $0.id == ch.id }) else { return nil }
        return channels[(i + step + channels.count) % channels.count]
    }

    // ---- Films and episodes ----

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
            quality = a.quality ?? ""
            if a.youtube != nil {
                tryNext("That version is a YouTube video.")
                return
            }
            var url: URL?
            offset = 0
            knownDuration = 0
            convertToken = ""
            convertHLS = ""
            if Self.applePlays(a.url) {
                url = URL(string: a.url)
            } else if let s = a.streamUrl, let u = URL(string: s), u.host != nil {
                url = u
            } else if let token = a.convert, !token.isEmpty {
                status = "Getting it ready…"
                let info = try await cue.convertInfo(token)
                guard !Task.isCancelled, !closed else { return }
                convertToken = token
                convertHLS = info.hls + "&apple=1"
                knownDuration = info.duration
                var hls = convertHLS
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
            let p = AVPlayer(playerItem: item)
            p.defaultRate = speed
            lastSave = start
            position = start
            watch(p, item: item)
            if convertHLS.isEmpty && start > 1 {
                p.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
            }
            player = p
            status = ""
            p.playImmediately(atRate: speed)
            nowPlaying()
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, !closed else { return }
            problem = error.localizedDescription
        }
    }

    // Past what's been converted: ask Cue to convert from there instead.
    private func reopenConverted(at time: Double) {
        guard let cue, !convertToken.isEmpty, let p = player else { return }
        let seconds = Int(max(0, time).rounded(.down))
        let token = convertToken
        let base = convertHLS
        loading?.cancel()
        buffering = true
        loading = Task { [weak self] in
            let start = await cue.convertStart(token, seconds: seconds)
            guard let self, !Task.isCancelled, !self.closed, let url = cue.url(base + "&t=\(seconds)") else { return }
            self.offset = start
            let item = AVPlayerItem(asset: Self.asset(url, cue: cue))
            self.unwatch()
            p.replaceCurrentItem(with: item)
            self.watch(p, item: item)
            p.playImmediately(atRate: self.speed)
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
        resumeAt = max(resumeAt ?? 0, position)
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

    private func save(finished: Bool = false, refresh: Bool = false) {
        guard let cue, let request, player?.currentItem?.status == .readyToPlay, !closed else { return }
        let total = duration
        guard total > 0 else { return }
        let at = finished ? total : min(position, total)
        guard finished || at > 5 else { return }
        lastSave = at
        cue.saveProgress(request, position: at, duration: total, refresh: refresh)
    }

    private func ended() {
        guard let request, !closed else { return }
        save(finished: true, refresh: true)
        guard request.kind == "tv", PhonePrefs.autoNext else {
            close()
            PlayerHost.shared.dismiss()
            return
        }
        nextEpisode()
    }

    static func applePlays(_ link: String) -> Bool {
        guard let path = URL(string: link)?.path.lowercased() else { return false }
        return path.hasSuffix(".mp4") || path.hasSuffix(".m4v") || path.hasSuffix(".mov")
    }

    // Intro, recap and credits marks for this film or episode, asked once
    // its length is known.
    private func lookupSkips() {
        guard let cue, let request else { return }
        guard let path = skipLookup.path(for: request, duration: duration) else { return }
        Task { [weak self] in
            let result: Skips? = try? await cue.get(path)
            guard let self, !self.closed, self.request?.id == request.id, let result else { return }
            self.skips = result
        }
    }

    // Subtitles as chosen in Settings, once the film's tracks are known.
    private func applySubtitlePref(_ item: AVPlayerItem) {
        let pref = PhonePrefs.subtitles
        guard !pref.isEmpty else { return }
        Task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) else { return }
            if pref == "off" {
                item.select(nil, in: group)
            } else if let en = group.options.first(where: { $0.extendedLanguageTag?.hasPrefix("en") == true || $0.locale?.language.languageCode?.identifier == "en" }) {
                item.select(en, in: group)
            }
        }
    }

    // ---- Live channels ----

    private func tune(_ ch: Channel) {
        guard let cue, !closed else { return }
        loading?.cancel()
        release()
        problem = ""
        status = "Tuning…"
        cue.livePlaying = ch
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
        guard let cue, case .live = source, let url = liveSources.first else { return }
        release()
        let item = AVPlayerItem(asset: Self.asset(url, cue: cue))
        let p = AVPlayer(playerItem: item)
        watch(p, item: item)
        player = p
        status = ""
        p.play()
        nowPlaying()
    }

    // ---- Shared ----

    private func watch(_ p: AVPlayer, item: AVPlayerItem) {
        if tickerPlayer !== p {
            if let ticker, let tickerPlayer { tickerPlayer.removeTimeObserver(ticker) }
            tickerPlayer = p
            ticker = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
                Task { @MainActor in self?.tick(t.seconds) }
            }
            rateObserver = p.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
                let status = p.timeControlStatus
                Task { @MainActor in
                    guard let self else { return }
                    self.playing = status != .paused
                    self.buffering = status == .waitingToPlayAtSpecifiedRate
                    self.nowPlaying()
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ended() }
        }
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor in
                guard let self, !self.closed, self.player?.currentItem === item else { return }
                if status == .failed {
                    self.tryNext("This won’t play right now.")
                } else if status == .readyToPlay {
                    self.buffering = false
                    self.lookupSkips()
                    self.applySubtitlePref(item)
                    self.nowPlaying()
                }
            }
        }
    }

    private func tick(_ itemTime: Double) {
        guard !closed, request != nil, itemTime.isFinite else { return }
        position = offset + max(0, itemTime)
        if duration > 0 { lookupSkips() }
        if abs(position - lastSave) >= 15 { save() }
        // Skip intros and recaps without asking, when chosen in Settings.
        if PhonePrefs.autoSkip, let prompt = timeline.prompt(skips), prompt.end != skipped { skipPrompt() }
    }

    private func unwatch() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
    }

    private func release() {
        if let ticker, let tickerPlayer { tickerPlayer.removeTimeObserver(ticker) }
        ticker = nil
        tickerPlayer = nil
        rateObserver?.invalidate()
        rateObserver = nil
        unwatch()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        playing = false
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

    // The name and time on the lock screen and in Control Center.
    private func nowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: subheading.isEmpty ? heading : subheading,
            MPMediaItemPropertyArtist: subheading.isEmpty ? "Cue" : heading,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(speed) : 0,
            MPNowPlayingInfoPropertyIsLiveStream: isLive,
        ]
        if !isLive, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

// Shows a PhonePlayback full screen over the app (PlayerScreen), and
// lets it go when it closes.
@MainActor
final class PlayerHost: ObservableObject {
    static let shared = PlayerHost()

    @Published var presented = false
    @Published private(set) var playback: PhonePlayback?
    private var commands: [Any] = []

    func show(_ next: PhonePlayback) {
        playback?.close()
        playback = next
        next.start()
        presented = true
        remoteCommands()
    }

    func dismiss() {
        presented = false
        finish()
    }

    // The full-screen cover went away (swiped or closed).
    func finish() {
        playback?.close()
        playback = nil
        let center = MPRemoteCommandCenter.shared()
        for c in commands {
            center.playCommand.removeTarget(c)
            center.pauseCommand.removeTarget(c)
            center.togglePlayPauseCommand.removeTarget(c)
            center.skipForwardCommand.removeTarget(c)
            center.skipBackwardCommand.removeTarget(c)
            center.changePlaybackPositionCommand.removeTarget(c)
        }
        commands = []
    }

    // Play, pause and skip from the lock screen, Control Center and headphones.
    private func remoteCommands() {
        guard commands.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        commands.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.togglePlay() }
            return .success
        })
        commands.append(center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.player?.play() }
            return .success
        })
        commands.append(center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.player?.pause() }
            return .success
        })
        commands.append(center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.skip(10) }
            return .success
        })
        commands.append(center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playback?.skip(-10) }
            return .success
        })
        commands.append(center.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.playback?.seek(to: t) }
            return .success
        })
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
