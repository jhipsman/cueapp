import SwiftUI
import UIKit

// Cue's look on a phone: the same graphite greys, soft white and profile
// colour as the TV apps (Theme.swift is shared), sized for touch.

extension Cue {
    // The profile's colour, or Cue's own soft white.
    var accentColor: Color { Color(hex: accent) ?? .cueWhite }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static let cueWhite = Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE7 / 255)
    static let cueDim = Color(red: 0.65, green: 0.66, blue: 0.68)
    static let cueInk = Color(red: 0.043, green: 0.047, blue: 0.059)
    static var cueBackground: Color { CueLook.backgroundColor }
    static var cuePanel: Color { CueLook.panelColor }
}

extension Animation {
    // Quick to start, settling gently into place (Fire TV's Settle).
    static func cueSettle(_ duration: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: duration) }
}

// A rounded button: white with dark words for the main action, a faint
// panel otherwise. It dips slightly under the finger.
struct PhonePill: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .foregroundStyle(primary ? Color.cueInk : Color.cueWhite)
            .background(primary ? Color.cueWhite : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.cueSettle(0.2), value: configuration.isPressed)
    }
}

// Cards dip a little when pressed, so a tap feels answered at once.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.cueSettle(0.2), value: configuration.isPressed)
    }
}

// A picture from Cue or TMDB, decoded off the main thread at the size it's
// shown (ArtworkStore.swift, shared with Apple TV) and faded in.
@MainActor
struct Art: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.displayScale) private var scale
    let source: String?
    var edge: CGFloat = 200 // the longest side shown, in points
    var card = true
    var fit = false
    @State private var shown: UIImage?
    @State private var shownKey: NSString?

    var body: some View {
        let request = makeRequest()
        ZStack {
            if let shown {
                Image(uiImage: shown)
                    .resizable()
                    .aspectRatio(contentMode: fit ? .fit : .fill)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: request) {
            guard let request else { shown = nil; shownKey = nil; return }
            if shownKey == request.key { return }
            let private_ = request.session != nil
            let image = await ArtworkStore.shared.image(request, headers: private_ ? cue.headers : [:])
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                shown = image
                shownKey = image == nil ? nil : request.key
            }
        }
    }

    private func makeRequest() -> ArtworkRequest? {
        guard let source, !source.isEmpty else { return nil }
        if source.hasPrefix("/") {
            // Cue's own pictures (channel logos) belong to the signed-in profile.
            return ArtworkRequest(cue.url(source)?.absoluteString, edge: edge, scale: scale, session: cue.sessionID)
        }
        return ArtworkRequest(source, edge: edge, scale: scale, card: card)
    }
}

// A poster with the title written on it while the picture loads, or when
// there's no picture.
@MainActor
struct Poster: View {
    let card: WatchCard
    var width: CGFloat = 112

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.cuePanel)
            Text(card.title)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.cueDim)
                .padding(8)
            Art(source: card.posterUrl, edge: width * 1.5)
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .topLeading) {
            if card.isNew == true {
                Text("NEW")
                    .font(.system(size: 9, weight: .heavy))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 3))
                    .padding(5)
            }
        }
        .accessibilityLabel(card.title)
    }
}

// A thin bar showing how much has been watched.
struct ProgressLine: View {
    let fraction: Double
    var accent: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(accent).frame(width: g.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 3)
    }
}

// A profile's picture: its colour with its animal, or its initial.
struct ProfileFace: View {
    let profile: Profile
    var size: CGFloat = 88

    static let pictures: [String: String] = [
        "fox": "🦊", "cat": "🐱", "dog": "🐶", "panda": "🐼", "koala": "🐨", "lion": "🦁", "frog": "🐸", "monkey": "🐵",
        "unicorn": "🦄", "octopus": "🐙", "penguin": "🐧", "owl": "🦉", "rocket": "🚀", "star": "⭐", "game": "🎮",
        "ball": "⚽", "pizza": "🍕", "alien": "👾",
    ]

    static func colour(_ avatar: String) -> Color {
        switch avatar.split(separator: "/").first.map(String.init) ?? "" {
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "blue": return .blue
        case "purple": return .purple
        case "pink": return .pink
        default: return .teal
        }
    }

    var body: some View {
        let parts = profile.avatar.split(separator: "/", maxSplits: 1).map(String.init)
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(Color(hex: profile.theme?.accent ?? "") ?? Self.colour(profile.avatar))
            .frame(width: size, height: size)
            .overlay {
                if parts.count == 2, let pic = Self.pictures[parts[1]] {
                    Text(pic).font(.system(size: size * 0.5))
                } else {
                    Text(String(profile.name.prefix(1)))
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
    }
}

// Where a card leads: a title's page.
struct TitleRoute: Hashable {
    let kind: String
    let id: Int
    let title: String

    init(kind: String, id: Int, title: String) {
        self.kind = kind
        self.id = id
        self.title = title
    }

    init(_ card: WatchCard) {
        self.init(kind: card.kind, id: card.tmdbId, title: card.title)
    }
}

// A card leads to its title's page, or a person's page in search results.
struct CardLink<Content: View>: View {
    let card: WatchCard
    @ViewBuilder let content: () -> Content

    var body: some View {
        if card.kind == "person" {
            NavigationLink(value: CastRoute(id: card.tmdbId, name: card.title), label: content)
        } else {
            NavigationLink(value: TitleRoute(card), label: content)
        }
    }
}

// A message and a Try Again button, when a page couldn't load.
struct LoadProblem: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.cueDim)
            Button("Try Again", action: retry)
                .buttonStyle(PhonePill())
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}
