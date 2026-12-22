import AVFoundation
import SwiftUI

// Cue on iPhone: Cue's own web app and player from your server, full
// screen, in an app that holds the sign-in and turns the phone for films
// (WebApp.swift). The app itself draws only the server's address and the
// page shown when the server can't be reached.

@main
struct CuePhoneApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var delegate
    @StateObject private var web = WebApp()

    init() {
        // Sound plays with the ringer switch on silent, and over AirPlay.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot()
                .environmentObject(web)
                .preferredColorScheme(.dark)
        }
    }
}

struct PhoneRoot: View {
    @EnvironmentObject var web: WebApp

    var body: some View {
        ZStack {
            Color.cueBackground.ignoresSafeArea()
            switch web.stage {
            case .server:
                ServerForm()
            case .loading, .ready:
                WebPage(web: web)
                    .ignoresSafeArea()
                    .opacity(web.stage == .ready ? 1 : 0)
                if web.stage == .loading { LaunchMark() }
            case .unavailable(let problem):
                Unavailable(problem: problem)
            }
        }
        .font(CueType.body(16))
        .foregroundStyle(Color.cueText)
        .tint(Color.cueWhite)
        .animation(.easeOut(duration: 0.25), value: web.stage)
        .statusBarHidden(web.watching)
        .persistentSystemOverlays(web.watching ? .hidden : .automatic)
        .task { web.start() }
    }
}

// The Cue mark, breathing gently while the server answers.
private struct LaunchMark: View {
    @State private var on = false

    var body: some View {
        CueLockup(size: 56)
            .shadow(color: Color.cueWhite.opacity(on ? 0.3 : 0.05), radius: on ? 30 : 12)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

private struct Unavailable: View {
    @EnvironmentObject var web: WebApp
    let problem: String

    var body: some View {
        VStack(spacing: 14) {
            CueLockup(size: 34).padding(.bottom, 16)
            Text("Can’t reach Cue").font(CueType.display(24))
            Text(web.server).foregroundStyle(Color.cueDim)
            Text(problem)
                .font(CueType.body(14))
                .foregroundStyle(Color.cueDim)
                .multilineTextAlignment(.center)
                .padding(.bottom, 10)
            Button { web.load() } label: { Text("Try Again").frame(maxWidth: 240) }
                .buttonStyle(PhonePill(primary: true))
            Button { web.changeServer() } label: { Text("Change Server").frame(maxWidth: 240) }
                .buttonStyle(PhonePill())
        }
        .padding(32)
    }
}

// Where your Cue is. Signing in is on Cue's own page after this.
private struct ServerForm: View {
    @EnvironmentObject var web: WebApp
    @State private var address = ""
    @State private var busy = false
    @State private var problem = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CueLockup(size: 36).padding(.top, 56).padding(.bottom, 16)
            Text("Your Cue server").font(CueType.display(24))
            Text("The address you use for Cue in a browser, like cuetv.me or 192.168.1.20.")
                .foregroundStyle(Color.cueDim)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Server address", text: $address)
                .focused($typing)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(go)
                .padding(14)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button(action: go) {
                ZStack {
                    Text("Continue").opacity(busy ? 0 : 1)
                    if busy { ProgressView().tint(Color.cueInk) }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PhonePill(primary: true))
            .disabled(busy)
            if !problem.isEmpty {
                Text(problem).font(CueType.body(15)).foregroundStyle(.red.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: 480)
        .onAppear { address = web.server.isEmpty ? "cuetv.me" : web.server }
    }

    private func go() {
        guard !busy else { return }
        busy = true
        problem = ""
        Task {
            do { try await web.useServer(address) } catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
