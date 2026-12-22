import SwiftUI

// Home: the featured title big across the top, then Cue's rows (Continue
// Watching, My List, New Episodes, picks for you...) scrolling sideways.
// It shares HomeCatalog with the Apple TV app, so rows arrive as Cue sends
// them and Home only reloads when something changed.

@MainActor
struct HomeTab: View {
    @EnvironmentObject var cue: Cue
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            HomeFeed(catalog: cue.catalog)
                .cueDestinations()
        }
        .onAppear {
            // The CI screenshots open a title's page (launched with -shot title).
            if UserDefaults.standard.string(forKey: "shot") == "title", path.isEmpty {
                path.append(TitleRoute(kind: "movie", id: 100, title: "Night Harbor"))
            }
        }
    }
}

@MainActor
private struct HomeFeed: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var catalog: HomeCatalog
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let rows = catalog.home?.visibleRows(only: nil) ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if let home = catalog.home, let hero = home.featured(only: nil, in: rows) {
                    HeroBanner(card: hero)
                }
                if rows.isEmpty {
                    if let problem = catalog.problem {
                        LoadProblem(message: problem) { catalog.refresh(cue, retry: true) }
                            .padding(.top, 120)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 200)
                    }
                }
                ForEach(rows) { row in
                    Shelf(row: row)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background(CueBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            cue.homeChanges += 1
            catalog.refresh(cue)
        }
        .onAppear { catalog.refresh(cue) }
        .onChange(of: cue.homeChanges) { _, _ in catalog.refresh(cue) }
        .onChange(of: phase) { _, now in
            if now == .active { catalog.refresh(cue) } else if now == .background { catalog.pause() }
        }
    }
}

// The featured title: its picture, its logo (or name), and Play / Info.
@MainActor
struct HeroBanner: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { g in
                Art(source: card.backdropUrl, edge: max(g.size.width, g.size.height), card: false)
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
            }
            LinearGradient(colors: [.clear, Color.cueBackground.opacity(0.6), Color.cueBackground],
                           startPoint: .init(x: 0.5, y: 0.35), endPoint: .bottom)
            VStack(spacing: 14) {
                if let logo = card.logoUrl, !logo.isEmpty {
                    Art(source: logo, edge: 280, card: false, fit: true)
                        .frame(maxWidth: 260, maxHeight: 90)
                } else {
                    Text(card.title)
                        .font(.system(size: 32, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                if let overview = card.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(Color.cueWhite.opacity(0.8))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                HStack(spacing: 12) {
                    Button { cue.play(card) } label: {
                        Label(card.resumes ? "Resume" : "Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PhonePill(primary: true))
                    NavigationLink(value: TitleRoute(card)) {
                        Label("Info", systemImage: "info.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PhonePill())
                }
                .padding(.horizontal, 24)
            }
            .padding(.bottom, 8)
        }
        .frame(height: 520)
    }
}

// One row of Home or Search, scrolling sideways. Continue Watching and New
// Episodes show wide pictures that start playing; other rows show posters
// that open the title.
@MainActor
struct Shelf: View {
    @EnvironmentObject var cue: Cue
    let row: WatchRow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.title)
                .font(.title3.bold())
                .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(row.items) { card in
                        if row.wide {
                            WideCard(card: card, row: row.key)
                        } else {
                            CardLink(card: card) {
                                Poster(card: card)
                            }
                            .buttonStyle(PressStyle())
                            .contextMenu { CardMenu(card: card, row: row.key) }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

// Continue Watching: the picture with how far you got, playing on a tap.
@MainActor
struct WideCard: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard
    let row: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { cue.play(card) } label: {
                ZStack(alignment: .bottomLeading) {
                    Color.cuePanel
                    Art(source: card.backdropUrl ?? card.posterUrl, edge: 260)
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(10)
                    if let p = card.progress, p > 0 {
                        ProgressLine(fraction: p, accent: cue.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                    }
                }
                .frame(width: 232, height: 130)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(PressStyle())
            .contextMenu { CardMenu(card: card, row: row) }
            NavigationLink(value: TitleRoute(card)) {
                HStack(spacing: 4) {
                    Text(card.title).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Color.cueDim)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.cueWhite)
            }
            if !card.episodeLine.isEmpty {
                Text(card.episodeLine)
                    .font(.caption)
                    .foregroundStyle(Color.cueDim)
                    .lineLimit(1)
            }
        }
        .frame(width: 232, alignment: .leading)
    }
}

// Press and hold a card: play, and taking it off Continue Watching
// or Home.
@MainActor
struct CardMenu: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard
    let row: String

    var body: some View {
        if card.kind == "person" {
            EmptyView()
        } else {
            actions
        }
    }

    @ViewBuilder
    private var actions: some View {
        if card.soon != true {
            Button { cue.play(card) } label: { Label(card.resumes ? "Resume" : "Play", systemImage: "play.fill") }
        }
        if row == "continue" || row == "new-episodes" {
            Button(role: .destructive) {
                Task { try? await cue.hideFromContinue(card.kind, card.tmdbId) }
            } label: { Label("Remove from Continue Watching", systemImage: "xmark.circle") }
        } else if row != "my-list" {
            Button {
                Task {
                    try? await cue.setThumb(card.kind, card.tmdbId, "down")
                    cue.say("Got it. You’ll see less like this.")
                }
            } label: { Label("Not for Me", systemImage: "hand.thumbsdown") }
        }
    }
}
