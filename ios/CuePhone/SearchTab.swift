import SwiftUI

// Search like Netflix: before typing, picks for you and the coloured genre
// tiles; while typing, Cue's result rows (top hits, people, More Like
// This). Opened from the search field in the header.

@MainActor
struct SearchPage: View {
    @EnvironmentObject var cue: Cue
    @State private var text = ""
    @State private var answer: SearchAnswer?
    @State private var suggested: SearchAnswer?
    @State private var searching = false
    @State private var problem = ""
    @State private var attempt = 0
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                let q = text.trimmingCharacters(in: .whitespaces)
                if q.isEmpty {
                    if let s = suggested {
                        ForEach(s.sections) { Shelf(row: $0) }
                    }
                    GenreTiles()
                } else if let a = answer {
                    if let dym = a.didYouMean, !dym.isEmpty {
                        Button { text = dym } label: {
                            Text("Did you mean ") + Text(dym).bold().foregroundColor(.cueText) + Text("?")
                        }
                        .font(CueType.body(15))
                        .foregroundStyle(Color.cueDim)
                        .padding(.horizontal, 16)
                    }
                    if a.sections.allSatisfy({ $0.items.isEmpty }) {
                        Text("Nothing found for “\(q)”.")
                            .font(CueType.body(15))
                            .foregroundStyle(Color.cueDim)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    }
                    ForEach(a.sections.filter { !$0.items.isEmpty }) { row in
                        if row.key == "titles" {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionTitle(text: row.title.isEmpty ? "Top results" : row.title)
                                PosterGrid(cards: row.items)
                            }
                        } else {
                            Shelf(row: row.title.isEmpty ? WatchRow(key: row.key, title: row.key == "person" ? "People" : "", items: row.items) : row)
                        }
                    }
                } else if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; attempt += 1 }
                }
                if searching && answer == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.vertical, 12)
            .tabBarRoom()
        }
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) { field }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("Search")
        .task { await loadSuggestions() }
        .task(id: "\(attempt)|\(text)") { await search() }
        .onAppear { if UserDefaults.standard.string(forKey: "shot") != "search" { typing = true } }
    }

    // Cue's own search field: rounded, dark, with a clear button.
    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.cueDim)
            TextField("", text: $text, prompt: Text("Films, shows, people").foregroundColor(.cueDim))
                .font(CueType.body(16))
                .focused($typing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.cueDim)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(typing ? 0.35 : 0.14)))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func loadSuggestions() async {
        guard suggested == nil else { return }
        suggested = try? await cue.searchRows("")
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            answer = nil
            searching = false
            return
        }
        // Wait for a pause in typing, so each letter doesn't start a search.
        do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
        searching = true
        problem = ""
        do {
            let a = try await cue.searchRows(q)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { answer = a }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription; answer = nil }
        }
        if !Task.isCancelled { searching = false }
    }
}

// The phone's coloured genre tiles (the same as on Fire TV and Apple TV).
struct Genre: Hashable {
    let name: String
    let movie: Int?
    let tv: Int?
    let from: UInt32
    let to: UInt32
    var symbol = "film"

    static let all: [Genre] = [
        .init(name: "Action", movie: 28, tv: 10759, from: 0xFF512F, to: 0xDD2476, symbol: "flame"),
        .init(name: "Comedy", movie: 35, tv: 35, from: 0xF7B733, to: 0xFC4A1A, symbol: "face.smiling"),
        .init(name: "Drama", movie: 18, tv: 18, from: 0x614385, to: 0x516395, symbol: "theatermasks"),
        .init(name: "Sci-Fi", movie: 878, tv: 10765, from: 0x00C6FF, to: 0x0072FF, symbol: "sparkles"),
        .init(name: "Documentary", movie: 99, tv: 99, from: 0x11998E, to: 0x38EF7D, symbol: "globe.americas"),
        .init(name: "Family", movie: 10751, tv: 10751, from: 0x56AB2F, to: 0xA8E063, symbol: "house"),
        .init(name: "Animation", movie: 16, tv: 16, from: 0xEE9CA7, to: 0xC471ED, symbol: "paintpalette"),
        .init(name: "Crime", movie: 80, tv: 80, from: 0x434343, to: 0x8E0E00, symbol: "magnifyingglass"),
        .init(name: "Mystery", movie: 9648, tv: 9648, from: 0x141E30, to: 0x4B6CB7, symbol: "questionmark.circle"),
        .init(name: "Thriller", movie: 53, tv: nil, from: 0x232526, to: 0xB31217, symbol: "bolt"),
        .init(name: "Romance", movie: 10749, tv: nil, from: 0xFF758C, to: 0xFF7EB3, symbol: "heart"),
        .init(name: "Reality", movie: nil, tv: 10764, from: 0xF857A6, to: 0xFF5858, symbol: "camera"),
        .init(name: "Kids", movie: 10751, tv: 10762, from: 0x36D1DC, to: 0x5B86E5, symbol: "balloon"),
        .init(name: "Fantasy", movie: 14, tv: 10765, from: 0x8E2DE2, to: 0x4A00E0, symbol: "wand.and.stars"),
        .init(name: "History & War", movie: 10752, tv: 10768, from: 0x7F5A3C, to: 0xC0874F, symbol: "shield"),
        .init(name: "Western", movie: 37, tv: 37, from: 0xC79081, to: 0xDFA579, symbol: "sun.dust"),
    ]

    var colours: [Color] { [Self.colour(from), Self.colour(to)] }

    // Only its films, or only its shows (from the Movies and Shows tabs).
    func only(_ kind: String) -> Genre {
        Genre(name: name, movie: kind == "movie" ? movie : nil, tv: kind == "tv" ? tv : nil, from: from, to: to, symbol: symbol)
    }

    private static func colour(_ hex: UInt32) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}

// Two across, each with a big soft circle and its picture in the corner,
// as on Cue's phone website.
@MainActor
struct GenreTiles: View {
    var title = "Browse by genre"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: title)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Genre.all, id: \.self) { g in
                    NavigationLink(value: PhoneRoute.genre(g)) {
                        ZStack(alignment: .bottomLeading) {
                            LinearGradient(colors: g.colours, startPoint: .topLeading, endPoint: .bottomTrailing)
                            Circle()
                                .fill(Color.white.opacity(0.16))
                                .frame(width: 92, height: 92)
                                .offset(x: 30, y: -26)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            Image(systemName: g.symbol)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .padding(12)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            Text(g.name)
                                .font(CueType.display(16, 650))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                                .padding(12)
                        }
                        .frame(height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// A genre's films and shows, mixed, loading more as you scroll (up to the
// 20 pages Cue gives).
@MainActor
struct GenrePage: View {
    @EnvironmentObject var cue: Cue
    let genre: Genre
    @State private var cards: [WatchCard] = []
    @State private var seen = Set<String>()
    @State private var page = 0
    @State private var done = false
    @State private var loading = false
    @State private var problem = ""
    @State private var sort = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(genre.name).font(CueType.display(30, 700))
                    Spacer()
                    Menu {
                        Picker("Sort", selection: $sort) {
                            Text("Popular").tag("")
                            Text("Newest").tag("newest")
                            Text("Top rated").tag("rating")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(sortName)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                        }
                        .font(CueType.body(14, 600))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Color.white.opacity(0.1), in: Capsule())
                    }
                    .foregroundStyle(Color.cueText)
                }
                .padding(.horizontal, 16)
                if !cards.isEmpty {
                    PosterGrid(cards: cards)
                }
                if !problem.isEmpty {
                    LoadProblem(message: problem) { problem = ""; Task { await more() } }
                } else if !done {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, cards.isEmpty ? 160 : 24)
                        .onAppear { Task { await more() } }
                        .id(cards.count)
                }
            }
            .padding(.vertical, 8)
            .tabBarRoom()
        }
        .background(
            AmbientBackdrop(tint: genre.colours[0].opacity(0.8))
        )
        .cuePage("")
        .onChange(of: sort) { _, _ in
            cards = []; seen = []; page = 0; done = false; problem = ""
            Task { await more() }
        }
    }

    private var sortName: String {
        switch sort {
        case "newest": return "Newest"
        case "rating": return "Top rated"
        default: return "Popular"
        }
    }

    // The next page of films and shows, mixed one by one.
    private func more() async {
        guard !loading, !done else { return }
        loading = true
        defer { loading = false }
        let next = page + 1
        let wanted = sort
        async let films = list("movie", genre.movie, next)
        async let shows = list("tv", genre.tv, next)
        do {
            let (f, s) = try await (films, shows)
            guard wanted == sort else { return }
            var added = 0
            for i in 0..<max(f.count, s.count) {
                for c in [i < f.count ? f[i] : nil, i < s.count ? s[i] : nil].compactMap({ $0 }) where seen.insert(c.id).inserted {
                    cards.append(c)
                    added += 1
                }
            }
            page = next
            if added == 0 || next >= 20 { done = true }
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func list(_ kind: String, _ id: Int?, _ page: Int) async throws -> [WatchCard] {
        guard let id else { return [] }
        let order = sort.isEmpty ? "" : "&sort=\(sort)"
        return try await cue.get("/api/watch/genre?kind=\(kind)&genre=\(id)&page=\(page)\(order)")
    }
}
