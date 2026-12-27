import SwiftUI
import UIKit

// Cue's look on Apple TV, the same as on Fire TV / Google TV (android/app/
// src/main/java/app/cue/tv/home/Look.kt and Parts.kt): graphite greys, the
// highlighted title's picture across the top right, white pills that the
// highlight fills, cards that lift with a thin white edge, and a side menu.
// Sizes are the Android ones doubled (a 1080p TV is 960 dp wide there,
// 1920 points here).

enum Look {
    // Graphite (#0B0B0C) and its panel (#171719), or the profile's theme
    // background chosen in Watch's settings (Theme.swift).
    static var background: Color { CueLook.backgroundColor }
    static var panel: Color { CueLook.panelColor }
    static let dim = Color(red: 0.65, green: 0.66, blue: 0.68)           // #A6A8AE
    static let ink = Color(red: 0.043, green: 0.047, blue: 0.059)        // text on white
    static let gutter: CGFloat = 96
    static let corner: CGFloat = 24
    static let settle = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.19)
}

extension Color {
    static var cueBackground: Color { Look.background }
}

// A rounded button: faintly lit, and white with dark words when the
// highlight is on it (Play, My List, More Info).
struct PillStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, primary: primary)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            configuration.label
                .font(.system(size: 26, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 36)
                .frame(height: 72)
                .foregroundStyle(focused ? Look.ink : .white)
                .background(Capsule().fill(focused ? Color.white : Color.white.opacity(primary ? 0.25 : 0.14)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(focused ? 0 : 0.12), lineWidth: 2))
                .scaleEffect(still ? 1 : (configuration.isPressed ? 0.98 : (focused ? 1.05 : 1)))
                .opacity(!enabled ? 0.45 : (still && configuration.isPressed ? 0.8 : 1))
                .animation(still ? nil : Look.settle, value: focused)
        }
    }
}

// A round button with an icon (My List, thumbs).
struct CircleStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        CircleBody(configuration: configuration, on: on)
    }

    private struct CircleBody: View {
        let configuration: ButtonStyleConfiguration
        let on: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            configuration.label
                .font(.system(size: 28, weight: .semibold))
                .frame(width: 72, height: 72)
                .foregroundStyle(focused ? Look.ink : .white)
                .background(Circle().fill(focused ? Color.white : Color.white.opacity(on ? 0.35 : 0.14)))
                .overlay(Circle().strokeBorder(Color.white.opacity(focused ? 0 : (on ? 0.5 : 0.12)), lineWidth: 2))
                .scaleEffect(still ? 1 : (configuration.isPressed ? 0.95 : (focused ? 1.1 : 1)))
                .opacity(still && configuration.isPressed ? 0.8 : 1)
                .animation(still ? nil : Look.settle, value: focused)
        }
    }
}

// One choice among several (a season, Movies or Shows): plain words, the
// chosen one bright with a short line under it; a white pill when highlighted.
struct ChoiceStyle: ButtonStyle {
    var selected: Bool
    var accent: Color

    func makeBody(configuration: Configuration) -> some View {
        ChoiceBody(configuration: configuration, selected: selected, accent: accent)
    }

    private struct ChoiceBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let accent: Color
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            configuration.label
                .font(.system(size: 26, weight: selected ? .bold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 32)
                .frame(height: 68)
                .foregroundStyle(focused ? Look.ink : (selected ? .white : .white.opacity(0.65)))
                .background(Capsule().fill(focused ? Color.white : .clear))
                .overlay(alignment: .bottom) {
                    if selected && !focused {
                        Capsule().fill(accent).frame(width: 36, height: 5).padding(.bottom, 6)
                    }
                }
                .scaleEffect(focused && !still ? 1.05 : 1)
                .opacity(still && configuration.isPressed ? 0.8 : 1)
                .animation(still ? nil : Look.settle, value: focused)
        }
    }
}

// A card's lift: a little bigger, a thin white edge and a soft shadow while
// the highlight is on it, and the light catching it from the top.
struct LiftStyle: ButtonStyle {
    var scale: CGFloat = 1.11

    func makeBody(configuration: Configuration) -> some View {
        LiftBody(configuration: configuration, scale: scale)
    }

    private struct LiftBody: View {
        let configuration: ButtonStyleConfiguration
        let scale: CGFloat
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Look.corner, style: .continuous)
            configuration.label
                .clipShape(shape)
                .overlay {
                    if focused {
                        LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)
                            .clipShape(shape)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    // A dark inner edge keeps the ring visible over white posters.
                    if focused { shape.strokeBorder(.black.opacity(0.55), lineWidth: 6) }
                    shape.strokeBorder(Color.white.opacity(focused ? 1 : 0.08), lineWidth: focused ? 4 : 2)
                }
                .background {
                    if focused {
                        // Shadow the simple shape instead of the changing artwork.
                        shape.fill(.black).shadow(color: .black.opacity(0.55), radius: 16, y: 10)
                    }
                }
                .scaleEffect(still ? 1 : (focused ? scale : 1) * (configuration.isPressed ? 0.98 : 1))
                .opacity(still && configuration.isPressed ? 0.8 : 1)
                .animation(still ? nil : Look.settle, value: focused)
        }
    }
}

// A small label on a card: NEW EPISODE, ★ 8.4, the episode.
struct Chip: View {
    let text: String
    var bg: Color = .black.opacity(0.7)
    var fg: Color = .white

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .foregroundStyle(fg)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// ★ 7.4   2015   1h 52m   Drama
struct FactsLine: View {
    let rating: Double?
    let parts: [String]

    var body: some View {
        HStack(spacing: 28) {
            if let r = rating, r > 0 {
                Text("★ " + String(format: "%.1f", r))
            }
            ForEach(parts.filter { !$0.isEmpty }, id: \.self) { Text($0) }
        }
        .font(.system(size: 24, weight: .medium))
        .foregroundStyle(.white.opacity(0.85))
        .lineLimit(1)
    }
}

// The highlighted title's picture across the top and right of the screen,
// fading into the page on the left (where the words are) and below (where
// the rows are), as on Fire TV.
struct Backdrop: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.accessibilityReduceMotion) private var still
    let url: String?
    var width: CGFloat = 0.82
    var height: CGFloat = 0.8

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topTrailing) {
                Look.background
                // The theme's glow: the profile's colour from the top left,
                // softer under a picture (Fire TV's AmbientBackground).
                if CueLook.glowAmount > 0 {
                    RadialGradient(colors: [cue.accentColor.opacity(min(0.18 * CueLook.glowAmount * (url == nil ? 1 : 0.75), 1)), .clear],
                                   center: UnitPoint(x: 0.12, y: 0), startRadius: 0, endRadius: g.size.width * 0.6)
                }
                BackdropPicture(url: url, size: CGSize(width: g.size.width * width, height: g.size.height * height))
                    .frame(width: g.size.width * width, height: g.size.height * height)
                    .clipped()
                    // The picture's own left edge fades out, so no line shows where it starts.
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35)],
                                         startPoint: .leading, endPoint: .trailing))
                LinearGradient(stops: [.init(color: Look.background, location: 0.16),
                                       .init(color: Look.background.opacity(0.7), location: 0.45),
                                       .init(color: .clear, location: 0.72)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: Look.background.opacity(0.6), location: 0),
                                       .init(color: .clear, location: 0.16),
                                       .init(color: .clear, location: 0.42),
                                       .init(color: Look.background.opacity(0.95), location: 0.74),
                                       .init(color: Look.background, location: 0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

// The picture behind Backdrop. The one showing stays until the next one
// has loaded, then they cross-fade, so moving between titles never dips to
// the bare background while a picture downloads.
@MainActor
private struct BackdropPicture: View {
    let url: String?
    let size: CGSize
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown: (url: String, image: UIImage)?

    var body: some View {
        let request = ArtworkRequest(url, edge: max(size.width, size.height), scale: scale)
        ZStack {
            if let shown {
                Image(uiImage: shown.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .id(shown.url)
                    .transition(.opacity)
            }
        }
        .task(id: request) {
            guard let request, let url else {
                withAnimation(still ? nil : .easeInOut(duration: 0.25)) { shown = nil }
                return
            }
            guard shown?.url != url else { return }
            let image: UIImage?
            if let hit = ArtworkStore.cached(request) { image = hit } else { image = await ArtworkStore.shared.image(request) }
            guard let image, !Task.isCancelled else { return }
            withAnimation(still ? nil : .easeInOut(duration: 0.35)) { shown = (url, image) }
        }
        .onDisappear { shown = nil }
    }
}

// "1h 52m"
func runtimeText(_ m: Int?) -> String {
    guard let m, m > 0 else { return "" }
    return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
}
