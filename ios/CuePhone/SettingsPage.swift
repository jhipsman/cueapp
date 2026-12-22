import SwiftUI

// Settings, laid out as on Cue's phone website: your profile and its
// colours, how playback behaves on this iPhone, the server, and About.

// Choices kept on this iPhone (the player reads them as each film or
// episode starts).
enum PhonePrefs {
    // Play the next episode when one ends.
    static var autoNext: Bool { UserDefaults.standard.object(forKey: "autoNext") as? Bool ?? true }
    // Subtitles at the start: "" (as the film comes), "en" or "off".
    static var subtitles: String { UserDefaults.standard.string(forKey: "subs") ?? "" }
    // Skip intros and recaps without asking.
    static var autoSkip: Bool { UserDefaults.standard.bool(forKey: "autoSkip") }
}

@MainActor
struct SettingsPage: View {
    @EnvironmentObject var cue: Cue
    @AppStorage("autoNext") private var autoNext = true
    @AppStorage("autoSkip") private var autoSkip = false
    @AppStorage("subs") private var subs = ""
    @State private var me: Profile?
    @State private var confirmSignOut = false
    @State private var saving = false

    private static let accents: [(String, String)] = [
        ("Cue white", "#e4e4e7"), ("Cue cyan", "#34d1bf"), ("Ocean", "#3b82f6"), ("Sky", "#38bdf8"),
        ("Violet", "#8b5cf6"), ("Pink", "#ec4899"), ("Red", "#ef4444"), ("Orange", "#f97316"),
        ("Gold", "#eab308"), ("Lime", "#84cc16"), ("Emerald", "#10b981"), ("Silver", "#cbd5e1"),
    ]
    private static let backgrounds: [(String, String)] = [
        ("graphite", "Graphite"), ("midnight", "Midnight"), ("black", "Black"), ("slate", "Slate"), ("tinted", "Tinted"),
    ]
    private static let glows: [(String, String)] = [("off", "Off"), ("soft", "Soft"), ("strong", "Strong")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeading(title: "Settings")
                profileCard
                group("Colours") {
                    VStack(alignment: .leading, spacing: 14) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
                            ForEach(Self.accents, id: \.1) { name, hex in
                                let on = (cue.accent.isEmpty ? "#e4e4e7" : cue.accent).lowercased() == hex
                                Button { save(accent: hex) } label: {
                                    Circle()
                                        .fill(Color(hex: hex) ?? .white)
                                        .frame(width: 36, height: 36)
                                        .overlay(Circle().strokeBorder(Color.white, lineWidth: on ? 3 : 0).padding(-4))
                                        .overlay {
                                            if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.7)) }
                                        }
                                }
                                .accessibilityLabel(name)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        row("Background") {
                            Picker("Background", selection: Binding(get: { cue.themeBackground.isEmpty ? "graphite" : cue.themeBackground },
                                                                    set: { save(background: $0) })) {
                                ForEach(Self.backgrounds, id: \.0) { Text($0.1).tag($0.0) }
                            }
                        }
                        row("Glow") {
                            Picker("Glow", selection: Binding(get: { cue.themeGlow.isEmpty ? "off" : cue.themeGlow },
                                                              set: { save(glow: $0) })) {
                                ForEach(Self.glows, id: \.0) { Text($0.1).tag($0.0) }
                            }
                        }
                        Text("Your colours follow you to Cue on the TV and the web.")
                            .font(CueType.body(12))
                            .foregroundStyle(Color.cueDim)
                    }
                }
                group("Playback") {
                    VStack(spacing: 0) {
                        toggle("Play the next episode automatically", $autoNext)
                        divider
                        toggle("Skip intros and recaps automatically", $autoSkip)
                        divider
                        row("Subtitles") {
                            Picker("Subtitles", selection: $subs) {
                                Text("As the film comes").tag("")
                                Text("English").tag("en")
                                Text("Off").tag("off")
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                group("Account and server") {
                    VStack(spacing: 0) {
                        action("Switch Profile", "person.2") { cue.switchProfile() }
                        divider
                        action("Change Server", "server.rack") { cue.changeServer() }
                        divider
                        action("Sign Out", "rectangle.portrait.and.arrow.right", destructive: true) { confirmSignOut = true }
                    }
                }
                group("About") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            CueLockup(size: 20)
                            Spacer()
                            Text(version).font(CueType.body(13)).foregroundStyle(Color.cueDim)
                        }
                        Text(cue.server.replacingOccurrences(of: "https://", with: ""))
                            .font(CueType.body(13))
                            .foregroundStyle(Color.cueDim)
                        Text("Film and show details and pictures come from TMDB. This product uses the TMDB API but is not endorsed or certified by TMDB.")
                            .font(CueType.body(12))
                            .foregroundStyle(Color.cueDim)
                    }
                }
            }
            .tabBarRoom()
        }
        .background(AmbientBackdrop(tint: nil))
        .cuePage("")
        .confirmationDialog("Sign out of Cue on this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await cue.signOut() } }
        }
        .task {
            if let all = try? await cue.profiles() {
                me = all.profiles.first { $0.id == all.active }
            }
        }
    }

    private var profileCard: some View {
        HStack(spacing: 14) {
            if let me {
                ProfileFace(profile: me, size: 60)
            } else {
                ProfileFace(name: cue.profileName, avatar: cue.profileAvatar, accent: cue.accent, size: 60)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(cue.profileName).font(CueType.display(20, 700))
                Text("Watching on this iPhone").font(CueType.body(13)).foregroundStyle(Color.cueDim)
            }
            Spacer()
            Button("Switch") { cue.switchProfile() }
                .buttonStyle(PhonePill(compact: true))
        }
        .padding(16)
        .background(Color.cuePanel.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
        .padding(.horizontal, 16)
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "Version \(v) (\(b))"
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(CueType.body(12, 700))
                .tracking(0.8)
                .foregroundStyle(Color.cueDim)
                .padding(.horizontal, 4)
            content()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cuePanel.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.06)))
        }
        .padding(.horizontal, 16)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack {
            Text(title).font(CueType.body(15))
            Spacer()
            content().tint(Color.cueDim)
        }
    }

    private func toggle(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title).font(CueType.body(15)) }
            .tint(Color.green)
            .padding(.vertical, 10)
    }

    private func action(_ title: String, _ symbol: String, destructive: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 22)
                Text(title).font(CueType.body(15, 500))
                Spacer()
                if !destructive {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.cueDim)
                }
            }
            .foregroundStyle(destructive ? Color.cueLive : Color.cueText)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // Colours are the profile's, kept on the server (PUT /api/profile/theme).
    private func save(accent: String? = nil, background: String? = nil, glow: String? = nil) {
        let body: [String: Any] = [
            "accent": accent ?? (cue.accent.isEmpty ? "#e4e4e7" : cue.accent),
            "background": background ?? (cue.themeBackground.isEmpty ? "graphite" : cue.themeBackground),
            "glow": glow ?? (cue.themeGlow.isEmpty ? "off" : cue.themeGlow),
        ]
        let before = Theme(accent: cue.accent, background: cue.themeBackground, glow: cue.themeGlow)
        withAnimation(.easeInOut(duration: 0.3)) {
            cue.keepTheme(Theme(accent: body["accent"] as? String, background: body["background"] as? String, glow: body["glow"] as? String))
        }
        Task {
            do {
                let _: Empty = try await cue.send("PUT", "/api/profile/theme", body: body)
            } catch {
                cue.keepTheme(before)
                cue.say("Couldn’t save your colours. Try again.")
            }
        }
    }
}
