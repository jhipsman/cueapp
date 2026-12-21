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
                        HStack(alignment: .bottom, spacing: 30) {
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
    @State private var inCue: Set<String>? // nil while Cue checks
    @State private var onlyInCue = false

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
    let roles: [WatchCard]?   // everything, newest first (episodeTitle: their part)
    let awards: PersonAwards?
}

// What they won and were nominated for ("Won 2 Oscars · 14 wins · 40 nominations").
struct PersonAwards: Decodable {
    let summary: String?
    let wins: [PersonAward]
    let nominations: [PersonAward]
}

struct PersonAward: Decodable, Hashable {
    let name: String
    let year: Int?
    let work: String?
    let won: Bool
}

private struct InCueKeys: Decodable { let keys: [String] }

@MainActor
struct PersonView: View {
    @EnvironmentObject var cue: Cue
    let person: PersonRoute
    @State private var page: PersonPage?
    @State private var problem = ""
    @State private var retry = 0
    @State private var inCue: Set<String>? // nil while Cue checks
    @State private var onlyInCue = false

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
                        if let a = page?.awards?.summary, !a.isEmpty {
                            Label(a, systemImage: "trophy.fill").font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.09))
                        }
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
                if let page {
                    filter(page)
                    if !onlyInCue, let a = page.awards, !(a.wins.isEmpty && a.nominations.isEmpty) {
                        awardsRow(Array((a.wins + a.nominations).prefix(40)))
                    }
                    if !onlyInCue, let credits = page.credits, !credits.isEmpty {
                        CardRow(title: "Known For", items: Array(credits.prefix(18)))
                    }
                    // Every role, newest first, a row a year (what's coming on top).
                    let roles = shownRoles(page)
                    if roles.isEmpty {
                        Text(onlyInCue ? "None of their films or shows are in Cue yet." : "No roles listed.")
                            .foregroundStyle(Look.dim).padding(.leading, Look.gutter + 4)
                    }
                    ForEach(byYear(roles), id: \.0) { year, list in
                        CardRow(title: year, items: list)
                    }
                } else {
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
            let keys: InCueKeys? = try? await cue.get("/api/watch/person/\(person.id)/in-cue")
            if !Task.isCancelled { inCue = Set(keys?.keys ?? []) }
        }
    }

    private func key(_ c: WatchCard) -> String { "\(c.kind)-\(c.tmdbId)" }

    private func shownRoles(_ page: PersonPage) -> [WatchCard] {
        let all = page.roles ?? []
        guard onlyInCue, let set = inCue else { return all }
        return all.filter { set.contains(key($0)) }
    }

    // [("Coming", ...), ("2024", ...), ...] in the order the roles came.
    private func byYear(_ roles: [WatchCard]) -> [(String, [WatchCard])] {
        var out: [(String, [WatchCard])] = []
        for c in roles {
            let y = c.soon == true ? "Coming" : c.year.map(String.init) ?? "Coming"
            if let i = out.firstIndex(where: { $0.0 == y }) { out[i].1.append(c) } else { out.append((y, [c])) }
        }
        return out
    }

    // Every role, or only what's in Cue already (in the library or on your services).
    private func filter(_ page: PersonPage) -> some View {
        let n = inCue.map { set in (page.roles ?? []).filter { set.contains(key($0)) }.count }
        return HStack(spacing: 8) {
            Button("Every Role") { onlyInCue = false }
                .buttonStyle(ChoiceStyle(selected: !onlyInCue, accent: cue.accentColor))
            Button(n.map { "In Cue · \($0)" } ?? "In Cue · checking…") { if n != nil { onlyInCue = true } }
                .buttonStyle(ChoiceStyle(selected: onlyInCue, accent: cue.accentColor))
                .accessibilityIdentifier("person.inCue")
        }
        .padding(.leading, Look.gutter - 8)
        .focusSection()
    }

    private func awardsRow(_ awards: [PersonAward]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Awards").font(.system(size: 28, weight: .semibold)).padding(.leading, Look.gutter + 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 32) {
                    ForEach(awards, id: \.self) { a in
                        Button {} label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text((a.won ? "WON" : "NOMINATED") + (a.year.map { " · \($0)" } ?? ""))
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(a.won ? Color(red: 0.96, green: 0.77, blue: 0.09) : Look.dim)
                                Text(a.name).font(.system(size: 22, weight: .semibold)).lineLimit(2)
                                if let w = a.work, !w.isEmpty { Text(w).font(.system(size: 20)).foregroundStyle(Look.dim).lineLimit(1) }
                            }
                            .frame(width: 420, height: 150, alignment: .topLeading)
                            .padding(24)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, Look.gutter)
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            .focusSection()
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
