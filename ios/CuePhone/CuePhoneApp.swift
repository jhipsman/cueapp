import AVFoundation
import SwiftUI

// Cue on iPhone. It talks to the same Cue server as the Apple TV app, with
// the same code (appletv/CueTV/Cue.swift and Models.swift), and draws the
// web app's phone screens: its header, its six-button bar and More menu
// (PhoneShell.swift), and every page between them.

@main
struct CuePhoneApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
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
                PhoneShell()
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

// The logo, breathing gently while Cue answers.
@MainActor
struct LaunchMark: View {
    @State private var on = false

    var body: some View {
        CueLockup(height: 56)
            .opacity(on ? 1 : 0.55)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

@MainActor
private struct Unavailable: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        VStack(spacing: 16) {
            CueLockup(height: 36).padding(.bottom, 20)
            PageTitle(text: "Can’t reach Cue", size: 24)
            DimText(cue.server)
            Button("Try again") {
                cue.stage = .starting
                Task { await cue.start() }
            }
            .buttonStyle(PhonePill(primary: true))
            Button("Change server") { cue.changeServer() }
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
        ZStack {
            if let note = cue.notice {
                Text(note)
                    .font(CueType.body(14.4, 500))
                    .foregroundStyle(Color.cueText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glass(20)
                    .padding(.top, 72)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(note)
            }
        }
        .animation(.cueSettle(0.35), value: cue.notice)
        .allowsHitTesting(false)
    }
}
