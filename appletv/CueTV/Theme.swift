import SwiftUI
import UIKit

// The profile's theme, as chosen in Watch's Settings (Colors), as on Fire
// TV: its colour, how much it glows, and the background behind every page
// (Graphite, Midnight, Black, Slate or Tinted). Cue keeps it (Cue.keepTheme)
// and tells CueLook; pages redraw with it because they watch Cue.
enum CueLook {
    static var accent: Color = .cueWhite
    static var background = "graphite"
    static var glow = "off"

    @MainActor
    static func use(_ cue: Cue) {
        accent = cue.accentColor
        background = cue.themeBackground.isEmpty ? "graphite" : cue.themeBackground
        glow = cue.themeGlow.isEmpty ? "off" : cue.themeGlow
    }

    // Fire TV's Background.
    static var backgroundColor: Color {
        switch background {
        case "black": return Color(rgb: 0x000000)
        case "midnight": return Color(rgb: 0x101114)
        case "slate": return Color(rgb: 0x0E1522)
        case "tinted": return Color(rgb: 0x0D0E11).mixed(with: accent, by: 0.07)
        default: return Color(rgb: 0x0B0B0C) // graphite
        }
    }

    // Fire TV's Panel: cards and boxes a step up from the background.
    static var panelColor: Color {
        switch background {
        case "black": return Color(rgb: 0x141416)
        case "midnight": return Color(rgb: 0x1B1D22)
        case "slate": return Color(rgb: 0x1A2333)
        case "tinted": return Color(rgb: 0x191B20).mixed(with: accent, by: 0.1)
        default: return Color(rgb: 0x171719)
        }
    }

    // How strongly things glow in the theme's colour: off, soft or strong.
    static var glowAmount: Double {
        switch glow {
        case "off": return 0
        case "strong": return 1.8
        default: return 1
        }
    }
}

extension Color {
    // The page background in the profile's theme (was Fire TV's graphite only).
    static var cueBackground: Color { CueLook.backgroundColor }
    static var cuePanel: Color { CueLook.panelColor }

    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    // This colour a share of the way to another (Compose's lerp).
    func mixed(with other: Color, by t: Double) -> Color {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        UIColor(self).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = CGFloat(t)
        return Color(red: Double(r1 + (r2 - r1) * k), green: Double(g1 + (g2 - g1) * k), blue: Double(b1 + (b2 - b1) * k))
    }
}

// Behind every page: the theme's background, with a soft glow of the
// profile's colour from the top left when the theme glows (Fire TV's
// AmbientBackground with no picture).
@MainActor
struct CueBackdrop: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        // Reading cue's theme here redraws this when it changes.
        let _ = (cue.themeBackground, cue.themeGlow, cue.accent)
        ZStack {
            Color.cueBackground
            if CueLook.glowAmount > 0 {
                GeometryReader { g in
                    RadialGradient(
                        colors: [cue.accentColor.opacity(min(0.18 * CueLook.glowAmount, 1)), .clear],
                        center: UnitPoint(x: 0.12, y: 0),
                        startRadius: 0,
                        endRadius: g.size.width * 0.6
                    )
                }
            }
        }
        .ignoresSafeArea()
        .animation(.cueSettle(0.6), value: cue.themeBackground)
    }
}
