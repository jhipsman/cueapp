import SwiftUI

// Search like Netflix: before typing, picks for you and coloured genre
// tiles; while typing, Cue's results rows (top hits, then More Like This).

@MainActor
struct SearchTab: View {
    @EnvironmentObject var cue: Cue
    @State private var text = ""
    @State private var answer: SearchAnswer?
    @State private var suggested: SearchAnswer?
    @State private var searching = false
    @State private var problem = ""
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    let q = text.trimmingCharacters(in: .whitespaces)
                    if q.isEmpty {
                        if let s = suggested {
                            ForEach(s.sections) { Shelf(row: $0) }
                        }
                        GenreTiles()
                    } else if let a = answer {
                        if let dym = a.didYouMean, !dym.isEmpty {
                            Button { text = dym } label: {
                                Text("Did you mean ") + Text(dym).bold().foregroundColor(cue.accentColor) + Text("?")
                            }
                            .font(.subheadline)
                            .foregroundStyle(Color.cueDim)
                            .padding(.horizontal, 16)
                        }
                        if a.sections.allSatisfy({ $0.items.isEmpty }) {
                            Text("Nothing found for “\(q)”.")
                                .foregroundStyle(Color.cueDim)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        }
                        ForEach(a.sections.filter { !$0.items.isEmpty }) { row in
                            if row.key == "titles" {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(row.title).font(.title3.bold()).padding(.horizontal, 16)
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
            }
            .scrollDismissesKeyboard(.immediately)
            .background(CueBackdrop())
            .navigationTitle("Search")
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Films, shows, people")
            .autocorrectionDisabled()
            .task { await loadSuggestions() }
            .task(id: "\(attempt)|\(text)") { await search() }
            .cueDestinations()
        }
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

    static let all: [Genre] = [
        .init(name: "Action", movie: 28, tv: 10759, from: 0xFF512F, to: 0xDD2476),
        .init(name: "Comedy", movie: 35, tv: 35, from: 0xF7B733, to: 0xFC4A1A),
        .init(name: "Drama", movie: 18, tv: 18, from: 0x614385, to: 0x516395),
        .init(name: "Sci-Fi", movie: 878, tv: 10765, from: 0x00C6FF, to: 0x0072FF),
        .init(name: "Documentary", movie: 99, tv: 99, from: 0x11998E, to: 0x38EF7D),
        .init(name: "Family", movie: 10751, tv: 10751, from: 0x56AB2F, to: 0xA8E063),
        .init(name: "Animation", movie: 16, tv: 16, from: 0xEE9CA7, to: 0xC471ED),
        .init(name: "Crime", movie: 80, tv: 80, from: 0x434343, to: 0x8E0E00),
        .init(name: "Mystery", movie: 9648, tv: 9648, from: 0x141E30, to: 0x4B6CB7),
        .init(name: "Thriller", movie: 53, tv: nil, from: 0x232526, to: 0xB31217),
        .init(name: "Romance", movie: 10749, tv: nil, from: 0xFF758C, to: 0xFF7EB3),
        .init(name: "Reality", movie: nil, tv: 10764, from: 0xF857A6, to: 0xFF5858),
        .init(name: "Kids", movie: 10751, tv: 10762, from: 0x36D1DC, to: 0x5B86E5),
        .init(name: "Fantasy", movie: 14, tv: 10765, from: 0x8E2DE2, to: 0x4A00E0),
        .init(name: "History & War", movie: 10752, tv: 10768, from: 0x7F5A3C, to: 0xC0874F),
        .init(name: "Western", movie: 37, tv: 37, from: 0xC79081, to: 0xDFA579),
    ]

    var colours: [Color] { [Self.colour(from), Self.colour(to)] }

    private static func colour(_ hex: UInt32) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}

@MainActor
private struct GenreTiles: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browse by genre").font(.title3.bold()).padding(.horizontal, 16)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Genre.all, id: \.self) { g in
                    NavigationLink {
                        GenrePage(genre: g)
                    } label: {
                        Text(g.name)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .bottomLeading)
                            .padding(12)
                            .background(LinearGradient(colors: g.colours, startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// A genre's films and shows, mixed.
@MainActor
struct GenrePage: View {
    @EnvironmentObject var cue: Cue
    let genre: Genre
    @State private var cards: [WatchCard]?
    @State private var problem = ""

    var body: some View {
        ScrollView {
            if let cards {
                PosterGrid(cards: cards).padding(.vertical, 12)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }.padding(.top, 120)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 200)
            }
        }
        .background(CueBackdrop())
        .navigationTitle(genre.name)
        .task { if cards == nil { await load() } }
    }

    private func load() async {
        problem = ""
        async let films = list("movie", genre.movie)
        async let shows = list("tv", genre.tv)
        do {
            let (f, s) = try await (films, shows)
            var mixed: [WatchCard] = []
            var seen = Set<String>()
            for i in 0..<max(f.count, s.count) {
                for c in [i < f.count ? f[i] : nil, i < s.count ? s[i] : nil].compactMap({ $0 }) where seen.insert(c.id).inserted {
                    mixed.append(c)
                }
            }
            cards = mixed
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func list(_ kind: String, _ id: Int?) async throws -> [WatchCard] {
        guard let id else { return [] }
        return try await cue.genre(kind, id)
    }
}
