import SwiftUI

// Home, Movies and Shows, as in the web app on a phone: the featured title
// behind the header, Cue's rows and the Top 10 of each service. What's new
// is in Notifications, behind the account button. They share HomeCatalog with the Apple TV
// app, so rows arrive as Cue sends them and only reload when something
// changed.

@MainActor
struct HomeFeed: View {
    @EnvironmentObject var cue: Cue
    let only: String? // nil for Home, "movie" or "tv"

    var body: some View {
        HomeFeedBody(catalog: cue.catalog, only: only)
    }
}

@MainActor
private struct HomeFeedBody: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var catalog: HomeCatalog
    let only: String?
    @Environment(\.scenePhase) private var phase
    @State private var tint: Color?

    var body: some View {
        let home = catalog.home
        let rows = home?.visibleRows(only: only) ?? []
        let hero = home?.featured(only: only, in: rows)
        CuePage(picture: hero?.backdropUrl, tint: tint, bleed: hero != nil || (rows.isEmpty && catalog.problem == nil)) {
            if let hero {
                HomeHero(card: hero)
            } else if rows.isEmpty, catalog.problem == nil {
                Color.clear.frame(height: HomeHero.height)
            }
            LazyVStack(alignment: .leading, spacing: 28) {
                if let only, let top = home?.top10, !top.isEmpty {
                    TopTen(lists: top, only: only)
                    ServiceStrip(kind: only, lists: top)
                }
                if rows.isEmpty {
                    if let problem = catalog.problem {
                        LoadProblem(message: problem) { catalog.refresh(cue, retry: true) }
                    } else if home == nil || home?.partial == true {
                        HomeSkeleton()
                    } else {
                        DimText("Nothing to show yet. Cue needs its movie info key: the owner can add it in Settings.")
                            .padding(.horizontal, 16)
                    }
                }
                let topAt = Self.topPlace(rows)
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                    Shelf(row: row)
                    if only == nil, i == topAt, let top = home?.top10, !top.isEmpty {
                        TopTen(lists: top, only: nil)
                    }
                }
                if !rows.isEmpty, let problem = catalog.problem {
                    DimText("Some rows couldn’t load. \(problem)").padding(.horizontal, 16)
                }
            }
        }
        .refreshable {
            cue.homeChanges += 1
            catalog.refresh(cue)
        }
        .task(id: hero?.id) {
            guard let hero else { return }
            let c = await cue.colour(hero.kind, hero.tmdbId)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.8)) { tint = c } }
        }
        .onAppear { catalog.refresh(cue) }
        .onChange(of: cue.homeChanges) { _, _ in catalog.refresh(cue) }
        .onChange(of: phase) { _, now in
            if now == .active { catalog.refresh(cue) } else if now == .background { catalog.pause() }
        }
    }

    // The Top 10 comes after what you're watching, or the first row.
    private static func topPlace(_ rows: [WatchRow]) -> Int {
        let yours: Set<String> = ["continue", "new-episodes", "out-now"]
        let n = rows.prefix { yours.contains($0.key) }.count
        return max(0, n - 1)
    }
}

// The featured title: its picture right behind the header, its name, and
// Play and More info.
@MainActor
struct HomeHero: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard
    @State private var logo: String?

    // The web's 362, below a header 12 lower than the clock.
    static var height: CGFloat { 350 + ScreenSize.insets.top - 12 }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            HeroPicture(source: card.backdropUrl, sideFade: true)
            VStack(alignment: .leading, spacing: 0) {
                TitleMark(title: card.title, logo: card.logoUrl ?? logo)
                HStack(spacing: 12) {
                    if card.episode != nil {
                        Text(card.episodeLine).lineLimit(1)
                    }
                    if let y = card.year { Text(String(y)) }
                    if let r = card.rating, r > 0 {
                        HStack(spacing: 5) {
                            ScoreBadge(name: "TMDB", fill: Color(rgb: 0x0D9FBF), ink: .white)
                            Text(String(format: "%.1f", r)).font(CueType.body(13.6, 700))
                        }
                    }
                    Text(card.kind == "tv" ? "Series" : "Movie")
                    if card.isNew == true { CardTag(text: "New episode") }
                }
                .font(CueType.body(13.6))
                .foregroundStyle(Color(rgb: 0xD6D7DA))
                .frame(minHeight: 21)
                .padding(.top, 5)
                HStack(spacing: 12) {
                    if card.soon != true {
                        Button { cue.play(card) } label: { IconLabel("Play", "play", size: 22) }
                            .buttonStyle(PhonePill(primary: true))
                    }
                    NavigationLink(value: PhoneRoute(card)) { IconLabel("More info", "info", size: 20) }
                        .buttonStyle(PhonePill())
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 58)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: card.id) {
            guard card.logoUrl == nil else { return }
            let u = await cue.logo(card.kind, card.tmdbId)
            if !Task.isCancelled, !u.isEmpty { logo = u }
        }
    }
}

struct ScoreBadge: View {
    let name: String
    let fill: Color
    var ink: Color = .black

    var body: some View {
        Text(name)
            .font(CueType.body(11.52, 900))
            .foregroundStyle(ink)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(fill, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
    }
}

// Grey shapes where the rows will be, while Cue answers.
private struct HomeSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 18) {
                    Skeleton(radius: 6).frame(width: 150, height: 20)
                    HStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { _ in Skeleton().frame(width: 116, height: 174) }
                    }
                }
            }
        }
        .padding(.leading, 16)
        .frame(width: ScreenSize.width, alignment: .leading)
        .clipped()
    }
}

// An episode of a show you watch, on its way.
struct WeekEpisode: Decodable, Identifiable {
    let card: WatchCard
    let airDate: String
    var id: String { card.id }

    private enum Keys: String, CodingKey { case airDate }

    init(from decoder: Decoder) throws {
        card = try WatchCard(from: decoder)
        airDate = try decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .airDate)
    }
}

// What's most watched on each service today, with the big numbers.
@MainActor
struct TopTen: View {
    @EnvironmentObject var nav: PhoneNav
    let lists: [TopList]
    let only: String?
    @State private var key = ""

    var body: some View {
        let shown = lists.filter { items($0).count >= (only == nil ? 1 : 5) }
        if let list = shown.first(where: { $0.key == key }) ?? shown.first {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    RowTitle(text: "Top 10 on \(list.name) today")
                    Spacer(minLength: 8)
                    Button { nav.go(.top(service: list.key, kind: only ?? "all", decade: 0)) } label: {
                        Text("See all ›").font(CueType.body(16)).foregroundStyle(Color.cueAccent).frame(height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                if shown.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(shown) { l in
                                ServiceTab(name: l.name, logo: l.logo, on: l.key == list.key) { withAnimation(.cueSettle(0.25)) { key = l.key } }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .scrollIndicators(.hidden)
                }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(Array(items(list).prefix(10).enumerated()), id: \.element.id) { i, card in
                            RankedCard(card: card, rank: i + 1, width: 104, numbers: 32)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 22)
                }
                .scrollIndicators(.hidden)
                .id(list.key)
            }
        }
    }

    // On Movies or Shows, that kind's own ten.
    private func items(_ l: TopList) -> [WatchCard] {
        switch only {
        case "movie": return l.movies ?? l.items.filter { $0.kind == "movie" }
        case "tv": return l.shows ?? l.items.filter { $0.kind == "tv" }
        default: return l.items
        }
    }
}

// Each service's colours, as its tile on the web.
enum ServiceLook {
    static func gradient(_ key: String) -> LinearGradient {
        switch key {
        case "netflix": return .corner(0xE50914, 0x8A0610)
        case "prime": return .corner(0x1A98FF, 0x0B4D8C)
        case "appletv": return .corner(0x3A3A3C, 0x111111)
        case "disney": return .corner(0x113CCF, 0x0A1F6B)
        case "hulu": return .corner(0x1CE783, 0x0D7A44)
        case "max": return .corner(0x002BE7, 0x6A00FF)
        case "peacock": return .corner(0x222222, 0x000000)
        case "paramount": return .corner(0x0064FF, 0x00297A)
        default: return .corner(0x52525B, 0x1C1C1F)
        }
    }

    static func ink(_ key: String) -> Color { key == "hulu" ? Color(rgb: 0x04210F) : .white }
}

// On Movies and Shows: each service's own, and the decades.
@MainActor
private struct ServiceStrip: View {
    @EnvironmentObject var nav: PhoneNav
    let kind: String
    let lists: [TopList]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RowTitle(text: kind == "movie" ? "Browse films by service" : "Browse shows by service").padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(lists) { l in
                        Button { nav.go(.top(service: l.key, kind: kind, decade: 0)) } label: { ServiceTile(key: l.key, name: l.name, logo: l.logo, height: 50) }
                            .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            RowTitle(text: "By decade").padding(.horizontal, 16).padding(.top, 6)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach([2020, 2010, 2000, 1990, 1980, 1970], id: \.self) { d in
                        Button { nav.go(.top(service: "", kind: kind, decade: d)) } label: {
                            Text(verbatim: "\(d)s")
                                .font(CueType.body(16))
                                .foregroundStyle(.white)
                                .frame(width: 84, height: 42)
                                .background(Capsule().fill(Color.white.opacity(0.07)))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct ServiceTile: View {
    let key: String
    let name: String
    let logo: String?
    var width: CGFloat = 128
    var height: CGFloat = 45

    var body: some View {
        if let logo, !logo.isEmpty {
            VStack(spacing: 6) {
                Art(source: logo, edge: 60, card: false)
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(name).font(CueType.body(12.48, 600)).foregroundStyle(Color.white.opacity(0.75)).lineLimit(1)
            }
            .frame(width: width, height: 96)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            Text(name)
                .font(CueType.body(height > 45 ? 16 : 12.48, height > 45 ? 700 : 600))
                .foregroundStyle(ServiceLook.ink(key))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(width: width, height: height)
                .background(ServiceLook.gradient(key), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}
