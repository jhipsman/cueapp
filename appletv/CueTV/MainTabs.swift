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
    // Give the first Home control priority at launch. Once the rail is
    // available, only an explicit Select or Right can request entry.
    @State private var menuReady = false
    @State private var ready: Page?
    @State private var pendingEntry: Page?
    @State private var entry: UUID?
    @Namespace private var scope
    @Environment(\.resetFocus) private var resetFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        NavigationStack(path: $nav.path) {
            ZStack(alignment: .leading) {
                Backdrop(url: page == .home || page == .movies || page == .shows ? backdrop : nil)
                current
                    .id(page)
                    // Never composite the outgoing page's text over the next one.
                    .transition(.identity)
                    .prefersDefaultFocus(true, in: scope)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // Keep the two focus sections adjacent. Right must not
                    // land in the old page while a different item is lit.
                    .clipped()
                    .focusSection()
                    .padding(.leading, menu != nil ? Rail.open : Rail.closed)
                    .disabled(menu != nil && menu != page)
                    // Back from a page goes to the menu (and Back there leaves Cue).
                    .onExitCommand { menuReady = true; menu = page }
                    .environment(\.setBackdrop, { [owner = page] url in
                        if owner == page { backdrop = url }
                    })
                    .environment(\.pageReady, { [owner = page] in
                        if owner == page { ready = owner }
                    })
                    .environment(\.pageEntry, entry)
                // Open, the page dims behind the menu.
                Look.background.opacity(menu != nil ? 0.35 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                // A pinned game's score (Sports), over every page.
                PinnedScoreView()
                SideMenu(page: Binding(get: { page }, set: show), focus: $menu, open: menu != nil) {
                    if ready == page { enterPage() }
                    else { pendingEntry = page }
                }
                .disabled(!menuReady)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: menu != nil ? 0.26 : 0.18), value: menu != nil)
            .animation(nil, value: page)
            .ignoresSafeArea(edges: .horizontal)
            .focusScope(scope)
            .navigationDestination(for: WatchCard.self) { c in
                TitleView(kind: c.kind, tmdbId: c.tmdbId)
            }
            .navigationDestination(for: PersonRoute.self) { PersonView(person: $0) }
        }
        .environmentObject(nav)
        .onChange(of: page, initial: true) { _, next in CueTrace.page(next) }
        .onChange(of: nav.path.count) { old, new in CueTrace.note(new > old ? .push : .back) }
        #if DEBUG
        .task(id: pendingEntry) {
            guard CueTrace.enabled else { return }
            guard pendingEntry != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if pendingEntry == menu, pendingEntry != nil { CueTrace.note(.blocked) }
        }

        .task(id: entry) {
            guard CueTrace.enabled, entry != nil, menu == page else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if menu == page, nav.path.isEmpty { CueTrace.note(.blocked) }
        }
        #endif
        // resetFocus can run before the new page is enabled. Retry once
        // after layout, but never take focus from a different selection.
        .task(id: entry) {
            guard entry != nil, menu == page else { return }
            do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
            guard !Task.isCancelled, menu == page, ready == page, enabled,
                  nav.path.isEmpty, cue.playing == nil, cue.livePlaying == nil else { return }
            resetFocus(in: scope)
        }
        .task(id: menuReady) {
            // A stalled Home must never lock the viewer out of the menu.
            guard !menuReady else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            menuReady = true
        }
        .onChange(of: ready) { _, target in
            guard target == page else { return }
            let launch = !menuReady && menu == nil
            menuReady = true
            if launch || (pendingEntry == page && menu == page) { enterPage() }
        }
        .onChange(of: menu) { _, target in
            CueTrace.note(target == nil ? .content : .rail)
            if target != nil { entry = nil }
            if pendingEntry != target { pendingEntry = nil }
        }
        // Only preview a page if the highlight settles. Explicit choices
        // call show immediately and never wait for this task.
        .task(id: menu) {
            guard let target = menu, target != page else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled, menu == target, nav.path.isEmpty, enabled else { return }
            show(target)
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

    private func show(_ next: Page) {
        guard page != next else { return }
        pendingEntry = nil
        entry = nil
        ready = nil
        backdrop = nil
        page = next
    }

    private func enterPage() {
        pendingEntry = nil
        guard enabled, nav.path.isEmpty, cue.playing == nil, cue.livePlaying == nil else { return }
        CueTrace.note(.enter)
        entry = UUID()
        resetFocus(in: scope)
    }

    @ViewBuilder private var current: some View {
        switch page {
        case .search: SearchView().onAppear { ready = .search }
        case .home: HomeView(only: nil)
        case .movies: HomeView(only: "movie")
        case .shows: HomeView(only: "tv")
        case .live: LiveView()
        case .sports: SportsView()
        case .browse: CollectionsView()
        case .profile: SettingsView().onAppear { ready = .profile }
        }
    }
}
