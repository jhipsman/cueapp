import SwiftUI

// Top 10 and Coming Soon, opened from the top of Browse, as on Fire TV and
// Google TV.

// Top 10 now: everything, films or shows, the posters in a row with their
// place in big numbers beside them, as the streaming apps draw it.
@MainActor
struct TopTenView: View {
    @EnvironmentObject var cue: Cue
    @State private var kind = "all"
    @State private var page: TopPage?
    @State private var problem = ""
    @State private var retry = 0

    private let kinds = [("all", "Everything"), ("movie", "Movies"), ("tv", "Shows")]

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                Text(page?.title ?? "Top 10").font(.system(size: 56, weight: .bold))
                    .accessibilityIdentifier("top.heading")
                HStack(spacing: 8) {
                    ForEach(kinds, id: \.0) { k in
                        Button(k.1) {
                            guard kind != k.0 else { return }
                            page = nil
                            problem = ""
                            kind = k.0
                        }
                        .buttonStyle(ChoiceStyle(selected: kind == k.0, accent: cue.accentColor))
                    }
                }
                if let page, page.items.isEmpty {
                    Text("No rankings available yet.").foregroundStyle(Look.dim)
                } else if let page {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .bottom, spacing: 30) {
                            ForEach(Array(page.items.prefix(10).enumerated()), id: \.element.id) { i, c in
                                HStack(alignment: .bottom, spacing: -24) {
                                    Text("\(i + 1)")
                                        .font(.system(size: 220, weight: .black, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.18))
                                        .fixedSize()
                                        .offset(y: 30)
                                    PosterCard(card: c)
                                }
                            }
                        }
                        .padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                } else {
                    CatalogStatus(problem: problem) { retry += 1 }
                }
            }
            .padding(.horizontal, Look.gutter)
            .padding(.vertical, 30)
        }
        .background(Color.cueBackground.ignoresSafeArea())
        .task(id: "\(kind)-\(retry)") {
            guard page == nil else { return }
            let selected = kind
            problem = ""
            do {
                let p = try await cue.top(selected)
                guard !Task.isCancelled, selected == kind else { return }
                page = p
            } catch {
                if !Task.isCancelled, selected == kind { problem = error.localizedDescription }
            }
        }
    }
}

// Coming Soon: films not out to stream yet, soonest first, each with the
// day it's out. Its page has Remind Me.
@MainActor
struct ComingSoonView: View {
    @EnvironmentObject var cue: Cue
    @State private var items: [WatchCard]?
    @State private var problem = ""
    @State private var retry = 0

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Coming Soon").font(.system(size: 56, weight: .bold))
                Text("Films on their way to streaming. Open one to be told when it's out.").foregroundStyle(.secondary)
                if let items, items.isEmpty {
                    Text("Nothing announced right now.").foregroundStyle(.secondary).padding(.top, 40)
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
        .background(Color.cueBackground.ignoresSafeArea())
        .task(id: retry) {
            guard items == nil else { return }
            problem = ""
            do { items = try await cue.comingSoon() }
            catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    // "2026-03-04" as "March 4"; "Date to come" when not known.
    static func when(_ day: String?) -> String {
        guard let day, !day.isEmpty else { return "Date to come" }
        let read = DateFormatter()
        read.dateFormat = "yyyy-MM-dd"
        read.locale = Locale(identifier: "en_US_POSIX")
        guard let d = read.date(from: day) else { return day }
        let say = DateFormatter()
        say.setLocalizedDateFormatFromTemplate("MMMMd")
        return say.string(from: d)
    }
}

// The two tiles at the top of Browse.
@MainActor
struct DiscoverTile: View {
    let title: String
    let blurb: String
    let icon: String
    let colors: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 40, weight: .semibold))
            Spacer(minLength: 10)
            Text(title).font(.system(size: 38, weight: .bold)).lineLimit(1)
            Text(blurb).font(.system(size: 23)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
        }
        .padding(26)
        .frame(width: 448, height: 212, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

// An actor's (or director's) page: their photo, what they're known for and
// their story, then everything they've been in, most popular first. Opened
// from the cast on a title's page.
struct PersonRoute: Hashable {
    let id: Int
    let name: String
}

struct PersonPage: Decodable {
    let id: Int
    let name: String
    let photo: String?
    let biography: String?
    let born: String?
    let died: String?
    let birthplace: String?
    let knownFor: String?
    let credits: [WatchCard]?
}

@MainActor
struct PersonView: View {
    @EnvironmentObject var cue: Cue
    let person: PersonRoute
    @State private var page: PersonPage?
    @State private var problem = ""
    @State private var retry = 0

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 40) {
                HStack(alignment: .top, spacing: 48) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Look.corner, style: .continuous).fill(Color(white: 0.27))
                        Text(String(person.name.prefix(1))).font(.system(size: 96, weight: .light)).foregroundStyle(.white.opacity(0.6))
                        if let u = page?.photo, !u.isEmpty { Artwork(url: u, quiet: true) }
                    }
                    .frame(width: 280, height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: Look.corner, style: .continuous))
                    VStack(alignment: .leading, spacing: 16) {
                        Text(page?.name ?? person.name).font(.system(size: 64, weight: .bold))
                            .accessibilityIdentifier("person.heading")
                        Text(facts).font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        if let b = page?.biography, !b.isEmpty {
                            Text(b).font(.system(size: 22)).foregroundStyle(.white.opacity(0.85))
                                .lineLimit(6).lineSpacing(6)
                                .frame(maxWidth: 1100, alignment: .leading)
                        }
                    }
                    .padding(.top, 40)
                }
                .padding(.leading, Look.gutter)
                .padding(.top, 40)
                if let credits = page?.credits, !credits.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Known For").font(.system(size: 28, weight: .semibold)).padding(.leading, Look.gutter + 4)
                        PosterGrid(items: credits)
                    }
                } else if page == nil {
                    CatalogStatus(problem: problem) { retry += 1 }.padding(.leading, Look.gutter)
                }
            }
            .padding(.bottom, 80)
        }
        .background(Look.background.ignoresSafeArea())
        .task(id: retry) {
            guard page == nil else { return }
            problem = ""
            do { page = try await cue.get("/api/watch/person/\(person.id)") }
            catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    // "Acting · Born 1974 in London"
    private var facts: String {
        var parts: [String] = []
        if let k = page?.knownFor, !k.isEmpty { parts.append(k) }
        if let b = page?.born, !b.isEmpty {
            parts.append("Born " + b.prefix(4) + (page?.birthplace.map { $0.isEmpty ? "" : " in \($0)" } ?? ""))
        }
        if let d = page?.died, !d.isEmpty { parts.append("Died " + d.prefix(4)) }
        return parts.joined(separator: "  ·  ")
    }
}
