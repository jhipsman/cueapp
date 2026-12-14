import SwiftUI

// Pictures from TMDB (posters, backdrops, stills), kept by URLCache, with a
// quiet placeholder while they load.
@MainActor
struct Artwork: View {
    let url: String?
    var label: String = ""
    var quiet = false // no placeholder while it loads (a backdrop)

    var body: some View {
        if let s = url, let u = URL(string: s) {
            AsyncImage(url: u, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                switch phase {
                case .success(let img):
                    img.resizable().aspectRatio(contentMode: .fill)
                default:
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    @ViewBuilder private var placeholder: some View {
        if quiet {
            Color.clear
        } else {
            plate
        }
    }

    private var plate: some View {
        ZStack {
            LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom)
            if !label.isEmpty {
                Text(label).font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(12)
            }
        }
    }
}

// A card as on Fire TV: the poster (or, wide, Continue Watching's picture)
// with rounded corners, lifting with a thin white edge when the highlight
// is on it; its name underneath, brightening and stepping down with it.
// Badges as the big streaming apps have them: what's new, a very well rated
// title's score, when one not out yet is coming.
@MainActor
struct PosterCard: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.cardFocus) private var cardFocus
    let card: WatchCard
    var wide = false
    // On Continue Watching and New Episodes: press and hold to take it off.
    var removable = false
    var onOpen: (WatchCard) -> Void
    @FocusState private var focused: Bool
    @State private var logo: String? // wide cards: the title's logo, looked up when first highlighted

    var body: some View {
        let w: CGFloat = wide ? 448 : 224
        let showLogo = wide && focused && !(logo ?? "").isEmpty
        let h: CGFloat = wide ? 252 : 336
        VStack(alignment: .leading, spacing: 0) {
            Button { onOpen(card) } label: {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: wide ? (card.backdropUrl ?? card.posterUrl) : card.posterUrl, label: card.title)
                        .frame(width: w, height: h)
                        .clipped()
                    if wide {
                        LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(0.6), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                        if showLogo, let u = logo.flatMap(URL.init(string:)) {
                            // Highlighted, the title's logo, as on Fire TV.
                            AsyncImage(url: u) { img in
                                img.resizable().scaledToFit()
                            } placeholder: { Color.clear }
                            .frame(maxWidth: 260, maxHeight: 80, alignment: .bottomLeading)
                            .shadow(color: .black.opacity(0.5), radius: 8)
                            .padding(.leading, 20).padding(.bottom, 26)
                            .transition(.opacity)
                        } else if let s = card.season, let e = card.episode {
                            Chip(text: String(format: "S%02dE%02d", s, e))
                                .padding(.leading, 16).padding(.bottom, 20)
                        }
                    }
                    if let p = card.progress, p > 0 {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.25))
                            Capsule().fill(cue.accentColor).frame(width: (w - 32) * min(p, 1))
                        }
                        .frame(height: 6)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                    }
                    badges.frame(width: w, height: h, alignment: .top)
                }
                .frame(width: w, height: h)
                .background(Look.panel)
            }
            .buttonStyle(LiftStyle(scale: wide ? 1.09 : 1.11))
            .focused($focused)
            .contextMenu {
                if removable {
                    Button(role: .destructive) {
                        Task { try? await cue.hideFromContinue(card.kind, card.tmdbId) }
                    } label: {
                        Label("Remove from Continue Watching", systemImage: "xmark.circle")
                    }
                }
                Button {
                    Task { try? await cue.setThumb(card.kind, card.tmdbId, "down") }
                } label: {
                    Label("Not for Me", systemImage: "hand.thumbsdown")
                }
            }
            Text(card.title)
                .font(.system(size: wide ? 24 : 22, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: w, alignment: .leading)
                .padding(.top, 18)
                .opacity(focused ? 1 : 0.7)
                .offset(y: focused ? 16 : 0)
            if wide, let ep = card.episodeTitle {
                Text(ep).font(.system(size: 20)).foregroundStyle(Look.dim).lineLimit(1)
                    .frame(width: w, alignment: .leading)
                    .offset(y: focused ? 16 : 0)
            }
        }
        .zIndex(focused ? 1 : 0)
        .animation(Look.settle, value: focused)
        .onChange(of: focused) { if focused { cardFocus?(card) } }
        .task(id: focused) {
            if wide && focused && logo == nil { logo = await cue.logo(card.kind, card.tmdbId) }
        }
    }

    private var badges: some View {
        HStack(alignment: .top) {
            if card.isNew == true {
                Chip(text: card.kind == "tv" ? "NEW EPISODE" : "NEW", bg: .white, fg: .black)
            } else if card.soon == true {
                Chip(text: card.outDate.map { "Streaming " + ComingSoonView.when($0) } ?? "COMING SOON", bg: .white.opacity(0.9), fg: .black)
            }
            Spacer()
            if !wide, let r = card.rating, r >= 8 {
                Chip(text: "★ " + String(format: "%.1f", r))
            }
        }
        .padding(14)
    }
}

// A titled row that scrolls sideways.
@MainActor
struct CardRow: View {
    let title: String
    let items: [WatchCard]
    var wide = false
    var removable = false
    var onOpen: (WatchCard) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.leading, Look.gutter + 4)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 32) {
                    ForEach(items) { c in
                        PosterCard(card: c, wide: wide, removable: removable, onOpen: onOpen)
                    }
                }
                .padding(.horizontal, Look.gutter)
                .padding(.top, 24)
                .padding(.bottom, 40)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

// A title's name as its logo artwork, as Apple's TV app draws it, or in big
// letters when it has none. Until the lookup answers, a quiet space, so the
// name doesn't flash before the logo replaces it.
struct TitleLogo: View {
    @EnvironmentObject var cue: Cue
    let kind: String
    let tmdbId: Int
    let title: String
    var known: String? = nil // "" when the server said there is none
    var size: CGFloat = 76
    var maxWidth: CGFloat = 760
    var maxHeight: CGFloat = 220
    @State private var url: String?

    var body: some View {
        Group {
            if let u = url, !u.isEmpty, let link = URL(string: u) {
                AsyncImage(url: link) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFit()
                            .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .bottomLeading)
                            .shadow(color: .black.opacity(0.5), radius: 16)
                    } else if phase.error != nil {
                        name
                    } else {
                        Color.clear.frame(width: 1, height: maxHeight * 0.6)
                    }
                }
            } else if url != nil {
                name
            } else {
                Color.clear.frame(width: 1, height: maxHeight * 0.6)
            }
        }
        .task(id: "\(kind)-\(tmdbId)") {
            url = known
            if known == nil { url = await cue.logo(kind, tmdbId) }
        }
    }

    private var name: some View {
        Text(title)
            .font(.system(size: size, weight: .heavy))
            .lineLimit(2)
            .shadow(color: .black.opacity(0.5), radius: 12)
    }
}

// IMDb, Rotten Tomatoes and Metacritic, each with its own badge.
struct ScoresLine: View {
    let ratings: Ratings?

    var body: some View {
        HStack(spacing: 18) {
            if let s = ratings?.imdb { score("IMDb", s, Color(red: 0.96, green: 0.77, blue: 0.09), .black) }
            if let s = ratings?.rottenTomatoes { score("RT", s, Color(red: 0.98, green: 0.2, blue: 0.04), .white) }
            if let s = ratings?.metacritic { score("MC", s, Color(white: 0.25), .white) }
        }
    }

    private func score(_ badge: String, _ value: String, _ bg: Color, _ fg: Color) -> some View {
        HStack(spacing: 8) {
            Text(badge).font(.system(size: 18, weight: .black)).foregroundStyle(fg)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(bg, in: RoundedRectangle(cornerRadius: 5))
            Text(value).font(.callout.weight(.bold))
        }
    }
}

// TintGlow: the main colour of a title's picture, glowing softly from the
// lower left of a banner, so every title brings its own mood.
struct TintGlow: View {
    @EnvironmentObject var cue: Cue
    let kind: String
    let tmdbId: Int
    @State private var colour: Color?

    var body: some View {
        RadialGradient(colors: [(colour ?? .clear).opacity(0.45), .clear], center: .bottomLeading, startRadius: 0, endRadius: 1100)
            .blendMode(.screen)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.8), value: colour)
            .task(id: "\(kind)-\(tmdbId)") { colour = await cue.colour(kind, tmdbId) }
    }
}
