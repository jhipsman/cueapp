import SwiftUI
import UIKit

// Cue's look on a phone, the same as Cue's phone website and TV apps:
// Sora for names and headings, IBM Plex Sans for everything else, graphite
// greys with the profile's colour, the picture's colour glowing behind
// the page, white pills and round buttons.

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
    static let cueText = Color(red: 0xE8 / 255, green: 0xEA / 255, blue: 0xED / 255)
    static let cueDim = Color(red: 0x8B / 255, green: 0x93 / 255, blue: 0xA1 / 255)
    static let cueInk = Color(red: 0.043, green: 0.047, blue: 0.059)
    static let cueLive = Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)
    static var cueBackground: Color { CueLook.backgroundColor }
    static var cuePanel: Color { CueLook.panelColor }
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

// A round button with an icon (My List, thumbs, Not for me), filled white
// when it's on.
struct RoundIcon: View {
    let symbol: String
    var on = false
    var size: CGFloat = 48
    var label = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(on ? Color.cueInk : Color.cueText)
                .background(Circle().fill(on ? Color.cueWhite : Color.white.opacity(0.12)))
                .overlay(Circle().strokeBorder(Color.white.opacity(on ? 0 : 0.28), lineWidth: 1.5))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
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

// A heading over a row or section.
struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(CueType.display(19, 650))
            .foregroundStyle(Color.cueText)
            .padding(.horizontal, 16)
    }
}

// ---- The page behind everything ----

// The theme's background with the featured picture's colour glowing from
// the top, as on Cue's phone website.
struct AmbientBackdrop: View {
    var tint: Color?

    var body: some View {
        ZStack(alignment: .top) {
            CueBackdrop()
            if let tint {
                LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.16), .clear],
                               startPoint: .top, endPoint: .init(x: 0.5, y: 0.7))
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: tint)
    }
}

// ---- Pictures ----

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
            let signed = request.session != nil
            let image = await ArtworkStore.shared.image(request, headers: signed ? cue.headers : [:])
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

// A poster with the title written on it while the picture loads.
@MainActor
struct Poster: View {
    let card: WatchCard
    var width: CGFloat = 116

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cuePanel)
            Text(card.title)
                .font(CueType.display(13, 600))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.cueDim)
                .padding(8)
            Art(source: card.posterUrl, edge: width * 1.5)
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
        .overlay(alignment: .topLeading) {
            if card.isNew == true {
                Badge(text: "NEW", colour: .cueLive).padding(6)
            } else if card.soon == true {
                Badge(text: "SOON", colour: .orange).padding(6)
            }
        }
        .overlay(alignment: .bottom) {
            if let p = card.progress, p > 0 {
                ProgressLine(fraction: p, accent: .cueWhite).padding(6)
            }
        }
        .accessibilityLabel(card.title)
    }
}

struct Badge: View {
    let text: String
    var colour: Color = Color.black.opacity(0.65)

    var body: some View {
        Text(text)
            .font(CueType.body(10, 700))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(colour, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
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
    let name: String
    let avatar: String
    var accent: String?
    var size: CGFloat = 88

    init(profile: Profile, size: CGFloat = 88) {
        name = profile.name
        avatar = profile.avatar
        accent = profile.theme?.accent
        self.size = size
    }

    init(name: String, avatar: String, accent: String?, size: CGFloat) {
        self.name = name
        self.avatar = avatar
        self.accent = accent
        self.size = size
    }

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
        let parts = avatar.split(separator: "/", maxSplits: 1).map(String.init)
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Color(hex: accent ?? "") ?? Self.colour(avatar))
            .frame(width: size, height: size)
            .overlay {
                if parts.count == 2, let pic = Self.pictures[parts[1]] {
                    Text(pic).font(.system(size: size * 0.5))
                } else {
                    Text(String(name.prefix(1)).uppercased())
                        .font(CueType.display(size * 0.42, 700))
                        .foregroundStyle(.white)
                }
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
                .font(CueType.body(15))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.cueDim)
            Button("Try Again", action: retry)
                .buttonStyle(PhonePill(compact: true))
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

// ---- Where things lead ----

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

struct CastRoute: Hashable {
    let id: Int
    let name: String
}

// Pages that aren't a title or a person.
enum PhoneRoute: Hashable {
    case search
    case ask
    case settings
    case myList
    case topTen
    case comingSoon
    case genre(Genre)
    case service(key: String, name: String)
    case list(title: String, blurb: String, path: String)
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

extension View {
    // Where cards, people and pages lead, from any tab.
    func cueDestinations() -> some View {
        navigationDestination(for: TitleRoute.self) { TitlePage(route: $0) }
            .navigationDestination(for: CastRoute.self) { CastPage(route: $0) }
            .navigationDestination(for: PhoneRoute.self) { route in
                switch route {
                case .search: SearchPage()
                case .ask: AskPage()
                case .settings: SettingsPage()
                case .myList: MyListPage()
                case .topTen: TopTenPage()
                case .comingSoon: ComingSoonPage()
                case .genre(let g): GenrePage(genre: g)
                case .service(let key, let name): ServicePage(key: key, name: name)
                case .list(let title, let blurb, let path): ListPage(title: title, blurb: blurb, path: path)
                }
            }
    }

    // Cue's pages draw their own heading, over the picture or the glow.
    func cuePage(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}
