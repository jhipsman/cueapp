import SwiftUI

// Top 10 and Coming Soon, opened from the top of Browse, as on Fire TV and
// Google TV.

// Top 10 now: everything, films or shows, the posters in a row with their
// place in big numbers beside them, as the streaming apps draw it.
@MainActor
struct TopTenView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    @State private var kind = "all"
    @State private var page: TopPage?
    @State private var problem = ""

    private let kinds = [("all", "Everything"), ("movie", "Movies"), ("tv", "Shows")]

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                Text(page?.title ?? "Top 10").font(.title.bold())
                HStack(spacing: 24) {
                    ForEach(kinds, id: \.0) { k in
                        Button { kind = k.0 } label: {
                            Text(k.1).fontWeight(kind == k.0 ? .bold : .regular)
                        }
                        .tint(kind == k.0 ? cue.accentColor : nil)
                    }
                }
                if let page {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .bottom, spacing: 30) {
                            ForEach(Array(page.items.prefix(10).enumerated()), id: \.element.id) { i, c in
                                HStack(alignment: .bottom, spacing: -24) {
                                    Text("\(i + 1)")
                                        .font(.system(size: 220, weight: .black, design: .rounded))
                                        .foregroundStyle(.white.opacity(0.18))
                                        .fixedSize()
                                        .offset(y: 30)
                                    PosterCard(card: c) { openCard($0, cue: cue, nav: nav) }
                                }
                            }
                        }
                        .padding(.vertical, 40)
                    }
                    .scrollClipDisabled()
                } else {
                    Text(problem.isEmpty ? "Loading…" : problem).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 30)
        }
        .background(Color.cueBackground.ignoresSafeArea())
        .task(id: kind) {
            problem = ""
            do {
                let p = try await cue.top(kind)
                withAnimation(.easeInOut(duration: 0.25)) { page = p }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

// Coming Soon: films not out to stream yet, soonest first, each with the
// day it's out. Its page has Remind Me.
@MainActor
struct ComingSoonView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    @State private var items: [WatchCard]?
    @State private var problem = ""

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Coming Soon").font(.title.bold())
                Text("Films on their way to streaming. Open one to be told when it's out.").foregroundStyle(.secondary)
                if let items, items.isEmpty {
                    Text("Nothing announced right now.").foregroundStyle(.secondary).padding(.top, 40)
                } else if let items {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 44)], alignment: .leading, spacing: 50) {
                        ForEach(items) { c in
                            VStack(alignment: .leading, spacing: 6) {
                                PosterCard(card: c) { openCard($0, cue: cue, nav: nav) }
                                Text(ComingSoonView.when(c.outDate))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(cue.accentColor)
                            }
                        }
                    }
                    .padding(.top, 30)
                } else {
                    Text(problem.isEmpty ? "Loading…" : problem).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 30)
        }
        .background(Color.cueBackground.ignoresSafeArea())
        .task {
            do { items = try await cue.comingSoon() } catch { problem = error.localizedDescription }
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
            Image(systemName: icon).font(.title2)
            Spacer()
            Text(title).font(.title3.bold()).lineLimit(1)
            Text(blurb).font(.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
        }
        .padding(24)
        .frame(width: 420, height: 200, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
