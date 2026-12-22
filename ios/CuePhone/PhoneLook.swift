import SwiftUI
import UIKit

// The little the app draws itself (WebApp.swift shows everything else), in
// the web app's look: Sora for headings, IBM Plex Sans for the rest, and
// pills on graphite.

// ---- Type ----

enum CueType {
    private static let cache = NSCache<NSString, UIFont>()

    // Headings and titles (Sora).
    static func display(_ size: CGFloat, _ weight: CGFloat = 700) -> Font {
        Font(uiDisplay(size, weight) as CTFont)
    }

    // Everything else (IBM Plex Sans).
    static func body(_ size: CGFloat, _ weight: CGFloat = 400) -> Font {
        Font(uiBody(size, weight) as CTFont)
    }

    static func uiBody(_ size: CGFloat, _ weight: CGFloat = 400) -> UIFont { font("IBMPlexSans-Regular", size, weight) }
    static func uiDisplay(_ size: CGFloat, _ weight: CGFloat = 700) -> UIFont { font("Sora-Regular", size, weight) }

    // The fonts are variable: one file, any weight along its 'wght' axis.
    private static func font(_ name: String, _ size: CGFloat, _ weight: CGFloat) -> UIFont {
        let key = "\(name)-\(size)-\(weight)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let wght = 0x7767_6874 // 'wght'
        let attributes: [UIFontDescriptor.AttributeName: Any] = [
            .name: name,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: weight],
        ]
        let made = UIFont(descriptor: UIFontDescriptor(fontAttributes: attributes), size: size)
        cache.setObject(made, forKey: key)
        return made
    }
}

// ---- Colours ----

extension Color {
    static let cueWhite = Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE7 / 255)
    static let cueText = Color(red: 0xE8 / 255, green: 0xEA / 255, blue: 0xED / 255)
    static let cueDim = Color(red: 0x8B / 255, green: 0x93 / 255, blue: 0xA1 / 255)
    static let cueInk = Color(red: 0.043, green: 0.047, blue: 0.059)
    // The web app's page colour, so nothing flashes as it opens.
    static let cueBackground = Color(red: 0x10 / 255, green: 0x11 / 255, blue: 0x14 / 255)
}

extension Animation {
    // Quick to start, settling gently into place (Fire TV's Settle).
    static func cueSettle(_ duration: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: duration) }
}

// ---- The Cue mark and lockup ----

struct CueLockup: View {
    var size: CGFloat = 26

    var body: some View {
        HStack(spacing: size * 0.22) {
            CueMarkShape()
                .fill(Color.cueWhite)
                .frame(width: size, height: size)
            Text("cue")
                .font(CueType.display(size * 0.92, 700))
                .foregroundStyle(Color.cueText)
                .offset(y: -size * 0.04)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cue")
    }
}

// ---- Buttons ----

// A rounded pill: white with dark words for the main action, a soft glass
// one otherwise (Play, More info).
struct PhonePill: ButtonStyle {
    var primary = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(CueType.body(compact ? 14 : 16, 600))
            .lineLimit(1)
            .padding(.horizontal, compact ? 14 : 20)
            .frame(minHeight: compact ? 36 : 48)
            .foregroundStyle(primary ? Color.cueInk : Color.cueText)
            .background {
                if primary {
                    Capsule().fill(Color.cueWhite)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color.white.opacity(0.1)))
                }
            }
            .overlay(Capsule().strokeBorder(Color.white.opacity(primary ? 0 : 0.08)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.cueSettle(0.2), value: configuration.isPressed)
    }
}
