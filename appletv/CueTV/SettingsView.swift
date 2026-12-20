import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

// The profile page in the side menu: Settings, laid out as on Fire TV. The sections down the
// left (the one the highlight rests on shows on the right), and right from
// there into its settings: Account and server, Playback, and About.

private enum SettingsSection: String, CaseIterable, Identifiable {
    case account, playback, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: return "Account and server"
        case .playback: return "Playback"
        case .about: return "About"
        }
    }

    var summary: String {
        switch self {
        case .account: return "Profile, server, sign-in"
        case .playback: return "Player, subtitles, reminders"
        case .about: return "Version, how Cue works"
        }
    }
}

// Choices kept on this Apple TV (the player reads them as each film or
// episode starts).
enum PlaybackPrefs {
    // "" (as Apple TV chooses), "en" or "off".
    static var subtitles: String {
        get { UserDefaults.standard.string(forKey: "subs") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "subs") }
    }
}

@MainActor
struct SettingsView: View {
    @EnvironmentObject var cue: Cue
    @State private var section: SettingsSection = .account
    @State private var panel: SettingsSection?
    @Environment(\.pageReady) private var pageReady
    @Environment(\.pageEntry) private var entry
    @FocusState private var firstRow: SettingsSection?
    @FocusState private var focusedSection: SettingsSection?

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settings")
                    .font(.system(size: 52, weight: .bold))
                    .padding(.bottom, 28)
                ForEach(SettingsSection.allCases) { s in
                    SectionItem(section: s, selected: s == section) { enter(s) }
                        .accessibilityIdentifier("settings." + s.rawValue)
                        .focused($focusedSection, equals: s)
                        // Left from a lower option goes back to its own
                        // section, even if another label is closer.
                        .disabled(panel != nil && panel != s)
                        .onMoveCommand { direction in
                            if direction == .right, focusedSection == s { enter(s) }
                        }
                }
                Spacer()
            }
            .frame(width: 520)
            .traceFrame(.sections)
            .focusSection()

            ScrollView(.vertical) {
                Group {
                    switch section {
                    case .account: AccountSettings(firstRow: $firstRow)
                    case .playback: PlaybackSettings(firstRow: $firstRow)
                    case .about: AboutSettings(firstRow: $firstRow)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            // Opening the profile QR code can make the panel taller than
            // the screen. Keep the section picker fixed while rows scroll.
            .id(section)
            .traceFrame(.options)
            .transition(.identity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .focusSection()
            .disabled(panel == nil)
            .task(id: panel) {
                guard let panel, panel == section else { return }
                firstRow = panel
            }
            .onExitCommand { focusedSection = section }
        }
        .padding(.leading, Look.gutter)
        .padding(.trailing, 90)
        .padding(.top, 90)
        .onAppear { pageReady() }
        .onChange(of: entry, initial: true) { _, request in
            if request != nil {
                panel = nil
                focusedSection = section
            }
        }
        .animation(nil, value: section)
        // The section the highlight rests on shows on the right.
        .onChange(of: focusedSection) { _, s in
            if let s {
                panel = nil
                section = s
            }
        }
    }

    private func enter(_ target: SettingsSection) {
        section = target
        panel = target
        CueTrace.note(.settingsEnter)
    }
}

// A section in the list on the left: its name and a line on what's in it.
@MainActor
private struct SectionItem: View {
    let section: SettingsSection
    let selected: Bool
    let enter: () -> Void

    var body: some View {
        Button(action: enter) {
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title).font(.system(size: 30, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(section.summary).font(.system(size: 22)).opacity(0.65).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
        }
        .buttonStyle(SettingButtonStyle(selected: selected))
    }
}

// Settings' buttons: a soft panel, white with dark text when highlighted
// (Fire TV's SettingRow), a touch bigger.
struct SettingButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, selected: selected)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color(rgb: 0x0B0C0F) : .white)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(focused ? Color.white : Color.white.opacity(selected ? 0.12 : 0.07))
                )
                .scaleEffect(still ? 1 : (configuration.isPressed ? 0.98 : focused ? 1.03 : 1))
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 18, y: 10)
                .animation(still ? nil : .cueSettle(0.2), value: focused)
        }
    }
}

// One setting: its name and a line about it on the left, its value on the
// right. Select changes it (to the next choice, or does what it names).
@MainActor
struct SettingRow: View {
    let title: String
    var detail = ""
    var value = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 30, weight: .semibold)).lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 22)).opacity(0.7).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if !value.isEmpty {
                    Text(value).font(.system(size: 28, weight: .bold)).lineLimit(1)
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SettingButtonStyle())
    }
}

private struct Heading: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 22, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(Look.dim)
            .padding(.bottom, 4)
    }
}

// A profile's picture: its colour with its animal (an avatar is "teal" or
// "teal/fox"), or its initial.
@MainActor
struct AvatarFace: View {
    let name: String
    let avatar: String
    let color: Color
    var size: CGFloat = 120

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                let parts = avatar.split(separator: "/", maxSplits: 1).map(String.init)
                if parts.count == 2, let pic = ProfilesView.pictures[parts[1]] {
                    Text(pic).font(.system(size: size * 0.53))
                } else {
                    Text(String(name.prefix(1))).font(.system(size: size * 0.44, weight: .bold)).foregroundStyle(.white)
                }
            }
    }
}

// ---- Account and server ----

@MainActor
private struct AccountSettings: View {
    var firstRow: FocusState<SettingsSection?>.Binding
    @EnvironmentObject var cue: Cue
    @State private var manage = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 30) {
                AvatarFace(name: cue.profileName, avatar: cue.profileAvatar, color: cue.accentColor)
                VStack(alignment: .leading, spacing: 6) {
                    Text(cue.profileName.isEmpty ? "Profile" : cue.profileName).font(.system(size: 40, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(cue.server).font(.system(size: 24)).foregroundStyle(Look.dim).lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.bottom, 26)
            SettingRow(title: "Switch profile", detail: "Watch as someone else in the household.") { cue.switchProfile() }
                .focused(firstRow, equals: .account)
                .accessibilityIdentifier("settings.switch")
            SettingRow(title: "Manage profiles and colours", detail: "Add, rename or remove profiles, set PINs, and choose this profile's colours, on your phone.", value: manage ? "Hide code" : "") {
                manage.toggle()
            }
            .accessibilityIdentifier("settings.manage")
            if manage {
                PhoneCode(path: "/watch/settings/profiles",
                          words: "Scan with your phone to open Profile in Cue's Settings. Colours chosen there show here as soon as you come back to Cue.")
                    .transition(.opacity)
            }
            SettingRow(title: "Change server", detail: "Point this Apple TV at another Cue. You'll sign in again.") {
                Task {
                    await cue.signOut()
                    cue.askServer = true
                }
            }
            .accessibilityIdentifier("settings.server")
            SettingRow(title: "Sign out", detail: "Sign this Apple TV out of Cue.") {
                Task { await cue.signOut() }
            }
            .accessibilityIdentifier("settings.signout")
        }
        .animation(.cueSettle(0.3), value: manage)
    }
}

// A QR code for a page of Cue's, to open on a phone, with a line about it.
@MainActor
struct PhoneCode: View {
    @EnvironmentObject var cue: Cue
    let path: String
    let words: String

    var body: some View {
        HStack(spacing: 34) {
            if let qr = qrCode(cue.server + path) {
                Image(uiImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 200, height: 200)
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("QR code")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("On your phone").font(.system(size: 28, weight: .bold))
                Text(words).font(.system(size: 22)).foregroundStyle(Look.dim)
            }
        }
        .padding(.vertical, 10)
    }
}

func qrCode(_ text: String) -> UIImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(text.utf8)
    f.correctionLevel = "M"
    guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
    return UIImage(cgImage: cg)
}

// ---- Playback ----

private let subtitleChoices: [(String, String)] = [("", "As Apple TV chooses"), ("en", "English"), ("off", "Off")]

@MainActor
private struct PlaybackSettings: View {
    var firstRow: FocusState<SettingsSection?>.Binding
    @EnvironmentObject var cue: Cue
    @State private var subs = PlaybackPrefs.subtitles
    @AppStorage("showReleaseReminders") private var showReleases = true
    @AppStorage("nativePlayer") private var nativePlayer = false
    @AppStorage("autoNext") private var autoNext = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading(text: "Playback on this Apple TV")
            SettingRow(title: "Subtitles",
                       detail: "Choose the starting subtitles for movies and episodes.",
                       value: subtitleChoices.first { $0.0 == subs }?.1 ?? subs.uppercased()) {
                let i = subtitleChoices.firstIndex { $0.0 == subs } ?? 0
                subs = subtitleChoices[(i + 1) % subtitleChoices.count].0
                PlaybackPrefs.subtitles = subs
            }
            .focused(firstRow, equals: .playback)
            .accessibilityIdentifier("settings.subtitles")
            SettingRow(title: "Player controls", detail: "For movies and episodes played in Cue.",
                       value: nativePlayer ? "Apple TV" : "Cue") { nativePlayer.toggle() }
            SettingRow(title: "Autoplay next episode", detail: "Start the next episode at the credits.",
                       value: autoNext ? "On" : "Off") { autoNext.toggle() }
            SettingRow(title: "Release reminders", detail: "Show the Out now row on this Apple TV. Your saved reminders stay on your profile.",
                       value: showReleases ? "On" : "Off") { showReleases.toggle() }
                .accessibilityIdentifier("settings.releases")
                .accessibilityValue(showReleases ? "On" : "Off")
            if Infuse.installed {
                SettingRow(title: "MKV files",
                           detail: "Infuse plays them straight from the link, with no converting on your Cue server, so they don't buffer and you can skip anywhere. Where you got to stays in Infuse.",
                           value: cue.useInfuse ? "Infuse" : "Cue") {
                    cue.useInfuse.toggle()
                }
            }
            Text("Sound: Apple TV plays surround (5.1 or Atmos) wherever the film has it and your speakers can.")
                .font(.system(size: 22))
                .foregroundStyle(Look.dim)
                .padding(.top, 12)
        }
    }
}

// ---- About ----

@MainActor
private struct AboutSettings: View {
    var firstRow: FocusState<SettingsSection?>.Binding
    @EnvironmentObject var cue: Cue
    @State private var serverVersion = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading(text: "About")
            Info(name: "Cue for Apple TV", value: "Version \(Self.appVersion)")
            Info(name: "Cue server", value: [serverVersion.isEmpty ? nil : "Version \(serverVersion)", cue.server].compactMap { $0 }.joined(separator: " · "))
            Info(name: "This Apple TV", value: "tvOS \(UIDevice.current.systemVersion)")
            Heading(text: "Help").padding(.top, 24)
            SettingRow(title: "How Cue works", detail: "The short tour of the remote and the player.") {
                cue.touring = true
            }
            .focused(firstRow, equals: .about)
            .accessibilityIdentifier("settings.tour")
        }
        .task {
            struct Answer: Decodable { let version: String? }
            if let a: Answer = try? await cue.get("/api/version") { serverVersion = a.version ?? "" }
        }
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (build \(b))"
    }
}

private struct Info: View {
    let name: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(name).font(.system(size: 26)).foregroundStyle(Look.dim).frame(width: 300, alignment: .leading)
            Text(value).font(.system(size: 26)).lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}
