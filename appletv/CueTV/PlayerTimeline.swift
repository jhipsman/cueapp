import Foundation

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

    func credits(_ skips: Skips?) -> Double? {
        guard duration > 0 else { return nil }
        if let start = skips?.creditsStart, start > 0, start < duration { return start }
        if let tail = skips?.creditsFromEnd, tail > 0, tail < duration { return duration - tail }
        // Never cover the opening of a short episode when metadata is absent.
        return duration - min(40, duration * 0.1)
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
