import SwiftUI

// Screenshots for CI (debug builds only): launched with "-shot home" (or
// title, browse, top10, coming, ask, upnext) and a server address, the app
// opens straight on that screen, so the Apple TV simulator can photograph
// it. See .github/workflows/appletv.yml and tools/appletv/fake_cue.py.

#if DEBUG
enum Shot {
    static var name: String? { UserDefaults.standard.string(forKey: "shot") }
}

@MainActor
struct ShotScreen: View {
    let name: String
    @StateObject private var nav = Nav()
    @EnvironmentObject private var cue: Cue

    var body: some View {
        if name == "home" {
            MainTabs()
                #if targetEnvironment(simulator)
                // Keep the synthetic notice up throughout the layout test,
                // including a slow player launch on a cold simulator.
                .onChange(of: cue.playing?.id) { _, id in
                    guard UserDefaults.standard.bool(forKey: "playerNotice") else { return }
                    cue.notice = id == nil ? nil : "Starting in a minute on Sports One · The championship game and the complete postgame show with interviews and highlights"
                }
                #endif
        } else {
            NavigationStack(path: $nav.path) {
                content
                    .navigationDestination(for: WatchCard.self) { c in
                        TitleView(kind: c.kind, tmdbId: c.tmdbId)
                    }
                    .navigationDestination(for: PersonRoute.self) { PersonView(person: $0) }
            }
            .environmentObject(nav)
        }
    }

    @ViewBuilder private var content: some View {
        switch name {
        case "title": TitleView(kind: "tv", tmdbId: 103)
        case "browse": CollectionsView()
        case "top10": TopTenView()
        case "coming": ComingSoonView()
        case "ask": AskView(first: AskView.ideas[0])
        case "upnext": UpNextShot()
        case "live": LiveView()
        case "sports": SportsView()
        case "person": PersonView(person: PersonRoute(id: 500, name: "Ana Reyes"))
        default: Text("No screen called \(name).")
        }
    }
}

// The Up Next card beside a stand-in for the smaller picture (the simulator
// has no episode to play).
@MainActor
struct UpNextShot: View {
    @EnvironmentObject var cue: Cue
    private let due = Date().addingTimeInterval(14)

    var body: some View {
        GeometryReader { g in
            let w = (g.size.width * 0.48).rounded()
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()
                LinearGradient(colors: [Color(red: 0.3, green: 0.2, blue: 0.4), Color(red: 0.05, green: 0.05, blue: 0.1)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Text("The credits roll here").foregroundStyle(.white.opacity(0.5)))
                    .frame(width: w, height: w * 9 / 16)
                    .offset(x: 80, y: (g.size.height - w * 9 / 16) / 2)
                UpNextCard(info: UpNextInfo(line: "S2:E5 · The Long Night",
                                            overview: "A storm closes the harbor, and the town has one night to decide what to do with the stranger.",
                                            still: cue.server + "/art/backdrop/4.png"),
                           accent: cue.accentColor, due: { due }, next: {}, credits: {})
                    .frame(width: g.size.width - w - 220, height: g.size.height)
                    .offset(x: w + 140)
            }
        }
        .ignoresSafeArea()
    }
}
#endif
