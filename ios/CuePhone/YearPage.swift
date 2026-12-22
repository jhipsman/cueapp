import SwiftUI

// Your year in Cue: the profile's year told in full-screen slides, one
// after another. Tap the right to move on, the left third to go back,
// hold to pause.

struct WatchYear: Decodable {
    struct Show: Decodable, Identifiable {
        let kind: String
        let tmdbId: Int
        let title: String
        let hours: Double
        let episodes: Int?
        let backdropUrl: String?
        var id: Int { tmdbId }
    }

    let year: Int
    let hours: Double
    let titles: Int
    let movies: Int
    let episodes: Int
    let days: Int
    let top: [Show]?
    let topMovie: Show?
    let busiestDay: String?
    let busiestDayHours: Double?
    let busiestMonth: String?
    let first: String?
}

@MainActor
struct YearPage: View {
    private enum Slide: Hashable { case hello, none, hours, show, top, movie, day, end }
    private static let length = 6.5

    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var year: WatchYear?
    @State private var problem = ""
    @State private var at = 0
    @State private var spent = 0.0
    @State private var held = false
    @State private var tint: Color?
    @State private var logo = ""

    private let clock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(rgb: 0x0B0C0F).ignoresSafeArea()
            RadialGradient(colors: [(tint ?? .cueAccent).opacity(0.35), .clear], center: UnitPoint(x: 0.15, y: 0.1), startRadius: 0, endRadius: 520).ignoresSafeArea()
            if let year {
                let slides = slides(year)
                let slide = slides[min(at, slides.count - 1)]
                if let picture = picture(slide, year) {
                    Art(source: picture, edge: 900, card: false).opacity(0.55).ignoresSafeArea().id(picture).transition(.opacity)
                }
                LinearGradient(colors: [Color(rgb: 0x0B0C0F).opacity(0.92), Color(rgb: 0x0B0C0F).opacity(0.2)], startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.4)).ignoresSafeArea()
                touches(slides.count)
                VStack(alignment: .leading, spacing: 14) { words(slide, year) }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(slide)
                    .transition(.asymmetric(insertion: .offset(y: still ? 0 : 26).combined(with: .opacity), removal: .opacity))
                    .allowsHitTesting(slide == .end)
                bars(slides.count)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { nav.back() } label: {
                CueIcon("x", size: 22).frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.35)))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Close")
            .padding(.trailing, 12).padding(.top, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.7), value: at)
        .task { await load() }
        .onReceive(clock) { _ in
            guard let year, !held, at < slides(year).count - 1 else { return }
            spent += 0.05
            if spent >= Self.length { move(1, slides(year).count) }
        }
    }

    private func load() async {
        problem = ""
        do {
            let y: WatchYear = try await cue.get("/api/watch/year")
            year = y
            if let t = y.top?.first {
                async let c = cue.colour(t.kind, t.tmdbId)
                async let l = cue.logo(t.kind, t.tmdbId)
                (tint, logo) = await (c, l)
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func move(_ step: Int, _ count: Int) {
        spent = 0
        at = min(max(at + step, 0), count - 1)
    }

    private func slides(_ y: WatchYear) -> [Slide] {
        if y.titles == 0 { return [.hello, .none] }
        var s: [Slide] = [.hello, .hours]
        let top = y.top ?? []
        if !top.isEmpty { s.append(.show) }
        if top.count > 1 { s.append(.top) }
        if y.topMovie != nil { s.append(.movie) }
        if y.busiestDay?.isEmpty == false { s.append(.day) }
        return s + [.end]
    }

    private func picture(_ s: Slide, _ y: WatchYear) -> String? {
        let top = y.top ?? []
        switch s {
        case .hello, .show: return top.first?.backdropUrl
        case .movie: return y.topMovie?.backdropUrl
        case .end: return top.dropFirst().first?.backdropUrl ?? top.first?.backdropUrl
        default: return nil
        }
    }

    private func touches(_ count: Int) -> some View {
        GeometryReader { g in
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in held = true }
                    .onEnded { v in
                        held = false
                        move(v.location.x < g.size.width / 3 ? -1 : 1, count)
                    })
        }
        .accessibilityLabel("Next")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { move(1, count) }
    }

    private func bars(_ count: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(.white.opacity(0.25)).frame(height: 3)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(.white).frame(width: g.size.width * (i < at ? 1 : i == at ? min(spent / Self.length, 1) : 0))
                        }
                    }
            }
        }
        .padding(.leading, 20).padding(.trailing, 72).padding(.top, 26)
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func words(_ s: Slide, _ y: WatchYear) -> some View {
        switch s {
        case .hello:
            kicker(cue.profileName.isEmpty ? "This is" : "\(cue.profileName), this is")
            VStack(alignment: .leading, spacing: 4) {
                Text(String(y.year)).font(CueType.display(80, 800)).tracking(-3.2)
                Text("in Cue").font(CueType.display(25.6, 600)).foregroundStyle(.white.opacity(0.85))
            }
        case .none:
            big("Nothing watched yet this year.")
            line("Press Play on something and come back: this fills in as you watch.")
        case .hours:
            kicker("You spent")
            Text(Self.hours(y.hours)).font(CueType.display(54.4, 800)).tracking(-1.6).fixedSize(horizontal: false, vertical: true)
            line("watching \(Self.count(y.titles, "title")) on \(Self.count(y.days, "day"))\(y.episodes > 0 ? ", \(Self.count(y.episodes, "episode")) among them" : "").")
            if let f = y.first, !f.isEmpty { DimText("It started with \(f).") }
        case .show:
            if let t = y.top?.first {
                kicker("Your show of the year")
                if logo.isEmpty { big(t.title) } else {
                    Art(source: logo, edge: 314, card: false, fit: true, align: .bottomLeading).frame(width: 300, height: 90).accessibilityLabel(t.title)
                }
                line("\(Self.hours(t.hours)) across \(Self.count(t.episodes ?? 0, "episode")).")
            }
        case .top:
            kicker("Your top shows")
            ForEach(Array((y.top ?? []).prefix(5).enumerated()), id: \.element.id) { i, t in
                HStack(spacing: 16) {
                    Text("\(i + 1)").font(CueType.display(25.6, 800)).frame(width: 28)
                    ZStack { Color.white.opacity(0.08); Art(source: t.backdropUrl, edge: 112) }
                        .frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(CueType.body(17, 600)).lineLimit(2)
                        Text("\(Self.hours(t.hours)) · \(Self.count(t.episodes ?? 0, "episode"))").font(CueType.body(13.6)).foregroundStyle(Color.cueDim)
                    }
                }
            }
        case .movie:
            kicker("Movie of the year")
            big(y.topMovie?.title ?? "")
            line("One of \(Self.count(y.movies, "movie")) you watched.")
        case .day:
            kicker("Your biggest day")
            big(Self.day(y.busiestDay ?? ""))
            line("\(Self.hours(y.busiestDayHours ?? 0)) in one day.\(y.busiestMonth.map { $0.isEmpty ? "" : " And \($0) was your month." } ?? "")")
        case .end:
            big("See you on the couch in \(String(y.year + 1)).")
            HStack(spacing: 12) {
                Button("Back to Watch") { nav.open(.home) }.buttonStyle(PhonePill(primary: true))
                Button("Watch it again") { spent = 0; at = 0 }.buttonStyle(PhonePill())
            }
        }
    }

    private func kicker(_ s: String) -> some View {
        Text(s.uppercased()).font(CueType.body(15.2, 600)).tracking(0.9).foregroundStyle(tint ?? .cueAccent).brightness(0.15)
    }

    private func big(_ s: String) -> some View {
        Text(s).font(CueType.display(32, 700)).tracking(-0.6).fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ s: String) -> some View {
        Text(s).font(CueType.body(16.8)).lineSpacing(5).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
    }

    private static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    private static func hours(_ h: Double) -> String {
        if h < 1 { return count(Int((h * 60).rounded()), "minute") }
        let n = h == h.rounded() ? String(Int(h)) : String(format: "%.1f", h)
        return "\(n) hour\(h == 1 ? "" : "s")"
    }

    private static func day(_ iso: String) -> String {
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.dateFormat = "yyyy-MM-dd"
        guard let d = read.date(from: iso) else { return iso }
        return d.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}
