import SwiftUI

// Browse: a page per streaming service (its rows), collections across
// services, and the big film series in order.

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

// Where Browse can go: a service, a collection or a film series.
enum BrowseTarget: Hashable {
    case service(BrowseHomeData.Service)
    case collection(BrowseHomeData.Collection)
    case franchise(BrowseHomeData.Franchise)
    case topTen
    case comingSoon
    case myList
    case mine(UserCollection)
}

@MainActor
struct CollectionsView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    @Environment(\.pageReady) private var pageReady
    @State private var home: BrowseHomeData?
    @State private var problem = ""
    @State private var retry = 0
    @State private var loading = false
    @State private var trailers = false
    // This profile's own collections (fresh whenever Home changes).
    @State private var mine: [UserCollection] = []

    var body: some View {
        Group {
            if home != nil || !problem.isEmpty {
                let home = self.home ?? BrowseHomeData(services: [], collections: [], franchises: [])
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 50) {
                        shelf("Discover") {
                            firstTile
                            NavigationLink(value: BrowseTarget.comingSoon) {
                                DiscoverTile(title: "Coming Soon", blurb: "Upcoming films and release dates.", icon: "calendar",
                                             colors: [Color(red: 0.20, green: 0.35, blue: 0.85), Color(red: 0.05, green: 0.09, blue: 0.27)])
                            }
                            .buttonStyle(LiftStyle(scale: 1.06))
                            .accessibilityIdentifier("browse.coming")
                            NavigationLink(value: BrowseTarget.myList) {
                                DiscoverTile(title: "My List", blurb: "Everything you've saved for later.", icon: "plus.square.on.square",
                                             colors: [Color(white: 0.34), Color(white: 0.12)])
                            }
                            .buttonStyle(LiftStyle(scale: 1.06))
                            .accessibilityIdentifier("browse.list")
                            Button { trailers = true } label: {
                                DiscoverTile(title: "Trailers", blurb: "Flip through by mix: Comedy, Documentary and more.", icon: "play.rectangle.on.rectangle",
                                             colors: [Color(red: 0.90, green: 0.04, blue: 0.08), Color(red: 0.35, green: 0.04, blue: 0.43)])
                            }
                            .buttonStyle(LiftStyle(scale: 1.06))
                            .accessibilityIdentifier("browse.trailers")
                        }
                        shelf("Your collections", visible: !mine.isEmpty) {
                            ForEach(mine) { c in
                                NavigationLink(value: BrowseTarget.mine(c)) { UserCollectionTile(c: c) }
                                    .buttonStyle(LiftStyle(scale: 1.06))
                                    .accessibilityIdentifier("browse.mine")
                                    .accessibilityLabel(Text(c.name))
                            }
                        }
                        shelf("Streaming services", visible: !home.services.isEmpty) {
                            ForEach(home.services) { s in
                                NavigationLink(value: BrowseTarget.service(s)) {
                                    VStack(spacing: 14) {
                                        Artwork(url: s.logo, label: s.name)
                                            .frame(width: 110, height: 110)
                                            .clipShape(RoundedRectangle(cornerRadius: 22))
                                        Text(s.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    }
                                    .frame(width: 220, height: 200)
                                }
                                .buttonStyle(LiftStyle(scale: 1.06))
                                .accessibilityIdentifier("browse.service")
                                .accessibilityLabel(Text(s.name))
                            }
                        }
                        shelf("Collections", visible: !home.collections.isEmpty) {
                            ForEach(home.collections) { c in
                                NavigationLink(value: BrowseTarget.collection(c)) {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Spacer()
                                        Text(c.title).font(.system(size: 36, weight: .bold)).lineLimit(2)
                                            .minimumScaleFactor(0.82)
                                        Text(c.blurb).font(.system(size: 23)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                                    }
                                    .padding(26)
                                    .frame(width: 448, height: 212, alignment: .leading)
                                    .background(LinearGradient(colors: collectionColors(c.key), startPoint: .topLeading, endPoint: .bottomTrailing))
                                }
                                .buttonStyle(LiftStyle(scale: 1.06))
                                .accessibilityIdentifier("browse.collection")
                            }
                        }
                        shelf("Film series", visible: !home.franchises.isEmpty) {
                            ForEach(home.franchises) { f in
                                NavigationLink(value: BrowseTarget.franchise(f)) {
                                    Artwork(url: f.poster, label: f.name).frame(width: 250, height: 375).clipped()
                                }
                                .buttonStyle(CaptionedCardStyle(scale: 1.06, caption:
                                    Text(f.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        .frame(width: 250, alignment: .leading).padding(.top, 22)))
                                .accessibilityIdentifier("browse.series")
                                .accessibilityLabel(Text(f.name))
                            }
                        }
                    }
                    .padding(.vertical, 40)
                }
                .onAppear { pageReady() }
            } else {
                LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .fullScreenCover(isPresented: $trailers) {
            TrailersView(open: { nav.path.append($0) }).environmentObject(cue)
        }
        .navigationDestination(for: BrowseTarget.self) { t in
            switch t {
            case .service(let s): ServiceBrowseView(service: s)
            case .collection(let c): BrowseGridView(title: c.title, blurb: c.blurb, path: "/api/watch/browse/collection/\(c.key)")
            case .franchise(let f): BrowseGridView(title: f.name, blurb: "In the order they came out.", path: "/api/watch/browse/franchise/\(f.id)")
            case .topTen: TopTenView()
            case .comingSoon: ComingSoonView()
            case .myList: MyListView()
            case .mine(let c): UserCollectionView(start: c)
            }
        }
        .task(id: cue.homeChanges) {
            if let list: [UserCollection] = try? await cue.get("/api/watch/collections"), !Task.isCancelled { mine = list }
        }
        .task(id: retry) {
            guard home == nil else { return }
            loading = true
            defer { loading = false }
            do {
                let result: BrowseHomeData = try await cue.get("/api/watch/browse")
                guard !Task.isCancelled else { return }
                home = result
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    // Replace the contents of the retry tile, never the focused button.
    // Otherwise removing Retry before Top 10 mounts sends focus to the rail.
    private var firstTile: some View {
        let ready = home != nil
        return Button {
            if ready { nav.path.append(BrowseTarget.topTen) }
            else if !loading { retry += 1 }
        } label: {
            DiscoverTile(title: ready ? "Top 10" : (loading ? "Trying…" : "Try Again"),
                         blurb: ready ? "What everyone's watching today." : problem,
                         icon: ready ? "chart.bar.fill" : "arrow.clockwise",
                         colors: [Color(red: 0.86, green: 0.16, blue: 0.43), Color(red: 0.27, green: 0.04, blue: 0.14)])
        }
        .buttonStyle(LiftStyle(scale: 1.06))
        .accessibilityIdentifier(ready ? "browse.top" : "browse.retry")
        .entryControl()
    }

    @ViewBuilder
    private func shelf<Content: View>(_ title: String, visible: Bool = true,
                                      @ViewBuilder content: () -> Content) -> some View {
        if visible {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).font(.system(size: 28, weight: .semibold)).padding(.leading, Look.gutter + 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 40) { content() }
                        .padding(.horizontal, Look.gutter)
                        .padding(.vertical, 30)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }

    private func collectionColors(_ key: String) -> [Color] {
        switch key {
        case "holiday": return [Color(red: 0.70, green: 0.15, blue: 0.12), Color(red: 0.23, green: 0.05, blue: 0.04)]
        case "halloween": return [Color(red: 0.91, green: 0.42, blue: 0.10), Color(red: 0.23, green: 0.09, blue: 0.02)]
        case "acclaimed": return [Color(red: 0.79, green: 0.64, blue: 0.15), Color(red: 0.24, green: 0.18, blue: 0.02)]
        case "family": return [Color(red: 0.19, green: 0.64, blue: 0.42), Color(red: 0.05, green: 0.20, blue: 0.13)]
        case "short": return [Color(red: 0.00, green: 0.57, blue: 1.00), Color(red: 0.02, green: 0.16, blue: 0.30)]
        case "gems": return [Color(red: 0.56, green: 0.31, blue: 0.78), Color(red: 0.16, green: 0.07, blue: 0.25)]
        default: return [Color(white: 0.3), Color(white: 0.09)]
        }
    }
}

// A streaming service's page: its rows, as on Home.
@MainActor
struct ServiceBrowseView: View {
    @EnvironmentObject var cue: Cue
    let service: BrowseHomeData.Service
    @State private var page: BrowseServiceData?
    @State private var history = ShelfHistory()
    @State private var problem = ""
    @State private var retry = 0

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                Text(service.name).font(.system(size: 56, weight: .bold)).padding(.leading, Look.gutter + 4).padding(.top, 30)
                if let page, page.rows.allSatisfy({ $0.items.isEmpty }) {
                    Text("No titles available yet.").foregroundStyle(Look.dim).padding(.leading, Look.gutter)
                } else if let page {
                    ForEach(page.rows) { row in
                        CardRow(title: row.title, items: row.items, remembered: history.remembered[row.id]) { item in
                            history.select(ShelfPosition(row: row.id, item: item))
                        }
                    }
                } else {
                    CatalogStatus(problem: problem) { retry += 1 }.padding(.leading, Look.gutter)
                }
            }
        }
        .task(id: retry) {
            guard page == nil else { return }
            problem = ""
            do {
                let result: BrowseServiceData = try await cue.get("/api/watch/browse/service/\(service.key)")
                guard !Task.isCancelled else { return }
                page = result
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}

// A collection or film series: its titles in a grid.
@MainActor
struct BrowseGridView: View {
    @EnvironmentObject var cue: Cue
    let title: String
    let blurb: String
    let path: String
    @State private var items: [WatchCard]?
    @State private var problem = ""
    @State private var retry = 0

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 56, weight: .bold))
                Text(blurb).foregroundStyle(.secondary)
                if let items, items.isEmpty {
                    Text("No titles available yet.").foregroundStyle(Look.dim)
                } else if let items {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(224), spacing: 48), count: 6), alignment: .leading, spacing: 56) {
                        ForEach(items) { c in
                            PosterCard(card: c)
                        }
                    }
                    .padding(.top, 30)
                } else {
                    CatalogStatus(problem: problem) { retry += 1 }
                }
            }
            .padding(.horizontal, Look.gutter)
            .padding(.vertical, 30)
        }
        .task(id: retry) {
            guard items == nil else { return }
            problem = ""
            do {
                let list: BrowseListData = try await cue.get(path)
                guard !Task.isCancelled else { return }
                items = list.items
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}

// ---- Your own collections ----
//
// Named lists of films and shows ("Christmas films"), picked from a title's
// page, or a saved Library view that fills itself (made on Fire TV). Each is
// a row on Home unless taken off it; a pinned one sits at the top of Home.

struct UserCollection: Decodable, Hashable, Identifiable {
    struct SavedView: Decodable, Hashable { let kind: String }
    let id: Int
    let name: String
    let view: SavedView?
    var onHome: Bool
    var pinned: Bool
    var count: Int
    let posters: [String]?
    var has: Bool?
}

struct UserCollectionTitles: Decodable {
    let items: [WatchCard]?
}

struct UserCollectionTile: View {
    let c: UserCollection

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: c.view != nil ? [Color(red: 0.00, green: 0.57, blue: 1.00), Color(red: 0.02, green: 0.16, blue: 0.30)]
                                                 : [Color(white: 0.24), Color(white: 0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let posters = c.posters, !posters.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(posters.prefix(4).enumerated()), id: \.offset) { _, p in
                        Artwork(url: p, label: "").frame(width: 112, height: 212).clipped()
                    }
                }
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text(c.name).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(subtitle).font(.system(size: 21)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
            .padding(24)
        }
        .frame(width: 448, height: 212)
        .clipped()
    }

    private var subtitle: String {
        let what = c.view != nil ? "Fills itself" : (c.count == 1 ? "1 title" : "\(c.count) titles")
        return what + (c.pinned ? " · Pinned to the top of Home" : (c.onHome ? " · On Home" : ""))
    }
}

// One of your collections: its titles, with On Home, Pin to the Top and Delete.
@MainActor
struct UserCollectionView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    let start: UserCollection
    @State private var c: UserCollection?
    @State private var items: [WatchCard]?
    @State private var problem = ""
    @State private var retry = 0
    @State private var deleting = false

    var body: some View {
        let c = self.c ?? start
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                Text(c.name).font(.system(size: 56, weight: .bold))
                Text(c.view != nil ? "A saved Library view: it fills itself." : "Add titles with the collection button on their page.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 24) {
                    Button { change(onHome: !c.onHome) } label: {
                        Label(c.onHome ? "On Home" : "Show on Home", systemImage: c.onHome ? "checkmark" : "plus")
                    }
                    .buttonStyle(PillStyle())
                    Button { change(pinned: !c.pinned, onHome: c.pinned ? nil : true) } label: {
                        Label(c.pinned ? "Pinned to the Top" : "Pin to the Top of Home", systemImage: c.pinned ? "pin.fill" : "pin")
                    }
                    .buttonStyle(PillStyle())
                    Button { delete() } label: {
                        Label(deleting ? "Press Again to Delete" : "Delete", systemImage: "trash")
                    }
                    .buttonStyle(PillStyle())
                }
                .padding(.top, 24)
                .focusSection()
                if let items, items.isEmpty {
                    Text("Nothing in it yet.").foregroundStyle(Look.dim).padding(.top, 30)
                } else if let items {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(224), spacing: 48), count: 6), alignment: .leading, spacing: 56) {
                        ForEach(items) { card in PosterCard(card: card) }
                    }
                    .padding(.top, 30)
                } else {
                    CatalogStatus(problem: problem) { retry += 1 }
                }
            }
            .padding(.horizontal, Look.gutter)
            .padding(.vertical, 30)
        }
        .task(id: retry) {
            problem = ""
            do {
                let got: UserCollectionTitles = try await cue.get("/api/watch/collections/\(start.id)")
                guard !Task.isCancelled else { return }
                items = got.items ?? []
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private func change(pinned: Bool? = nil, onHome: Bool? = nil) {
        let was = c ?? start
        var next = was
        if let pinned { next.pinned = pinned }
        if let onHome { next.onHome = onHome }
        c = next
        var body: [String: Any] = [:]
        if let pinned { body["pinned"] = pinned }
        if let onHome { body["onHome"] = onHome }
        Task {
            do {
                let _: Empty? = try await cue.send("PUT", "/api/watch/collections/\(was.id)", body: body)
                cue.homeChanges += 1
            } catch {
                c = was
                cue.say("Couldn’t save that. Try again.")
            }
        }
    }

    private func delete() {
        guard deleting else { deleting = true; return }
        Task {
            do {
                let _: Empty? = try await cue.send("DELETE", "/api/watch/collections/\(start.id)", body: nil)
                cue.homeChanges += 1
                if !nav.path.isEmpty { nav.path.removeLast() }
            } catch {
                deleting = false
                cue.say("Couldn’t delete it. Try again.")
            }
        }
    }
}

// A title page's "Add to a Collection": each of your collections (a tick
// when the title's in it; Select puts it in or takes it out), and a new one
// made with the title in it.
@MainActor
struct CollectionPicker: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let tmdbId: Int
    let title: String
    @State private var list: [UserCollection]?
    @State private var name = ""
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Add to a Collection").font(.system(size: 48, weight: .bold))
            Text(title).foregroundStyle(.secondary)
            HStack(spacing: 24) {
                TextField("New collection, like Christmas films", text: $name)
                    .frame(width: 720)
                    .onSubmit { make() }
                Button { make() } label: { Label("Make It", systemImage: "plus") }
                    .buttonStyle(PillStyle(primary: true))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .focusSection()
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            if let list {
                if list.isEmpty {
                    Text("No collections yet. Name one above and this title goes in it.").foregroundStyle(Look.dim)
                } else {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(list) { c in
                                Button { flip(c) } label: {
                                    HStack {
                                        Text(c.name)
                                        Spacer()
                                        Text(c.count == 1 ? "1 title" : "\(c.count) titles").foregroundStyle(.secondary)
                                        if c.has == true { Image(systemName: "checkmark") }
                                    }
                                    .frame(width: 900)
                                }
                                .buttonStyle(PillStyle())
                            }
                        }
                        .padding(30)
                    }
                    .focusSection()
                }
            } else {
                LoadingMark()
            }
            Button("Done") { dismiss() }.buttonStyle(PillStyle())
        }
        .padding(80)
        .task {
            do {
                let got: [UserCollection] = try await cue.get("/api/watch/collections?kind=\(kind)&tmdbId=\(tmdbId)")
                list = got.filter { $0.view == nil }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private func flip(_ c: UserCollection) {
        let on = c.has != true
        set(c.id, on)
        Task {
            do {
                let _: Empty? = try await cue.send(on ? "PUT" : "DELETE", "/api/watch/collections/\(c.id)/titles/\(kind)/\(tmdbId)", body: nil)
                cue.homeChanges += 1
            } catch {
                set(c.id, !on)
                problem = error.localizedDescription
            }
        }
    }

    private func set(_ id: Int, _ on: Bool) {
        list = list?.map { x in
            guard x.id == id, (x.has == true) != on else { return x }
            var y = x
            y.has = on
            y.count += on ? 1 : -1
            return y
        }
    }

    private func make() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        Task {
            do {
                let c: UserCollection = try await cue.send("POST", "/api/watch/collections",
                                                           body: ["name": n, "add": ["kind": kind, "tmdbId": tmdbId]])
                list = [c] + (list ?? [])
                name = ""
                problem = ""
                cue.homeChanges += 1
            } catch { problem = error.localizedDescription }
        }
    }
}
