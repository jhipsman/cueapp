import SwiftUI

// Settings, in the web app's categories: Account, Sign-in & security,
// Profiles & look, Playback, Privacy, TVs & devices, Alerts, Family, and
// Help & about.

// Choices the player reads as each film or episode starts.
enum PhonePrefs {
    // Play the next episode when one ends (the account's, kept here too).
    static var autoNext: Bool { UserDefaults.standard.object(forKey: "autoNext") as? Bool ?? true }
    // Subtitles at the start: "" (as the film comes), "en" or "off".
    static var subtitles: String { UserDefaults.standard.string(forKey: "subs") ?? "" }
    // Skip intros and recaps without asking.
    static var autoSkip: Bool { UserDefaults.standard.bool(forKey: "autoSkip") }
}

enum SettingsSection: String, Hashable, CaseIterable {
    case account, security, profiles, playback, privacy, devices, alerts, family, help

    var title: String {
        switch self {
        case .account: return "Account"
        case .security: return "Sign-in & security"
        case .profiles: return "Profiles & look"
        case .playback: return "Playback"
        case .privacy: return "Privacy"
        case .devices: return "TVs & devices"
        case .alerts: return "Alerts"
        case .family: return "Family"
        case .help: return "Help & about"
        }
    }

    var icon: String {
        switch self {
        case .account: return "user"
        case .security: return "shield"
        case .profiles: return "grid"
        case .playback: return "play"
        case .privacy: return "eye-off"
        case .devices: return "tv"
        case .alerts: return "mail"
        case .family: return "heart"
        case .help: return "info"
        }
    }
}

@MainActor
struct SettingsPage: View {
    @EnvironmentObject var family: Household

    var body: some View {
        CuePage {
            Text("Settings")
                .font(CueType.display(32, 800))
                .padding(.horizontal, 28)
                .padding(.top, 14)
                .padding(.bottom, 14)
            ForEach(SettingsSection.allCases.filter { $0 != .family || family.owner }, id: \.self) { s in
                NavigationLink(value: PhoneRoute.section(s)) {
                    HStack(spacing: 14) {
                        CueIcon(s.icon, size: 18)
                        Text(s.title).font(CueType.body(16, 600))
                        Spacer(minLength: 0)
                        CueIcon("chevron-right", size: 16).opacity(0.5)
                    }
                    .foregroundStyle(Color.cueDim)
                    .padding(.horizontal, 28)
                    .frame(height: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

// ---- A category ----

@MainActor
struct SettingsSectionPage: View {
    let section: SettingsSection

    var body: some View {
        CuePage(back: "Settings") {
            VStack(alignment: .leading, spacing: 0) {
                Text(section.title).font(CueType.display(24, 750)).padding(.top, 6).padding(.bottom, 8)
                switch section {
                case .account: AccountSettings()
                case .security: SecuritySettings()
                case .profiles: ProfileSettings()
                case .playback: PlaybackSettings()
                case .privacy: PrivacySettings()
                case .devices: DeviceSettings()
                case .alerts: AlertSettings()
                case .family: FamilySettings()
                case .help: HelpSettings()
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var text = ""
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(CueType.body(16, 700)).foregroundStyle(Color.cueText)
                if !text.isEmpty {
                    Text(text).font(CueType.body(13.6)).lineSpacing(2).foregroundStyle(Color.cueDim)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            control().fixedSize()
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { Color.white.opacity(0.07).frame(height: 1) }
    }
}

extension SettingsRow where Control == EmptyView {
    init(title: String, text: String = "") {
        self.init(title: title, text: text) { EmptyView() }
    }
}

private struct Note: View {
    let text: String
    var ok = false

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(CueType.body(14.4))
                .foregroundStyle(ok ? Color(rgb: 0x4ADE80) : Color(rgb: 0xF87171))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
        }
    }
}

struct FieldLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(CueType.body(16))
            .foregroundStyle(Color.cueText)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
    }
}

private struct Told: Equatable { var text = ""; var ok = false }

@MainActor
private struct AccountSettings: View {
    @EnvironmentObject var cue: Cue
    @State private var username = ""
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var told = Told()
    @State private var busy = false
    @State private var leaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: username.isEmpty ? cue.profileName : username, text: username.isEmpty ? "" : "Signed in as \(username)")
            VStack(alignment: .leading, spacing: 10) {
                Text("Change password").font(CueType.body(16, 700))
                SecureField("", text: $current, prompt: hint("Current password")).textContentType(.password).modifier(FieldLook())
                SecureField("", text: $new, prompt: hint("New password")).textContentType(.newPassword).modifier(FieldLook())
                SecureField("", text: $again, prompt: hint("New password again")).textContentType(.newPassword).modifier(FieldLook())
                Note(text: told.text, ok: told.ok)
                Button(busy ? "Changing…" : "Change password", action: change)
                    .buttonStyle(PhonePill(primary: true, compact: true))
                    .disabled(busy || current.isEmpty || new.count < 8)
                    .opacity(current.isEmpty || new.count < 8 ? 0.5 : 1)
            }
            .padding(.vertical, 16)
            .overlay(alignment: .bottom) { Color.white.opacity(0.07).frame(height: 1) }
            SettingsRow(title: "Sign out", text: "Signs this iPhone out. Your profiles and settings stay.") {
                Button("Sign out") { leaving = true }.buttonStyle(PhonePill(compact: true))
            }
            SettingsRow(title: "Server", text: cue.server.replacingOccurrences(of: "https://", with: "")) {
                Button("Change") { cue.changeServer() }.buttonStyle(PhonePill(compact: true))
            }
        }
        .task { if let me: Me = try? await cue.get("/api/auth/me") { username = me.username ?? "" } }
        .confirmationDialog("Sign out of Cue on this iPhone?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await cue.signOut() } }
        }
    }

    private func hint(_ s: String) -> Text { Text(s).foregroundColor(Color.cueDim) }

    private func change() {
        guard new == again else { told = Told(text: "The new passwords don’t match."); return }
        busy = true
        told = Told()
        Task {
            do {
                let _: Empty? = try await cue.send("POST", "/api/auth/change-password", body: ["currentPassword": current, "newPassword": new])
                current = ""; new = ""; again = ""
                told = Told(text: "Password changed.", ok: true)
            } catch { told = Told(text: error.localizedDescription) }
            busy = false
        }
    }
}

@MainActor
private struct SecuritySettings: View {
    struct Status: Decodable { let on: Bool; let backupLeft: Int? }
    struct Setup: Decodable { let secret: String; let uri: String }
    struct Codes: Decodable { let backupCodes: [String] }
    private enum Asking { case off, backup }

    @EnvironmentObject var cue: Cue
    @Environment(\.openURL) private var openURL
    @State private var state: Status?
    @State private var setup: Setup?
    @State private var codes: [String]?
    @State private var code = ""
    @State private var password = ""
    @State private var asking: Asking?
    @State private var problem = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let state {
                SettingsRow(title: "Two-step sign-in", text: state.on
                    ? "On. Signing in asks for a code from your authenticator app. \(state.backupLeft ?? 0) backup \(state.backupLeft == 1 ? "code" : "codes") left."
                    : "After your password, Cue also asks for a code from an authenticator app, such as this iPhone’s Passwords. A stolen password alone then can’t get in.") {
                    if !state.on, setup == nil {
                        Button("Turn on") { run { setup = try await cue.send("POST", "/api/auth/two-step/start", body: [:]) } }
                            .buttonStyle(PhonePill(primary: true, compact: true))
                    }
                }
                if let codes { backup(codes) } else if let setup { steps(setup) } else if state.on { manage }
            } else if problem.isEmpty {
                Skeleton().frame(height: 80)
            }
            Note(text: problem)
            SettingsRow(title: "Signing a TV in", text: "TVs sign in with a code your phone confirms, so they don’t need a code of their own.")
        }
        .disabled(busy)
        .task { await load() }
    }

    private func steps(_ s: Setup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DimText("Add Cue to your authenticator app, then type the six-digit code it shows.")
            if let u = URL(string: s.uri) {
                Button("Open in Passwords or your app") { openURL(u) }.buttonStyle(PhonePill(compact: true))
            }
            Text("Or type this key: \(s.secret)").font(CueType.body(14.4)).textSelection(.enabled)
            TextField("", text: $code, prompt: Text("123456").foregroundColor(Color.cueDim))
                .keyboardType(.numberPad).textContentType(.oneTimeCode).modifier(FieldLook())
            HStack(spacing: 10) {
                Button("Turn on") {
                    run {
                        let c: Codes = try await cue.send("POST", "/api/auth/two-step/confirm", body: ["code": code])
                        codes = c.backupCodes
                        setup = nil
                        code = ""
                    }
                }
                .buttonStyle(PhonePill(primary: true, compact: true))
                .disabled(code.count != 6)
                Button("Cancel") { setup = nil; code = "" }.buttonStyle(PhonePill(compact: true))
            }
        }
        .padding(.vertical, 16)
    }

    private func backup(_ list: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your backup codes").font(CueType.body(16, 700))
            DimText("If you lose your phone, each of these signs you in once instead of a code. Keep them somewhere safe; they won’t be shown again.")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(list, id: \.self) { Text($0).font(.system(size: 15, design: .monospaced)).textSelection(.enabled) }
            }
            HStack(spacing: 10) {
                Button("Copy") { UIPasteboard.general.string = list.joined(separator: "\n") }.buttonStyle(PhonePill(compact: true))
                Button("I’ve saved them") { codes = nil; Task { await load() } }.buttonStyle(PhonePill(primary: true, compact: true))
            }
        }
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var manage: some View {
        if let asking {
            VStack(alignment: .leading, spacing: 10) {
                SecureField("", text: $password, prompt: Text("Your password").foregroundColor(Color.cueDim)).textContentType(.password).modifier(FieldLook())
                HStack(spacing: 10) {
                    Button(asking == .off ? "Turn off" : "Make new codes") {
                        run {
                            if asking == .off {
                                let _: Empty? = try await cue.send("POST", "/api/auth/two-step/off", body: ["password": password])
                            } else {
                                let c: Codes = try await cue.send("POST", "/api/auth/two-step/backup", body: ["password": password])
                                codes = c.backupCodes
                            }
                            password = ""
                            self.asking = nil
                            await load()
                        }
                    }
                    .buttonStyle(PhonePill(primary: true, compact: true))
                    .disabled(password.isEmpty)
                    Button("Cancel") { self.asking = nil; password = "" }.buttonStyle(PhonePill(compact: true))
                }
            }
            .padding(.vertical, 16)
        } else {
            HStack(spacing: 10) {
                Button("New backup codes") { asking = .backup }.buttonStyle(PhonePill(compact: true))
                Button("Turn off") { asking = .off }.buttonStyle(PhonePill(compact: true))
            }
            .padding(.vertical, 16)
        }
    }

    private func load() async {
        do { state = try await cue.get("/api/auth/two-step") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        problem = ""
        Task {
            do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
            busy = false
        }
    }
}

@MainActor
private struct ProfileSettings: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var family: Household

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: cue.profileName, text: "The profile you’re watching as.") {
                ProfileFace(name: cue.profileName, avatar: cue.profileAvatar, size: 40)
            }
            if family.several {
                SettingsRow(title: "Switch profile") {
                    Button("Switch") { cue.switchProfile() }.buttonStyle(PhonePill(compact: true))
                }
            }
            if family.owner {
                SettingsRow(title: "Manage profiles", text: "Add, rename or remove profiles, and change their pictures.") {
                    Button("Manage") { nav.go(.manage) }.buttonStyle(PhonePill(compact: true))
                }
            }
            SettingsRow(title: "Colors", text: "This profile’s colors, on the web, on this iPhone and on the TV apps.") {
                Button("Change") { nav.go(.colours) }.buttonStyle(PhonePill(compact: true))
            }
        }
    }
}

@MainActor
private struct PlaybackSettings: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @AppStorage("autoNext") private var autoNext = true
    @AppStorage("autoSkip") private var autoSkip = false
    @AppStorage("subs") private var subs = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Play the next episode automatically", text: "As the credits start, the next episode counts down beside them and plays straight on.") {
                CueSwitch(title: "Play the next episode automatically", on: Binding(get: { autoNext }, set: { save($0) }))
            }
            SettingsRow(title: "Skip intros and recaps", text: "Without asking, on this iPhone.") {
                CueSwitch(title: "Skip intros and recaps", on: $autoSkip)
            }
            SettingsRow(title: "Streaming quality", text: "The picture to aim for, and how big a file may be.") {
                Button("Change") { nav.go(.quality) }.buttonStyle(PhonePill(compact: true))
            }
            SettingsRow(title: "Subtitles", text: "How a film starts on this iPhone. Change them in the player with CC.") {
                PickPill(options: [("", "As it comes"), ("en", "English"), ("off", "Off")], value: $subs)
            }
        }
        .task {
            if let p: [String: String] = try? await cue.get("/api/me/prefs"), let v = p["autoplayNext"] { autoNext = v != "0" }
        }
    }

    private func save(_ on: Bool) {
        autoNext = on
        Task {
            do { let _: [String: String]? = try await cue.send("PUT", "/api/me/prefs", body: ["autoplayNext": on ? "1" : "0"]) }
            catch is CancellationError {}
            catch { autoNext = !on; cue.say(error.localizedDescription) }
        }
    }
}

@MainActor
private struct PrivacySettings: View {
    @EnvironmentObject var cue: Cue
    @State private var sure = false
    @State private var told = Told()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "What Cue keeps", text: "What each profile has watched and how far, for Continue Watching and Your year. It’s kept on your own server, and only your household’s accounts can see it.")
            SettingsRow(title: "Clear \(cue.profileName)’s watch history", text: "Empties Continue Watching and forgets what this profile has watched. Other profiles keep theirs.") {
                Button("Clear") { sure = true }.buttonStyle(PhonePill(compact: true))
            }
            Note(text: told.text, ok: told.ok)
        }
        .confirmationDialog("Clear everything \(cue.profileName) has watched? This can’t be undone.", isPresented: $sure, titleVisibility: .visible) {
            Button("Clear watch history", role: .destructive) {
                Task {
                    do {
                        let _: Empty? = try await cue.send("DELETE", "/api/watch/history", body: nil)
                        cue.homeChanges += 1
                        told = Told(text: "Watch history cleared.", ok: true)
                    } catch { told = Told(text: error.localizedDescription) }
                }
            }
        }
    }
}

@MainActor
private struct DeviceSettings: View {
    @EnvironmentObject var cue: Cue
    @State private var code = ""
    @State private var linked = Told()
    @State private var others = Told()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Sign in a TV", text: "Open Cue on the TV and type the code it shows here. Only do this for a TV in front of you.")
            HStack(spacing: 10) {
                TextField("", text: $code, prompt: Text("Code on the TV").foregroundColor(Color.cueDim))
                    .modifier(FieldLook())
                    .onChange(of: code) { _, v in
                        let tidy = String(v.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
                        if tidy != v { code = tidy }
                    }
                Button("Sign in the TV") {
                    Task {
                        do {
                            let _: Empty? = try await cue.send("POST", "/api/auth/tv-link/approve", body: ["code": code])
                            code = ""
                            linked = Told(text: "The TV is signed in. Pick your profile on it.", ok: true)
                        } catch { linked = Told(text: error.localizedDescription) }
                    }
                }
                .buttonStyle(PhonePill(primary: true, compact: true))
                .disabled(code.count != 6)
                .opacity(code.count == 6 ? 1 : 0.5)
            }
            .padding(.vertical, 14)
            Note(text: linked.text, ok: linked.ok)
            SettingsRow(title: "Sign out everywhere else", text: "Signs your account out of every other browser, phone and TV. Use it after signing in on someone else’s device.") {
                Button("Sign out others") {
                    Task {
                        struct Answer: Decodable { let signedOut: Int }
                        do {
                            let a: Answer = try await cue.send("POST", "/api/auth/sign-out-others", body: [:])
                            others = Told(text: a.signedOut > 0 ? "Signed out of \(a.signedOut) other \(a.signedOut == 1 ? "place" : "places")." : "You weren’t signed in anywhere else.", ok: true)
                        } catch { others = Told(text: error.localizedDescription) }
                    }
                }
                .buttonStyle(PhonePill(compact: true))
            }
            Note(text: others.text, ok: others.ok)
        }
    }
}

private struct AlertSettings: View {
    var body: some View {
        SettingsRow(title: "Alerts on this iPhone",
                    text: "What you asked to be told about shows at the top of Home once it’s out. This app can’t send alerts to your Lock Screen yet. Until it can, Cue added to your Home Screen from Safari does.")
    }
}

@MainActor
private struct FamilySettings: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Family code and invites", text: "The code your family types to make their own accounts, and invite links. Opens in Safari.") { web("/settings/profile") }
            SettingsRow(title: "Accounts", text: "Everyone’s accounts: reset a password, change what one may do, or remove one. Opens in Safari.") { web("/settings/profile") }
        }
    }

    @ViewBuilder
    private func web(_ path: String) -> some View {
        if let u = cue.url(path) { Link("Open", destination: u).buttonStyle(PhonePill(compact: true)) }
    }
}

@MainActor
private struct HelpSettings: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var family: Household
    @State private var server = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Your year in Cue", text: "What you’ve watched this year.") {
                Button("Open") { nav.go(.year) }.buttonStyle(PhonePill(compact: true))
            }
            if family.owner {
                SettingsRow(title: "Server settings", text: "Streaming sources, keys and the server itself. Opens in Safari.") {
                    if let u = cue.url("/settings/streaming") { Link("Open", destination: u).buttonStyle(PhonePill(compact: true)) }
                }
            }
            SettingsRow(title: "Version", text: Self.app + (server.isEmpty ? "" : "\nServer \(server)"))
            SettingsRow(title: "Film and show details", text: "From TMDB. This product uses the TMDB API but is not endorsed or certified by TMDB.")
        }
        .task {
            struct Version: Decodable { let version: String }
            if let v: Version = try? await cue.get("/api/version") { server = v.version }
        }
    }

    private static var app: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "Cue for iPhone \(v) (\(b))"
    }
}

// ---- Choices in a list ----

struct OptionButton<Sample: View>: View {
    let title: String
    var hint = ""
    let on: Bool
    let action: () -> Void
    @ViewBuilder let sample: () -> Sample

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                sample()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(CueType.body(16, 600))
                    if !hint.isEmpty { Text(hint).font(CueType.body(12.8)).foregroundStyle(Color.cueDim) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.cueText)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .background(Color.white.opacity(on ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.cueAccent : Color.white.opacity(0.1), lineWidth: on ? 2 : 1))
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension OptionButton where Sample == EmptyView {
    init(title: String, hint: String = "", on: Bool, action: @escaping () -> Void) {
        self.init(title: title, hint: hint, on: on, action: action) { EmptyView() }
    }
}

// ---- Colors ----

// The profile's color, glow and background. The app changes as you pick;
// Save keeps it for the profile on every device.
@MainActor
struct ColoursPage: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @State private var before: Theme?
    @State private var saved = false
    @State private var busy = false

    private static let accents: [(String, String)] = [
        ("Cue white", "#e4e4e7"), ("Cue cyan", "#34d1bf"), ("Ocean", "#3b82f6"), ("Sky", "#38bdf8"),
        ("Violet", "#8b5cf6"), ("Pink", "#ec4899"), ("Red", "#ef4444"), ("Orange", "#f97316"),
        ("Gold", "#eab308"), ("Lime", "#84cc16"), ("Emerald", "#10b981"), ("Silver", "#cbd5e1"),
    ]
    private static let pair = [GridItem(.flexible(), spacing: 10), GridItem(.flexible())]
    private static let glows = [("off", "Off"), ("soft", "Soft"), ("strong", "Strong")]
    private static let backgrounds: [(String, String, String, UInt32)] = [
        ("graphite", "Graphite", "Cue’s own neutral grays", 0x0B0B0C), ("midnight", "Midnight", "A cool, slightly blue gray", 0x101114),
        ("black", "Black", "True black, best on OLED", 0x000000), ("slate", "Slate", "Deep blue-gray", 0x0E1522),
        ("tinted", "Tinted", "A hint of your color", 0x14161A),
    ]

    private var accent: String { cue.accent.isEmpty ? "#e4e4e7" : cue.accent.lowercased() }
    private var glow: String { cue.themeGlow.isEmpty ? "off" : cue.themeGlow }
    private var background: String { cue.themeBackground.isEmpty ? "graphite" : cue.themeBackground }

    var body: some View {
        CuePage(back: "Back") {
            VStack(alignment: .leading, spacing: 14) {
                (Text("Colors").font(CueType.display(27.2, 600)) + Text("  for \(cue.profileName)").font(CueType.body(16)).foregroundColor(Color.cueDim))
                preview
                heading("Color")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
                    ForEach(Self.accents, id: \.1) { name, hex in
                        Button { set(accent: hex) } label: {
                            Circle().fill(Color(hex: hex) ?? .white)
                                .frame(width: 44, height: 44)
                                .overlay { if accent == hex { CueIcon("check", size: 18, line: 3).foregroundStyle(Color(rgb: 0x101113)) } }
                                .overlay(Circle().strokeBorder(.white, lineWidth: accent == hex ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(accent == hex ? .isSelected : [])
                    }
                    anyColour
                }
                heading("Glow")
                LazyVGrid(columns: Self.pair, spacing: 10) {
                    ForEach(Self.glows, id: \.0) { value, name in
                        OptionButton(title: name, on: glow == value) { set(glow: value) } sample: {
                            Circle().fill(Color.cueAccent).frame(width: 22, height: 22)
                                .shadow(color: Color.cueAccent.opacity(value == "off" ? 0 : value == "soft" ? 0.45 : 0.9), radius: value == "strong" ? 12 : 7)
                        }
                    }
                }
                heading("Background")
                LazyVGrid(columns: Self.pair, spacing: 10) {
                    ForEach(Self.backgrounds, id: \.0) { value, name, hint, colour in
                        OptionButton(title: name, hint: hint, on: background == value) { set(background: value) } sample: {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(rgb: colour)).frame(width: 34, height: 34)
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.2)))
                        }
                    }
                }
                HStack(spacing: 12) {
                    Button(busy ? "Saving…" : "Save", action: save).buttonStyle(PhonePill(primary: true)).disabled(busy)
                    Button("Cue’s own colors") { set(accent: "#e4e4e7", glow: "off", background: "graphite") }.buttonStyle(PhonePill())
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 16)
        }
        .onAppear { if before == nil { before = Theme(accent: cue.accent, background: cue.themeBackground, glow: cue.themeGlow) } }
        .onDisappear { if !saved, let before { cue.keepTheme(before) } }
    }

    // Any color, from the system's picker under Cue's own rainbow dot.
    private var anyColour: some View {
        let own = Self.accents.contains { $0.1 == accent }
        return ColorPicker("Any color", selection: Binding(get: { Color.cueAccent }, set: { set(accent: Self.hex($0)) }), supportsOpacity: false)
            .labelsHidden()
            .scaleEffect(1.5)
            .frame(width: 44, height: 44)
            .overlay {
                Circle().fill(own ? AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)) : AnyShapeStyle(Color.cueAccent))
                    .overlay { CueIcon(own ? "plus" : "check", size: 18).foregroundStyle(own ? Color.white : Color.cueOnAccent) }
                    .overlay(Circle().strokeBorder(.white, lineWidth: own ? 0 : 3).padding(-4))
                    .allowsHitTesting(false)
            }
    }

    private static func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        func part(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", part(r), part(g), part(b))
    }

    private var preview: some View {
        HStack(spacing: 16) {
            CueLockup(height: 28)
            Button {} label: { IconLabel("Play", "play") }.buttonStyle(PhonePill(primary: true, compact: true)).disabled(true)
            Spacer(minLength: 0)
            Text("Live").font(CueType.body(13, 700)).foregroundStyle(Color.cueOnAccent).padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(Color.cueAccent))
        }
        .padding(18)
        .background(Color.cuePanel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }

    private func heading(_ s: String) -> some View { Text(s).font(CueType.body(16, 600)).foregroundStyle(Color.cueDim).padding(.top, 14) }

    private func set(accent a: String? = nil, glow g: String? = nil, background b: String? = nil) {
        withAnimation(.easeInOut(duration: 0.3)) {
            cue.keepTheme(Theme(accent: a ?? accent, background: b ?? background, glow: g ?? glow))
        }
    }

    private func save() {
        busy = true
        Task {
            do {
                let _: Empty? = try await cue.send("PUT", "/api/profile/theme", body: ["accent": accent, "background": background, "glow": glow])
                saved = true
                nav.back()
            } catch { cue.say(error.localizedDescription) }
            busy = false
        }
    }
}

// ---- Streaming quality ----

struct StreamPrefs: Codable, Equatable {
    var quality: String
    var size: String
    var remux: String
    var hdr: String
    var dolbyVision: String
    var efficient: Bool
    var lightSound: Bool
    var services: [String]?
    var readyOnly: String?
    var pickVersion: String? // "list": Play shows every version found to pick from
}

@MainActor
struct QualityPage: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @State private var prefs: StreamPrefs?
    @State private var problem = ""

    var body: some View {
        CuePage(back: "Back") {
            VStack(alignment: .leading, spacing: 10) {
                PageTitle(text: "Streaming quality")
                DimText("How \(cue.profileName) wants a version picked on Play, on every device.")
                if let p = prefs {
                    SectionTitle(text: "Choosing a version", size: 18).padding(.top, 18).padding(.bottom, 2)
                    toggle("Pick version myself", "Play shows every version Cue found, with its picture, sound, size and where it came from, and you pick one. Off, Play picks the best by the choices below.",
                           p.pickVersion == "list") { prefs?.pickVersion = p.pickVersion == "list" ? "auto" : "list" }
                    choices("Picture", p.quality, [("4k", "4K", "The sharpest, on a 4K TV"), ("1080p", "1080p", "Full HD, lighter on the connection"),
                                                   ("720p", "720p", "For a slow connection or a small screen")]) { prefs?.quality = $0 }
                    choices("File size", p.size, [("smart", "Smart", "The size streaming services use: as sharp, starts fast, no stutter"), ("10", "Up to 10 GB", "For a two-hour film"),
                                                  ("20", "Up to 20 GB", "For a two-hour film"), ("30", "Up to 30 GB", "For a two-hour film"), ("50", "Up to 50 GB", "For a two-hour film"),
                                                  ("any", "Any size", "The add-on’s own order, often the biggest file first")]) { prefs?.size = $0 }
                    choices("Dolby Vision", p.dolbyVision, [("prefer", "Prefer", "Your TV shows Dolby Vision well"), ("allow", "Allow", "Either way"),
                                                            ("avoid", "Avoid", "Colours look off on your TV")]) { prefs?.dolbyVision = $0 }
                    SectionTitle(text: "Prefer", size: 18).padding(.top, 18).padding(.bottom, 2)
                    toggle("HDR", "Brighter, richer colours on a 4K HDR TV", p.hdr == "prefer") { prefs?.hdr = p.hdr == "prefer" ? "any" : "prefer" }
                    toggle("Skip Remux", "Blu-ray copies of 40–80 GB: slow to start, little sharper", p.remux == "avoid") { prefs?.remux = p.remux == "avoid" ? "allow" : "avoid" }
                    toggle("HEVC and AV1", "The same picture in about half the size", p.efficient) { prefs?.efficient.toggle() }
                    toggle("Dolby Digital Plus and Atmos", "Over TrueHD and DTS-HD, which most TVs can’t send to speakers", p.lightSound) { prefs?.lightSound.toggle() }
                    SectionTitle(text: "My services", size: 18).padding(.top, 18)
                    DimText("The streaming services you pay for. Titles on them get a Watch on button, and Cue doesn’t fetch them ahead of time.")
                    ForEach(Self.services, id: \.0) { key, name in
                        let have = p.services ?? []
                        toggle(name, "", have.contains(key)) { prefs?.services = have.contains(key) ? have.filter { $0 != key } : have + [key] }
                    }
                    HStack(spacing: 12) {
                        Button("Save", action: save).buttonStyle(PhonePill(primary: true))
                        Button("Cue’s recommended") {
                            prefs = StreamPrefs(quality: "4k", size: "smart", remux: "avoid", hdr: "prefer", dolbyVision: "allow", efficient: true, lightSound: true, services: p.services,
                                                readyOnly: p.readyOnly, pickVersion: p.pickVersion)
                        }
                        .buttonStyle(PhonePill())
                    }
                    .padding(.top, 16)
                } else if problem.isEmpty {
                    Skeleton().frame(height: 220).padding(.top, 20)
                }
                Note(text: problem)
            }
            .padding(.horizontal, 16)
        }
        .task {
            do { prefs = try await cue.get("/api/profile/streaming") }
            catch is CancellationError {}
            catch { problem = error.localizedDescription }
        }
    }

    private static let services = [("netflix", "Netflix"), ("prime", "Prime Video"), ("disney", "Disney+"), ("max", "Max"),
                                   ("hulu", "Hulu"), ("peacock", "Peacock"), ("paramount", "Paramount+"), ("appletv", "Apple TV+")]

    private func toggle(_ title: String, _ hint: String, _ on: Bool, _ flip: @escaping () -> Void) -> some View {
        OptionButton(title: title, hint: hint, on: on, action: flip) { CueIcon(on ? "check" : "plus", size: 16) }
    }

    @ViewBuilder
    private func choices(_ title: String, _ value: String, _ list: [(String, String, String)], _ pick: @escaping (String) -> Void) -> some View {
        SectionTitle(text: title, size: 18).padding(.top, 18).padding(.bottom, 2)
        ForEach(list, id: \.0) { c in
            OptionButton(title: c.1, hint: c.2, on: value == c.0) { pick(c.0) }
        }
    }

    private func save() {
        guard let prefs, let data = try? JSONEncoder().encode(prefs),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        Task {
            do {
                let _: Empty? = try await cue.send("PUT", "/api/profile/streaming", body: body)
                cue.keepPickVersion(prefs.pickVersion == "list")
                nav.back()
            } catch { problem = error.localizedDescription }
        }
    }
}
