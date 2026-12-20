import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// The screensaver (Fire TV's): after three minutes without a button
// pressed, while Cue's screens are in front and nothing plays, the
// household's own titles full screen, one after another, each picture
// slowly moving, with its logo, a line about it and a clock. Any button
// comes back (the first press only ends the screensaver). While it shows
// the Apple TV stays awake; after an hour Cue lets go, so the TV can sleep.

let saverIdle: TimeInterval = 3 * 60
private let slideSeconds: Double = 9

// When a button was last pressed (or the touch surface touched), anywhere
// in the app: a watcher on the window that sees every press and lets it
// carry on as before.
@MainActor
final class Activity: NSObject, UIGestureRecognizerDelegate {
    static let shared = Activity()
    private(set) var last = Date()
    var onActivity: (() -> Void)?
    private weak var installedOn: UIWindow?
    private weak var watcher: Watcher?
    private var focusObserver: NSObjectProtocol?

    func touched() {
        last = Date()
        onActivity?()
    }

    func install() {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.windows.first
        guard let window, window !== installedOn else { return }
        if let watcher { installedOn?.removeGestureRecognizer(watcher) }
        let w = Watcher(target: nil, action: nil)
        #if DEBUG
        if CueTrace.enabled {
            let keys: [UIPress.PressType] = [.upArrow, .downArrow, .leftArrow, .rightArrow, .select, .menu, .playPause]
            w.allowedPressTypes = keys.map { NSNumber(value: $0.rawValue) }
        }
        #endif
        w.cancelsTouchesInView = false
        w.delaysTouchesBegan = false
        w.delaysTouchesEnded = false
        w.delegate = self
        window.addGestureRecognizer(w)
        watcher = w
        installedOn = window
        // Swipes move the highlight: that's using the remote too.
        guard focusObserver == nil else { return }
        focusObserver = NotificationCenter.default.addObserver(forName: UIFocusSystem.didUpdateNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in Activity.shared.touched(); CueTrace.note(.focus) }
        }
    }

    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // Sees each press and touch, then steps aside.
    private final class Watcher: UIGestureRecognizer {
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
            Activity.shared.touched()
            for press in presses { CueTrace.press(press.type) }
            state = .failed
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            Activity.shared.touched()
            state = .failed
        }
    }
}

@MainActor
struct Screensaver: View {
    @EnvironmentObject var cue: Cue
    let slides: [SaverSlide]
    let close: () -> Void
    @State private var index = 0
    @State private var clock = Date()
    @State private var tint: Color?
    @FocusState private var focused: Bool

    var body: some View {
        let slide = slides[index % slides.count]
        Button(action: close) {
            ZStack(alignment: .bottomLeading) {
                Color.black
                ForEach(slides.indices, id: \.self) { i in
                    if i == index % slides.count {
                        DriftingPicture(url: slides[i].card.backdropUrl)
                            .transition(.opacity.animation(.easeInOut(duration: 2.2)))
                    }
                }
                LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom)
                LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .clear, location: 0.55)], startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(clock, format: .dateTime.hour().minute())
                        .font(.system(size: 92, weight: .semibold, design: .rounded))
                    Text(clock, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 72)
                .padding(.trailing, 110)
                Caption(slide: slide, tint: tint ?? cue.accentColor)
                    .id(slide.id)
                    .frame(maxWidth: 1000, alignment: .leading)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 40)).animation(.cueSettle(1).delay(0.5)),
                        removal: .opacity.animation(.easeOut(duration: 0.6))))
                    .padding(.leading, 120)
                    .padding(.bottom, 96)
                Text("Press any button to come back")
                    .font(.system(size: 22))
                    .lineLimit(2).frame(maxWidth: 380, alignment: .trailing)
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 110)
                    .padding(.bottom, 104)
            }
            .foregroundStyle(.white)
            .ignoresSafeArea()
        }
        .buttonStyle(SaverButtonStyle())
        .focused($focused)
        .onAppear { focused = true }
        .onMoveCommand { _ in close() }
        .onExitCommand { close() }
        .onPlayPauseCommand { close() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(slideSeconds)) } catch { return }
                withAnimation(.easeInOut(duration: 2.2)) { index += 1 }
            }
        }
        .task {
            while !Task.isCancelled {
                clock = Date()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .task(id: slide.id) {
            let colour = await cue.colour(slide.card.kind, slide.card.tmdbId)
            if !Task.isCancelled { tint = colour }
        }
    }
}

// The whole screen is the button: no lift or highlight of its own.
private struct SaverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

// A picture slowly zooming and drifting across while it shows.
@MainActor
private struct DriftingPicture: View {
    let url: String?
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            Artwork(url: url)
                .frame(width: g.size.width, height: g.size.height)
                .scaleEffect(drift ? 1.12 : 1.02)
                .offset(x: g.size.width * (drift ? -0.02 : 0.01), y: -g.size.height * (drift ? 0.01 : 0))
                .clipped()
        }
        .onAppear {
            guard !still else { return }
            withAnimation(.linear(duration: slideSeconds + 3)) { drift = true }
        }
    }
}

// The title's logo (or its name), and a line about it with a dot in its colour.
@MainActor
private struct Caption: View {
    let slide: SaverSlide
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            TitleLogo(kind: slide.card.kind, tmdbId: slide.card.tmdbId, title: slide.card.title,
                      known: slide.card.logoUrl, maxHeight: 240)
            HStack(spacing: 16) {
                Circle().fill(tint).frame(width: 14, height: 14)
                Text(slide.line).font(.system(size: 26, weight: .semibold)).layoutPriority(1)
                if !slide.detail.isEmpty {
                    Text(slide.detail).font(.system(size: 26)).foregroundStyle(.white.opacity(0.85))
                }
            }
            .lineLimit(1)
        }
    }
}
