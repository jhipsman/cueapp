import SwiftUI

// Signing in on a phone: the server's address, then a username and
// password, then the code from an authenticator app when two-step sign-in
// is on.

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
            VStack(spacing: 18) {
                CueLockup(height: 52).padding(.bottom, 2)
                Text(editingServer ? "Where’s your Cue?" : ticket != nil ? "Verify this device" : "Welcome back to your household")
                    .font(CueType.body(16))
                    .foregroundStyle(Color.cueDim)
                if !problem.isEmpty {
                    Text(problem)
                        .font(CueType.body(15))
                        .foregroundStyle(Color(rgb: 0xF87171))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if editingServer { serverForm } else if ticket != nil { codeForm } else { accountForm }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
            .padding(.horizontal, 16)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            address = cue.server
            editingServer = cue.askServer
            cue.askServer = false
        }
    }

    @ViewBuilder
    private var serverForm: some View {
        labelled("Server address") {
            TextField("", text: $address, prompt: hint("cuetv.me or 192.168.1.20"))
                .focused($field, equals: .server)
                .keyboardType(.URL)
                .textContentType(.URL)
                .submitLabel(.go)
                .onSubmit(checkServer)
                .modifier(FieldLook())
        }
        main("Continue", off: address.isEmpty, checkServer)
    }

    @ViewBuilder
    private var accountForm: some View {
        labelled("Username") {
            TextField("", text: $username)
                .focused($field, equals: .username)
                .textContentType(.username)
                .submitLabel(.next)
                .onSubmit { field = .password }
                .modifier(FieldLook())
        }
        labelled("Password") {
            SecureField("", text: $password)
                .focused($field, equals: .password)
                .textContentType(.password)
                .submitLabel(.go)
                .onSubmit(signIn)
                .modifier(FieldLook())
        }
        main("Sign in", off: username.isEmpty || password.isEmpty, signIn)
        Button {
            problem = ""
            editingServer = true
            field = .server
        } label: {
            (Text(cue.server.replacingOccurrences(of: "https://", with: "") + "  ") + Text("Change server").underline())
                .font(CueType.body(14))
                .foregroundStyle(Color.cueDim)
                .frame(minHeight: 44)
        }
        .buttonStyle(PressStyle())
    }

    @ViewBuilder
    private var codeForm: some View {
        labelled("Code from your authenticator app") {
            TextField("", text: $code, prompt: hint("123456"))
                .focused($field, equals: .code)
                .keyboardType(.asciiCapable)
                .textContentType(.oneTimeCode)
                .submitLabel(.go)
                .onSubmit(sendCode)
                .modifier(FieldLook())
        }
        Text("Lost your phone? Type one of your backup codes instead.").font(CueType.body(14)).foregroundStyle(Color.cueDim)
        main("Sign in", off: code.count < 6, sendCode)
        Button("Back") {
            ticket = nil
            code = ""
            problem = ""
        }
        .buttonStyle(PhonePill())
        .onAppear { field = .code }
    }

    private func hint(_ s: String) -> Text { Text(s).foregroundColor(Color.cueDim) }

    private func labelled<F: View>(_ title: String, @ViewBuilder _ content: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(CueType.body(14.4)).foregroundStyle(Color.cueDim)
            content().accessibilityLabel(title)
        }
    }

    private func main(_ title: String, off: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title).font(CueType.body(16, 600)).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(Color.cueInk) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PhonePill(primary: true))
        .disabled(busy || off)
        .opacity(off ? 0.5 : 1)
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
            if let t = try await cue.phoneSignIn(username: username, password: password) { ticket = t }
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
            do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
