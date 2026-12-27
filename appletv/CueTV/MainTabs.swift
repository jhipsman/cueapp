import SwiftUI

// The app once signed in, laid out as on Fire TV / Google TV: the side menu
// on the left, the page beside it, the highlighted title's picture behind
// both, and titles opening full screen over everything. Whatever is playing
// goes full screen over that.
@MainActor
struct MainTabs: View {
    @EnvironmentObject var cue: Cue
    @StateObject private var nav = Nav()
    @State private var pages = PageNavigation()
    // Hovering over a different menu item replaces the page view. Keep
    // just the row and card IDs outside that view for this signed-in visit.
    @State private var homeHistory = ShelfHistory()
    @State private var moviesHistory = ShelfHistory()
    @State private var showsHistory = ShelfHistory()
    // Only the picture watches this, so a settled highlight on Home
    // redraws the backdrop, not the menu and every shelf on the page.
    @StateObject private var backdrop = BackdropModel()
    @FocusState private var menu: Page?
    @Namespace private var scope
    @Environment(\.resetFocus) private var resetFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    private var page: Page { pages.page }
    private var active: Bool {
        enabled && nav.path.isEmpty && cue.playing == nil && cue.livePlaying == nil
    }

    var body: some View {
        NavigationStack(path: $nav.path) {
            ZStack(alignment: .leading) {
                PageBackdrop(model: backdrop, shown: page == .home || page == .movies || page == .shows)
                pageView
                // Open, the page dims behind the menu.
                Look.background.opacity(menu != nil ? 0.35 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                // A pinned game's score (Sports), over every page.
                PinnedScoreView()
                sideMenu
                #if DEBUG
                // Why the menu answers the remote or not, for the remote
                // tests' failure messages. Never focusable, nearly invisible.
                Text("phase \(pages.debugPhase), menu \(menu.map { $0.name } ?? "none"), page \(page.name), enabled \(enabled), active \(active)")
                    .font(.system(size: 2))
                    .opacity(0.02)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("debug.menu")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                #endif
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
        .task(id: pages.pending) {
            guard CueTrace.enabled, let target = pages.pending else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if pages.pending == target, menu == target { CueTrace.note(.blocked) }
        }

        .task(id: pages.entry) {
            guard CueTrace.enabled, pages.entry != nil, menu == page else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if menu == page, nav.path.isEmpty { CueTrace.note(.blocked) }
        }
        #endif
        .task(id: pages.entry) { await finishEntry() }
        .task(id: pages.menuReady) {
            // A stalled Home must never lock the viewer out of the menu.
            guard !pages.menuReady else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            pages.enableMenu()
        }
        .onChange(of: menu) { _, target in
            CueTrace.note(target == nil ? .content : .rail)
            pages.moved(to: target)
        }
        // Only preview a page if the highlight settles. Explicit choices
        // call show immediately and never wait for this task.
        .task(id: menu) {
            guard let target = menu, target != page else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled, menu == target, active else { return }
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

    private var pageView: some View {
        let preview = !pages.allowsContent(while: menu)
        return current
            .id(pages.visit)
            // Never composite the outgoing page's text over the next one.
            .transition(.identity)
            .prefersDefaultFocus(!preview, in: scope)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Slide a fixed-size page aside. Reflowing every shelf
            // while the focus engine is moving can change its target.
            .clipped()
            // Keep the menu gutter outside the focus section so Right
            // can reach the page even when no control lines up with the item.
            .focusSection()
            .padding(.leading, Rail.closed)
            .offset(x: preview ? Rail.open - Rail.closed : 0)
            .disabled(preview)
            .accessibilityHidden(preview)
            // Back from a page goes to the menu (and Back there leaves Cue).
            .onExitCommand {
                pages.enableMenu()
                menu = page
            }
            .environment(\.setBackdrop, { [owner = pages.visit, backdrop] url in
                if owner == pages.visit, backdrop.url != url { backdrop.url = url }
            })
            .environment(\.pageReady, { [owner = pages.visit] in
                pages.appeared(owner, highlight: menu, active: active)
            })
            .environment(\.pageEntry, pages.entry)
    }

    private var sideMenu: some View {
        SideMenu(page: page, focus: $menu, open: menu != nil, pending: pages.pending) { target in
            guard active else { return }
            show(target)
            pages.pick(target)
        }
        .disabled(!pages.menuReady)
        .onExitCommand(perform: pages.pending == nil ? nil : { cancelEntry() })
    }

    // Let the requested control focus itself first. Only fall back to
    // the page default if the rail still owns this exact request.
    private func finishEntry() async {
        guard let request = pages.entry else { return }
        CueTrace.note(.enter)
        if !pages.menuReady {
            // Home's first usable control must get a focus pass before
            // the rail becomes a candidate on a cold start.
            if active { resetFocus(in: scope) }
            await Task.yield()
            if !Task.isCancelled, pages.entry == request { pages.enableMenu() }
            return
        }
        await Task.yield()
        guard !Task.isCancelled, pages.entry == request, menu == page, active else { return }
        resetFocus(in: scope)
        do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
        guard !Task.isCancelled, pages.entry == request, menu == page, active else { return }
        resetFocus(in: scope)
    }

    private func show(_ next: Page) {
        guard page != next else { return }
        backdrop.url = nil
        pages.preview(next)
    }

    private func cancelEntry() {
        guard let target = pages.pending else { return }
        pages.cancel()
        menu = target
    }

    @ViewBuilder private var current: some View {
        switch page {
        case .search: SearchView()
        case .home: HomeView(only: nil, history: $homeHistory)
        case .movies: HomeView(only: "movie", history: $moviesHistory)
        case .shows: HomeView(only: "tv", history: $showsHistory)
        case .live: LiveView()
        case .sports: SportsView()
        case .browse: CollectionsView()
        case .profile: SettingsView()
        }
    }
}

@MainActor
final class BackdropModel: ObservableObject {
    @Published var url: String?
}

@MainActor
private struct PageBackdrop: View {
    @ObservedObject var model: BackdropModel
    let shown: Bool

    var body: some View {
        Backdrop(url: shown ? model.url : nil)
    }
}
