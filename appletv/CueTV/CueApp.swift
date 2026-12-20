import SwiftUI

// Cue on Apple TV: Live TV from Cue's IPTV provider, played by the Apple
// TV's own player. Sign in, pick a profile, pick a channel.

@main
@MainActor
struct CueApp: App {
    @StateObject private var cue = Cue()

    init() {
        // Posters and artwork kept on the Apple TV, so rows draw at once
        // when coming back to them.
        URLCache.shared = URLCache(memoryCapacity: 80 << 20, diskCapacity: 600 << 20)
    }

    var body: some Scene {
        WindowGroup {
            Root()
                .environmentObject(cue)
                .environmentObject(cue.catalog)
                .preferredColorScheme(.dark)
                .tint(cue.accentColor)
        }
    }
}

@MainActor
struct Root: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.scenePhase) private var phase
    @AppStorage("showReleaseReminders") private var showReleases = true
    // The screensaver's slides while it shows (Screensaver.swift).
    @State private var saver: [SaverSlide]?
    @State private var saverSpent = false // ran its hour: not again until a button
    @State private var reminders = LiveReminders()

    var body: some View {
        ZStack {
            CueBackdrop()
            // Each stage fades into the next (the logo into sign-in or Home),
            // as on Fire TV.
            Group {
                switch cue.stage {
                case .starting:
                    LaunchLogo().task { await cue.start() }
                case .unavailable:
                    VStack(spacing: 32) {
                        Text("Couldn’t reach Cue").font(.title.bold())
                        Text("Check the connection or choose another server.").foregroundStyle(Look.dim)
                        HStack(spacing: 24) {
                            Button("Try Again") { cue.stage = .starting }
                                .buttonStyle(PillStyle(primary: true))
                            Button("Change Server") { cue.changeServer() }.buttonStyle(PillStyle())
                        }
                    }
                case .signIn:
                    SignInView()
                case .profiles:
                    ProfilesView()
                case .ready:
                    #if DEBUG
                    if let shot = Shot.name {
                        ShotScreen(name: shot)
                    } else {
                        app
                    }
                    #else
                    app
                    #endif
                }
            }
            .transition(.opacity)
            if cue.stage == .ready && cue.touring {
                TourView { cue.touring = false }
                    .transition(.opacity)
            }
            if let slides = saver {
                Screensaver(slides: slides) { closeSaver() }
                    .transition(.opacity.animation(.easeInOut(duration: 0.8)))
            }
        }
        .cueNotices()
        .animation(.cueSettle(0.5), value: cue.stage)
        .animation(.cueSettle(0.5), value: cue.touring)
        .onAppear {
            Activity.shared.install()
            Activity.shared.onActivity = { saverSpent = false }
        }
        // The tour, once on a new Apple TV (not in the simulator's screenshot runs).
        .onChange(of: cue.stage) { _, stage in
            if stage == .ready && Tour.needed && !shooting { cue.touring = true }
            if stage != .ready { closeSaver() }
        }
        // Back to the front: the profile's colours may have changed meanwhile.
        .onChange(of: phase) { _, p in
            if p == .active {
                Activity.shared.touched()
                Task { await cue.refreshTheme() }
            } else {
                if p == .background { cue.catalog.pause() }
                closeSaver()
            }
        }
        #if DEBUG
        .task(id: cue.stage == .ready && phase == .active) {
            if cue.stage == .ready && phase == .active { await CueTrace.monitor() }
        }
        #endif
        .task { await watchForIdle() }
        .task(id: saver != nil) {
            guard saver != nil else { return }
            // One timer per presentation. Dismissing a saver cancels it
            // even when the same slides appear again in the next hour.
            do { try await Task.sleep(for: .seconds(60 * 60)) } catch { return }
            saverSpent = true
            closeSaver()
        }
        .task { await watchReminders() }
    }

    // The app once signed in. The tour and the screensaver keep the remote
    // to themselves while they show.
    private var app: some View {
        MainTabs().disabled(cue.touring || saver != nil)
    }

    private var shooting: Bool {
        #if DEBUG
        return Shot.name != nil
        #else
        return false
        #endif
    }

    private func watchForIdle() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard saver == nil, quiet else { continue }
            let identity = cue.sessionID
            guard let home = try? await cue.home(), cue.sessionID == identity else { continue }
            let slides = saverSlides(home, showReleases: showReleases)
            guard slides.count >= 2, saver == nil, quiet else { continue }
            saver = slides
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }

    // Nothing has happened for a while, and nothing is playing.
    private var quiet: Bool {
        cue.stage == .ready && phase == .active && !saverSpent && !cue.touring && !shooting && cue.playing == nil
            && cue.livePlaying == nil && cue.liveOpen == 0 && cue.auxiliaryPlayers == 0
            && Date().timeIntervalSince(Activity.shared.last) > saverIdle
    }

    private func closeSaver() {
        guard saver != nil else { return }
        saver = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func watchReminders() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard cue.stage == .ready, phase == .active, !shooting else { continue }
            if let due = await reminders.check(cue) {
                closeSaver()
                await reminders.act(due, cue: cue)
            }
        }
    }
}

extension Cue {
    // The profile's color, or Cue's own soft white (as on Fire TV).
    var accentColor: Color { Color(hex: accent) ?? .cueWhite }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

extension Color {
    // Cue's own colour: a soft white on graphite greys (Fire TV's CueWhite).
    static let cueWhite = Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE7 / 255)
}

extension Animation {
    // Fire TV's Settle easing: quick to start, settling gently into place.
    static func cueSettle(_ duration: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: duration) }
}

// The Cue mark's outline: an even ring round a soft play button (Fire TV's
// ic_cue_mark, drawn on a 256 square).
struct CueMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 256
        let ox = rect.midX - 128 * k, oy = rect.midY - 128 * k
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy + y * k) }
        // An arc from one point to another round a centre; clockwise on
        // screen when `screenClockwise` (SVG's sweep flag 1).
        func arc(_ p: inout Path, from a: CGPoint, to b: CGPoint, centre c: CGPoint, radius r: CGFloat, screenClockwise: Bool) {
            let at = pt(c.x, c.y)
            let start = atan2((oy + a.y * k) - at.y, (ox + a.x * k) - at.x)
            let end = atan2((oy + b.y * k) - at.y, (ox + b.x * k) - at.x)
            // SwiftUI's y runs down, so its "clockwise: false" is clockwise on screen.
            p.addArc(center: at, radius: r * k, startAngle: .radians(start), endAngle: .radians(end), clockwise: !screenClockwise)
        }
        var p = Path()
        let outerA = CGPoint(x: 206.77, y: 198.93), outerB = CGPoint(x: 206.77, y: 57.07)
        let innerA = CGPoint(x: 175.56, y: 85.18), innerB = CGPoint(x: 175.56, y: 170.82)
        let mid = CGPoint(x: 128, y: 128)
        p.move(to: pt(outerA.x, outerA.y))
        arc(&p, from: outerA, to: outerB, centre: mid, radius: 106, screenClockwise: true)
        arc(&p, from: outerB, to: innerA, centre: CGPoint(x: 191.165, y: 71.125), radius: 21, screenClockwise: true)
        arc(&p, from: innerA, to: innerB, centre: mid, radius: 64, screenClockwise: false)
        arc(&p, from: innerB, to: outerA, centre: CGPoint(x: 191.165, y: 184.875), radius: 21, screenClockwise: true)
        p.closeSubpath()
        // The play button, its corners softened.
        p.move(to: pt(115.76, 106.20))
        p.addQuadCurve(to: pt(125.60, 100.35), control: pt(115.76, 95.00))
        p.addLine(to: pt(166.64, 122.65))
        p.addQuadCurve(to: pt(166.64, 133.35), control: pt(176.48, 128.00))
        p.addLine(to: pt(125.60, 155.65))
        p.addQuadCurve(to: pt(115.76, 149.80), control: pt(115.76, 161.00))
        p.closeSubpath()
        return p
    }
}

// The logo as Cue opens (Fire TV's LaunchLogo): the mark grows into place
// with a soft glow breathing behind it, and "cue" slides in beside it.
struct LaunchLogo: View {
    @EnvironmentObject var cue: Cue
    @State private var mark = false
    @State private var word = false
    @State private var breathe = false

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [cue.accentColor.opacity(0.32), .clear], center: .center, startRadius: 0, endRadius: 360))
                .frame(width: 720, height: 720)
                .scaleEffect(breathe ? 1 : 0.94)
                .opacity(mark ? (breathe ? 1 : 0.7) : 0)
            HStack(spacing: 36) {
                CueMarkShape()
                    .fill(cue.accentColor)
                    .frame(width: 168, height: 168)
                    .scaleEffect(mark ? 1 : 0.7)
                    .rotationEffect(.degrees(mark ? 0 : -18))
                    .opacity(mark ? 1 : 0)
                    .accessibilityLabel("Cue")
                Text("cue")
                    .font(.system(size: 128, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .offset(x: word ? 0 : -48)
                    .opacity(word ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.cueSettle(0.7)) { mark = true }
            withAnimation(.cueSettle(0.6).delay(0.22)) { word = true }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

// Loading (Fire TV's LoadingMark): the Cue mark gently breathing, growing
// and fading a touch, rather than a spinning ring.
struct LoadingMark: View {
    var size: CGFloat = 72
    @State private var k = false

    var body: some View {
        CueMarkShape()
            .fill(Color.cueWhite)
            .frame(width: size, height: size)
            .scaleEffect(k ? 1.04 : 0.92)
            .opacity(k ? 1 : 0.55)
            .onAppear {
                withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.9).repeatForever(autoreverses: true)) { k = true }
            }
            .accessibilityLabel("Loading")
    }
}
