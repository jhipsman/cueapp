import AVFoundation
import SwiftUI

// Cue on iPhone. It talks to the same Cue server as the Apple TV app, with
// the same code (appletv/CueTV/Cue.swift and Models.swift), and draws its
// own touch screens: Home, Search, Live TV, My List and You.

@main
struct CuePhoneApp: App {
    @StateObject private var cue = Cue()

    init() {
        // Films keep playing in picture in picture, over AirPlay and with
        // the ringer switch on silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        URLCache.shared = URLCache(memoryCapacity: 24 << 20, diskCapacity: 256 << 20)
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
        .tint(cue.accentColor)
        .overlay(alignment: .top) { PhoneNotice() }
        .animation(.cueSettle(0.35), value: cue.stage)
        .task { await cue.start() }
        .onChange(of: phase) { _, now in
            if now == .active { Task { await cue.refreshTheme() } }
        }
        .modifier(PlayRequests())
    }
}

// The Cue mark, breathing gently while Cue answers.
struct LaunchMark: View {
    @State private var on = false

    var body: some View {
        Image(systemName: "play.circle")
            .font(.system(size: 64, weight: .light))
            .foregroundStyle(Color.cueWhite)
            .opacity(on ? 1 : 0.45)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

@MainActor
private struct Unavailable: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(Color.cueDim)
            Text("Can’t reach Cue")
                .font(.title2.bold())
            Text(cue.server)
                .font(.subheadline)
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
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(note)
        }
    }
}

@MainActor
struct PhoneTabs: View {
    @EnvironmentObject var cue: Cue
    // The CI screenshots open a chosen tab (launched with -shot search).
    @State private var tab = UserDefaults.standard.string(forKey: "shot").flatMap { ["search", "live", "list", "you"].contains($0) ? $0 : nil } ?? "home"

    var body: some View {
        TabView(selection: $tab) {
            HomeTab()
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag("home")
            SearchTab()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag("search")
            LiveTab()
                .tabItem { Label("Live TV", systemImage: "tv") }
                .tag("live")
            MyListTab()
                .tabItem { Label("My List", systemImage: "bookmark") }
                .tag("list")
            YouTab()
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag("you")
        }
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(Color.cuePanel.opacity(0.94), for: .tabBar)
    }
}
