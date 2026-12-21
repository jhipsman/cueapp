import AVFoundation
import CoreMedia
import SwiftUI

// How subtitles look and when they show, chosen in the player's Audio &
// Subtitles panel. Size and background stay on this Apple TV for what plays
// next; timing is for the video playing, since each file is out by its own
// amount. The same choices as on Fire TV.
enum SubtitleLook {
    static let step = 0.25
    static let limit = 10.0

    static let sizes: [(String, String)] = [
        ("small", "Small"), ("medium", "Medium"), ("large", "Large"), ("xlarge", "Extra large"),
    ]
    static let backgrounds: [(String, String)] = [
        ("band", "Dark band"), ("black", "Solid black"), ("none", "Shadow only"),
    ]

    static var size: String {
        get { UserDefaults.standard.string(forKey: "subsSize").flatMap { s in sizes.contains { $0.0 == s } ? s : nil } ?? "medium" }
        set { UserDefaults.standard.set(newValue, forKey: "subsSize") }
    }

    static var background: String {
        get { UserDefaults.standard.string(forKey: "subsBackground").flatMap { b in backgrounds.contains { $0.0 == b } ? b : nil } ?? "band" }
        set { UserDefaults.standard.set(newValue, forKey: "subsBackground") }
    }

    // Percent of Apple's own subtitle size.
    static func percent(_ size: String) -> Double {
        switch size {
        case "small": return 85
        case "large": return 135
        case "xlarge": return 170
        default: return 100
        }
    }

    // The rules Apple's player draws its own subtitles with.
    static func rules() -> [AVTextStyleRule] {
        var attributes: [String: Any] = [
            kCMTextMarkupAttribute_RelativeFontSize as String: percent(size),
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1, 1, 1, 1],
        ]
        switch background {
        case "black":
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [1, 0, 0, 0]
        case "none":
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [0, 0, 0, 0]
            attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] = kCMTextMarkupCharacterEdgeStyle_DropShadow
        default:
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [0.72, 0, 0, 0]
        }
        return AVTextStyleRule(textMarkupAttributes: attributes).map { [$0] } ?? []
    }

    static func nudge(_ delay: Double, later: Bool) -> Double {
        min(limit, max(-limit, delay + (later ? step : -step)))
    }

    // "In sync", "0.5 s later", "1.25 s earlier".
    static func timingText(_ delay: Double) -> String {
        if abs(delay) < 0.001 { return "In sync" }
        var n = String(format: "%.2f", abs(delay))
        while n.hasSuffix("0") { n.removeLast() }
        if n.hasSuffix(".") { n.removeLast() }
        return "\(n) s " + (delay > 0 ? "later" : "earlier")
    }
}

// Subtitles shown earlier or later than the picture. Apple's player has no
// setting for it, so while a delay is set Cue takes the lines from the video
// itself (a legible output, which can hand them over ahead of time) and draws
// them at the moved time; at In sync Apple's player draws them again.
@MainActor
final class SubtitleShifter: NSObject, ObservableObject, AVPlayerItemLegibleOutputPushDelegate {
    @Published private(set) var text = ""
    private(set) var delay = 0.0
    private weak var player: AVPlayer?
    private weak var item: AVPlayerItem?
    private var output: AVPlayerItemLegibleOutput?
    private var ticker: Any?
    // Lines by their time in the video, oldest first.
    private var lines: [(time: Double, text: String)] = []
    private var lastTick = -1.0

    func attach(_ player: AVPlayer, item: AVPlayerItem, delay: Double) {
        // A new step on the same video keeps the lines already collected.
        if let output, self.item === item, self.player === player, abs(delay) >= 0.001 {
            self.delay = delay
            output.advanceIntervalForDelegateInvocation = max(0, -delay) + 0.5
            tick(player.currentTime().seconds)
            return
        }
        detach()
        self.delay = delay
        guard abs(delay) >= 0.001 else { return }
        self.player = player
        self.item = item
        let o = AVPlayerItemLegibleOutput()
        o.suppressesPlayerRendering = true
        // Earlier needs the lines before their time; a little extra in hand.
        o.advanceIntervalForDelegateInvocation = max(0, -delay) + 0.5
        o.setDelegate(self, queue: .main)
        item.add(o)
        output = o
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    func detach() {
        if let output, let item { item.remove(output) }
        if let ticker, let player { player.removeTimeObserver(ticker) }
        output = nil
        ticker = nil
        player = nil
        item = nil
        lines = []
        lastTick = -1
        text = ""
    }

    nonisolated func legibleOutput(_ output: AVPlayerItemLegibleOutput,
                                   didOutputAttributedStrings strings: [NSAttributedString],
                                   nativeSampleBuffers nativeSamples: [Any],
                                   forItemTime itemTime: CMTime) {
        let words = strings.map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        let at = itemTime.seconds
        MainActor.assumeIsolated { self.add(at, words) }
    }

    private func add(_ time: Double, _ words: String) {
        guard time.isFinite else { return }
        if let i = lines.firstIndex(where: { $0.time > time }) {
            lines.insert((time, words), at: i)
        } else {
            lines.append((time, words))
        }
    }

    private func tick(_ now: Double) {
        guard now.isFinite else { return }
        // A seek: what was collected belongs to another part of the video.
        if lastTick >= 0, abs(now - lastTick) > 2 {
            lines.removeAll { abs($0.time - now) > abs(delay) + 2 }
        }
        lastTick = now
        let at = now - delay
        guard let i = lines.lastIndex(where: { $0.time <= at }) else {
            if !text.isEmpty { text = "" }
            return
        }
        if text != lines[i].text { text = lines[i].text }
        // Keep ten seconds behind, so a later step still finds its line.
        let keepFrom = lines.lastIndex(where: { $0.time <= at - SubtitleLook.limit - 2 }) ?? 0
        if keepFrom > 0 { lines.removeFirst(keepFrom) }
    }
}

// The moved lines, drawn like Apple's own with the chosen size and background.
struct ShiftedSubtitles: View {
    @ObservedObject var shifter: SubtitleShifter

    var body: some View {
        if !shifter.text.isEmpty {
            let background = SubtitleLook.background
            Text(shifter.text)
                .font(.system(size: 48 * SubtitleLook.percent(SubtitleLook.size) / 100, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(background == "none" ? 0.9 : 0), radius: 3, x: 1, y: 2)
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(background == "black" ? Color.black : (background == "none" ? .clear : Color.black.opacity(0.72)),
                            in: RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: 1500)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 80)
                .allowsHitTesting(false)
                .accessibilityIdentifier("player.shiftedSubtitles")
        }
    }
}
