import AVFoundation
import SwiftUI

// Cue on iPhone. It talks to the same Cue server as the Apple TV app, with
// the same code (appletv/CueTV/Cue.swift and Models.swift), and draws Cue's
// own phone screens: the header with the Cue mark, Ask Cue, search and your
// profile, and Home, Movies, Shows, Live TV and Browse along the bottom,
// as on Cue's phone website.

@main
struct CuePhoneApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
    @StateObject private var cue = Cue()

    init() {
        // Films keep playing in picture in picture, over AirPlay and with
        // the ringer switch on silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        URLCache.shared = URLCache(memoryCapacity: 24 << 20, diskCapacity: 256 << 20)
        UINavigationBar.appearance().tintColor = UIColor(white: 0.92, alpha: 1)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot()
                .environmentObject(cue)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
struct PhoneRoot: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject private var host = PlayerHost.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            CueBackdrop()
            switch cue.stage {
            case .starting:
                LaunchMark()
            case .unavailable:
                Unavailable()
            case .signIn:
                PhoneSignIn()
            case .profiles:
                PhoneProfiles()
            case .ready:
                PhoneTabs()
            }
        }
        .font(CueType.body(16))
        .foregroundStyle(Color.cueText)
        .tint(Color.cueWhite)
        .overlay(alignment: .top) { PhoneNotice() }
        .animation(.cueSettle(0.35), value: cue.stage)
        .task { await cue.start() }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await cue.refreshTheme() } }
        }
        .modifier(PlayRequests())
        .fullScreenCover(isPresented: $host.presented) {
            if let playback = host.playback {
                PlayerScreen(playback: playback)
                    .environmentObject(cue)
            }
        }
    }
}

// The Cue mark, breathing gently while Cue answers.
struct LaunchMark: View {
    @State private var on = false

    var body: some View {
        VStack(spacing: 22) {
            CueMarkShape()
                .fill(Color.cueWhite)
                .frame(width: 84, height: 84)
                .shadow(color: Color.cueWhite.opacity(on ? 0.35 : 0.1), radius: on ? 30 : 12)
                .scaleEffect(on ? 1 : 0.94)
            Text("cue").font(CueType.display(34, 700))
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { on = true }
        }
    }
}

@MainActor
private struct Unavailable: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        VStack(spacing: 16) {
            CueLockup(size: 34).padding(.bottom, 20)
            Text("Can’t reach Cue")
                .font(CueType.display(24, 700))
            Text(cue.server)
                .font(CueType.body(14))
                .foregroundStyle(Color.cueDim)
            Button {
                cue.stage = .starting
                Task { await cue.start() }
            } label: {
                Text("Try Again").frame(maxWidth: 260)
            }
            .buttonStyle(PhonePill(primary: true))
            Button("Change Server") { cue.changeServer() }
                .buttonStyle(PhonePill())
        }
        .padding(32)
    }
}

// A short note across the top for a few seconds (Cue.say).
@MainActor
private struct PhoneNotice: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        if let note = cue.notice {
            Text(note)
                .font(CueType.body(14, 500))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(note)
        }
    }
}

// ---- The tabs ----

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

    var symbol: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .movies: return "film"
        case .shows: return "tv"
        case .live: return "dot.radiowaves.left.and.right"
        case .browse: return "safari"
        }
    }
}

@MainActor
struct PhoneTabs: View {
    @EnvironmentObject var cue: Cue
    // The CI screenshots open a chosen page (launched with -shot live).
    @State private var tab: PhoneTab = {
        let shot = UserDefaults.standard.string(forKey: "shot") ?? ""
        return shot == "guide" ? .live : PhoneTab(rawValue: shot) ?? .home
    }()
    @State private var paths: [PhoneTab: NavigationPath] = [:]

    var body: some View {
        TabView(selection: $tab) {
            ForEach(PhoneTab.allCases) { t in
                NavigationStack(path: path(t)) {
                    root(t)
                        .toolbar(.hidden, for: .navigationBar)
                        .cueDestinations()
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(t)
            }
        }
        .overlay(alignment: .bottom) {
            CueTabBar(tab: tab) { picked in
                if picked == tab {
                    // Tapping the page you're on goes back to its top.
                    withAnimation(.cueSettle(0.3)) { paths[picked] = NavigationPath() }
                } else {
                    tab = picked
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        .onAppear(perform: openShot)
    }

    private func path(_ t: PhoneTab) -> Binding<NavigationPath> {
        Binding(get: { paths[t] ?? NavigationPath() }, set: { paths[t] = $0 })
    }

    private func go(_ t: PhoneTab) -> (PhoneRoute) -> Void {
        { route in paths[t, default: NavigationPath()].append(route) }
    }

    @ViewBuilder
    private func root(_ t: PhoneTab) -> some View {
        switch t {
        case .home: HomeFeed(only: nil, go: go(t))
        case .movies: HomeFeed(only: "movie", go: go(t))
        case .shows: HomeFeed(only: "tv", go: go(t))
        case .live: LiveTab(go: go(t))
        case .browse: BrowseTab(go: go(t))
        }
    }

    // The CI screenshots: -shot title, search or settings opens that page.
    private func openShot() {
        switch UserDefaults.standard.string(forKey: "shot") ?? "" {
        case "title": paths[.home, default: NavigationPath()].append(TitleRoute(kind: "movie", id: 100, title: "Night Harbor"))
        case "show": paths[.home, default: NavigationPath()].append(TitleRoute(kind: "tv", id: 103, title: "Glass Rivers"))
        case "search": paths[.home, default: NavigationPath()].append(PhoneRoute.search)
        case "settings": paths[.home, default: NavigationPath()].append(PhoneRoute.settings)
        case "ask": paths[.home, default: NavigationPath()].append(PhoneRoute.ask)
        case "player":
            cue.playing = PlayRequest(kind: "movie", tmdbId: 100, season: 0, episode: 0, title: "Night Harbor", subtitle: "", start: 0)
        case "genre": paths[.browse, default: NavigationPath()].append(PhoneRoute.genre(Genre.all[0])); tab = .browse
        default: break
        }
    }
}

// The bar along the bottom: Cue's floating glass bar, as on the phone
// website.
@MainActor
struct CueTabBar: View {
    @EnvironmentObject var cue: Cue
    let tab: PhoneTab
    let pick: (PhoneTab) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PhoneTab.allCases) { t in
                Button { pick(t) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.symbol)
                            .font(.system(size: 18, weight: t == tab ? .semibold : .regular))
                            .frame(height: 22)
                        Text(t.title).font(CueType.body(10.5, t == tab ? 600 : 500))
                    }
                    .foregroundStyle(t == tab ? Color.cueText : Color.cueDim)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if t == tab {
                            Capsule().fill(Color.white.opacity(0.14))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(t == tab ? .isSelected : [])
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Capsule().fill(Color.black.opacity(0.35)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 2)
        .animation(.cueSettle(0.25), value: tab)
    }
}

// Room at the bottom of every page for the floating bar.
extension View {
    func tabBarRoom() -> some View { padding(.bottom, 96) }
}

// The header across the top of each tab: the Cue mark, Ask Cue, search and
// your profile (My List, Settings, Switch Profile).
@MainActor
struct PhoneHeader: View {
    @EnvironmentObject var cue: Cue
    let go: (PhoneRoute) -> Void

    var body: some View {
        HStack(spacing: 10) {
            CueLockup(size: 24)
            Spacer(minLength: 4)
            Button { go(.ask) } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(LinearGradient(colors: [Color(hex: "#A898FF") ?? .purple, Color(hex: "#6A4FD8") ?? .purple],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .accessibilityLabel("Ask Cue")
            Button { go(.search) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                    Text("Titles, people…").font(CueType.body(14)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.cueDim)
                .padding(.horizontal, 12)
                .frame(width: 150, height: 38)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
            }
            .accessibilityLabel("Search")
            Menu {
                Button { go(.myList) } label: { Label("My List", systemImage: "bookmark") }
                Button { go(.settings) } label: { Label("Settings", systemImage: "gearshape") }
                Button { cue.switchProfile() } label: { Label("Switch Profile", systemImage: "person.2") }
            } label: {
                ProfileFace(name: cue.profileName, avatar: cue.profileAvatar,
                            accent: cue.accent, size: 36)
            }
            .accessibilityLabel("Profile")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        )
    }
}
