import AVKit
import MediaPlayer
import SwiftUI

// Cue's own player on iPhone: the web player's controls over the picture
// (PlayerScreen.swift), with Skip Intro, Up next, subtitles, versions and
// speed.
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
    @Published private(set) var releaseName = "" // the version's own name
    @Published private(set) var thumbs = "" // a token for the time bar's frames
    @Published private(set) var loaded = 0.0 // how far it's buffered, in title time
    @Published private(set) var next: WatchEpisode?
    @Published private(set) var note = ""
    // The English subtitle Cue found, when the file has none of its own.
    @Published private(set) var lines: [SubtitleLine] = []
    @Published private(set) var subtitle = 0
    @Published private(set) var subtitles = 0
    @Published var muted = false { didSet { player?.isMuted = muted } }
    @Published var speed: Float = 1 {
        didSet { player?.defaultRate = speed; if playing { player?.rate = speed } }
    }
    @Published var fill = false
    // The version list showing (VersionSheet); chooseFirst opens on it.
    @Published var choosing = false
    var chooseFirst = false
    private var pick = ""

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
    private var noteClear: Task<Void, Never>?
    private var nextFor = ""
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
        case .title:
            // Pick version myself (Streaming quality), or a title page's
            // Choose a version: the version list first.
            status = "Finding a version…"
            Task { [weak self] in
                guard let self, let cue = self.cue else { return }
                let list = self.chooseFirst ? true : await cue.pickVersionList()
                guard !self.closed else { return }
                if list { self.choosing = true; self.status = "Choose a version" } else { self.load() }
            }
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
        guard request != nil, option < options else { return }
        resumeAt = position
        option += 1
        retries = 0
        load()
    }

    // A version picked from the list, from where you are.
    func play(_ v: VersionRow) {
        guard request != nil else { return }
        choosing = false
        if player != nil { resumeAt = position }
        option = v.option
        pick = v.id
        retries = 0
        load()
    }

    // The list closed without a pick: before anything played, the player
    // closes too.
    func closeVersions() {
        choosing = false
        if player == nil && loading == nil { close() }
    }

    // This isn't the title at all: Cue never uses this version for it again.
    func wrongVideo() {
        guard let cue, let r = request, !releaseName.isEmpty else { return }
        let release = releaseName
        Task { [weak self] in
            do {
                let _: Empty? = try await cue.send("POST", "/api/play/wrong", body: [
                    "kind": r.kind, "tmdbId": r.tmdbId, "season": r.season, "episode": r.episode, "release": release,
                ])
                guard let self, !self.closed, self.request?.id == r.id else { return }
                self.tell("Got it: that version won’t be used for this again. Trying the next one…")
                self.resumeAt = 0
                self.position = 0
                self.retries = 0
                self.load()
            } catch { self?.tell(error.localizedDescription) }
        }
    }

    // A few words at the top of the player.
    func tell(_ words: String) {
        note = words
        noteClear?.cancel()
        noteClear = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.note = "" }
        }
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
        loaded = 0
        next = nil
        lines = []
        subtitles = 0
        load()
    }

    // The next episode, from the Next Episode button.
    func nextEpisode() {
        guard let cue, let r = request, r.kind == "tv" else { return }
        if let n = next {
            save(finished: true, refresh: true)
            playEpisode(season: n.season, episode: n.episode, title: n.title, start: 0)
            return
        }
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

    // What comes after this episode, asked once it's playing.
    private func lookupNext() {
        guard let cue, let r = request, r.kind == "tv" else { return }
        let key = "\(r.season)-\(r.episode)"
        guard nextFor != key else { return }
        nextFor = key
        Task { [weak self] in
            guard let n = try? await cue.next(r.tmdbId, season: r.season, episode: r.episode),
                  n.aired != false, n.season != r.season || n.episode != r.episode,
                  let self, !self.closed, self.request?.id == r.id else { return }
            self.next = n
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
            let a = try await cue.playAnswer(request, option: option, pick: pick)
            guard !Task.isCancelled, !closed else { return }
            pick = ""
            option = max(option, a.option ?? option)
            options = max(option, a.options ?? 1)
            quality = a.quality ?? ""
            releaseName = a.release ?? ""
            thumbs = a.thumbs ?? ""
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
            p.isMuted = muted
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

    // ---- Subtitles ----

    // Subtitles as last chosen, once the film's tracks are known: the
    // file's own English ones, or the ones Cue finds for it.
    private func applySubtitlePref(_ item: AVPlayerItem) {
        item.textStyleRules = PhoneSubtitles.rules()
        let pref = PhonePrefs.subtitles
        guard !pref.isEmpty, request != nil else { return }
        Task { [weak self] in
            let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard let self, self.player?.currentItem === item else { return }
            if pref == "off" {
                if let group { item.select(nil, in: group) }
                self.lines = []
            } else if let group, let en = group.options.first(where: { $0.extendedLanguageTag?.hasPrefix("en") == true || $0.locale?.language.languageCode?.identifier == "en" }) {
                item.select(en, in: group)
                self.lines = []
                self.subtitles = 0
            } else if self.lines.isEmpty {
                self.findSubtitle(0)
            }
        }
    }

    func showSubtitles(_ on: Bool) {
        UserDefaults.standard.set(on ? "en" : "off", forKey: "subs")
        if let item = player?.currentItem { applySubtitlePref(item) }
    }

    // New size or background, for the file's own subtitles.
    func restyleSubtitles() { player?.currentItem?.textStyleRules = PhoneSubtitles.rules() }

    // Out of time? Try another.
    func otherSubtitle() {
        guard subtitles > 1 else { return }
        tell("Finding another subtitle…")
        findSubtitle((subtitle + 1) % subtitles)
    }

    private func findSubtitle(_ choice: Int) {
        guard let cue, let r = request else { return }
        struct Found: Decodable { let url: String; let choice: Int?; let choices: Int? }
        let release = releaseName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        Task { [weak self] in
            do {
                let found: Found = try await cue.get("/api/watch/subtitles/\(r.kind)/\(r.tmdbId)?season=\(r.season)&episode=\(r.episode)&release=\(release)&choice=\(choice)")
                guard let address = cue.url(found.url) else { return }
                var ask = URLRequest(url: address)
                for (k, v) in cue.headers { ask.setValue(v, forHTTPHeaderField: k) }
                let (data, _) = try await URLSession.shared.data(for: ask)
                let read = PhoneSubtitles.read(String(decoding: data, as: UTF8.self))
                guard let self, !self.closed, self.request?.id == r.id, PhonePrefs.subtitles == "en" else { return }
                self.lines = read
                self.subtitle = found.choice ?? choice
                self.subtitles = found.choices ?? 1
                self.note = ""
            } catch is CancellationError {} catch {
                guard let self, !self.closed, self.request?.id == r.id else { return }
                self.tell(error.localizedDescription)
            }
        }
    }

    // The picture's own time in the film, finer than `position` (which
    // moves twice a second).
    var exact: Double {
        let t = player?.currentTime().seconds ?? 0
        return t.isFinite ? offset + t : position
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
        p.isMuted = muted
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
                    self.lookupNext()
                    self.applySubtitlePref(item)
                    self.nowPlaying()
                }
            }
        }
    }

    private func tick(_ itemTime: Double) {
        guard !closed, request != nil, itemTime.isFinite else { return }
        position = offset + max(0, itemTime)
        if let range = player?.currentItem?.loadedTimeRanges.last?.timeRangeValue {
            let end = CMTimeRangeGetEnd(range).seconds
            if end.isFinite { loaded = offset + end }
        }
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
            let playback = PhonePlayback(.title(request), cue: owner) { [weak owner] in
                if owner?.playing?.id == id { owner?.playing = nil }
            }
            playback.chooseFirst = owner.chooseVersion
            owner.chooseVersion = false
            PlayerHost.shared.show(playback)
        }
    }
}
