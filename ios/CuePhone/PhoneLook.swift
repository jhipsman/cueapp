import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// Cue's look on a phone, measured from the web app at the same size: the
// type, colours, glass, buttons, pictures and cards every page is made of.

// ---- Type ----

enum CueType {
    private static let cache = NSCache<NSString, UIFont>()

    // Headings and titles (Sora).
    static func display(_ size: CGFloat, _ weight: CGFloat = 600) -> Font {
        Font(uiDisplay(size, weight) as CTFont)
    }

    // Everything else (IBM Plex Sans).
    static func body(_ size: CGFloat, _ weight: CGFloat = 400) -> Font {
        Font(uiBody(size, weight) as CTFont)
    }

    static func uiBody(_ size: CGFloat, _ weight: CGFloat = 400) -> UIFont { font("IBMPlexSans-Regular", size, weight) }
    static func uiDisplay(_ size: CGFloat, _ weight: CGFloat = 600) -> UIFont { font("Sora-Regular", size, weight) }

    // The fonts are variable: one file, any weight along its 'wght' axis.
    private static func font(_ name: String, _ size: CGFloat, _ weight: CGFloat) -> UIFont {
        let key = "\(name)-\(size)-\(weight)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let wght = 0x7767_6874 // 'wght'
        let attributes: [UIFontDescriptor.AttributeName: Any] = [
            .name: name,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: weight],
        ]
        let made = UIFont(descriptor: UIFontDescriptor(fontAttributes: attributes), size: size)
        cache.setObject(made, forKey: key)
        return made
    }
}

// ---- Colours ----

extension Cue {
    // The profile's colour, or Cue's own soft white.
    var accentColor: Color { Color(hex: accent) ?? .cueWhite }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static let cueWhite = Color(rgb: 0xE4E4E7)
    static let cueText = Color(rgb: 0xF4F4F5)
    static let cueDim = Color(rgb: 0xA6A8AE)
    static let cueInk = Color(rgb: 0x0B0C0F)
    static let cueLive = Color(rgb: 0xE5484D)
    static var cueAccent: Color { CueLook.accent }
    static var cueBackground: Color { CueLook.backgroundColor }
    static var cuePanel: Color { CueLook.panelColor }

    // Words on the accent: dark on a light colour, white on a dark one.
    @MainActor static var cueOnAccent: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(CueLook.accent).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.55 ? Color(rgb: 0x101113) : .white
    }
}

extension LinearGradient {
    // CSS's 135deg: corner to corner.
    static func corner(_ colours: [Color]) -> LinearGradient {
        LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func corner(_ from: UInt32, _ to: UInt32) -> LinearGradient { corner([Color(rgb: from), Color(rgb: to)]) }
}

extension Animation {
    // Quick to start, settling gently into place (Fire TV's Settle).
    static func cueSettle(_ duration: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: duration) }
}

// ---- Glass ----

// The web app's glass: the page blurred behind a dark tint, a bright line
// along the top edge and a soft shadow.
struct Glass: ViewModifier {
    var radius: CGFloat = 30

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color(rgb: 0x1C1E24).opacity(0.42)))
                    .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
            }
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.13), .white.opacity(0.13)],
                                                       startPoint: .top, endPoint: .bottom)))
            .clipShape(shape)
    }
}

extension View {
    func glass(_ radius: CGFloat = 30) -> some View { modifier(Glass(radius: radius)) }
}

// ---- Buttons ----

// A rounded pill: white with dark words for the main action, a soft
// see-through one otherwise. Small ones sit in rows and lists.
struct PhonePill: ButtonStyle {
    var primary = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(PillLabel())
            .font(CueType.body(compact ? 14.4 : 16))
            .lineLimit(1)
            .padding(.horizontal, compact ? 14 : 24)
            .frame(minHeight: compact ? 40 : 46)
            .foregroundStyle(primary ? Color.cueInk : Color.white)
            .background(Capsule().fill(Color.white.opacity(primary ? 0.95 : 0.16)))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.cueSettle(0.2), value: configuration.isPressed)
    }
}

private struct PillLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}

// A pill's words with a Cue icon in front.
struct IconLabel: View {
    let text: String
    let icon: String
    var size: CGFloat = 16

    init(_ text: String, _ icon: String, size: CGFloat = 16) {
        self.text = text
        self.icon = icon
        self.size = size
    }

    var body: some View {
        HStack(spacing: 8) {
            CueIcon(icon, size: size)
            Text(text)
        }
    }
}

// A round button with an icon (My List, thumbs, Not for me), filled white
// when it's on.
struct RoundIcon: View {
    let icon: String
    var on = false
    var size: CGFloat = 20
    var line: CGFloat = 2
    var label = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CueIcon(icon, size: size, line: line)
                .frame(width: 44, height: 44)
                .foregroundStyle(on ? Color.cueInk : Color.white)
                .background(Circle().fill(Color.white.opacity(on ? 1 : 0.16)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// Cards dip a little when pressed, so a tap feels answered at once.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.cueSettle(0.2), value: configuration.isPressed)
    }
}

// All, Movies, Shows: a row of choices in one long pill.
struct Pills<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var value: Value
    var counts: [Value: Int] = [:]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(options, id: \.0) { option, name in
                    let on = option == value
                    Button { withAnimation(.cueSettle(0.25)) { value = option } } label: {
                        HStack(spacing: 6) {
                            Text(name)
                            if let n = counts[option] {
                                Text("\(n)").font(CueType.body(12)).opacity(0.6)
                            }
                        }
                        .font(CueType.body(16))
                        .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background { if on { Capsule().fill(.white) } }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(Capsule().fill(Color.white.opacity(0.07)))
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollClipDisabled()
    }
}

let kindPills: [(String, String)] = [("all", "All"), ("movie", "Movies"), ("tv", "Shows")]

// One of a row of services: outlined, white when chosen, its logo if any.
struct ServiceTab: View {
    let name: String
    var logo: String?
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let logo, !logo.isEmpty {
                    HStack(spacing: 8) {
                        Art(source: logo, edge: 28, card: false)
                            .frame(width: 26, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        if on { Text(name) }
                    }
                    .padding(.horizontal, on ? 10 : 7)
                } else {
                    Text(name).padding(.horizontal, 12)
                }
            }
            .font(CueType.body(16))
            .lineLimit(1)
            .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
            .frame(height: 40)
            .background(Capsule().fill(on ? Color.white : .clear))
            .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 1 : 0.18)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// A choice from a list: a dark pill naming what's chosen, opening a menu.
struct PickPill: View {
    let options: [(String, String)]
    @Binding var value: String
    var weight: CGFloat = 400
    var size: CGFloat = 14.4

    var body: some View {
        Menu {
            Picker("", selection: $value) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.0 == value }?.1 ?? options.first?.1 ?? "")
                    .lineLimit(1)
                CueIcon("chevron-down", size: 14, line: 2.5)
            }
            .font(CueType.body(size, weight))
            .foregroundStyle(Color.cueText)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.15)))
        }
    }
}

// The web app's switch.
struct CueSwitch: View {
    let title: String
    @Binding var on: Bool

    var body: some View {
        Button { withAnimation(.cueSettle(0.3)) { on.toggle() } } label: {
            Capsule()
                .fill(on ? Color.cueAccent : Color.white.opacity(0.2))
                .frame(width: 50, height: 30)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(on ? Color(rgb: 0x101113) : .white)
                        .frame(width: 24, height: 24)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                        .padding(3)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

// ---- Headings ----

// Over a row of cards.
struct RowTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(CueType.display(16.8, 650))
            .foregroundStyle(Color.cueText)
            .lineLimit(1)
            .frame(height: 25)
    }
}

// Over a section of a page.
struct SectionTitle: View {
    let text: String
    var size: CGFloat = 20

    var body: some View {
        Text(text)
            .font(CueType.display(size, 600))
            .tracking(-size * 0.01)
            .foregroundStyle(Color.cueText)
    }
}

// A page's own name.
struct PageTitle: View {
    let text: String
    var size: CGFloat = 27.2

    var body: some View {
        Text(text)
            .font(CueType.display(size, 600))
            .tracking(-size * 0.01)
            .foregroundStyle(Color.cueText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct DimText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(CueType.body(16))
            .lineSpacing(3)
            .foregroundStyle(Color.cueDim)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// ---- Pictures ----

// A picture from Cue or TMDB, decoded off the main thread at the size it's
// shown (ArtworkStore.swift, shared with Apple TV) and faded in.
@MainActor
struct Art: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.displayScale) private var scale
    let source: String?
    var edge: CGFloat = 200 // the longest side shown, in points
    var card = true
    var fit = false
    var align: Alignment = .center
    @State private var shown: UIImage?
    @State private var shownKey: NSString?

    var body: some View {
        let request = makeRequest()
        Color.clear
            .overlay(alignment: align) {
                if let shown {
                    Image(uiImage: shown)
                        .resizable()
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .transition(.opacity)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .task(id: request) {
                guard let request else { shown = nil; shownKey = nil; return }
                if shownKey == request.key { return }
                let signed = request.session != nil
                let image = await ArtworkStore.shared.image(request, headers: signed ? cue.headers : [:])
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    shown = image
                    shownKey = image == nil ? nil : request.key
                }
            }
    }

    private func makeRequest() -> ArtworkRequest? {
        guard let source, !source.isEmpty else { return nil }
        if source.hasPrefix("/") {
            // Cue's own pictures (channel logos) belong to the signed-in profile.
            return ArtworkRequest(cue.url(source)?.absoluteString, edge: edge, scale: scale, session: cue.sessionID)
        }
        return ArtworkRequest(source, edge: edge, scale: scale, card: card)
    }
}

// The featured picture, soft and dim behind the whole page. It's blurred
// once when it arrives, small, so scrolling over it costs nothing.
@MainActor
struct AmbientBackdrop: View {
    @EnvironmentObject var cue: Cue
    var picture: String?
    var tint: Color?
    @State private var soft: UIImage?
    @State private var softFor: String?

    var body: some View {
        ZStack {
            CueBackdrop()
            if picture != nil {
                GeometryReader { g in
                    if let soft {
                        Image(uiImage: soft)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: g.size.width * 1.2, height: g.size.height * 1.2)
                            .position(x: g.size.width / 2, y: g.size.height / 2)
                            .opacity(0.42)
                            .transition(.opacity)
                    }
                }
                if let tint {
                    RadialGradient(colors: [tint.opacity(0.2), .clear], center: UnitPoint(x: 0.2, y: 0), startRadius: 0, endRadius: 420)
                }
                LinearGradient(stops: [.init(color: Color.cueBackground.opacity(0.35), location: 0),
                                       .init(color: Color.cueBackground.opacity(0.82), location: 0.55),
                                       .init(color: Color.cueBackground.opacity(0.94), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .task(id: picture) {
            guard let picture, softFor != picture,
                  let request = ArtworkRequest(picture, edge: 100, scale: 1, card: true),
                  let image = await ArtworkStore.shared.image(request) else { return }
            let blurred = await Task.detached(priority: .utility) { SoftPicture.make(image) }.value
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.8)) {
                soft = blurred
                softFor = picture
            }
        }
    }
}

enum SoftPicture {
    private static let context = CIContext()

    // The middle of the picture at a phone's shape, blurred as the web
    // app's 60-point blur looks on a full screen.
    static func make(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let source = CIImage(cgImage: cg)
        let height = source.extent.height
        let width = min(source.extent.width, height * 0.5)
        let middle = source.cropped(to: CGRect(x: source.extent.midX - width / 2, y: source.extent.minY, width: width, height: height))
        let colour = CIFilter.colorControls()
        colour.inputImage = middle.clampedToExtent()
        colour.saturation = 1.3
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = colour.outputImage
        blur.radius = Float(height * 60 / 850)
        guard let out = blur.outputImage?.cropped(to: middle.extent),
              let made = context.createCGImage(out, from: middle.extent) else { return nil }
        return UIImage(cgImage: made)
    }

    // The top `share` of the picture as it's shown (`shape` is that width
    // over its height), upside down and blurred.
    static func top(_ image: UIImage, share: CGFloat, shape: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let source = CIImage(cgImage: cg), whole = source.extent
        let width = min(whole.width, whole.height * shape)
        let height = min(whole.height, width / shape * share)
        // Core Image counts up from the bottom.
        let strip = CGRect(x: whole.midX - width / 2, y: whole.maxY - height, width: width, height: height).integral.intersection(whole)
        let flipped = source.cropped(to: strip).transformed(by: CGAffineTransform(scaleX: 1, y: -1))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = flipped.clampedToExtent()
        blur.radius = Float(width / shape * 0.07)
        guard let out = blur.outputImage?.cropped(to: flipped.extent),
              let made = context.createCGImage(out, from: flipped.extent) else { return nil }
        return UIImage(cgImage: made)
    }
}

// A title's name: its logo when it has one, or big in Sora.
struct TitleMark: View {
    let title: String
    let logo: String?

    var body: some View {
        if let logo, !logo.isEmpty {
            Art(source: logo, edge: 300, card: false, fit: true, align: .bottomLeading)
                .frame(width: 270, height: 70)
                .shadow(color: .black.opacity(0.5), radius: 9, y: 4)
                .accessibilityLabel(title)
                .padding(.bottom, 4)
        } else {
            Text(title)
                .font(CueType.display(32, 600))
                .tracking(-0.32)
                .foregroundStyle(Color.cueText)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .shadow(color: .black.opacity(0.45), radius: 9, y: 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// A page's big picture. It starts under the header, so a face at the top of
// it isn't lost behind the clock and the search box. Above it, the picture's
// own top edge carries on, blurred, to the top of the screen.
@MainActor
struct HeroPicture: View {
    let source: String?

    static var top: CGFloat { ScreenSize.insets.top + 58 } // just under the search box
    static let height: CGFloat = 300
    private static let blend: CGFloat = 24 // where the two meet

    var body: some View {
        let back = Color.cueBackground
        ZStack(alignment: .top) {
            HeroGlow(source: source, share: (Self.top + Self.blend) / Self.height)
                .frame(height: Self.top + Self.blend)
            Art(source: source, edge: 720, card: false, align: .top)
                .frame(height: Self.height)
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: Self.blend / Self.height),
                                           .init(color: .black, location: 0.55), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .padding(.top, Self.top)
            LinearGradient(stops: [.init(color: back.opacity(0.65), location: 0), .init(color: back.opacity(0.35), location: 0.42),
                                   .init(color: back.opacity(0), location: 0.75)], startPoint: .leading, endPoint: .trailing)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .frame(height: Self.top + Self.height)
        .accessibilityHidden(true)
    }
}

// The top of a picture, mirrored and blurred, for behind the header. It's
// made once, small, so scrolling it costs nothing.
@MainActor
private struct HeroGlow: View {
    let source: String?
    let share: CGFloat // how much of the picture's height it mirrors
    @State private var soft: UIImage?
    @State private var softFor: String?

    var body: some View {
        Color.clear
            .overlay {
                if let soft {
                    Image(uiImage: soft).resizable().interpolation(.high).transition(.opacity)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .task(id: source) {
                guard let source, softFor != source,
                      let request = ArtworkRequest(source, edge: 100, scale: 1, card: true),
                      let image = await ArtworkStore.shared.image(request) else { return }
                let share = share, shape = ScreenSize.width / HeroPicture.height
                let made = await Task.detached(priority: .userInitiated) { SoftPicture.top(image, share: share, shape: shape) }.value
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    soft = made
                    softFor = source
                }
            }
    }
}

// ---- Cards ----

// The small labels on a card's picture.
struct CardTag: View {
    let text: String
    var ink: Color?
    var fill: Color?

    var body: some View {
        Text(text.uppercased())
            .font(CueType.body(9.92, 800))
            .tracking(0.4)
            .lineLimit(1)
            .foregroundStyle(ink ?? Color.cueOnAccent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(fill ?? Color.cueAccent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct ScoreTag: View {
    let text: String
    var light = false

    var body: some View {
        Text(text)
            .font(CueType.body(11, 700))
            .foregroundStyle(light ? Color.cueInk : .white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(light ? Color.white.opacity(0.9) : Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// A thin bar showing how much has been watched.
struct ProgressLine: View {
    let fraction: Double
    var accent: Color = .cueAccent
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(accent).frame(width: g.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
    }
}

// A card's picture, poster or wide, with its labels.
@MainActor
struct CardPicture: View {
    let card: WatchCard
    var wide = false
    let width: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            Color(rgb: 0x171719)
            Text(card.title)
                .font(CueType.body(14, 600))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.cueDim)
                .padding(10)
            Art(source: wide ? (card.backdropUrl?.isEmpty == false ? card.backdropUrl : card.posterUrl) : card.posterUrl,
                edge: wide ? width : width * 1.5)
        }
        .frame(width: width, height: wide ? width * 124 / 220 : width * 1.5)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.08)))
        .overlay(alignment: .topLeading) { tag.padding(9) }
        .overlay(alignment: .topTrailing) {
            Group {
                if card.watched == true {
                    ScoreTag(text: "✓ Watched", light: true)
                } else if !wide, let r = card.rating, r >= 8 {
                    ScoreTag(text: String(format: "★ %.1f", r))
                }
            }
            .padding(8)
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 9) {
                if wide, let s = card.season, let e = card.episode {
                    Text("S\(s):E\(e)")
                        .font(CueType.body(10.56, 700))
                        .tracking(0.42)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                if let p = card.progress, p > 0 { ProgressLine(fraction: p) }
            }
            .padding(9)
        }
    }

    @ViewBuilder
    private var tag: some View {
        if card.isNew == true {
            CardTag(text: "New episode")
        } else if card.outNow == true {
            CardTag(text: "Out now")
        } else if card.finishNudge?.isEmpty == false {
            CardTag(text: "Finish it")
        } else if card.inTheaters == true {
            CardTag(text: "In theaters", ink: Color(rgb: 0x111111), fill: Color(rgb: 0xF5C518))
        } else if card.soon == true {
            CardTag(text: CueDates.short(card.outDate).map { "Streaming \($0)" } ?? "Coming soon", ink: Color(rgb: 0x111111), fill: .white.opacity(0.85))
        } else if card.top10 == true {
            CardTag(text: "Top 10")
        }
    }
}

// A card with its name under it. Tapping opens the title's page, as on the
// web: Play is there, so nothing starts by surprise.
@MainActor
struct PosterCard: View {
    let card: WatchCard
    var wide = false
    var width: CGFloat = 116
    var row = ""

    var body: some View {
        NavigationLink(value: PhoneRoute(card)) {
            VStack(alignment: .leading, spacing: 9) {
                CardPicture(card: card, wide: wide, width: width)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(CueType.body(13.12, 550))
                        .foregroundStyle(Color.white.opacity(0.72))
                    if let line = underline {
                        Text(line)
                            .font(CueType.body(11.84))
                            .foregroundStyle(Color.cueDim)
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, 2)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .contextMenu { if card.kind != "person" { CardMenu(card: card, row: row) } }
        .accessibilityLabel(card.title)
    }

    // The episode, or a film's "48 min left".
    private var underline: String? {
        if let n = card.finishNudge, !n.isEmpty { return n }
        if let t = card.episodeTitle, !t.isEmpty { return t }
        return nil
    }
}

// One row, scrolling sideways.
@MainActor
struct Shelf: View {
    let row: WatchRow
    var titleSize: CGFloat = 0 // the row heading's own size, or a section's

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !row.title.isEmpty {
                Group {
                    if titleSize > 0 { SectionTitle(text: row.title, size: titleSize) } else { RowTitle(text: row.title) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(row.items) { card in
                        PosterCard(card: card, wide: row.wide, width: row.wide ? 220 : 116, row: row.key)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.hidden)
        }
    }
}

// Posters in a grid, two across, with their names.
@MainActor
struct PosterGrid: View {
    let cards: [WatchCard]
    var row = "grid"

    var body: some View {
        let width = (ScreenSize.width - 42) / 2
        LazyVGrid(columns: [GridItem(.fixed(width), spacing: 10, alignment: .top), GridItem(.fixed(width), alignment: .top)], spacing: 14) {
            ForEach(cards) { card in
                PosterCard(card: card, width: width, row: row)
            }
        }
        .padding(.horizontal, 16)
    }
}

enum ScreenSize {
    @MainActor static var width: CGFloat { min(UIScreen.main.bounds.width, UIScreen.main.bounds.height) }

    @MainActor static var insets: UIEdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first?.windows.first?.safeAreaInsets ?? UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    }
}

// A Top 10's big outlined numbers.
struct RankNumber: View {
    let rank: Int
    var size: CGFloat = 96

    var body: some View {
        let shape = NumberShape(text: "\(rank)", size: size)
        shape
            .fill(Color.cueBackground)
            .overlay(shape.stroke(Color.white.opacity(0.55), lineWidth: 3))
            .frame(width: shape.width, height: size * 0.72)
            .accessibilityHidden(true)
    }
}

struct NumberShape: Shape {
    let made: Path
    let width: CGFloat

    init(text: String, size: CGFloat) {
        let font = UIFont.systemFont(ofSize: size, weight: .black)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: -size * 0.08]))
        let whole = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n)
            var places = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &places)
            for i in 0..<n {
                guard let glyph = CTFontCreatePathForGlyph(font as CTFont, glyphs[i], nil) else { continue }
                whole.addPath(glyph, transform: CGAffineTransform(translationX: places[i].x, y: places[i].y))
            }
        }
        // Letters are drawn upwards from the line; the screen runs down.
        let box = whole.boundingBox
        var flip = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: -box.minX, y: -box.maxY)
        made = Path(whole.copy(using: &flip) ?? whole)
        width = box.width
    }

    func path(in rect: CGRect) -> Path {
        made.applying(CGAffineTransform(translationX: rect.minX, y: rect.maxY - made.boundingRect.height))
    }
}

// A numbered poster: the number tucked behind its bottom left corner.
@MainActor
struct RankedCard: View {
    let card: WatchCard
    let rank: Int
    var width: CGFloat = 104
    var numbers: CGFloat = 36 // how far the number sticks out

    var body: some View {
        ZStack(alignment: .topTrailing) {
            RankNumber(rank: rank)
                .frame(width: width + numbers, height: width * 1.5, alignment: .bottomLeading)
            PosterCard(card: card, width: width, row: "top")
        }
        .frame(width: width + numbers)
    }
}

// Press and hold a card: play, My List, and taking it off Continue
// Watching or Home.
@MainActor
struct CardMenu: View {
    @EnvironmentObject var cue: Cue
    let card: WatchCard
    let row: String

    var body: some View {
        if card.soon != true {
            Button { cue.play(card) } label: { Label(card.resumes ? "Resume" : "Play", systemImage: "play") }
        }
        Button {
            Task {
                do {
                    try await cue.setInList(card.kind, card.tmdbId, row != "my-list")
                    cue.say(row == "my-list" ? "Taken off My List." : "Added to My List.")
                } catch { cue.say("Couldn’t update My List. Try again.") }
            }
        } label: {
            Label(row == "my-list" ? "Remove from My List" : "Add to My List", systemImage: row == "my-list" ? "bookmark.slash" : "bookmark")
        }
        if row == "continue" || row == "new-episodes" {
            Button(role: .destructive) {
                Task { try? await cue.hideFromContinue(card.kind, card.tmdbId) }
            } label: { Label("Take off this row", systemImage: "xmark") }
        }
        Button(role: .destructive) {
            Task { try? await cue.setThumb(card.kind, card.tmdbId, "down") }
        } label: { Label("Not for me", systemImage: "hand.thumbsdown") }
    }
}

// A profile's picture: its colour with its animal, or its initial.
struct ProfileFace: View {
    let name: String
    let avatar: String
    var size: CGFloat = 34

    static let colours: [String: UInt32] = [
        "grey": 0x52525B, "teal": 0x0F766E, "red": 0xDC2626, "blue": 0x2563EB, "purple": 0x7C3AED,
        "orange": 0xC2410C, "green": 0x15803D, "pink": 0xBE185D, "yellow": 0xA16207,
    ]

    static let pictures: [String: String] = [
        "fox": "🦊", "cat": "🐱", "dog": "🐶", "panda": "🐼", "koala": "🐨", "lion": "🦁", "frog": "🐸", "monkey": "🐵",
        "unicorn": "🦄", "octopus": "🐙", "penguin": "🐧", "owl": "🦉", "rocket": "🚀", "star": "⭐", "game": "🎮",
        "ball": "⚽", "pizza": "🍕", "alien": "👾",
    ]

    var body: some View {
        let parts = avatar.split(separator: "/", maxSplits: 1).map(String.init)
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(rgb: Self.colours[parts.first ?? ""] ?? 0x52525B))
            .frame(width: size, height: size)
            .overlay {
                if parts.count == 2, let pic = Self.pictures[parts[1]] {
                    Text(pic).font(.system(size: size * 0.62))
                } else {
                    Text(String(name.prefix(1)).uppercased())
                        .font(CueType.body(size * 0.48, 800))
                        .foregroundStyle(.white)
                }
            }
    }
}

// As tall as what's in it, and scrolling when that doesn't fit.
struct FitScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content()
            ScrollView { content() }.scrollIndicators(.hidden)
        }
    }
}

// ---- When a page is loading, or can't ----

struct Spinner: View {
    var size: CGFloat = 40
    var line: CGFloat = 4
    @State private var on = false

    var body: some View {
        Circle()
            .stroke(Color.white.opacity(0.2), lineWidth: line)
            .overlay {
                Circle().trim(from: 0, to: 0.25)
                    .stroke(Color.cueAccent, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                    .rotationEffect(.degrees(on ? 360 : 0))
            }
            .frame(width: size, height: size)
            .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { on = true } }
            .accessibilityLabel("Loading")
    }
}

// Grey shapes where something will be.
struct Skeleton: View {
    var radius: CGFloat = 12
    @State private var on = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.white.opacity(on ? 0.09 : 0.05))
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { on = true } }
            .accessibilityHidden(true)
    }
}

struct LoadProblem: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(message)
                .font(CueType.body(16))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color(rgb: 0xF87171))
            Button("Try again", action: retry)
                .buttonStyle(PhonePill(compact: true))
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

// ---- Dates, as the web writes them ----

enum CueDates {
    private static let read: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func format(_ pattern: String, _ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = pattern
        return f.string(from: d)
    }

    static func day(_ s: String?) -> Date? {
        guard let s, s.count >= 10 else { return nil }
        return read.date(from: String(s.prefix(10)))
    }

    private static func ordinal(_ d: Date) -> String {
        let n = Calendar.current.component(.day, from: d)
        let end = (11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
        return "\(n)\(end)"
    }

    // "March 4th", with the year when it isn't this one.
    static func short(_ s: String?) -> String? {
        guard let d = day(s) else { return nil }
        let year = Calendar.current.component(.year, from: d)
        let now = Calendar.current.component(.year, from: Date())
        return format("MMMM ", d) + ordinal(d) + (year == now ? "" : ", \(year)")
    }

    // "Today", "Tomorrow" or "Thursday, December 24th".
    static func heading(_ s: String?) -> String {
        guard let d = day(s) else { return "Soon" }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInTomorrow(d) { return "Tomorrow" }
        return format("EEEE, MMMM ", d) + ordinal(d)
    }

    // "DEC" and "25".
    static func block(_ s: String?) -> (String, String)? {
        guard let d = day(s) else { return nil }
        return (format("MMM", d).uppercased(), format("d", d))
    }

    static func length(_ minutes: Int?) -> String {
        guard let m = minutes, m > 0 else { return "" }
        if m < 60 { return "\(m)m" }
        return "\(m / 60)h \(m % 60)m"
    }
}
