import SwiftUI

// The app once signed in, laid out as on Fire TV / Google TV: the side menu
// on the left, the page beside it, the highlighted title's picture behind
// both, and titles opening full screen over everything. Whatever is playing
// goes full screen over that.
@MainActor
struct MainTabs: View {
    @EnvironmentObject var cue: Cue
    @StateObject private var nav = Nav()
    @State private var page: Page = .home
    @State private var backdrop: String?
    @FocusState private var menu: Page?
    // The menu waits until Home has something to highlight: otherwise, at
    // launch, the highlight lands on its first item and opens Search.
    @State private var menuReady = false
    @Namespace private var scope
    @Environment(\.resetFocus) private var resetFocus

    var body: some View {
        NavigationStack(path: $nav.path) {
            ZStack(alignment: .leading) {
                Backdrop(url: page == .home || page == .movies || page == .shows ? backdrop : nil)
                current
                    .id(page)
                    .transition(.opacity)
                    .prefersDefaultFocus(true, in: scope)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // The page's focus section is only the page itself, right
                    // of the menu. (It used to take the whole screen, menu
                    // included, so Right from the menu found nothing to its
                    // right and the highlight stayed in the menu.)
                    .focusSection()
                    // Open, the menu pushes the page over, so Right always
                    // has the page to go to.
                    .padding(.leading, menu != nil ? Rail.open : Rail.closed)
                    // Back from a page goes to the menu (and Back there leaves Cue).
                    .onExitCommand { menu = page }
                    .environment(\.setBackdrop, { backdrop = $0 })
                    .environment(\.pageReady, { menuReady = true })
                // Open, the page dims behind the menu.
                Look.background.opacity(menu != nil ? 0.7 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                // A pinned game's score (Sports), over every page.
                PinnedScoreView()
                SideMenu(page: $page, focus: $menu, open: menu != nil) {
                    // Picking a page goes into it.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        resetFocus(in: scope)
                    }
                }
                    .disabled(!menuReady)
            }
            .animation(.easeInOut(duration: menu != nil ? 0.26 : 0.18), value: menu != nil)
            .animation(.easeInOut(duration: 0.25), value: page)
            .ignoresSafeArea(edges: .horizontal)
            .focusScope(scope)
            .navigationDestination(for: WatchCard.self) { c in
                TitleView(kind: c.kind, tmdbId: c.tmdbId)
            }
            .navigationDestination(for: PersonRoute.self) { PersonView(person: $0) }
        }
        .environmentObject(nav)
        .task {
            // However Home gets on, the menu works after a few seconds.
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            menuReady = true
        }
        // Moving onto the menu from a page lands on that page's own item
        // (Fire TV's enter), not whichever is nearest, so Left never
        // changes the page by itself.
        .onChange(of: menu) { old, new in
            if old == nil, let p = new, p != page { menu = page }
        }
        // The page follows the highlight once it rests on an item: passing
        // over one doesn't build its page.
        .task(id: menu) {
            guard let p = menu, p != page else { return }
            try? await Task.sleep(for: .milliseconds(240))
            if !Task.isCancelled, menu == p { page = p }
        }
        .fullScreenCover(item: $cue.playing) { r in
            VODPlayerScreen(request: r).environmentObject(cue)
        }
        // A live TV reminder switching to its channel (LiveReminders.swift).
        .background {
            Color.clear.fullScreenCover(item: $cue.livePlaying) { ch in
                PlayerScreen(channel: ch).environmentObject(cue)
            }
        }
    }

    @ViewBuilder private var current: some View {
        switch page {
        case .search: SearchView()
        case .home: HomeView(only: nil)
        case .movies: HomeView(only: "movie")
        case .shows: HomeView(only: "tv")
        case .live: LiveView()
        case .sports: SportsView()
        case .browse: CollectionsView()
        case .profile: SettingsView()
        }
    }
}
