import AVFoundation
import CoreMedia
import SwiftUI

// Subtitles in the player: reading the ones Cue finds (WebVTT), and how
// they look. Small, medium or large, with or without a dark band behind.

struct SubtitleLine: Equatable {
    let start: Double
    let end: Double
    let text: String
}

enum PhoneSubtitles {
    static var size: String { UserDefaults.standard.string(forKey: "subsSize") ?? "medium" }
    static var band: Bool { UserDefaults.standard.object(forKey: "subsBand") as? Bool ?? true }

    // A line's height as a share of the screen's, as on the web.
    static func share(_ size: String) -> CGFloat {
        switch size {
        case "small": return 0.032
        case "large": return 0.056
        default: return 0.042
        }
    }

    // The same look for subtitles inside the file, which iOS draws.
    static func rules() -> [AVTextStyleRule] {
        let percent: Double = size == "small" ? 80 : size == "large" ? 135 : 100
        var look: [String: Any] = [
            kCMTextMarkupAttribute_RelativeFontSize as String: percent,
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1, 1, 1, 1],
            kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String: band ? [0.72, 0, 0, 0] : [0, 0, 0, 0],
        ]
        if !band { look[kCMTextMarkupAttribute_CharacterEdgeStyle as String] = kCMTextMarkupCharacterEdgeStyle_DropShadow }
        return AVTextStyleRule(textMarkupAttributes: look).map { [$0] } ?? []
    }

    static func read(_ vtt: String) -> [SubtitleLine] {
        var out: [SubtitleLine] = []
        var times: (Double, Double)?
        var words: [String] = []
        func finish() {
            if let t = times, !words.isEmpty { out.append(SubtitleLine(start: t.0, end: t.1, text: words.joined(separator: "\n"))) }
            times = nil
            words = []
        }
        for raw in vtt.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { finish(); continue }
            if let arrow = line.range(of: "-->") {
                finish()
                let after = line[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
                if let a = seconds(String(line[..<arrow.lowerBound])), let b = seconds(String(after.prefix { $0 != " " })) { times = (a, b) }
            } else if times != nil {
                let tidy = line.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                if !tidy.isEmpty { words.append(tidy) }
            }
        }
        finish()
        return out
    }

    private static func seconds(_ s: String) -> Double? {
        let parts = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard parts.count >= 2, !parts.contains(where: { $0 == nil }) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }
}

// The line being said now, over the picture.
@MainActor
struct SubtitleView: View {
    @ObservedObject var playback: PhonePlayback
    @AppStorage("subsSize") private var size = "medium"
    @AppStorage("subsBand") private var band = true
    let height: CGFloat
    let raised: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let t = playback.exact
            let now = playback.lines.filter { $0.start <= t && t < $0.end }.map(\.text).joined(separator: "\n")
            if !now.isEmpty {
                Text(now)
                    .font(CueType.body(max(12, height * PhoneSubtitles.share(size)), 500))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(band ? 0 : 0.9), radius: 2, y: 1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(band ? 0.72 : 0))
            }
        }
        .padding(.bottom, raised ? 110 : 24)
        .padding(.horizontal, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }
}
