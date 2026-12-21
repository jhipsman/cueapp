import AVKit
import SwiftUI

// A film or an episode full screen, with Cue or native controls. The file
// plays as it is when Apple's player can open it (MP4, or Premiumize's MP4
// copy); otherwise Cue converts it as it plays, keeping the picture and the
// surround (the server's Apple TV mode). It carries on where it was left,
// saves where you are every 15 seconds and can autoplay the next episode.

@MainActor
final class Playback: NSObject, ObservableObject, AVPlayerViewControllerDelegate {
    @Published var player: AVPlayer?
    @Published var problem = "" {
        didSet { if !problem.isEmpty { CueTrace.note(.failed) } }
    }
    @Published var status = "Finding a version…"

    private weak var cue: Cue?
    @Published private(set) var request: PlayRequest
    let nativeControls = UserDefaults.standard.bool(forKey: "nativePlayer")
    let autoNext = UserDefaults.standard.object(forKey: "autoNext") as? Bool ?? true
    @Published private(set) var speed: Float = 1
    // Subtitle timing for the video playing (seconds, later is positive).
    @Published private(set) var subtitleDelay = 0.0
    let subtitleShifter = SubtitleShifter()
    private var subtitleDelayKey = ""
    private var seekGeneration = 0
    private var restartPending = false
    private var convertedSource = false
    private var option = 1
    private var options = 1
    var hasOtherVersion: Bool { options > 1 }
    var versionLabel: String { "Other version · Playing \(option) of \(options)" }
    private var offset: Double = 0 // where a conversion started: its time 0
    private var knownDuration: Double = 0
    private let monitor = PlayerMonitor()
    private var loading: Task<Void, Never>?
    private var skipLookup: Task<Void, Never>?
    private var proposalLookup: Task<Void, Never>?
    private var subtitleLookup: Task<Void, Never>?
    private var active = false
    private var advancing = false
    private var seeking = false
    private var paused = false
    private var resumeAt: Double?
    private var lastSave: Double = 0
    private var retries = 0
    private var refreshedSource = false
    private let presentationID: UUID
    private var sessionID: UUID?
    private var ticker: Any?
    private var endObserver: NSObjectProtocol?
    @Published private(set) var skips: Skips?
    private weak var controller: AVPlayerViewController?
    private var shownAction = ""
    // Fetch once per player item. Only native controls need a proposal.
    private var proposed = false
    private var scheduledProposal = false
    private var skipRequests = SkipLookup()
    @Published private(set) var upNext: WatchEpisode?
    private weak var presentedItem: AVPlayerItem?

    init(request: PlayRequest) {
        self.request = request
        presentationID = request.id
        super.init()
    }

    func start(cue: Cue) {
        guard !active, cue.playing?.id == presentationID else { return }
        if self.cue != nil, !belongsTo(cue) { return }
        self.cue = cue
        sessionID = cue.sessionID
        active = true
        if advancing {
            advance()
            return
        }
        load()
    }

    private func belongsTo(_ cue: Cue) -> Bool {
        sessionID == cue.sessionID
    }

    private func lookupSkips(for item: AVPlayerItem) {
        guard let cue, belongsTo(cue), item === player?.currentItem,
              let path = skipRequests.path(for: request, duration: duration) else { return }
        skipLookup?.cancel()
        skipLookup = Task { [weak self, weak item] in
            guard !Task.isCancelled else { return }
            let result: Skips? = try? await cue.get(path)
            guard !Task.isCancelled, let self, let item, item === self.player?.currentItem,
                  self.belongsTo(cue) else { return }
            if let result { self.skips = result }
            self.skipLookup = nil
            self.updateActions()
        }
    }

    // Progress is optional. Don't let a slow lookup hold up a fresh play,
    // or seek after the viewer has already started watching.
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

    private func load() {
        guard active, let cue, belongsTo(cue), cue.playing?.id == presentationID, !advancing else { return }
        loading?.cancel()
        releasePlayer()
        problem = ""
        status = retries == 0 ? "Finding a version…" : "Trying another version…"
        loading = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if self.resumeAt == nil {
                // The version is asked for while the resume point is looked
                // up (the server keeps its answer), not after it.
                let request = self.request, option = self.option
                Task { _ = try? await cue.playAnswer(request, option: option) }
                let start = await Playback.resume(self.request, cue: cue)
                guard !Task.isCancelled else { return }
                self.resumeAt = start
            }
            await self.open(at: self.resumeAt ?? 0)
        }
    }

    private func open(at start: Double) async {
        guard let cue, belongsTo(cue), cue.playing?.id == presentationID else { return }
        do {
            let a = try await cue.playAnswer(request, option: option)
            guard !Task.isCancelled, belongsTo(cue), cue.playing?.id == presentationID else { return }
            // The server can skip unavailable versions before replying.
            option = max(option, a.option ?? option)
            options = max(option, a.options ?? 1)
            if a.youtube != nil {
                recover("That version is a YouTube video, which this app can't play yet.")
                return
            }
            // Infuse can play files directly that would need conversion here.
            if !Playback.applePlays(a.url), cue.useInfuse, Infuse.installed,
               let direct = URL(string: a.url), direct.scheme?.hasPrefix("http") == true,
               direct.host != URL(string: cue.server)?.host {
                Infuse.play(direct, from: start)
                if cue.playing?.id == presentationID { cue.playing = nil }
                return
            }
            var url: URL?
            var converted = false
            if Playback.applePlays(a.url) {
                url = URL(string: a.url)
            } else if let s = a.streamUrl, let u = URL(string: s), u.host != nil {
                url = u
            } else if let token = a.convert, !token.isEmpty {
                status = "Getting it ready…"
                let info = try await cue.convertInfo(token)
                guard !Task.isCancelled, belongsTo(cue), cue.playing?.id == presentationID else { return }
                converted = true
                knownDuration = info.duration
                var hls = info.hls + "&apple=1"
                if start > 1, let seconds = Int(exactly: start.rounded(.down)) {
                    hls += "&t=\(seconds)"
                    let actual = await cue.convertStart(token, seconds: seconds)
                    guard !Task.isCancelled, belongsTo(cue), cue.playing?.id == presentationID else { return }
                    offset = actual
                }
                url = cue.url(hls)
            }
            guard let url, url.host != nil else {
                recover("This version can't play on Apple TV.")
                return
            }
            let item = AVPlayerItem(asset: SystemPlayer.asset(url, cue: cue))
            item.externalMetadata = metadata()
            item.textStyleRules = SubtitleLook.rules()
            let p = AVPlayer(playerItem: item)
            convertedSource = converted
            p.defaultRate = speed
            player = p
            // Timing stays while the same version plays again (after Retry or
            // coming back to the app) and starts in sync for anything else.
            let key = "\(request.kind)-\(request.tmdbId)-\(request.season)-\(request.episode)-\(option)"
            if key != subtitleDelayKey { subtitleDelayKey = key; subtitleDelay = 0 }
            subtitleShifter.attach(p, item: item, delay: subtitleDelay)
            lastSave = start
            monitor.start(p, item: item, live: false, converted: converted) { [weak self] in
                self?.recover("This version stopped playing.")
            }
            track(p, item: item)
            if duration > 0 { lookupSkips(for: item) }
            if !nativeControls, request.kind == "tv" {
                proposalLookup = Task { [weak self] in await self?.proposeNext(at: nil) }
            }
            subtitleLookup = Task { [weak self] in await self?.chooseSubtitles(item) }
            if !converted && start > 1 {
                // Queue the seek before play. A late seek completion must never
                // override Pause or bring a dismissed player back to life.
                seek(p, to: start)
            }
            if !paused { p.play() }
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
    }

    // Limit automatic version changes. A deliberate Retry or Other Version
    // gets another budget, but a failed source cannot cycle indefinitely.
    private func recover(_ message: String) {
        guard active, !advancing else { return }
        resumeAt = position
        save(refresh: true)
        if option < options && retries < 3 {
            retries += 1
            option += 1
            load()
        } else if player != nil, !refreshedSource, retries < 3 {
            // A lone provider URL may have expired while watching.
            refreshedSource = true
            retries += 1
            load()
        } else {
            releasePlayer()
            problem = message
        }
    }

    private func track(_ p: AVPlayer, item: AVPlayerItem) {
        ticker = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, item === self.player?.currentItem,
                      item.status == .readyToPlay, !self.seeking else { return }
                if self.player?.timeControlStatus == .playing { self.paused = false }
                self.resumeAt = self.position
                self.lookupSkips(for: item)
                self.updateActions()
                if self.restartPending {
                    // A converted stream may have reopened at a new keyframe.
                    self.save(refresh: true)
                } else if abs(self.position - self.lastSave) >= 15 {
                    self.save()
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, item === self.player?.currentItem else { return }
                self.ended()
            }
        }
    }

    var position: Double {
        guard !seeking, let t = player?.currentTime().seconds, t.isFinite, t > 0 else { return resumeAt ?? 0 }
        return offset + t
    }

    var duration: Double {
        if knownDuration.isFinite, knownDuration > 0 { return knownDuration }
        if let d = player?.currentItem?.duration.seconds, d.isFinite, d > 0 { return d + offset }
        return 0
    }

    // Register the exact episode and time with Cue before releasing its item.
    private func save(finished: Bool = false, refresh: Bool = false) {
        guard let cue, belongsTo(cue), let player, !seeking else { return }
        let clock = timeline
        let restarted = restartPending && player.currentItem?.status == .readyToPlay
        guard let sample = clock.checkpoint(itemTime: player.currentTime().seconds, finished: finished,
                                            restarted: restarted) else { return }
        var at = sample.at
        if request.kind == "movie", let c = clock.credits(skips, episode: false), at >= c { at = sample.total }
        restartPending = false
        lastSave = clock.position
        cue.saveProgress(request, position: at, duration: sample.total, refresh: refresh)
    }

    var timeline: PlayerTimeline {
        PlayerTimeline(position: position, duration: duration, offset: offset)
    }

    func toggle() {
        guard let player else { return }
        paused = player.timeControlStatus != .paused
        if paused { player.pause() } else { player.play() }
    }

    func setSpeed(_ value: Float) {
        guard let player else { return }
        speed = value
        player.defaultRate = value
        if player.timeControlStatus == .playing { player.rate = value }
    }

    func selectTrack(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup, for item: AVPlayerItem, captions: Bool) {
        guard item === player?.currentItem else { return }
        // A slow startup preference must not undo a manual choice.
        if captions {
            subtitleLookup?.cancel()
        }
        item.select(option, in: group)
    }

    func nudgeSubtitles(later: Bool) {
        guard let player, let item = player.currentItem else { return }
        subtitleDelay = SubtitleLook.nudge(subtitleDelay, later: later)
        subtitleShifter.attach(player, item: item, delay: subtitleDelay)
    }

    func resetSubtitleTiming() {
        guard let player, let item = player.currentItem else { return }
        subtitleDelay = 0
        subtitleShifter.attach(player, item: item, delay: 0)
    }

    func restyleSubtitles() {
        player?.currentItem?.textStyleRules = SubtitleLook.rules()
        objectWillChange.send()
    }

    func jump(to time: Double) {
        guard let player, let item = player.currentItem, time.isFinite else { return }
        let clock = timeline
        let target = clock.duration > 0 ? clock.target(time) : max(time, 0)
        restartPending = target == 0 && (clock.position > 5 || restartPending)
        resumeAt = target
        if let local = clock.itemTime(target) {
            if !convertedSource || item.seekableTimeRanges.contains(where: { value in
                let range = value.timeRangeValue
                return local >= range.start.seconds && local < range.start.seconds + range.duration.seconds
            }) {
                seek(player, to: local)
                return
            }
        }
        // Seek beyond the currently converted HLS window by reopening at
        // that title time. ConvertStart reports the actual keyframe offset.
        paused = player.timeControlStatus == .paused
        load()
    }

    private func seek(_ p: AVPlayer, to seconds: Double) {
        seeking = true
        seekGeneration += 1
        let generation = seekGeneration
        p.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
               toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak p] completed in
            Task { @MainActor in
                guard let self, let p, p === self.player, self.seekGeneration == generation else { return }
                self.seeking = false
                if !completed { self.restartPending = false }
                if let local = p.currentItem?.currentTime().seconds, local.isFinite {
                    self.resumeAt = self.offset + max(0, local)
                    if self.restartPending { self.save(refresh: true) }
                }
            }
        }
    }

    // ---- Optional native controls, with Cue's extras ----

    func configure(_ vc: AVPlayerViewController) {
        controller = vc
        vc.delegate = self
        // Speeds in the player's menu (0.5x to 2x).
        vc.speeds = AVPlaybackSpeed.systemDefaultSpeeds
        guard hasOtherVersion, let source = player else { return }
        vc.transportBarCustomMenuItems = [UIAction(title: "Other Version", image: UIImage(systemName: "rectangle.stack")) { [weak self, weak source] _ in
            Task { @MainActor in
                guard let self, let source, self.player === source else { return }
                self.otherVersion()
            }
        }]
    }

    // Skip Intro (or Recap) while one plays, Next Episode at the credits.
    private func updateActions() {
        guard let vc = controller, let item = player?.currentItem else { return }
        let pos = position
        let prompt = timeline.prompt(skips)
        var want = prompt?.label ?? ""
        if request.kind == "tv", duration > 0 {
            let credits = timeline.credits(skips)
            if !proposed, skipLookup == nil {
                proposed = true
                let transition = autoNext && duration - pos > 5 ? credits.map { max($0, pos + 3) } : nil
                proposalLookup = Task { [weak self] in await self?.proposeNext(at: transition) }
            }
            if timeline.offerNext(skips), upNext != nil, !scheduledProposal { want = "next" }
        }
        guard want != shownAction else { return }
        shownAction = want
        switch want {
        case "Skip Intro", "Skip Recap":
            vc.contextualActions = [UIAction(title: want, image: UIImage(systemName: "forward.fill")) { [weak self, weak item, label = want] _ in
                Task { @MainActor in
                    guard let self, let item, item === self.player?.currentItem,
                          let prompt = self.timeline.prompt(self.skips), prompt.label == label else { return }
                    self.jump(to: prompt.end)
                }
            }]
        case "next":
            vc.contextualActions = [UIAction(title: "Next Episode", image: UIImage(systemName: "forward.end.fill")) { [weak self, weak item] _ in
                Task { @MainActor in
                    guard let self, let item, let player = self.player, item === player.currentItem,
                          let next = self.upNext else { return }
                    self.chooseEpisode(next, from: player)
                }
            }]
        default:
            vc.contextualActions = []
        }
    }

    // Cue can jump straight to the next episode. AVKit schedules a proposal at the credits.
    private func proposeNext(at credits: Double?) async {
        guard !Task.isCancelled, let cue, let item = player?.currentItem,
              let n = try? await cue.next(request.tmdbId, season: request.season, episode: request.episode) else { return }
        guard !Task.isCancelled, item === player?.currentItem else { return }
        guard belongsTo(cue), n.aired != false,
              n.season != request.season || n.episode != request.episode else { return }
        guard let credits else {
            upNext = n
            if nativeControls { updateActions() }
            return
        }
        let picture = await Artwork.upNextPreview(n.stillUrl)
        guard !Task.isCancelled, belongsTo(cue), item === player?.currentItem else { return }
        let p = AVContentProposal(contentTimeForTransition: CMTime(seconds: max(credits - offset, 1), preferredTimescale: 600),
                                  title: n.title, previewImage: picture)
        p.automaticAcceptanceInterval = 20
        scheduledProposal = true
        item.nextContentProposal = p
        upNext = n
    }

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController, shouldPresent proposal: AVContentProposal) -> Bool {
        MainActor.assumeIsolated {
            guard playerViewController === controller, let item = player?.currentItem,
                  let n = upNext, let cue else { return false }
            // AVKit can copy a proposal or clear it before the delegate runs.
            // Bind acceptance to the item that actually presented it.
            presentedItem = item
            let info = UpNextInfo(line: "S\(n.season):E\(n.episode) · \(n.title)", overview: n.overview ?? "", still: n.stillUrl)
            playerViewController.contentProposalViewController = UpNextProposal(info: info, accent: cue.accentColor)
            return true
        }
    }

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController, didAccept proposal: AVContentProposal) {
        MainActor.assumeIsolated {
            guard playerViewController === controller, let presentedItem, presentedItem === player?.currentItem else { return }
            ended()
        }
    }

    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController, didReject proposal: AVContentProposal) {
        // Watch Credits: the picture goes back full size and the credits play;
        // at the end the next episode starts anyway.
    }

    func retry() {
        retries = 0
        refreshedSource = false
        paused = false
        load()
    }

    func otherVersion() {
        guard active, !advancing else { return }
        if let player {
            resumeAt = position
            paused = player.timeControlStatus == .paused
            save(refresh: true)
        }
        retries = 0
        refreshedSource = false
        option = option < options ? option + 1 : 1
        load()
    }

    private func ended() {
        // The native proposal and the item end notification can arrive
        // together. Claim this episode before starting any async work.
        guard active, !advancing, player != nil else { return }
        advancing = true
        save(finished: true, refresh: true)
        let next = upNext
        releasePlayer()
        if autoNext { advance(next) }
        else if let cue, belongsTo(cue), cue.playing?.id == presentationID { cue.playing = nil }
    }

    func chooseEpisode(_ episode: WatchEpisode, from source: AVPlayer) {
        guard active, !advancing, source === player, let cue, belongsTo(cue),
              cue.playing?.id == presentationID, request.kind == "tv", episode.aired != false,
              episode.season != request.season || episode.episode != request.episode else { return }
        let atCredits = timeline.credits(skips).map { position >= $0 } ?? false
        save(finished: atCredits, refresh: true)
        releasePlayer()
        beginEpisode(episode, start: -1)
    }

    private func beginEpisode(_ n: WatchEpisode, start: Double) {
        request = PlayRequest(kind: "tv", tmdbId: request.tmdbId, season: n.season, episode: n.episode,
                              title: request.title, subtitle: "S\(n.season):E\(n.episode) · \(n.title)", start: start)
        advancing = false
        option = 1
        options = 1
        retries = 0
        refreshedSource = false
        resumeAt = nil
        restartPending = false
        paused = false
        load()
    }

    private func advance(_ proposedEpisode: WatchEpisode? = nil) {
        guard let cue, belongsTo(cue), cue.playing?.id == presentationID else { return }
        guard request.kind == "tv" else {
            cue.playing = nil
            return
        }
        status = "Finding the next episode…"
        loading?.cancel()
        loading = Task { [weak self, request] in
            guard !Task.isCancelled else { return }
            var next = proposedEpisode
            if next == nil {
                next = try? await cue.next(request.tmdbId, season: request.season, episode: request.episode)
            }
            guard !Task.isCancelled, let self, self.belongsTo(cue), cue.playing?.id == self.presentationID else { return }
            guard let n = next, n.aired != false,
                  n.season != request.season || n.episode != request.episode else {
                cue.playing = nil
                return
            }
            self.beginEpisode(n, start: 0)
        }
    }

    func stop() {
        guard active else { return }
        active = false
        loading?.cancel()
        loading = nil
        if let player, !advancing {
            resumeAt = position
            paused = player.timeControlStatus == .paused
            save(refresh: true)
        }
        releasePlayer()
    }

    private func releasePlayer() {
        monitor.stop()
        subtitleShifter.detach()
        skipLookup?.cancel()
        skipLookup = nil
        skipRequests = SkipLookup()
        skips = nil
        scheduledProposal = false
        subtitleLookup?.cancel()
        subtitleLookup = nil
        proposalLookup?.cancel()
        proposalLookup = nil
        if let t = ticker { player?.removeTimeObserver(t) }
        ticker = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        controller?.contextualActions = []
        controller?.delegate = nil
        controller = nil
        player?.pause()
        player?.currentItem?.cancelPendingSeeks()
        player?.currentItem?.nextContentProposal = nil
        player?.replaceCurrentItem(with: nil)
        player = nil
        seeking = false
        offset = 0
        knownDuration = 0
        proposed = false
        shownAction = ""
        upNext = nil
        presentedItem = nil
    }

    private func metadata() -> [AVMetadataItem] {
        func item(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m.copy() as! AVMetadataItem
        }
        var out = [item(.commonIdentifierTitle, request.title)]
        if !request.subtitle.isEmpty { out.append(item(.iTunesMetadataTrackSubTitle, request.subtitle)) }
        return out
    }

    // Settings' Subtitles: English or off as a film or episode starts
    // (left to Apple TV otherwise). The viewer can override this during playback.
    private func chooseSubtitles(_ item: AVPlayerItem) async {
        let want = PlaybackPrefs.subtitles
        guard !Task.isCancelled, !want.isEmpty,
              let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
              !Task.isCancelled, item === player?.currentItem else { return }
        if want == "off" {
            item.select(nil, in: group)
            return
        }
        let options = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options, filteredAndSortedAccordingToPreferredLanguages: [want])
        if let pick = options.first(where: { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }) ?? options.first {
            item.select(pick, in: group)
        }
    }

    // Files Apple's player opens as they are.
    static func applePlays(_ link: String) -> Bool {
        guard let path = URL(string: link)?.path.lowercased() else { return false }
        return path.hasSuffix(".mp4") || path.hasSuffix(".m4v") || path.hasSuffix(".mov")
    }
}

@MainActor
struct VODPlayerScreen: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let request: PlayRequest
    @StateObject private var playback: Playback
    @State private var panel: PlayerPanel?

    init(request: PlayRequest) {
        self.request = request
        _playback = StateObject(wrappedValue: Playback(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let p = playback.player {
                if playback.nativeControls {
                    SystemPlayer(player: p) { vc in playback.configure(vc) }
                        .id(ObjectIdentifier(p)).ignoresSafeArea()
                } else {
                    SystemPlayer(player: p) { vc in
                        vc.showsPlaybackControls = false
                        vc.view.isUserInteractionEnabled = false
                    }
                    .allowsHitTesting(false).ignoresSafeArea()
                    PlayerControls(playback: playback, player: p, panel: $panel) { dismiss() }
                        .id(ObjectIdentifier(p))
                }
            }
            if !playback.problem.isEmpty {
                PlaybackFailure(title: playback.request.title, message: playback.problem,
                                retry: { playback.retry() },
                                otherVersion: playback.hasOtherVersion ? { playback.otherVersion() } : nil)
            } else if playback.player == nil {
                VStack(spacing: 24) {
                    LoadingMark()
                    Text(playback.request.title).font(.title3.bold())
                    Text(playback.status).foregroundStyle(.secondary)
                }
            }
            if playback.player != nil && playback.problem.isEmpty {
                ShiftedSubtitles(shifter: playback.subtitleShifter)
            }
            PinnedScoreView(playing: true, visible: panel == nil)
        }
        .onChange(of: playback.player) { _, _ in panel = nil }
        .onAppear { if phase == .active { playback.start(cue: cue) } }
        .onChange(of: phase) { _, phase in
            if phase == .background { playback.stop() }
            if phase == .active { playback.start(cue: cue) }
        }
        .onDisappear { playback.stop() }
        .cueNotices(playing: true, visible: panel == nil)
    }
}
