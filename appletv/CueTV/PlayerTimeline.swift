import Foundation

enum PlaybackControl: Hashable {
    case play, rewind, forward, timeline, start, episodes, tracks, speed, more, next, version, skip

    // Use the same set for layout and remote traversal. Duration, version
    // count and the next episode can arrive at different times.
    static func row(seekable: Bool, series: Bool, versions: Bool, next: Bool) -> [Self] {
        var controls: [Self] = [.play]
        if seekable { controls += [.rewind, .forward, .start] }
        if series { controls.append(.episodes) }
        controls += [.tracks, .speed]
        if versions { controls.append(.version) }
        if series && next { controls.append(.next) }
        // Last, so the buttons before it keep their places on the remote.
        controls.append(.more)
        return controls
    }
}

// Viewers and Cue progress always use title time. Converted HLS can start
// at a keyframe partway through that same title.
struct PlayerTimeline {
    let position: Double
    let duration: Double
    let offset: Double

    init(position: Double, duration: Double, offset: Double = 0) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.offset = offset.isFinite ? max(0, offset) : 0
        let current = position.isFinite ? max(0, position) : 0
        self.position = self.duration > 0 ? min(self.duration, current) : current
    }

    var fraction: Double { duration > 0 ? position / duration : 0 }

    func target(_ time: Double) -> Double {
        guard time.isFinite else { return position }
        return min(max(time, 0), max(duration - 1, 0))
    }

    func itemTime(_ titleTime: Double) -> Double? {
        guard titleTime.isFinite, titleTime >= offset else { return nil }
        return titleTime - offset
    }

    // Ignore startup samples so that opening a broken replacement cannot
    // erase the last resume point. An explicit, completed restart can save 0.
    func checkpoint(itemTime: Double, finished: Bool, restarted: Bool) -> (at: Double, total: Double)? {
        let total = finished && duration == 0 ? position : duration
        guard total > 0 else { return nil }
        if finished { return (total, total) }
        guard itemTime.isFinite, itemTime >= 0 else { return nil }
        if restarted && offset == 0 && itemTime <= 5 { return (min(itemTime, total), total) }
        guard itemTime > 0, position > 5 else { return nil }
        return (position, total)
    }

    static func time(_ value: Double) -> String {
        guard value.isFinite, let n = Int(exactly: max(0, value).rounded(.down)) else { return "–:––" }
        if n >= 3600 { return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) }
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    struct Prompt: Equatable {
        let label: String
        let end: Double
    }

    func prompt(_ skips: Skips?) -> Prompt? {
        func active(_ segment: Segment?, _ label: String) -> Prompt? {
            guard let s = segment, s.start >= 0, position >= s.start,
                  position < s.end - 1, s.end.isFinite, duration == 0 || s.end < duration else { return nil }
            return Prompt(label: label, end: s.end)
        }
        return active(skips?.recap, "Skip Recap") ?? active(skips?.intro, "Skip Intro")
    }

    // Match the server's four-minute ceiling for episode credits. A
    // guessed end time must never trigger a transition or mark a title done.
    // Credits the household marked by hand are taken as marked.
    func credits(_ skips: Skips?, episode: Bool = true) -> Double? {
        guard duration > 0 else { return nil }
        let marked = skips?.creditsMarked == true
        func valid(_ start: Double) -> Bool {
            start > duration / 2 && start < duration && (!episode || marked || duration - start <= 240)
        }
        if let start = skips?.creditsStart, valid(start) { return start }
        if let tail = skips?.creditsFromEnd, valid(duration - tail) { return duration - tail }
        return nil
    }

    // Without a marker the next episode is still available manually.
    // Only AVPlayer's end notification can advance playback in that case.
    func offerNext(_ skips: Skips?) -> Bool {
        guard duration > 0 else { return false }
        let start = credits(skips) ?? (duration - min(10, duration * 0.1))
        return position >= start
    }
}

// An item may start with indefinite duration. Ask for household markers
// once, then upgrade once when a duration is available to match the cut.
struct SkipLookup {
    private var lastDuration: Double?

    mutating func path(for request: PlayRequest, duration: Double) -> String? {
        let length = duration.isFinite && duration > 0 ? duration : 0
        if let lastDuration, lastDuration > 0 || length == 0 { return nil }
        lastDuration = length
        return "/api/watch/skips/\(request.kind)/\(request.tmdbId)?season=\(request.season)&episode=\(request.episode)&duration=\(length)"
    }
}

// Count real viewing time only. Pauses, buffering and menu browsing must
// never burn through a countdown while the viewer is making a choice.
struct NextCountdown {
    private(set) var remaining: Double = 20
    private var lastTick: TimeInterval?

    mutating func tick(at time: TimeInterval, running: Bool) {
        if let previous = lastTick, running {
            remaining = max(0, remaining - min(1, max(0, time - previous)))
        }
        lastTick = running ? time : nil
    }
}

// A picture adjusted by hand, for a film or show with odd black bars or a
// squashed picture: its width and height as shares of the screen's, and
// how far it's moved from the middle (shares of the screen). Kept per
// title on this Apple TV, as Fire TV keeps it per title or channel.
struct PictureAdjust: Equatable {
    var sx: Double, sy: Double, tx: Double, ty: Double
    static let whole = PictureAdjust(sx: 1, sy: 1, tx: 0, ty: 0)
    static let range = 0.5...2.5

    // One press of an arrow, sizing or moving: right is wider (or further
    // right), up is taller (or higher).
    func nudge(dx: Double, dy: Double, moving: Bool, step: Double = 0.02) -> PictureAdjust {
        var n = self
        if moving { n.tx += dx * step; n.ty -= dy * step } else { n.sx += dx * step; n.sy += dy * step }
        return n.clamped
    }

    var clamped: PictureAdjust {
        PictureAdjust(sx: min(max(sx, Self.range.lowerBound), Self.range.upperBound),
                      sy: min(max(sy, Self.range.lowerBound), Self.range.upperBound),
                      tx: min(max(tx, -0.5), 0.5), ty: min(max(ty, -0.5), 0.5))
    }

    var text: String { "\(sx),\(sy),\(tx),\(ty)" }

    init(sx: Double, sy: Double, tx: Double, ty: Double) {
        self.sx = sx; self.sy = sy; self.tx = tx; self.ty = ty
    }

    init?(text: String?) {
        let f = (text ?? "").split(separator: ",").compactMap { Double($0) }
        guard f.count == 4, f.allSatisfy(\.isFinite) else { return nil }
        self = PictureAdjust(sx: f[0], sy: f[1], tx: f[2], ty: f[3]).clamped
    }

    // Where a picture of aspect video (width over height) sits now on a
    // screen of aspect screen, by fit: the place to start adjusting from.
    static func fitted(video: Double, screen: Double, fit: String) -> PictureAdjust {
        guard video > 0, screen > 0, video.isFinite, screen.isFinite else { return .whole }
        let wider = video > screen
        switch fit {
        case "stretch": return .whole
        case "zoom": return (wider ? PictureAdjust(sx: video / screen, sy: 1, tx: 0, ty: 0)
                                   : PictureAdjust(sx: 1, sy: screen / video, tx: 0, ty: 0)).clamped
        default: return (wider ? PictureAdjust(sx: 1, sy: screen / video, tx: 0, ty: 0)
                               : PictureAdjust(sx: video / screen, sy: 1, tx: 0, ty: 0)).clamped
        }
    }
}

// Marking the intro by hand: waiting for Select where it starts, then
// where it ends.
enum IntroMarking: Equatable {
    case start
    case end(from: Double)
}
