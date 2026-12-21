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
            }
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
