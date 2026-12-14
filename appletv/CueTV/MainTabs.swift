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
                    // Open, the menu pushes the page over, so Right always
                    // has the page to go to.
                    .padding(.leading, menu != nil ? Rail.open : Rail.closed)
                    .prefersDefaultFocus(true, in: scope)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .focusSection()
                    // Back from a page goes to the menu (and Back there leaves Cue).
                    .onExitCommand { menu = page }
                    .environment(\.setBackdrop, { backdrop = $0 })
                    .environment(\.pageReady, { menuReady = true })
                // Open, the page dims behind the menu.
                Look.background.opacity(menu != nil ? 0.7 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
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
        // The page follows the highlight down the menu.
        .onChange(of: menu) { if let p = menu { page = p } }
        .fullScreenCover(item: $cue.playing) { r in
            VODPlayerScreen(request: r).environmentObject(cue)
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
        case .profile: ProfilePage()
        }
    }
}

// The profile: who's watching, switching, signing out, and Infuse.
@MainActor
struct ProfilePage: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            HStack(spacing: 40) {
                Circle()
                    .fill(cue.accentColor)
                    .frame(width: 160, height: 160)
                    .overlay(Text(String(cue.profileName.prefix(1)).uppercased())
                        .font(.system(size: 72, weight: .bold)).foregroundStyle(.black))
                VStack(alignment: .leading, spacing: 8) {
                    Text(cue.profileName).font(.system(size: 56, weight: .bold))
                    Text(cue.server).font(.system(size: 24)).foregroundStyle(Look.dim)
                }
            }
            HStack(spacing: 24) {
                Button("Switch Profile") { cue.switchProfile() }.buttonStyle(PillStyle(primary: true))
                Button("Sign Out") { Task { await cue.signOut() } }.buttonStyle(PillStyle())
            }
            if Infuse.installed {
                VStack(alignment: .leading, spacing: 14) {
                    Button {
                        cue.useInfuse.toggle()
                    } label: {
                        Label(cue.useInfuse ? "MKV files play in Infuse" : "MKV files play in Cue",
                              systemImage: cue.useInfuse ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(PillStyle())
                    Text("Infuse plays them straight from the link, with no converting on your Cue server, so they don't buffer and you can skip anywhere. Where you got to stays in Infuse.")
                        .font(.system(size: 22)).foregroundStyle(Look.dim).frame(width: 1100, alignment: .leading)
                }
                .padding(.top, 20)
            }
            Spacer()
        }
        .padding(.leading, Look.gutter)
        .padding(.top, 120)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
