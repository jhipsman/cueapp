import SwiftUI

// Browse, as in the web app: Coming soon, Top 10 and My List, each
// streaming service's page, Cue's collections and the big film series, and
// the pages they open.

// What /api/watch/browse and its pages answer (the Apple TV app keeps its
// own copy in CollectionsView.swift, which isn't shared).
struct BrowseHomeData: Decodable {
    struct Service: Decodable, Hashable, Identifiable {
        let key: String
        let name: String
        let logo: String?
        var id: String { key }
    }
    struct Collection: Decodable, Hashable, Identifiable {
        let key: String
        let title: String
        let blurb: String
        var id: String { key }
    }
    struct Franchise: Decodable, Hashable, Identifiable {
        let id: Int
        let name: String
        let poster: String?
    }
    let services: [Service]
    let collections: [Collection]
    let franchises: [Franchise]
}

struct BrowseServiceData: Decodable {
    let name: String
    let logo: String?
    let rows: [WatchRow]
}

struct BrowseListData: Decodable {
    let items: [WatchCard]
}

@MainActor
struct BrowseTab: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @State private var data: BrowseHomeData?
    @State private var problem = ""

    var body: some View {
        CuePage {
            PageTitle(text: "Browse", size: 20.8).padding(.horizontal, 16)
            VStack(spacing: 12) {
                tile("Coming soon", "New films and episodes on the way", "calendar", 0x3E63DD, 0x1B2A6B) { nav.go(.comingSoon(kind: "all")) }
                tile("Top 10", "By service, genre, decade and country", "star", 0xD6409F, 0x5E1A47) { nav.go(.top(service: "", kind: "all", decade: 0)) }
                tile("My List", "Everything you’ve saved", "bookmark", 0x52525B, 0x1C1C1F) { nav.go(.myList) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            if let d = data {
                if !d.services.isEmpty { services(d.services) }
                if !d.collections.isEmpty { collections(d.collections) }
                if !d.franchises.isEmpty { series(d.franchises) }
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { problem = ""; Task { await load() } }
            } else {
                Skeleton().frame(height: 160).padding(16)
            }
        }
        .task { if data == nil { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        do { data = try await cue.get("/api/watch/browse") }
        catch is CancellationError {}
        catch { if data == nil { problem = error.localizedDescription } }
    }

    private func tile(_ title: String, _ hint: String, _ icon: String, _ from: UInt32, _ to: UInt32, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                CueIcon(icon, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(CueType.body(16.8, 700))
                    Text(hint).font(CueType.body(12.8)).foregroundStyle(Color.white.opacity(0.8))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 76)
            .background(LinearGradient.corner(from, to), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    private func services(_ list: [BrowseHomeData.Service]) -> some View {
        section("Streaming services") {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(list) { s in
                        NavigationLink(value: PhoneRoute.service(key: s.key, name: s.name)) {
                            ServiceTile(key: s.key, name: s.name, logo: s.logo)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private static let looks: [String: (UInt32, UInt32)] = [
        "acclaimed": (0xC9A227, 0x3D2F06), "family": (0x30A46C, 0x0D3320), "short": (0x0091FF, 0x062A4D),
        "gems": (0x8E4EC6, 0x2A1240), "holiday": (0xB3261E, 0x3B0D0A), "halloween": (0xE86A1A, 0x3A1606),
    ]

    private func collections(_ list: [BrowseHomeData.Collection]) -> some View {
        section("Collections") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(list) { c in
                    let look = Self.looks[c.key] ?? (0x52525B, 0x1C1C1F)
                    NavigationLink(value: PhoneRoute.list(title: c.title, blurb: c.blurb, path: "/api/watch/browse/collection/\(c.key)")) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.title).font(CueType.body(16.8, 700))
                            Text(c.blurb).font(CueType.body(12.48)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(3)
                        }
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .bottomLeading)
                        .background(LinearGradient.corner(look.0, look.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func series(_ list: [BrowseHomeData.Franchise]) -> some View {
        section("Film series") {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list) { f in
                        NavigationLink(value: PhoneRoute.list(title: f.name, blurb: "In the order they came out.", path: "/api/watch/browse/franchise/\(f.id)")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack {
                                    Color.cuePanel
                                    Art(source: f.poster, edge: 198)
                                }
                                .frame(width: 132, height: 198)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(f.name).font(CueType.body(12.48, 600)).foregroundStyle(Color.white.opacity(0.75)).lineLimit(1)
                            }
                            .frame(width: 132, alignment: .leading)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: title, size: 18.4).padding(.horizontal, 16)
            content()
        }
        .padding(.top, 28)
    }
}

// A streaming service's own rows.
@MainActor
struct ServicePage: View {
    @EnvironmentObject var cue: Cue
    let key: String
    let name: String
    @State private var data: BrowseServiceData?
    @State private var problem = ""

    var body: some View {
        CuePage(back: "Browse") {
            HStack(spacing: 12) {
                if let logo = data?.logo, !logo.isEmpty {
                    Art(source: logo, edge: 52, card: false)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                PageTitle(text: data?.name ?? name, size: 20.8)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            if let d = data {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(d.rows.filter { !$0.items.isEmpty }) { Shelf(row: $0) }
                }
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { problem = ""; Task { await load() } }
            } else {
                GridSkeleton()
            }
        }
        .task { if data == nil { await load() } }
    }

    private func load() async {
        do { data = try await cue.get("/api/watch/browse/service/\(key)") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }
}

struct GridSkeleton: View {
    var body: some View {
        let w = (ScreenSize.width - 42) / 2
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 10) {
                    Skeleton().frame(width: w, height: w * 1.5)
                    Skeleton().frame(width: w, height: w * 1.5)
                }
            }
        }
        .padding(.horizontal, 16)
    }
}

// A collection or a film series: its titles in a grid.
@MainActor
struct ListPage: View {
    @EnvironmentObject var cue: Cue
    let title: String
    let blurb: String
    let path: String
    @State private var cards: [WatchCard]?
    @State private var problem = ""

    var body: some View {
        CuePage(back: "Browse") {
            VStack(alignment: .leading, spacing: 8) {
                PageTitle(text: title, size: 20.8)
                if !blurb.isEmpty { DimText(blurb) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
            if let cards {
                PosterGrid(cards: cards)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { problem = ""; Task { await load() } }
            } else {
                GridSkeleton()
            }
        }
        .task { if cards == nil { await load() } }
    }

    private func load() async {
        do {
            let d: BrowseListData = try await cue.get(path)
            cards = d.items
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }
}

// The Top 10 page: on any service, in any country, of a genre or decade,
// with the big numbers.
@MainActor
struct TopTenPage: View {
    @EnvironmentObject var cue: Cue
    @State private var service: String
    @State private var kind: String
    @State private var decade: String
    @State private var genre = ""
    @State private var country = Locale.current.region?.identifier ?? "US"
    @State private var page: TopPage?
    @State private var shown = ""
    @State private var problem = ""

    init(service: String, kind: String, decade: Int) {
        _service = State(initialValue: service)
        _kind = State(initialValue: kind)
        _decade = State(initialValue: decade == 0 ? "" : String(decade))
    }

    private var path: String {
        "/api/watch/top?kind=\(kind)&service=\(cue.query(service))&country=\(cue.query(country))&genre=\(cue.query(genre))"
            + (decade.isEmpty ? "" : "&decade=\(decade)")
    }

    var body: some View {
        CuePage(back: "Back") {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(text: page?.title ?? "Top 10", size: 30.4)
                Pills(options: kindPills, value: $kind)
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ServiceTab(name: "Everywhere", on: service.isEmpty) { service = "" }
                    ForEach(page?.services ?? []) { s in
                        ServiceTab(name: s.name, logo: s.logo, on: service == s.key) { service = s.key }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.top, 12)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    PickPill(options: [("", "Any genre")] + (page?.genres ?? []).map { ($0, $0) }, value: $genre)
                    PickPill(options: [("", "Right now")] + stride(from: 2020, through: 1950, by: -10).map { (String($0), "The \($0)s") }, value: $decade)
                    PickPill(options: countries, value: $country)
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.top, 12)
            .padding(.bottom, 22)
            if !problem.isEmpty {
                LoadProblem(message: problem) { problem = ""; Task { await load() } }
            } else if let page, shown == path {
                if page.items.isEmpty {
                    DimText("Nothing found for that. Try another service or genre.").padding(.horizontal, 16)
                } else {
                    numbers(page.items)
                }
            } else {
                GridSkeleton()
            }
        }
        .task(id: path) { await load() }
    }

    private var countries: [(String, String)] {
        let all = page?.countries ?? ["US": "United States"]
        var list = all.map { ($0.key, $0.value) }.sorted { $0.1 < $1.1 }
        if !list.contains(where: { $0.0 == country }) { list.insert((country, country), at: 0) }
        return list
    }

    private func numbers(_ items: [WatchCard]) -> some View {
        let cell = (ScreenSize.width - 42) / 2
        return LazyVGrid(columns: [GridItem(.fixed(cell), spacing: 10, alignment: .topLeading), GridItem(.fixed(cell), alignment: .topLeading)], spacing: 20) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, card in
                RankedCard(card: card, rank: i + 1, width: cell - 58, numbers: 58)
            }
        }
        .padding(.horizontal, 16)
    }

    private func load() async {
        let wanted = path
        do {
            let d: TopPage = try await cue.get(wanted)
            guard wanted == path else { return }
            page = d
            shown = wanted
            problem = ""
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }
}

// Coming soon: new episodes of your shows by day, and films on their way
// with Remind me.
@MainActor
struct ComingSoonPage: View {
    @EnvironmentObject var cue: Cue
    @State private var kind: String
    @State private var cards: [WatchCard]?
    @State private var week: [WeekEpisode] = []
    @State private var problem = ""

    init(kind: String) { _kind = State(initialValue: kind) }

    var body: some View {
        CuePage(back: "Back") {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(text: "Coming soon")
                Pills(options: kindPills, value: $kind)
                DimText(kind == "tv" ? "New episodes of the shows you watch, by day."
                    : "On their way. Press Remind me and Cue tells you the day you can watch.")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 22)
            if kind != "movie" {
                if !week.isEmpty {
                    episodes
                } else if kind == "tv" {
                    DimText("No new episodes of your shows in the next two weeks.").padding(.horizontal, 16)
                }
            }
            if kind != "tv" { films }
        }
        .task { if cards == nil { await load() } }
    }

    private var days: [(String, [WeekEpisode])] {
        var out: [(String, [WeekEpisode])] = []
        for e in week {
            if out.last?.0 == e.airDate { out[out.count - 1].1.append(e) } else { out.append((e.airDate, [e])) }
        }
        return out
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "New episodes coming")
            ForEach(days, id: \.0) { day, list in
                Text(CueDates.heading(day).uppercased())
                    .font(CueType.display(13.6, 600))
                    .tracking(1.09)
                    .foregroundStyle(Color.cueAccent)
                    .padding(.top, 4)
                ForEach(list) { e in
                    NavigationLink(value: PhoneRoute(e.card)) {
                        HStack(spacing: 12) {
                            ZStack {
                                Color.cuePanel
                                Art(source: e.card.backdropUrl ?? e.card.posterUrl, edge: 120)
                            }
                            .frame(width: 112, height: 63)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(e.card.title).font(CueType.body(16, 700)).foregroundStyle(Color.cueText)
                                Text(e.card.episodeLine).font(CueType.body(13.3)).foregroundStyle(Color.white.opacity(0.6))
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 30)
    }

    @ViewBuilder
    private var films: some View {
        if let cards {
            let list = cards.filter { kind == "all" || $0.kind == kind }
            if list.isEmpty {
                DimText("Nothing announced right now.").padding(.horizontal, 16)
            } else {
                if !week.isEmpty, kind != "movie" {
                    SectionTitle(text: "Films on their way", size: 20.8).padding(.horizontal, 16).padding(.bottom, 14)
                }
                LazyVStack(alignment: .leading, spacing: 34) {
                    ForEach(list) { film($0) }
                }
                .padding(.horizontal, 16)
            }
        } else if !problem.isEmpty {
            LoadProblem(message: problem) { problem = ""; Task { await load() } }
        } else {
            Skeleton().frame(height: 260).padding(.horizontal, 16)
        }
    }

    private func film(_ card: WatchCard) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                if let (month, day) = CueDates.block(card.outDate) {
                    Text(month).font(CueType.body(13, 700)).foregroundStyle(Color.cueDim)
                    Text(day).font(CueType.body(24, 900))
                } else {
                    Text("SOON").font(CueType.body(13, 700)).foregroundStyle(Color.cueDim)
                }
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink(value: PhoneRoute(card)) {
                    ZStack {
                        Color.cuePanel
                        Art(source: card.backdropUrl ?? card.posterUrl, edge: 320, card: false)
                    }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(card.title)
                SectionTitle(text: card.title, size: 24)
                HStack(spacing: 10) {
                    let on = card.reminding == true
                    Button { remind(card, !on) } label: { IconLabel(on ? "Reminding you" : "Remind me", on ? "check" : "clock") }
                        .buttonStyle(PhonePill(primary: !on, compact: true))
                    NavigationLink(value: PhoneRoute(card)) { IconLabel("Info", "info") }
                        .buttonStyle(PhonePill(compact: true))
                }
                Text(CueDates.short(card.outDate).map { "Streaming \($0)" } ?? "Streaming date not announced yet")
                    .font(CueType.body(16, 600))
                if let o = card.overview, !o.isEmpty { DimText(o) }
            }
        }
    }

    private func remind(_ card: WatchCard, _ on: Bool) {
        mark(card, on)
        Task {
            if !(await cue.setRemind(card.kind, card.tmdbId, on, session: cue.sessionID)) { mark(card, !on) }
        }
    }

    private func mark(_ card: WatchCard, _ on: Bool) {
        if let i = cards?.firstIndex(where: { $0.id == card.id }) { cards?[i].reminding = on }
    }

    private func load() async {
        async let coming: [WeekEpisode]? = try? cue.get("/api/watch/this-week")
        do { cards = try await cue.comingSoon() }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
        week = await coming ?? []
    }
}

// ---- My List and your own collections ----

struct OwnCollection: Decodable, Identifiable {
    struct Saved: Decodable {}
    let id: Int
    let name: String
    let onHome: Bool
    let pinned: Bool
    let count: Int?
    let view: Saved?     // a saved Library view, which fills itself
    let has: Bool?       // asked about a title: it's in this one
    let items: [WatchCard]?
}

@MainActor
struct MyListPage: View {
    @EnvironmentObject var cue: Cue

    var body: some View { MyListBody(catalog: cue.catalog) }
}

@MainActor
private struct MyListBody: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var catalog: HomeCatalog
    @State private var collections: [OwnCollection] = []
    @State private var open = 0

    var body: some View {
        CuePage(back: "Back") {
            PageTitle(text: "My List", size: 20.8).padding(.horizontal, 16).padding(.bottom, 16)
            if !collections.isEmpty {
                Pills(options: [(0, "My List")] + collections.map { ($0.id, $0.name) }, value: $open)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 18)
            }
            if let c = collections.first(where: { $0.id == open }) {
                CollectionPanel(collection: c, onChange: { new in
                    if let i = collections.firstIndex(where: { $0.id == new.id }) { collections[i] = new }
                }, onGone: {
                    collections.removeAll { $0.id == c.id }
                    open = 0
                })
                .id(c.id)
            } else if let home = catalog.home {
                let list = home.rows.first { $0.key == "my-list" }?.items ?? []
                if list.isEmpty {
                    DimText("Nothing saved yet. Open a title and press + My List.").padding(.horizontal, 16)
                } else {
                    PosterGrid(cards: list, row: "my-list")
                }
                if collections.isEmpty {
                    DimText("Make your own collections, like Christmas films, with the collection button on a title’s page. Each one can be a row on Home.")
                        .padding(16)
                }
            } else {
                GridSkeleton()
            }
        }
        .onAppear { catalog.refresh(cue) }
        .onChange(of: cue.homeChanges) { _, _ in catalog.refresh(cue) }
        .task { if let c: [OwnCollection] = try? await cue.get("/api/watch/collections") { collections = c } }
    }
}

@MainActor
private struct CollectionPanel: View {
    @EnvironmentObject var cue: Cue
    let collection: OwnCollection
    let onChange: (OwnCollection) -> Void
    let onGone: () -> Void
    @State private var items: [WatchCard]?
    @State private var problem = ""
    @State private var naming = false
    @State private var name = ""
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DimText(collection.view != nil ? "A saved Library view: it fills itself." : "Add titles with the collection button on their page.")
                .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    Button(collection.onHome ? "On Home" : "Show on Home") { change(["onHome": !collection.onHome]) }
                        .buttonStyle(PhonePill(primary: collection.onHome, compact: true))
                    Button(collection.pinned ? "Pinned to the top" : "Pin to the top of Home") {
                        change(collection.pinned ? ["pinned": false] : ["pinned": true, "onHome": true])
                    }
                    .buttonStyle(PhonePill(primary: collection.pinned, compact: true))
                    Button("Rename") { name = collection.name; naming = true }.buttonStyle(PhonePill(compact: true))
                    Button("Delete") { deleting = true }.buttonStyle(PhonePill(compact: true))
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            if !problem.isEmpty { LoadProblem(message: problem) { problem = ""; Task { await load() } } }
            if let items {
                if items.isEmpty { DimText("Nothing in it yet.").padding(.horizontal, 16) }
                PosterGrid(cards: items)
            } else if problem.isEmpty {
                GridSkeleton()
            }
        }
        .task { await load() }
        .alert("Rename this collection", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { change(["name": String(name.prefix(40))]) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(collection.name)”? The films and shows in it stay in Cue.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        let _: Empty? = try await cue.send("DELETE", "/api/watch/collections/\(collection.id)", body: nil)
                        cue.homeChanges += 1
                        onGone()
                    } catch { cue.say(error.localizedDescription) }
                }
            }
        }
    }

    private func load() async {
        do {
            let c: OwnCollection = try await cue.get("/api/watch/collections/\(collection.id)")
            items = c.items ?? []
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }

    private func change(_ body: [String: Any]) {
        Task {
            do {
                let c: OwnCollection = try await cue.send("PUT", "/api/watch/collections/\(collection.id)", body: body)
                cue.homeChanges += 1
                onChange(c)
            } catch { cue.say(error.localizedDescription) }
        }
    }
}
