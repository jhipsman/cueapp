import SwiftUI

// Notifications, behind the account button: new episodes of your shows,
// titles you asked to be told about that are out, and what's coming in the
// next two weeks. The button wears a count of the ones you haven't seen.

// Which notices each profile has seen, kept on this iPhone.
@MainActor
final class Notices: ObservableObject {
    static let rows = ["out-now", "new-episodes"]
    private static let key = "seenNotices"

    @Published private var seen = UserDefaults.standard.dictionary(forKey: Notices.key) as? [String: [String]] ?? [:]

    static func groups(_ home: WatchHome?) -> [WatchRow] {
        let all = home?.visibleRows(only: nil) ?? []
        return rows.compactMap { key in all.first { $0.key == key } }
    }

    func waiting(_ home: WatchHome?, profile: Int) -> Int {
        let old = Set(seen["\(profile)"] ?? [])
        return Set(Self.ids(home)).subtracting(old).count
    }

    // Only what's still listed is remembered, so the list can't grow. While
    // Home is still arriving, a row may be missing, so nothing is dropped yet.
    func see(_ home: WatchHome?, profile: Int) {
        guard let home else { return }
        let old = seen["\(profile)"] ?? []
        var now = Set(Self.ids(home))
        if home.partial == true { now.formUnion(old) }
        guard now != Set(old) else { return }
        seen["\(profile)"] = now.sorted()
        UserDefaults.standard.set(seen, forKey: Self.key)
    }

    private static func ids(_ home: WatchHome?) -> [String] {
        groups(home).flatMap { row in row.items.map { "\(row.key)-\($0.id)" } }
    }
}

// The count on the account button and in its menu.
@MainActor
struct NoticeCount: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var notices: Notices
    @ObservedObject var catalog: HomeCatalog

    var body: some View {
        let n = notices.waiting(catalog.home, profile: cue.profileId)
        if n > 0 {
            Text(n > 99 ? "99+" : "\(n)")
                .font(CueType.body(11.2, 800))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Color(rgb: 0xE5484D), in: Capsule())
                .accessibilityLabel(n == 1 ? "1 new notification" : "\(n) new notifications")
        }
    }
}

@MainActor
struct NoticesPage: View {
    @EnvironmentObject var cue: Cue

    var body: some View { NoticesBody(catalog: cue.catalog) }
}

@MainActor
private struct NoticesBody: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var notices: Notices
    @ObservedObject var catalog: HomeCatalog
    @State private var week: [WeekEpisode]?

    var body: some View {
        let groups = Notices.groups(catalog.home)
        CuePage(back: "Back") {
            PageTitle(text: "Notifications").padding(.horizontal, 16).padding(.bottom, 20)
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(groups) { row in
                    group(row.key == "out-now" ? "Out now" : "New episodes") {
                        ForEach(row.items) { WideRow(card: $0, line: line($0)) }
                    }
                }
                if let week, !week.isEmpty {
                    group("Coming in the next two weeks") {
                        ForEach(week) { e in
                            WideRow(card: e.card, line: coming(e))
                        }
                    }
                }
                if groups.isEmpty, week?.isEmpty == true, catalog.home != nil, catalog.home?.partial != true {
                    DimText("Nothing new right now. New episodes of your shows and titles you asked to be told about show up here.")
                } else if catalog.home == nil, let problem = catalog.problem {
                    LoadProblem(message: problem) { catalog.refresh(cue, retry: true) }
                } else if groups.isEmpty, week?.isEmpty != false {
                    Skeleton().frame(height: 79)
                }
            }
            .padding(.horizontal, 16)
        }
        .onAppear {
            catalog.refresh(cue)
            notices.see(catalog.home, profile: cue.profileId)
        }
        .onChange(of: Notices.groups(catalog.home)) { _, _ in notices.see(catalog.home, profile: cue.profileId) }
        .task { week = (try? await cue.get("/api/watch/this-week")) ?? [] }
    }

    private func line(_ card: WatchCard) -> String {
        card.episode != nil ? card.episodeLine : card.kind == "tv" ? "Series" : "Movie"
    }

    // "Tomorrow · S2:E7", or "December 24th · S2:E7" further out.
    private func coming(_ e: WeekEpisode) -> String {
        let day = CueDates.heading(e.airDate)
        let when = day == "Today" || day == "Tomorrow" ? day : CueDates.short(e.airDate) ?? day
        guard let s = e.card.season, let n = e.card.episode else { return when }
        return "\(when) · S\(s):E\(n)"
    }

    private func group<Rows: View>(_ title: String, @ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: title)
            rows()
        }
    }
}

// A title with its picture beside it, which opens its page.
@MainActor
struct WideRow: View {
    let card: WatchCard
    let line: String

    var body: some View {
        NavigationLink(value: PhoneRoute(card)) {
            HStack(spacing: 12) {
                ZStack {
                    Color.cuePanel
                    Art(source: card.backdropUrl ?? card.posterUrl, edge: 120)
                }
                .frame(width: 112, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title).font(CueType.body(16, 700)).foregroundStyle(Color.cueText)
                    Text(line).font(CueType.body(13.3)).foregroundStyle(Color.white.opacity(0.6))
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
