import SwiftUI

// What stays on screen on every page, as in the web app on a phone: the
// header (logo, Ask Cue, search, your profile), which turns to glass once
// the page scrolls under it, and the glass bar along the bottom with Home,
// Movies, Shows, Live TV, Browse and More.

// ---- Where things lead ----

enum PhoneTab: String, CaseIterable, Identifiable {
    case home, movies, shows, live, browse
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .movies: return "Movies"
        case .shows: return "Shows"
        case .live: return "Live TV"
        case .browse: return "Browse"
        }
    }

    var icon: String {
        switch self {
        case .home: return "grid"
        case .movies: return "film"
        case .shows: return "tv"
        case .live: return "activity"
        case .browse: return "compass"
        }
    }
}

enum PhoneRoute: Hashable {
    case title(kind: String, id: Int, name: String)
    case person(id: Int, name: String)
    case search
    case ask
    case myList
    case top(service: String, kind: String, decade: Int)
    case comingSoon(kind: String)
    case genre(Genre)
    case service(key: String, name: String)
    case list(title: String, blurb: String, path: String)
    case sports
    case settings
    case section(SettingsSection)
    case colours
    case quality
    case manage
    case notices
    case reports
    case year

    init(_ card: WatchCard) {
        self = card.kind == "person" ? .person(id: card.tmdbId, name: card.title)
            : .title(kind: card.kind, id: card.tmdbId, name: card.title)
    }
}

// Which page is open in each tab, and the menus over them.
@MainActor
final class PhoneNav: ObservableObject {
    enum Menu { case more, profile }

    @Published var tab: PhoneTab = .home
    @Published var paths: [PhoneTab: [PhoneRoute]] = [:]
    @Published var menu: Menu?

    var here: PhoneRoute? { paths[tab]?.last }
    // Pages that take the whole screen, without the header and the bar.
    var bare: Bool { here == .year || here == .manage }

    func go(_ route: PhoneRoute) {
        menu = nil
        guard here != route else { return }
        paths[tab, default: []].append(route)
    }

    // A tab opens on its own first page, as its link does on the web.
    func open(_ t: PhoneTab) {
        menu = nil
        paths[t] = []
        tab = t
    }

    func back() {
        if paths[tab]?.isEmpty == false { paths[tab]?.removeLast() }
    }
}

// Whether the page has scrolled under the header.
@MainActor
final class HeaderState: ObservableObject {
    @Published var solid = false
}

// What's typed in the header's search box.
@MainActor
final class SearchText: ObservableObject {
    @Published var text = ""
}

// ---- The shell ----

@MainActor
struct PhoneShell: View {
    @EnvironmentObject var cue: Cue
    @StateObject private var nav = PhoneNav()
    @StateObject private var header = HeaderState()
    @StateObject private var search = SearchText()
    @StateObject private var family = Household()
    @StateObject private var notices = Notices()

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $nav.tab) {
                ForEach(PhoneTab.allCases) { t in
                    NavigationStack(path: path(t)) {
                        root(t)
                            .toolbar(.hidden, for: .navigationBar)
                            .navigationDestination(for: PhoneRoute.self) { route in
                                page(route).toolbar(.hidden, for: .navigationBar)
                            }
                    }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(t)
                }
            }
            if !nav.bare { PhoneHeader() }
            if nav.menu != nil {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { nav.menu = nil }
                    .transition(.opacity)
                    .accessibilityLabel("Close the menu")
                    .accessibilityAddTraits(.isButton)
            }
            if nav.menu == .profile {
                ProfileMenu()
                    .padding(.top, 60)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                    .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
            }
            VStack(spacing: 8) {
                Spacer(minLength: 70)
                if nav.menu == .more {
                    MoreSheet()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !nav.bare { CueTabBar() }
            }
            .padding(.bottom, Self.barGap)
            .ignoresSafeArea(edges: .bottom)
            .ignoresSafeArea(.keyboard)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: nav.menu)
        .environmentObject(nav)
        .environmentObject(header)
        .environmentObject(search)
        .environmentObject(family)
        .environmentObject(notices)
        .onAppear(perform: openShot)
        .task { await family.load(cue) }
        .onChange(of: nav.paths) { _, _ in
            // Leaving Search empties its box.
            if nav.paths[nav.tab]?.contains(.search) != true, !search.text.isEmpty { search.text = "" }
        }
    }

    // The bar floats just above the line you swipe up from.
    static var barGap: CGFloat { max(10, ScreenSize.insets.bottom - 14) }

    private func path(_ t: PhoneTab) -> Binding<[PhoneRoute]> {
        Binding(get: { nav.paths[t] ?? [] }, set: { nav.paths[t] = $0 })
    }

    @ViewBuilder
    private func root(_ t: PhoneTab) -> some View {
        switch t {
        case .home: HomeFeed(only: nil)
        case .movies: HomeFeed(only: "movie")
        case .shows: HomeFeed(only: "tv")
        case .live: LiveTab()
        case .browse: BrowseTab()
        }
    }

    @ViewBuilder
    private func page(_ route: PhoneRoute) -> some View {
        switch route {
        case .title(let kind, let id, _): TitlePage(kind: kind, id: id)
        case .person(let id, _): PersonPage(id: id)
        case .search: SearchPage()
        case .ask: AskPage()
        case .myList: MyListPage()
        case .top(let service, let kind, let decade): TopTenPage(service: service, kind: kind, decade: decade)
        case .comingSoon(let kind): ComingSoonPage(kind: kind)
        case .genre(let g): GenrePage(genre: g)
        case .service(let key, let name): ServicePage(key: key, name: name)
        case .list(let title, let blurb, let path): ListPage(title: title, blurb: blurb, path: path)
        case .sports: SportsPage()
        case .settings: SettingsPage()
        case .section(let s): SettingsSectionPage(section: s)
        case .colours: ColoursPage()
        case .quality: QualityPage()
        case .manage: ManageProfiles()
        case .notices: NoticesPage()
        case .reports: ReportsPage()
        case .year: YearPage()
        }
    }

    // The CI screenshots open a chosen page (launched with -shot live).
    private func openShot() {
        let shot = UserDefaults.standard.string(forKey: "shot") ?? ""
        if let t = PhoneTab(rawValue: shot) { nav.tab = t; return }
        switch shot {
        case "title": nav.go(.title(kind: "movie", id: 100, name: "Night Harbor"))
        case "show": nav.go(.title(kind: "tv", id: 103, name: "Glass Rivers"))
        case "search": nav.go(.search)
        case "results": nav.go(.search); search.text = "night"
        case "ask": nav.go(.ask)
        case "top": nav.go(.top(service: "", kind: "all", decade: 0))
        case "soon": nav.go(.comingSoon(kind: "all"))
        case "list": nav.go(.myList)
        case "person": nav.go(.person(id: 500, name: "Ana Reyes"))
        case "service": nav.go(.service(key: "netflix", name: "Netflix"))
        case "genre": nav.go(.genre(Genre.all[0]))
        case "guide", "onnow": nav.tab = .live
        case "sports": nav.go(.sports)
        case "settings": nav.go(.settings)
        case "section": nav.go(.section(.playback))
        case "colours": nav.go(.colours)
        case "quality": nav.go(.quality)
        case "manage": nav.go(.manage)
        case "notices": nav.go(.notices)
        case "reports": nav.go(.reports)
        case "year": nav.go(.year)
        case "more": nav.menu = .more
        case "profilemenu": nav.menu = .profile
        case "player", "captions":
            cue.playing = PlayRequest(kind: "movie", tmdbId: 100, season: 0, episode: 0, title: "Night Harbor", subtitle: "", start: 0)
        case "channel":
            Task {
                if let list = try? await cue.channels().channels, let first = list.first { PlayerHost.shared.playLive(first, cue: cue, list: list) }
            }
        case "episode":
            cue.playing = PlayRequest(kind: "tv", tmdbId: 103, season: 2, episode: 4, title: "Glass Rivers", subtitle: "S2:E4 Episode 4", start: 0)
        default: break
        }
    }
}

// Swiping back from the left edge works without a navigation bar too.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

// Who's in the household and which profile this is, for the menus.
@MainActor
final class Household: ObservableObject {
    struct Member: Decodable, Identifiable, Hashable {
        let id: Int
        let name: String
        let avatar: String
        let hasPin: Bool
        let main: Bool?
        let maxRating: String?
    }
    struct Answer: Decodable {
        let profiles: [Member]
        let active: Int?
        let avatars: [String]?
        let icons: [String]?
        let max: Int?
        let liveTV: Bool?
    }

    @Published private(set) var answer: Answer?

    var me: Member? { answer?.profiles.first { $0.id == answer?.active } }
    var several: Bool { (answer?.profiles.count ?? 0) > 1 }
    var owner: Bool { me?.main == true }
    // Until Cue answers, Live TV keeps its place in the bar.
    var liveTV: Bool { answer?.liveTV ?? true }

    func load(_ cue: Cue) async {
        if let a: Answer = try? await cue.get("/api/profiles") { answer = a }
    }
}

// ---- The header ----

@MainActor
struct PhoneHeader: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var header: HeaderState

    static let height: CGFloat = 68 // under the clock

    var body: some View {
        HStack(spacing: 10) {
            Button { nav.open(.home) } label: { CueLockup(height: 27) }
                .buttonStyle(PressStyle())
            Button { nav.go(.ask) } label: { AskOrb() }
                .buttonStyle(PressStyle())
                .padding(.leading, 2)
                .accessibilityLabel("Ask Cue")
            SearchBox()
            Button { nav.menu = nav.menu == .profile ? nil : .profile } label: {
                ProfileFace(name: cue.profileName, avatar: cue.profileAvatar, size: 34)
                    .accessibilityLabel("Profile: \(cue.profileName)")
                    .overlay(alignment: .topTrailing) {
                        NoticeCount(catalog: cue.catalog).fixedSize().offset(x: 7, y: -6)
                    }
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .frame(height: Self.height, alignment: .top)
        .background {
            ZStack {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                    .opacity(header.solid ? 0 : 1)
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(Color(rgb: 0x1C1E24).opacity(0.42))
                    .overlay(alignment: .bottom) { Color.white.opacity(0.08).frame(height: 1) }
                    .opacity(header.solid ? 1 : 0)
            }
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.25), value: header.solid)
        }
    }
}

private struct AskOrb: View {
    var body: some View {
        CueIcon("sparkles", size: 18)
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(Circle().fill(LinearGradient.corner([Color.cueAccent.opacity(0.55), Color(rgb: 0x8C5AFF).opacity(0.55)])))
            .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center)))
            .shadow(color: Color.cueAccent.opacity(0.35), radius: 9, y: 4)
    }
}

// The search box. Tapping it opens Search, and what you type is searched
// as you go.
@MainActor
private struct SearchBox: View {
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var search: SearchText
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 12) {
            CueIcon("search", size: 16)
                .foregroundStyle(Color.cueText)
            TextField("", text: $search.text, prompt: Text("Titles, people, genres").foregroundColor(Color.cueDim))
                .font(CueType.body(16))
                .foregroundStyle(Color.cueText)
                .focused($typing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { typing = false }
            if !search.text.isEmpty {
                Button { search.text = ""; typing = true } label: {
                    CueIcon("x", size: 16).foregroundStyle(Color.cueDim).frame(width: 28, height: 44)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(typing ? 0.7 : 0.35)))
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onChange(of: typing) { _, on in
            if on, nav.here != .search { nav.go(.search) }
        }
        .onChange(of: nav.here) { _, now in
            if now != .search { typing = false }
        }
    }
}

// ---- The bar along the bottom ----

@MainActor
struct CueTabBar: View {
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var family: Household

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PhoneTab.allCases.filter { $0 != .live || family.liveTV }) { t in
                item(t.title, t.icon, on: isOn(t)) { nav.open(t) }
            }
            item("More", "menu", on: nav.menu == .more) { nav.menu = nav.menu == .more ? nil : .more }
        }
        .padding(6)
        .frame(height: 64)
        .glass(30)
        .padding(.horizontal, 10)
    }

    // Lit on the tab's own page and, for Browse, the pages under it.
    private func isOn(_ t: PhoneTab) -> Bool {
        guard nav.tab == t else { return false }
        guard let here = nav.here else { return true }
        switch here {
        case .service, .list: return t == .browse
        default: return false
        }
    }

    private func item(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                CueIcon(icon, size: 20)
                Text(title).font(CueType.body(10.56)).frame(height: 16)
            }
            .foregroundStyle(on ? Color.white : Color.cueDim)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.25), .clear], startPoint: .top, endPoint: .center)))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// ---- More ----

@MainActor
struct MoreSheet: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var family: Household
    @State private var pull: CGFloat = 0

    private struct Item: Identifiable {
        let icon: String
        let title: String
        var hint = ""
        let action: () -> Void
        var id: String { title }
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.3))
                .frame(width: 40, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { pull = max(0, $0.translation.height) }
                        .onEnded { v in
                            if v.translation.height > 80 || v.predictedEndTranslation.height > 200 { nav.menu = nil }
                            withAnimation(.cueSettle(0.3)) { pull = 0 }
                        }
                )
            FitScroll {
                VStack(alignment: .leading, spacing: 16) {
                    group("Watch", watch)
                    group("Find", find)
                    group("You", you)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .frame(maxHeight: 596, alignment: .top)
        .glass(28)
        .padding(.horizontal, 10)
        .offset(y: pull)
        .accessibilityAddTraits(.isModal)
    }

    private var watch: [Item] {
        var out = [
            Item(icon: "grid", title: "Home") { nav.open(.home) },
            Item(icon: "tv", title: "Shows") { nav.open(.shows) },
            Item(icon: "film", title: "Movies") { nav.open(.movies) },
            Item(icon: "bookmark", title: "My List") { nav.go(.myList) },
            Item(icon: "compass", title: "Browse", hint: "Each streaming service, collections, film series") { nav.open(.browse) },
            Item(icon: "calendar", title: "Coming soon", hint: "New episodes and films on their way") { nav.go(.comingSoon(kind: "all")) },
            Item(icon: "star", title: "Top 10", hint: "By service, country, genre or decade") { nav.go(.top(service: "", kind: "all", decade: 0)) },
        ]
        if family.liveTV {
            out.append(Item(icon: "activity", title: "Sports", hint: "Live scores, the next big game, your teams") { nav.go(.sports) })
            out.append(Item(icon: "tv", title: "Live TV") { nav.open(.live) })
        }
        return out
    }

    private var find: [Item] {
        [Item(icon: "search", title: "Search", hint: "Titles, people and genres") { nav.go(.search) },
         Item(icon: "sparkles", title: "Ask Cue", hint: "“Something funny for tonight”") { nav.go(.ask) }]
    }

    private var you: [Item] {
        var out = [
            Item(icon: "clock", title: "Your year") { nav.go(.year) },
            Item(icon: "warning", title: "Reports", hint: "Problems reported and the answers") { nav.go(.reports) },
        ]
        if family.several { out.append(Item(icon: "users", title: "Switch profile") { cue.switchProfile() }) }
        if family.owner { out.append(Item(icon: "user", title: "Manage profiles") { nav.go(.manage) }) }
        out.append(Item(icon: "sliders", title: "Settings") { nav.go(.settings) })
        return out
    }

    private func group(_ title: String, _ items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(CueType.display(11.2, 600))
                .tracking(1.57)
                .foregroundStyle(Color.white.opacity(0.5))
                .padding(.leading, 6)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible())], alignment: .leading, spacing: 2) {
                ForEach(items) { row($0) }
            }
        }
    }

    private func row(_ item: Item) -> some View {
        Button { item.action() } label: {
            HStack(spacing: 10) {
                CueIcon(item.icon, size: 18)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(CueType.body(14.72, 600)).minimumScaleFactor(0.85)
                    if !item.hint.isEmpty {
                        Text(item.hint).font(CueType.body(11.52)).foregroundStyle(Color.white.opacity(0.55))
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(8)
            .frame(minHeight: item.hint.isEmpty ? 48 : 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

// ---- The profile menu ----

@MainActor
private struct ProfileMenu: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var family: Household

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ProfileFace(name: cue.profileName, avatar: cue.profileAvatar, size: 28)
                Text(cue.profileName).font(CueType.body(16, 600))
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            Color.white.opacity(0.1).frame(height: 1).padding(.bottom, 4)
            item("Notifications", count: true) { nav.go(.notices) }
            if family.several { item("Switch profile") { cue.switchProfile() } }
            item("Settings") { nav.go(.settings) }
            if family.owner { item("Manage profiles") { nav.go(.manage) } }
            item("Reports") { nav.go(.reports) }
            item("Sign out") { Task { await cue.signOut() } }
        }
        .padding(6)
        .frame(width: 220)
        .glass(18)
        .accessibilityAddTraits(.isModal)
    }

    private func item(_ title: String, count: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { nav.menu = nil; action() } label: {
            HStack(spacing: 8) {
                Text(title).font(CueType.body(16)).foregroundStyle(Color.cueText)
                Spacer(minLength: 0)
                if count { NoticeCount(catalog: cue.catalog) }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

// ---- A page ----

// Every page scrolls under the header and the bar. Its content starts
// just under the header; a page with a big picture (`bleed`) starts at the
// very top of the screen instead.
@MainActor
struct CuePage<Content: View>: View {
    @EnvironmentObject private var header: HeaderState
    @EnvironmentObject private var nav: PhoneNav
    var picture: String?
    var tint: Color?
    var bleed = false
    var back: String? // the words on the way back: "Back", "Browse", "Settings"
    var room: CGFloat = 92 // under the last thing, for the bar
    @ViewBuilder let content: () -> Content
    @State private var scrolled = false
    @State private var showing = false

    var body: some View {
        let top = ScreenSize.insets.top
        let limit = (bleed ? 0 : top + PhoneHeader.height) - 40
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !bleed {
                    if let back {
                        BackLink(text: back).padding(.leading, 12)
                    } else {
                        Color.clear.frame(height: 10)
                    }
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, room)
            .overlay(alignment: .topLeading) {
                if bleed, let back {
                    BackLink(text: back).padding(.leading, 12).padding(.top, top + PhoneHeader.height - 2)
                }
            }
            .padding(.top, bleed ? -(top + PhoneHeader.height) : 0)
            .background {
                GeometryReader { g in
                    let under = g.frame(in: .global).minY < limit
                    Color.clear.onChange(of: under, initial: true) { _, now in
                        scrolled = now
                        if showing { header.solid = now }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaPadding(.top, PhoneHeader.height)
        .background(AmbientBackdrop(picture: picture, tint: tint))
        .onAppear {
            showing = true
            header.solid = scrolled
        }
        .onDisappear { showing = false }
    }
}

struct BackLink: View {
    @EnvironmentObject private var nav: PhoneNav
    let text: String

    var body: some View {
        Button { nav.back() } label: {
            HStack(spacing: 4) {
                CueIcon("chevron-left", size: 16)
                Text(text)
            }
            .font(CueType.body(13.6))
            .foregroundStyle(Color.white.opacity(0.65))
            .padding(.horizontal, 4)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(text == "Back" ? "Back" : "Back to \(text)")
    }
}
