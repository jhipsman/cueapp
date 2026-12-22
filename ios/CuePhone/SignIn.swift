import SwiftUI

// Signing in on a phone: the server's address, then a username and
// password, then the code from an authenticator app when two-step sign-in
// is on. Then Who's watching.

extension Cue {
    // Signs in, or answers the ticket for the two-step code.
    func phoneSignIn(username: String, password: String) async throws -> String? {
        UserDefaults.standard.set(server, forKey: "server")
        let me: Me = try await send("POST", "/api/auth/login", body: ["username": username, "password": password])
        if me.twoStep == true {
            guard let ticket = me.ticket, !ticket.isEmpty else {
                throw CueError(message: "Couldn’t start two-step sign-in. Try again.")
            }
            return ticket
        }
        guard stage == .signIn else { throw CancellationError() }
        stage = .profiles
        return nil
    }

    func phoneSignInCode(ticket: String, code: String) async throws {
        let _: Me? = try await send("POST", "/api/auth/login/code", body: ["ticket": ticket, "code": code])
        guard stage == .signIn else { throw CancellationError() }
        stage = .profiles
    }
}

@MainActor
struct PhoneSignIn: View {
    @EnvironmentObject var cue: Cue
    @State private var address = ""
    @State private var editingServer = false
    @State private var username = ""
    @State private var password = ""
    @State private var ticket: String?
    @State private var code = ""
    @State private var busy = false
    @State private var problem = ""
    @FocusState private var field: Field?

    private enum Field { case server, username, password, code }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "play.circle")
                        .font(.system(size: 34, weight: .light))
                    Text("cue")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                }
                .padding(.top, 48)
                .padding(.bottom, 12)

                if editingServer {
                    serverForm
                } else if ticket != nil {
                    codeForm
                } else {
                    accountForm
                }

                if !problem.isEmpty {
                    Text(problem)
                        .font(.subheadline)
                        .foregroundStyle(.red.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            address = cue.server
            editingServer = cue.askServer
            cue.askServer = false
        }
    }

    private var serverForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your Cue server").font(.title2.bold())
            Text("The address you use for Cue in a browser, like cuetv.me or 192.168.1.20.")
                .font(.subheadline)
                .foregroundStyle(Color.cueDim)
            field("Server address", text: $address, focus: .server)
                .keyboardType(.URL)
                .textContentType(.URL)
                .submitLabel(.go)
                .onSubmit(checkServer)
            Button(action: checkServer) {
                busyLabel("Continue")
            }
            .buttonStyle(PhonePill(primary: true))
            .disabled(busy)
        }
        .onAppear { field = .server }
    }

    private var accountForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in").font(.title2.bold())
            Button {
                problem = ""
                editingServer = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "server.rack")
                    Text(cue.server.replacingOccurrences(of: "https://", with: ""))
                    Text("Change").foregroundStyle(cue.accentColor)
                }
                .font(.subheadline)
                .foregroundStyle(Color.cueDim)
            }
            field("Username", text: $username, focus: .username)
                .textContentType(.username)
                .submitLabel(.next)
                .onSubmit { field = .password }
            SecureField("Password", text: $password)
                .focused($field, equals: .password)
                .textContentType(.password)
                .submitLabel(.go)
                .onSubmit(signIn)
                .padding(14)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button(action: signIn) {
                busyLabel("Sign In")
            }
            .buttonStyle(PhonePill(primary: true))
            .disabled(busy || username.isEmpty || password.isEmpty)
        }
    }

    private var codeForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enter your code").font(.title2.bold())
            Text("Open your authenticator app, or use one of your backup codes.")
                .font(.subheadline)
                .foregroundStyle(Color.cueDim)
            field("Code", text: $code, focus: .code)
                .keyboardType(.asciiCapable)
                .textContentType(.oneTimeCode)
                .submitLabel(.go)
                .onSubmit(sendCode)
            Button(action: sendCode) {
                busyLabel("Sign In")
            }
            .buttonStyle(PhonePill(primary: true))
            .disabled(busy || code.isEmpty)
            Button("Back") {
                ticket = nil
                code = ""
                problem = ""
            }
            .buttonStyle(PhonePill())
        }
        .onAppear { field = .code }
    }

    private func field(_ title: String, text: Binding<String>, focus: Field) -> some View {
        TextField(title, text: text)
            .focused($field, equals: focus)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(14)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func busyLabel(_ title: String) -> some View {
        ZStack {
            Text(title).opacity(busy ? 0 : 1)
            if busy { ProgressView().tint(Color.cueInk) }
        }
        .frame(maxWidth: .infinity)
    }

    private func checkServer() {
        run {
            try await cue.useServer(address)
            editingServer = false
            field = .username
        }
    }

    private func signIn() {
        run {
            if let t = try await cue.phoneSignIn(username: username, password: password) {
                ticket = t
            }
        }
    }

    private func sendCode() {
        guard let ticket else { return }
        run { try await cue.phoneSignInCode(ticket: ticket, code: code.replacingOccurrences(of: " ", with: "")) }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        problem = ""
        Task {
            do {
                try await work()
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

@MainActor
struct PhoneProfiles: View {
    @EnvironmentObject var cue: Cue
    @State private var profiles: [Profile] = []
    @State private var problem = ""
    @State private var asking: Profile?
    @State private var pin = ""
    @State private var choosing: Int?

    var body: some View {
        VStack(spacing: 28) {
            Text("Who’s watching?")
                .font(.title.bold())
            if !problem.isEmpty && profiles.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }
            } else if profiles.isEmpty {
                ProgressView()
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 120), spacing: 22)], spacing: 24) {
                    ForEach(profiles) { p in
                        Button { pick(p) } label: {
                            VStack(spacing: 8) {
                                ProfileFace(profile: p, size: 96)
                                    .overlay {
                                        if choosing == p.id { ProgressView().tint(.white) }
                                    }
                                HStack(spacing: 4) {
                                    Text(p.name).lineLimit(1)
                                    if p.hasPin { Image(systemName: "lock.fill").font(.caption2) }
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.cueWhite)
                            }
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 28)
                if !problem.isEmpty {
                    Text(problem).font(.subheadline).foregroundStyle(.red.opacity(0.9))
                }
            }
            Button("Sign Out") { Task { await cue.signOut() } }
                .font(.subheadline)
                .foregroundStyle(Color.cueDim)
        }
        .padding(.vertical, 40)
        .task { await load() }
        .alert("Enter the PIN for \(asking?.name ?? "")", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            SecureField("PIN", text: $pin)
                .keyboardType(.numberPad)
            Button("OK") {
                if let p = asking { choose(p, pin: pin) }
                pin = ""
            }
            Button("Cancel", role: .cancel) { pin = "" }
        }
    }

    private func load() async {
        problem = ""
        do {
            profiles = try await cue.profiles().profiles
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func pick(_ p: Profile) {
        if p.hasPin { asking = p } else { choose(p, pin: "") }
    }

    private func choose(_ p: Profile, pin: String) {
        guard choosing == nil else { return }
        choosing = p.id
        problem = ""
        Task {
            do {
                try await cue.choose(p, pin: pin)
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
            choosing = nil
        }
    }
}
