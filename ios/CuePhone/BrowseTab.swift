import SwiftUI

// Browse, as on Cue's phone website and Apple TV: Top 10, Coming Soon and
// My List, each streaming service's page, collections across services,
// the big film series in order, and the genres.

// What /api/watch/browse and its pages answer (the Apple TV app keeps
// its own copy in CollectionsView.swift, which isn't shared).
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
    let go: (PhoneRoute) -> Void
    @State private var data: BrowseHomeData?
    @State private var problem = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Browse")
                    .font(CueType.display(30, 700))
                    .padding(.horizontal, 16)
                HStack(spacing: 10) {
                    tile("Top 10", "list.number", [0xF97316, 0xEF4444]) { go(.topTen) }
                    tile("Coming Soon", "calendar", [0x8B5CF6, 0x3B82F6]) { go(.comingSoon) }
                    tile("My List", "bookmark.fill", [0x10B981, 0x0EA5E9]) { go(.myList) }
                }
                .padding(.horizontal, 16)
                if let d = data {
                    if !d.services.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: "Your services")
                            ScrollView(.horizontal) {
                                HStack(spacing: 10) {
                                    ForEach(d.services) { s in
                                        Button { go(.service(key: s.key, name: s.name)) } label: { ServiceTile(service: s) }
                                            .buttonStyle(PressStyle())
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                    if !d.collections.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: "Collections")
                            VStack(spacing: 8) {
                                ForEach(d.collections) { c in
                                    Button {
                                        go(.list(title: c.title, blurb: c.blurb, path: "/api/watch/browse/collection/\(c.key)"))
                                    } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(c.title).font(CueType.display(16, 650)).foregroundStyle(Color.cueText)
                                                Text(c.blurb).font(CueType.body(13)).foregroundStyle(Color.cueDim).lineLimit(2)
                                            }
                                            Spacer(minLength: 0)
                                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.cueDim)
                                        }
                                        .multilineTextAlignment(.leading)
                                        .padding(14)
                                        .background(Color.cuePanel.opacity(0.8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
                                    }
                                    .buttonStyle(PressStyle())
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    if !d.franchises.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(text: "Film series")
                            ScrollView(.horizontal) {
                                LazyHStack(spacing: 10) {
                                    ForEach(d.franchises) { f in
                                        Button {
                                            go(.list(title: f.name, blurb: "In the order they came out.", path: "/api/watch/browse/franchise/\(f.id)"))
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                ZStack {
                                                    Color.cuePanel
                                                    Text(f.name).font(CueType.display(13, 600)).foregroundStyle(Color.cueDim).padding(8)
                                                    Art(source: f.poster, edge: 170)
                                                }
                                                .frame(width: 116, height: 174)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                Text(f.name).font(CueType.body(12, 600)).foregroundStyle(Color.cueText).lineLimit(1)
                                            }
                                            .frame(width: 116)
                                        }
                                        .buttonStyle(PressStyle())
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                } else if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; Task { await load() } }
                }
                GenreTiles(title: "Genres")
            }
            .padding(.top, 4)
            .tabBarRoom()
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) { PhoneHeader(go: go) }
        .background(AmbientBackdrop(tint: nil))
        .task { if data == nil { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        do { data = try await cue.get("/api/watch/browse") }
        catch is CancellationError {}
        catch { if data == nil { problem = error.localizedDescription } }
    }

    private func tile(_ title: String, _ symbol: String, _ colours: [UInt32], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                Text(title).font(CueType.display(14, 650)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .padding(12)
            .background(LinearGradient(colors: colours.map { Color(rgb: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

private struct ServiceTile: View {
    let service: BrowseHomeData.Service

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cuePanel)
            Text(service.name)
                .font(CueType.display(14, 650))
                .foregroundStyle(Color.cueText)
                .multilineTextAlignment(.center)
                .padding(8)
            if let logo = service.logo, !logo.isEmpty {
                Art(source: logo, edge: 120, card: false, fit: true).padding(18)
            }
        }
        .frame(width: 132, height: 76)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }
}

// A page's own big heading, under the back button.
struct PageHeading: View {
    let title: String
    var blurb = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(CueType.display(30, 700))
            if !blurb.isEmpty {
                Text(blurb).font(CueType.body(14)).foregroundStyle(Color.cueDim)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                PageHeading(title: name)
                if let d = data {
                    ForEach(d.rows.filter { !$0.items.isEmpty }) { Shelf(row: $0) }
                } else if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .tabBarRoom()
        }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("")
        .task { if data == nil { await load() } }
    }

    private func load() async {
        do { data = try await cue.get("/api/watch/browse/service/\(key)") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(title: title, blurb: blurb)
                if let cards {
                    PosterGrid(cards: cards)
                } else if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .tabBarRoom()
        }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("")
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

// Top 10 now, for films and shows together or apart.
@MainActor
struct TopTenPage: View {
    @EnvironmentObject var cue: Cue
    @State private var kind = "all"
    @State private var page: TopPage?
    @State private var problem = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(title: "Top 10", blurb: page?.title ?? "")
                Picker("Show", selection: $kind) {
                    Text("All").tag("all")
                    Text("Movies").tag("movie")
                    Text("Shows").tag("tv")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                if let page {
                    LazyVStack(spacing: 14) {
                        ForEach(Array(page.items.enumerated()), id: \.element.id) { i, card in
                            CardLink(card: card) {
                                HStack(spacing: 14) {
                                    Text("\(i + 1)")
                                        .font(CueType.display(40, 800))
                                        .foregroundStyle(Color.cueText.opacity(0.9))
                                        .frame(width: 52)
                                    Poster(card: card, width: 72)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(card.title).font(CueType.display(16, 650)).foregroundStyle(Color.cueText).lineLimit(2)
                                        Text([card.year.map { String($0) }, card.kind == "tv" ? "Series" : "Film"].compactMap { $0 }.joined(separator: " · "))
                                            .font(CueType.body(13)).foregroundStyle(Color.cueDim)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(PressStyle())
                            .contextMenu { CardMenu(card: card, row: "top") }
                        }
                    }
                    .padding(.horizontal, 16)
                } else if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .tabBarRoom()
        }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("")
        .task(id: kind) { await load() }
    }

    private func load() async {
        do { page = try await cue.top(kind) }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }
}

// What's coming to stream soon, with Remind Me on each title's page.
@MainActor
struct ComingSoonPage: View {
    @EnvironmentObject var cue: Cue
    @State private var cards: [WatchCard]?
    @State private var problem = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(title: "Coming Soon", blurb: "Tap one to be reminded when it’s out.")
                if let cards {
                    LazyVStack(spacing: 14) {
                        ForEach(cards) { card in
                            CardLink(card: card) {
                                HStack(alignment: .top, spacing: 14) {
                                    ZStack {
                                        Color.cuePanel
                                        Art(source: card.backdropUrl ?? card.posterUrl, edge: 200)
                                    }
                                    .frame(width: 150, height: 84)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let d = Self.day(card.outDate) {
                                            Text(d.uppercased()).font(CueType.body(11, 700)).foregroundStyle(Color.orange)
                                        }
                                        Text(card.title).font(CueType.display(15, 650)).foregroundStyle(Color.cueText).lineLimit(2)
                                        if let o = card.overview {
                                            Text(o).font(CueType.body(12)).foregroundStyle(Color.cueDim).lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                    .padding(.horizontal, 16)
                } else if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .tabBarRoom()
        }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("")
        .task { if cards == nil { await load() } }
    }

    private func load() async {
        do { cards = try await cue.comingSoon() }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }

    static func day(_ s: String?) -> String? {
        guard let s, s.count >= 10 else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(s.prefix(10))) else { return nil }
        let out = DateFormatter()
        out.dateFormat = "EEE d MMM"
        return out.string(from: d)
    }
}

// My List, from Home's rows, so it's the same list everywhere.
@MainActor
struct MyListPage: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        MyListBody(catalog: cue.catalog)
    }
}

@MainActor
private struct MyListBody: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var catalog: HomeCatalog

    var body: some View {
        let rows = catalog.home?.visibleRows(only: nil) ?? []
        let list = rows.first { $0.key == "my-list" }?.items ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(title: "My List")
                if !list.isEmpty {
                    PosterGrid(cards: list)
                } else if catalog.home == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 160)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "bookmark").font(.system(size: 36)).foregroundStyle(Color.cueDim)
                        Text("Nothing on your list yet").font(CueType.display(18, 650))
                        Text("Tap + on any film or show to keep it here.")
                            .font(CueType.body(14))
                            .foregroundStyle(Color.cueDim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                }
            }
            .tabBarRoom()
        }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("")
        .refreshable {
            cue.homeChanges += 1
            catalog.refresh(cue)
        }
        .onAppear { catalog.refresh(cue) }
    }
}

// ---- Ask Cue ----

// Say what you're in the mood for; Cue answers with a few picks.
@MainActor
struct AskPage: View {
    @EnvironmentObject var cue: Cue
    @State private var turns: [(String, String)] = []
    @State private var answers: [AskAnswer] = []
    @State private var text = ""
    @State private var thinking = false
    @State private var ready: Bool?
    @FocusState private var typing: Bool

    private let starters = ["Something funny under two hours", "A gripping thriller", "A feel-good film for the family", "A show to binge this weekend"]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(LinearGradient(colors: [Color(rgb: 0xA898FF), Color(rgb: 0x6A4FD8)],
                                                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
                        Text("Ask Cue").font(CueType.display(30, 700))
                    }
                    .padding(.horizontal, 16)
                    if ready == false {
                        Text("Ask Cue isn’t set up on this server yet. It can be turned on in Cue’s settings on the web.")
                            .font(CueType.body(15))
                            .foregroundStyle(Color.cueDim)
                            .padding(.horizontal, 16)
                    } else if answers.isEmpty && !thinking {
                        Text("Tell Cue what you’re in the mood for.")
                            .font(CueType.body(15))
                            .foregroundStyle(Color.cueDim)
                            .padding(.horizontal, 16)
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(starters, id: \.self) { s in
                                Button { send(s) } label: {
                                    Text(s)
                                        .font(CueType.body(14, 500))
                                        .padding(.horizontal, 14)
                                        .frame(height: 38)
                                        .background(Color.white.opacity(0.09), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
                                }
                                .buttonStyle(PressStyle())
                                .foregroundStyle(Color.cueText)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    ForEach(Array(answers.enumerated()), id: \.offset) { i, a in
                        VStack(alignment: .leading, spacing: 12) {
                            if i * 2 < turns.count {
                                Text(turns[i * 2].1)
                                    .font(CueType.body(15, 500))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .padding(.horizontal, 16)
                            }
                            Text(a.reply)
                                .font(CueType.body(15))
                                .padding(.horizontal, 16)
                            if !a.cards.isEmpty {
                                Shelf(row: WatchRow(key: "ask-\(i)", title: a.heading ?? "", items: a.cards))
                            }
                        }
                        .id(i)
                    }
                    if thinking {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Thinking…").font(CueType.body(14)).foregroundStyle(Color.cueDim)
                        }
                        .padding(.horizontal, 16)
                        .id("thinking")
                    }
                }
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: answers.count) { _, n in withAnimation { proxy.scrollTo(n - 1, anchor: .top) } }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 10) {
                TextField("", text: $text, prompt: Text("Ask for anything…").foregroundColor(.cueDim), axis: .vertical)
                    .font(CueType.body(16))
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit { send(text) }
                Button { send(text) } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.cueInk)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.cueWhite))
                }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                .accessibilityLabel("Send")
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
            .padding(.horizontal, 14)
            .padding(.bottom, 92)
            .disabled(ready == false)
        }
        .background(AmbientBackdrop(tint: Color(rgb: 0x6A4FD8).opacity(0.7)))
        .cuePage("")
        .task { if ready == nil { ready = await cue.askReady() } }
    }

    private func send(_ said: String) {
        let s = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !thinking else { return }
        text = ""
        turns.append(("user", s))
        thinking = true
        Task {
            defer { thinking = false }
            do {
                let a = try await cue.ask(turns)
                turns.append(("assistant", a.reply))
                answers.append(a)
                if let p = a.play {
                    cue.playing = PlayRequest(kind: p.kind, tmdbId: p.tmdbId, season: 1, episode: 1,
                                              title: a.cards.first { $0.tmdbId == p.tmdbId }?.title ?? "", subtitle: "", start: -1)
                }
            } catch {
                turns.removeLast()
                cue.say("Cue couldn’t answer just now. Try again.")
            }
        }
    }
}
