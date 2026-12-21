import SwiftUI

// The tour (Fire TV's): four slides the first time Cue opens on this Apple
// TV, on what's worth knowing before the first bad version (Other Version
// in the player's controls), Skip Intro and Up next, and subtitles and
// colours. Each has a small drawing of the real control, lit. Settings >
// About > How Cue works shows it again.

enum Tour {
    private static let seen = "tour.v1"
    static var needed: Bool { !UserDefaults.standard.bool(forKey: seen) }
    static func done() { UserDefaults.standard.set(true, forKey: seen) }
}

private struct TourSlide {
    let kicker: String
    let title: String
    let body: [(String, Bool)] // words, with the names of buttons in bold
    let art: Art
    enum Art { case welcome, versions, skip, subtitles }
}

// Words, with every other part in bold.
private func words(_ parts: String...) -> [(String, Bool)] {
    parts.enumerated().map { ($0.element, $0.offset % 2 == 1) }
}

private let slides: [TourSlide] = [
    TourSlide(kicker: "WELCOME", title: "Everything to watch, in one place",
              body: words("Movies, shows and live TV for the whole house, each with your own profile, list and place in every episode. Here are three things worth knowing."),
              art: .welcome),
    TourSlide(kicker: "IF SOMETHING LOOKS WRONG", title: "Try another version",
              body: words("Cue finds several versions of everything. If one is blurry, in the wrong language, out of sync or keeps stopping, click for the player's controls and choose ",
                          "Other Version", ". Cue plays the next one from the same moment."),
              art: .versions),
    TourSlide(kicker: "BINGE-FRIENDLY", title: "Skip the intro, roll into the next",
              body: words("", "Skip Intro", " appears when Cue knows where the intro ends. At the credits, choose the ",
                          "next episode", " or keep watching the credits."),
              art: .skip),
    TourSlide(kicker: "SMALL THINGS, BIG DIFFERENCE", title: "Subtitles, and your own colours",
              body: words("Open the player controls to change ", "Subtitles", " and sound. Your profile's colours and background come from ",
                          "Profile", " in Cue's settings on the web or your phone."),
              art: .subtitles),
]

@MainActor
struct TourView: View {
    @EnvironmentObject var cue: Cue
    let done: () -> Void
    @State private var at = 0
    @State private var forward = true
    @FocusState private var focus: Choice?
    private enum Choice { case back, next }

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(rgb: 0x15211F), Color(rgb: 0x0A0B0E)], center: .center, startRadius: 0, endRadius: 1400)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    let s = slides[at]
                    VStack(alignment: .leading, spacing: 0) {
                        TourArt(art: s.art)
                            .frame(width: 1132, height: 637)
                            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        Text(s.kicker)
                            .font(.system(size: 20, weight: .bold))
                            .tracking(3)
                            .foregroundStyle(cue.accentColor)
                            .padding(.top, 40)
                        Text(s.title)
                            .font(.system(size: 46, weight: .bold))
                            .padding(.top, 10)
                        s.body.reduce(Text("")) { t, part in
                            t + Text(part.0).fontWeight(part.1 ? .semibold : .regular).foregroundColor(part.1 ? .white : .white.opacity(0.72))
                        }
                        .font(.system(size: 26))
                        .lineSpacing(6)
                        .frame(minHeight: 120, alignment: .topLeading)
                        .padding(.top, 14)
                    }
                    .id(at)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(x: forward ? 60 : -60)),
                        removal: .opacity.combined(with: .offset(x: forward ? -40 : 40))))
                }
                HStack(spacing: 12) {
                    ForEach(slides.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == at ? cue.accentColor : Color.white.opacity(0.22))
                            .frame(width: i == at ? 44 : 16, height: 16)
                    }
                    Spacer()
                    Button(at > 0 ? "Back" : "Skip") {
                        if at > 0 { move(-1) } else { finish() }
                    }
                    .buttonStyle(PillStyle())
                    .focused($focus, equals: .back)
                    Button(at == slides.count - 1 ? "Start watching" : at == 0 ? "Show me" : "Next") {
                        if at == slides.count - 1 { finish() } else { move(1) }
                    }
                    .buttonStyle(PillStyle(primary: true))
                    .focused($focus, equals: .next)
                }
                .padding(.top, 34)
                .focusSection()
            }
            .padding(28)
            .frame(width: 1188)
            .background(
                LinearGradient(colors: [Color(rgb: 0x1E2026), Color(rgb: 0x131418)], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 52, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 52, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 2))
            .scaleEffect(0.86)
        }
        .animation(.cueSettle(0.45), value: at)
        .onAppear { focus = .next }
        // Back goes back a slide, and from the first ends the tour.
        .onExitCommand {
            if at > 0 { move(-1) } else { finish() }
        }
    }

    private func move(_ by: Int) {
        forward = by > 0
        at = min(max(at + by, 0), slides.count - 1)
        focus = .next
    }

    private func finish() {
        Tour.done()
        done()
    }
}

// ---- The drawings: small, calm versions of the real screens ----

@MainActor
private struct TourArt: View {
    @EnvironmentObject var cue: Cue
    let art: TourSlide.Art

    var body: some View {
        ZStack {
            Color(rgb: 0x07080B)
            switch art {
            case .welcome: welcome
            case .versions:
                Picture(first: Color(rgb: 0x3D5A73), second: Color(rgb: 0x6B4A3A))
                bar(lit: "Other Version")
            case .skip:
                Picture(first: Color(rgb: 0x9A5B2E), second: Color(rgb: 0x3B2A4F))
                Text("S2 · E4")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(36)
                Text("Skip Intro")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color(rgb: 0x0B0C0F))
                    .padding(.horizontal, 30)
                    .padding(.vertical, 14)
                    .background(Color.white, in: Capsule())
                    .modifier(Ring())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 40)
                    .padding(.bottom, 60)
            case .subtitles:
                Picture(first: Color(rgb: 0x1F5C63), second: Color(rgb: 0x26324F))
                infoPanel
            }
        }
    }

    private var welcome: some View {
        ZStack {
            LinearGradient(colors: [.clear, cue.accentColor.opacity(0.14)], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 20) {
                ForEach([0x2A5A55, 0x2A3F5E, 0x4A2F5E, 0x5E2F45, 0x5E4A2F], id: \.self) { c in
                    RoundedRectangle(cornerRadius: 12)
                        .fill(LinearGradient(colors: [Color(rgb: UInt32(c)), Color.cueBackground], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 160, height: 100)
                }
            }
            .opacity(0.5)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 36)
            Breathing { k in
                Circle()
                    .fill(RadialGradient(colors: [cue.accentColor.opacity(0.4), .clear], center: .center, startRadius: 0, endRadius: 200))
                    .frame(width: 400, height: 400)
                    .scaleEffect(0.85 + 0.3 * k)
            }
            CueMarkShape().fill(cue.accentColor).frame(width: 220, height: 220)
        }
    }

    // The player's controls along the bottom, one of them lit.
    private func bar(lit: String) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                miniButton("Next Episode", "forward.end.fill", lit: false)
                miniButton("Other Version", "rectangle.stack", lit: lit == "Other Version")
                    .modifier(Ring())
                Spacer()
            }
            HStack(spacing: 16) {
                Text("18:42")
                Capsule().fill(Color.white.opacity(0.25)).frame(height: 8)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(Color.white).frame(width: g.size.width * 0.34) }
                    }
                Text("-31:06")
            }
            .font(.system(size: 18))
            .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 44)
        .padding(.bottom, 36)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func miniButton(_ label: String, _ symbol: String, lit: Bool) -> some View {
        Label(label, systemImage: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(lit ? Color(rgb: 0x0B0C0F) : .white)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(lit ? Color.white : Color.white.opacity(0.16), in: Capsule())
    }

    // Apple's info panel, swiped down from the top, with Subtitles lit.
    private var infoPanel: some View {
        HStack(spacing: 14) {
            Text("Info").padding(.horizontal, 22).padding(.vertical, 10)
            Text("Subtitles")
                .foregroundStyle(Color(rgb: 0x0B0C0F))
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(Color.white, in: Capsule())
                .modifier(Ring())
            Text("Audio").padding(.horizontal, 22).padding(.vertical, 10)
        }
        .font(.system(size: 22, weight: .semibold))
        .padding(10)
        .background(.ultraThinMaterial, in: Capsule())
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 40)
    }
}

// A soft picture slowly drifting: two colours glowing on black.
private struct Picture: View {
    let first: Color
    let second: Color

    var body: some View {
        Breathing(duration: 9) { k in
            ZStack {
                RadialGradient(colors: [first, .clear], center: UnitPoint(x: 0.75, y: 0.25), startRadius: 0, endRadius: 700)
                RadialGradient(colors: [second, .clear], center: UnitPoint(x: 0.2, y: 0.6), startRadius: 0, endRadius: 560)
            }
            .scaleEffect(1 + 0.08 * k)
        }
    }
}

// The breathing ring round the control to press.
private struct Ring: ViewModifier {
    @EnvironmentObject var cue: Cue

    func body(content: Content) -> some View {
        content
            .padding(6)
            .overlay {
                Breathing(duration: 1.8, reverses: false) { k in
                    Capsule().stroke(cue.accentColor.opacity(1 - k), lineWidth: 4)
                }
            }
    }
}

// k goes 0 to 1 and back (or 0 to 1 over and over), forever, unless Reduce
// Motion is on.
private struct Breathing<Content: View>: View {
    var duration: Double = 3.6
    var reverses = true
    @ViewBuilder let content: (Double) -> Content
    @State private var k = 0.0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        content(still ? 0.5 : k)
            .onAppear {
                guard !still else { return }
                withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: reverses)) { k = 1 }
            }
    }
}
