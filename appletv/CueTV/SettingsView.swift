import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

// The profile tab: Settings, laid out as on Fire TV. The sections down the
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
        case .playback: return "Subtitles, up next"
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

    // Up next plays the next episode by itself at the end of its count.
    static var autoplay: Bool {
        get { UserDefaults.standard.object(forKey: "autoplay") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoplay") }
    }
}

@MainActor
struct SettingsView: View {
    @EnvironmentObject var cue: Cue
    @State private var section: SettingsSection = .account
    @FocusState private var focusedSection: SettingsSection?

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settings")
                    .font(.system(size: 52, weight: .bold))
                    .padding(.bottom, 28)
                ForEach(SettingsSection.allCases) { s in
                    SectionItem(section: s, selected: s == section)
                        .focused($focusedSection, equals: s)
                }
                Spacer()
            }
            .frame(width: 520)
            .focusSection()

            ZStack(alignment: .topLeading) {
                switch section {
                case .account: AccountSettings()
                case .playback: PlaybackSettings()
                case .about: AboutSettings()
                }
            }
            .id(section)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 24)), removal: .opacity))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .focusSection()
        }
        .padding(.horizontal, 90)
        .padding(.top, 60)
        .background(CueBackdrop())
        .animation(.cueSettle(0.32), value: section)
        // The section the highlight rests on shows on the right.
        .onChange(of: focusedSection) { _, s in
            if let s { section = s }
        }
    }
}

// A section in the list on the left: its name and a line on what's in it.
@MainActor
private struct SectionItem: View {
    let section: SettingsSection
    let selected: Bool

    var body: some View {
        Button {} label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title).font(.system(size: 30, weight: .semibold))
                Text(section.summary).font(.system(size: 22)).opacity(0.65)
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

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color(rgb: 0x0B0C0F) : .white)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(focused ? Color.white : Color.white.opacity(selected ? 0.12 : 0.07))
                )
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.03 : 1)
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 18, y: 10)
                .animation(.cueSettle(0.2), value: focused)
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
            .foregroundStyle(Color(rgb: 0xA6A8AE))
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
    @EnvironmentObject var cue: Cue
    @State private var manage = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 30) {
                AvatarFace(name: cue.profileName, avatar: cue.profileAvatar, color: cue.accentColor)
                VStack(alignment: .leading, spacing: 6) {
                    Text(cue.profileName.isEmpty ? "Profile" : cue.profileName).font(.system(size: 40, weight: .bold))
                    Text(cue.server).font(.system(size: 24)).foregroundStyle(Color(rgb: 0xA6A8AE))
                }
            }
            .padding(.bottom, 26)
            SettingRow(title: "Switch profile", detail: "Watch as someone else in the household.") { cue.switchProfile() }
            SettingRow(title: "Manage profiles and colours", detail: "Add, rename or remove profiles, set PINs, and choose this profile's colours, on your phone.", value: manage ? "Hide code" : "") {
                manage.toggle()
            }
            if manage {
                PhoneCode(path: "/settings/profile",
                          words: "Scan with your phone to open Profile in Cue's Settings. Colours chosen there show here as soon as you come back to Cue.")
                    .transition(.opacity)
            }
            SettingRow(title: "Change server", detail: "Point this Apple TV at another Cue. You'll sign in again.") {
                Task {
                    await cue.signOut()
                    cue.askServer = true
                }
            }
            SettingRow(title: "Sign out", detail: "Sign this Apple TV out of Cue.") {
                Task { await cue.signOut() }
            }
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
                Text(words).font(.system(size: 22)).foregroundStyle(Color(rgb: 0xA6A8AE))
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
    @State private var subs = PlaybackPrefs.subtitles
    @State private var autoplay = PlaybackPrefs.autoplay

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading(text: "Playback on this Apple TV")
            SettingRow(title: "Subtitles",
                       detail: "What a new episode or film starts with. You can still change them while watching: swipe down.",
                       value: subtitleChoices.first { $0.0 == subs }?.1 ?? subs.uppercased()) {
                let i = subtitleChoices.firstIndex { $0.0 == subs } ?? 0
                subs = subtitleChoices[(i + 1) % subtitleChoices.count].0
                PlaybackPrefs.subtitles = subs
            }
            SettingRow(title: "Play the next episode",
                       detail: autoplay ? "As the credits start, the next episode counts down beside them and plays on."
                           : "Up next waits for you to choose Next episode.",
                       value: autoplay ? "By itself" : "When asked") {
                autoplay.toggle()
                PlaybackPrefs.autoplay = autoplay
            }
            Text("Sound: Apple TV plays surround (5.1 or Atmos) wherever the film has it and your speakers can.")
                .font(.system(size: 22))
                .foregroundStyle(Color(rgb: 0xA6A8AE))
                .padding(.top, 12)
        }
    }
}

// ---- About ----

@MainActor
private struct AboutSettings: View {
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
            Text(name).font(.system(size: 26)).foregroundStyle(Color(rgb: 0xA6A8AE)).frame(width: 300, alignment: .leading)
            Text(value).font(.system(size: 26)).lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}
