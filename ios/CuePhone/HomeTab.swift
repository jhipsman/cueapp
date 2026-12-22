import SwiftUI

// Home, Movies and Shows, as on Cue's phone website: the header, the
// featured title big with its colour glowing behind the page, a greeting
// with what's waiting for you, then Cue's rows scrolling sideways. They
// share HomeCatalog with the Apple TV app, so rows arrive as Cue sends
// them and only reload when something changed.

@MainActor
struct HomeFeed: View {
    @EnvironmentObject var cue: Cue
    let only: String? // nil for Home, "movie" or "tv"
    let go: (PhoneRoute) -> Void

    var body: some View {
        HomeFeedBody(catalog: cue.catalog, only: only, go: go)
    }
}

@MainActor
private struct HomeFeedBody: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var catalog: HomeCatalog
    let only: String?
    let go: (PhoneRoute) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var tint: Color?

    var body: some View {
        let rows = catalog.home?.visibleRows(only: only) ?? []
        let hero = catalog.home?.featured(only: only, in: rows)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let hero {
                    HeroBanner(card: hero)
                } else {
                    Color.clear.frame(height: 8)
                }
                if only == nil, !rows.isEmpty {
                    Greeting(rows: rows, go: go)
                }
                if only != nil {
                    GenreRow(kind: only!, go: go)
                }
                if rows.isEmpty {
                    if let problem = catalog.problem {
                        LoadProblem(message: problem) { catalog.refresh(cue, retry: true) }
                            .padding(.top, 80)
                    } else {
                        HomeSkeleton()
                    }
                }
                ForEach(rows) { row in
                    Shelf(row: row)
                }
            }
            .tabBarRoom()
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) { PhoneHeader(go: go) }
        .background(AmbientBackdrop(tint: tint))
        .refreshable {
            cue.homeChanges += 1
            catalog.refresh(cue)
        }
        .task(id: hero?.id) {
            guard let hero else { return }
            let c = await cue.colour(hero.kind, hero.tmdbId)
            if !Task.isCancelled { tint = c }
        }
        .onAppear { catalog.refresh(cue) }
        .onChange(of: cue.homeChanges) { _, _ in catalog.refresh(cue) }
        .onChange(of: phase) { _, now in
            if now == .active { catalog.refresh(cue) } else if now == .background { catalog.pause() }
        }
    }
}

// Grey shapes where the rows will be, while Cue answers.
private struct HomeSkeleton: View {
    @State private var on = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)).frame(width: 150, height: 18)
                    HStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)).frame(width: 116, height: 174)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .opacity(on ? 1 : 0.5)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { on = true } }
    }
}

// The featured title: its picture in a rounded frame, its name in Sora,
// its rating, and Play / More info.
@MainActor
struct HeroBanner: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: TitleRoute(card)) {
                ZStack(alignment: .bottomLeading) {
                    Color.cuePanel
                    Art(source: card.backdropUrl, edge: 700, card: false)
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .init(x: 0.5, y: 0.35), endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 6) {
                        if let logo = card.logoUrl, !logo.isEmpty {
                            Art(source: logo, edge: 300, card: false, fit: true)
                                .frame(maxWidth: 220, maxHeight: 70, alignment: .leading)
                        } else {
                            Text(card.title)
                                .font(CueType.display(30, 700))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                        }
                        HStack(spacing: 8) {
                            if let r = card.rating, r > 0 {
                                Label(String(format: "%.1f", r), systemImage: "star.fill")
                                    .labelStyle(TightLabel())
                            }
                            if let y = card.year { Text(String(y)) }
                            Text(card.kind == "tv" ? "Series" : "Film")
                        }
                        .font(CueType.body(13, 500))
                        .foregroundStyle(Color.white.opacity(0.8))
                    }
                    .padding(16)
                }
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            }
            .buttonStyle(PressStyle())
            if let overview = card.overview, !overview.isEmpty {
                Text(overview)
                    .font(CueType.body(14))
                    .foregroundStyle(Color.cueText.opacity(0.75))
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                if card.soon != true {
                    Button { cue.play(card) } label: {
                        Label(card.resumes ? "Resume" : "Play", systemImage: "play.fill")
                    }
                    .buttonStyle(PhonePill(primary: true))
                }
                NavigationLink(value: TitleRoute(card)) {
                    Label("More info", systemImage: "info.circle")
                }
                .buttonStyle(PhonePill())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 10, weight: .bold)).foregroundStyle(.yellow)
            configuration.title
        }
    }
}

// "Good evening, Sam" with what's waiting: new episodes, what's coming and
// what to carry on with.
@MainActor
private struct Greeting: View {
    @EnvironmentObject var cue: Cue
    let rows: [WatchRow]
    let go: (PhoneRoute) -> Void

    var body: some View {
        let count: (String) -> Int = { key in rows.first { $0.key == key }?.items.count ?? 0 }
        VStack(alignment: .leading, spacing: 12) {
            Text("\(Self.partOfDay()), \(cue.profileName)")
                .font(CueType.display(22, 700))
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if count("new-episodes") > 0 {
                        chip("sparkles", "\(count("new-episodes")) new episode\(count("new-episodes") == 1 ? "" : "s")", nil)
                    }
                    if count("continue") > 0 {
                        chip("play.circle", "\(count("continue")) to carry on", nil)
                    }
                    chip("calendar", "Coming soon", .comingSoon)
                    chip("list.number", "Top 10", .topTen)
                    chip("bookmark", "My List", .myList)
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16)
    }

    private func chip(_ symbol: String, _ text: String, _ route: PhoneRoute?) -> some View {
        Button { if let route { go(route) } } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(text).font(CueType.body(13, 500))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.white.opacity(0.09), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
        }
        .buttonStyle(PressStyle())
        .disabled(route == nil)
        .foregroundStyle(Color.cueText)
    }

    static func partOfDay(_ now: Date = Date()) -> String {
        switch Calendar.current.component(.hour, from: now) {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }
}

// On Movies and Shows: the genres, as small coloured tiles to scroll.
@MainActor
private struct GenreRow: View {
    let kind: String
    let go: (PhoneRoute) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Genre.all.filter { kind == "movie" ? $0.movie != nil : $0.tv != nil }, id: \.self) { g in
                    Button { go(.genre(g.only(kind))) } label: {
                        Text(g.name)
                            .font(CueType.body(13, 600))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(LinearGradient(colors: g.colours, startPoint: .leading, endPoint: .trailing), in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}

// One row, scrolling sideways. Continue Watching and New Episodes show
// wide pictures that start playing; other rows show posters that open the
// title.
@MainActor
struct Shelf: View {
    @EnvironmentObject var cue: Cue
    let row: WatchRow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: row.title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(Array(row.items.enumerated()), id: \.element.id) { index, card in
                        if row.wide {
                            WideCard(card: card, row: row.key)
                        } else if row.key.hasPrefix("top") {
                            CardLink(card: card) { RankedPoster(card: card, rank: index + 1) }
                                .buttonStyle(PressStyle())
                                .contextMenu { CardMenu(card: card, row: row.key) }
                        } else {
                            CardLink(card: card) { Poster(card: card) }
                                .buttonStyle(PressStyle())
                                .contextMenu { CardMenu(card: card, row: row.key) }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

// Top 10: a big number beside each poster.
struct RankedPoster: View {
    let card: WatchCard
    let rank: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: -14) {
            Text("\(rank)")
                .font(CueType.display(84, 800))
                .foregroundStyle(Color.cueBackground)
                .shadow(color: .white.opacity(0.7), radius: 0, x: 1, y: 1)
                .shadow(color: .white.opacity(0.7), radius: 0, x: -1, y: -1)
                .offset(y: 14)
            Poster(card: card, width: 104)
        }
    }
}

// Continue Watching: the picture with how far you got, playing on a tap.
@MainActor
struct WideCard: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard
    let row: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button { cue.play(card) } label: {
                ZStack(alignment: .bottomLeading) {
                    Color.cuePanel
                    Art(source: card.backdropUrl ?? card.posterUrl, edge: 260)
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.cueInk)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.cueWhite))
                        if let s = card.season, let e = card.episode {
                            Badge(text: "S\(s):E\(e)")
                        }
                    }
                    .padding(10)
                    .padding(.bottom, 4)
                    if let p = card.progress, p > 0 {
                        ProgressLine(fraction: p, accent: .cueWhite)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                    }
                }
                .frame(width: 240, height: 135)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
            }
            .buttonStyle(PressStyle())
            .contextMenu { CardMenu(card: card, row: row) }
            NavigationLink(value: TitleRoute(card)) {
                HStack(spacing: 4) {
                    Text(card.title).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.cueDim)
                }
                .font(CueType.body(14, 600))
                .foregroundStyle(Color.cueText)
            }
            if let t = card.episodeTitle, !t.isEmpty {
                Text(t)
                    .font(CueType.body(12))
                    .foregroundStyle(Color.cueDim)
                    .lineLimit(1)
            }
        }
        .frame(width: 240, alignment: .leading)
    }
}

// Press and hold a card: play, and taking it off Continue Watching or
// Home.
@MainActor
struct CardMenu: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard
    let row: String

    var body: some View {
        if card.kind == "person" {
            EmptyView()
        } else {
            actions
        }
    }

    @ViewBuilder
    private var actions: some View {
        if card.soon != true {
            Button { cue.play(card) } label: { Label(card.resumes ? "Resume" : "Play", systemImage: "play.fill") }
        }
        Button {
            Task {
                try? await cue.setInList(card.kind, card.tmdbId, row != "my-list")
                cue.say(row == "my-list" ? "Taken off My List." : "Added to My List.")
            }
        } label: {
            Label(row == "my-list" ? "Remove from My List" : "Add to My List", systemImage: row == "my-list" ? "bookmark.slash" : "bookmark")
        }
        if row == "continue" || row == "new-episodes" {
            Button(role: .destructive) {
                Task { try? await cue.hideFromContinue(card.kind, card.tmdbId) }
            } label: { Label("Remove from Continue Watching", systemImage: "xmark.circle") }
        } else if row != "my-list" {
            Button {
                Task {
                    try? await cue.setThumb(card.kind, card.tmdbId, "down")
                    cue.say("Got it. You’ll see less like this.")
                }
            } label: { Label("Not for Me", systemImage: "hand.thumbsdown") }
        }
    }
}
