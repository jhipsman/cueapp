import SwiftUI
import CoreImage.CIFilterBuiltins

// Signing in, laid out as on Fire TV: "Sign in with your phone" (a QR code
// and a short code that a signed-in phone confirms) beside "Or sign in
// here" (username and password), with Change server for another Cue.
@MainActor
struct SignInView: View {
    @EnvironmentObject var cue: Cue
    @State private var changingServer = false

    var body: some View {
        Group {
            if changingServer {
                ServerView { changingServer = false }
            } else {
                SignInScreen { changingServer = true }
            }
        }
        // Settings' Change server: straight to the server's address.
        .onAppear { takeServerAsk() }
        .onChange(of: cue.askServer) { _, _ in takeServerAsk() }
    }

    private func takeServerAsk() {
        guard cue.askServer else { return }
        cue.askServer = false
        changingServer = true
    }
}

@MainActor
private struct SignInScreen: View {
    @EnvironmentObject var cue: Cue
    let changeServer: () -> Void
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var signingIn: Task<Void, Never>?
    @State private var problem = ""
    @State private var link: Cue.TVLink?
    @FocusState private var focus: Field?
    private enum Field { case username, password }

    private var host: String {
        var h = cue.server
        for p in ["https://", "http://"] where h.lowercased().hasPrefix(p) { h.removeFirst(p.count) }
        return h
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Cue")
                .font(.system(size: 96, weight: .black))
                .foregroundStyle(cue.accentColor)
            Text("Sign in to \(host)")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            HStack(alignment: .center, spacing: 80) {
                phonePanel
                hereColumn
            }
            .padding(.top, 52)
        }
        .onAppear { focus = .username }
        .onDisappear { signingIn?.cancel() }
        // A new code whenever the server changes; this asks every couple of
        // seconds, and gets a new code when one runs out.
        .task(id: cue.server) { await waitForPhone() }
    }

    // With a phone that's signed in: scan, tap, done.
    private var phonePanel: some View {
        VStack(spacing: 0) {
            Text("Sign in with your phone")
                .font(.system(size: 34, weight: .bold))
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(.white)
                if let link, let qr = qrImage("\(cue.server)/link/\(link.code)") {
                    Image(uiImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                        .accessibilityLabel("QR code to sign in from your phone")
                }
            }
            .frame(width: 300, height: 300)
            .padding(.top, 28)
            Text("Scan it with your phone's camera")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
                .padding(.top, 28)
            Text("or go to \(host)/link and enter")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
                .padding(.top, 20)
            Text(link?.code ?? "······")
                .font(.system(size: 52, weight: .black))
                .tracking(8)
                .foregroundStyle(cue.accentColor)
                .padding(.top, 8)
        }
        .padding(44)
        .frame(width: 600)
        .background(
            RoundedRectangle(cornerRadius: 32)
                .fill(LinearGradient(colors: [Color(white: 0.9, opacity: 0.15), Color.white.opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 32).stroke(Color.white.opacity(0.12), lineWidth: 2))
    }

    // Or the usual way.
    private var hereColumn: some View {
        VStack(spacing: 20) {
            Text("Or sign in here")
                .font(.system(size: 30, weight: .semibold))
                .padding(.bottom, 4)
            TextField("Username", text: $username)
                .textContentType(.username)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focus, equals: .username)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .focused($focus, equals: .password)
            if !problem.isEmpty {
                Text(problem)
                    .font(.system(size: 26))
                    .foregroundStyle(Color(red: 1, green: 0.54, blue: 0.5))
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 24) {
                Button(busy ? "Signing in…" : "Sign in") {
                    guard !busy else { return }
                    busy = true
                    signingIn = Task { await signIn() }
                }
                .disabled(busy || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                Button("Change server") {
                    signingIn?.cancel()
                    changeServer()
                }
            }
            // Cue's own buttons: the system's showed as blank pills here.
            .buttonStyle(PillStyle())
            .padding(.top, 12)
        }
        .frame(width: 720)
    }

    private func signIn() async {
        problem = ""
        defer { busy = false }
        do {
            try await cue.signIn(username: username.trimmingCharacters(in: .whitespaces), password: password)
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func waitForPhone() async {
        link = nil
        while !Task.isCancelled {
            if link == nil {
                link = try? await cue.tvLinkStart()
                if link == nil {
                    try? await Task.sleep(for: .seconds(10))
                    continue
                }
            }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let l = link else { return }
            do {
                if try await cue.tvLinkDone(l.token) {
                    cue.linkSignedIn()
                    return
                }
            } catch let e as CueError where e.code == 410 {
                link = nil // ran out: a new code
            } catch {
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func qrImage(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage,
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// Where is your Cue server? As Fire TV's setup screen: from Change server.
@MainActor
private struct ServerView: View {
    @EnvironmentObject var cue: Cue
    let done: () -> Void
    @State private var address = ""
    @State private var busy = false
    @State private var connection: Task<Void, Never>?
    @State private var status = ""
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Cue")
                .font(.system(size: 88, weight: .black))
                .foregroundStyle(cue.accentColor)
            Text("Enter your Cue address, like cuetv.me. For Cue on a computer at home, its address, like 192.168.1.20.")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
                .padding(.top, 24)
                .padding(.bottom, 40)
            TextField("cuetv.me", text: $address)
                .textContentType(.URL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(connect)
                .disabled(busy)
                .frame(width: 1120)
            HStack(spacing: 24) {
                Button(busy ? "Connecting…" : "Connect", action: connect)
                    .disabled(busy)
                Button("Cancel") { connection?.cancel(); done() }
            }
            .buttonStyle(PillStyle())
            .padding(.top, 40)
            if !status.isEmpty {
                Text(status)
                    .font(.system(size: 34))
                    .foregroundStyle(failed ? Color(red: 1, green: 0.54, blue: 0.5) : .secondary)
                    .padding(.top, 32)
            }
        }
        .frame(maxWidth: 1400, alignment: .leading)
        .onAppear { address = cue.server }
        .onDisappear { connection?.cancel() }
    }

    private func connect() {
        guard !busy else { return }
        let tidy = Cue.tidy(address)
        guard !tidy.isEmpty else {
            failed = true
            status = "Type your server's address first."
            return
        }
        busy = true
        failed = false
        status = "Connecting to \(tidy)…"
        connection = Task { [address] in
            defer { busy = false }
            do {
                try await cue.useServer(address)
                done()
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                status = error.localizedDescription
            }
        }
    }
}
