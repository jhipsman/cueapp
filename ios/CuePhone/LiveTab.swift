import SwiftUI

// Live TV, as in the web app on a phone: what's on the biggest channels in
// a card at the top, your lists, the guide's time and day, a channel
// search, and the channels as the Guide (hours along the top, swiped
// sideways) or On now.

// ---- What's loaded ----

@MainActor
final class LiveModel: ObservableObject {
    @Published private(set) var data: LiveChannels?
    @Published private(set) var channels: [Channel] = []
    @Published private(set) var guide = GuideRefresh(listings: [:])
    @Published var problem = ""
    @Published private(set) var recent: [String]
    @Published private(set) var reminders = Set<String>()
    private var from: Date?
    private var asked = Set<String>()

    init() {
        recent = (UserDefaults.standard.string(forKey: "phoneRecentChannels") ?? "").split(separator: ",").map(String.init)
    }

    func load(_ cue: Cue) async {
        do {
            let d = try await cue.channels()
            data = d
            channels = d.channels ?? []
            problem = ""
        } catch is CancellationError {
        } catch {
            if data == nil { problem = error.localizedDescription }
        }
        struct Reminder: Decodable { let channelId: String; let start: String }
        if let r: [Reminder] = try? await cue.get("/api/live/reminders") {
            reminders = Set(r.compactMap { x in Programme.date(x.start).map { Self.key(x.channelId, $0) } })
        }
    }

    // The next hours for the channels shown, asked once per window.
    func listings(_ cue: Cue, _ ids: [String], from start: Date) async {
        if from != start {
            from = start
            asked = []
            guide = GuideRefresh(listings: [:])
        }
        let new = ids.filter { !asked.contains($0) }
        guard !new.isEmpty else { return }
        asked.formUnion(new)
        for part in stride(from: 0, to: new.count, by: 100).map({ Array(new[$0..<min($0 + 100, new.count)]) }) {
            let reply = try? await cue.guide(ids: part, from: start, hours: GuideGrid.hours)
            guard from == start else { return }
            if reply == nil { asked.subtract(part) }
            guide.include(reply, for: part)
        }
    }

    func remember(_ ch: Channel) {
        recent = Array(([ch.id] + recent.filter { $0 != ch.id }).prefix(20))
        UserDefaults.standard.set(recent.joined(separator: ","), forKey: "phoneRecentChannels")
    }

    func toggleFavorite(_ ch: Channel, _ cue: Cue) {
        let on = !ch.favorite
        set(ch.id, on)
        Task {
            do { try await cue.setFavorite(ch.id, on) } catch {
                set(ch.id, !on)
                cue.say("Couldn’t update Favourites. Try again.")
            }
        }
    }

    private func set(_ id: String, _ on: Bool) {
        if let i = channels.firstIndex(where: { $0.id == id }) { channels[i].favorite = on }
    }

    static func key(_ channel: String, _ start: Date) -> String { "\(channel)-\(Int(start.timeIntervalSince1970))" }

    func reminding(_ ch: Channel, _ p: Programme) -> Bool {
        p.startDate.map { reminders.contains(Self.key(ch.id, $0)) } ?? false
    }

    func toggleReminder(_ ch: Channel, _ p: Programme, _ cue: Cue) {
        guard let start = p.startDate else { return }
        let key = Self.key(ch.id, start)
        let on = !reminders.contains(key)
        if on { reminders.insert(key) } else { reminders.remove(key) }
        Task {
            do {
                if on {
                    let _: Empty? = try await cue.send("PUT", "/api/live/reminders", body: ["channelId": ch.id, "start": p.start, "stop": p.stop, "title": p.title])
                } else {
                    let day = start.formatted(.iso8601)
                    let _: Empty? = try await cue.send("DELETE", "/api/live/reminders?channel=\(cue.query(ch.id))&start=\(cue.query(day))", body: nil)
                }
            } catch {
                if on { reminders.remove(key) } else { reminders.insert(key) }
                cue.say(error.localizedDescription)
            }
        }
    }

    // A list's channels: a provider's headings and copies of a channel
    // stay out, and hidden channels wait under Hidden.
    func channels(in list: String) -> [Channel] {
        if list == "hidden" { return channels.filter { $0.hidden == true && $0.divider != true } }
        let all = channels.filter { $0.hidden != true }
        func ordered(_ ids: [String]) -> [Channel] {
            let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return ids.compactMap { byId[$0] }
        }
        switch list {
        case "fav":
            func place(_ c: Channel) -> Int { (c.favPos ?? 0) > 0 ? c.favPos! : Int.max }
            return all.filter(\.favorite).sorted { place($0) < place($1) }
        case "recent": return ordered(recent)
        default: break
        }
        if list.hasPrefix("list:") {
            return ordered(data?.lists?.first { "list:\($0.id)" == list }?.items ?? [])
        }
        let real = all.filter { $0.divider != true && $0.copyOf?.isEmpty != false }
        return list == "all" ? real : real.filter { $0.category == list }
    }
}

extension PlayerHost {
    // A live channel, with the list it came from to flick through.
    func playLive(_ ch: Channel, cue: Cue, list: [Channel]) {
        show(PhonePlayback(.live(ch), cue: cue, channels: list) {})
    }
}

// ---- The page ----

@MainActor
struct LiveTab: View {
    @EnvironmentObject var cue: Cue
    @StateObject private var model = LiveModel()
    @State private var chosen: String?
    @State private var find = ""
    @State private var sort = "top"
    @State private var grid = UserDefaults.standard.string(forKey: "shot") != "onnow"
        && UserDefaults.standard.string(forKey: "phoneLiveView") != "now"
    @State private var shift = 0 // in steps of three hours
    @State private var now = Date()
    @State private var showing = 40
    @State private var country = UserDefaults.standard.string(forKey: "phoneLiveCountry") ?? "home"
    @State private var language = UserDefaults.standard.string(forKey: "phoneLiveLanguage") ?? ""
    @State private var topic = ""
    @State private var picked: PickedShow?
    @FocusState private var typing: Bool

    private var list: String { chosen ?? (model.channels.contains { $0.favorite && $0.hidden != true } ? "fav" : "all") }
    private var place: String { country == "home" ? (model.data?.homeCountry ?? "") : country }

    var body: some View {
        let channels = shown
        let visible = Array(channels.prefix(showing))
        let start = GuideGrid.start(now, shift: shift)
        CuePage {
            if let d = model.data {
                if d.configured {
                    let top = topNow
                    if find.isEmpty, !top.isEmpty { LiveSpotlight(channels: top, now: now, watch: watch).padding(.top, -4) }
                    controls(count: channels.count).padding(.top, 18)
                    if channels.isEmpty {
                        DimText(find.isEmpty ? "No channels here." : "No channels match “\(find)”.").padding(16)
                    } else if grid {
                        GuideGrid(channels: visible, listings: model.guide.listings, start: start, now: now, reminding: model.reminding,
                                  watch: watch, pick: pick, star: { model.toggleFavorite($0, cue) })
                    } else {
                        VStack(spacing: 10) {
                            ForEach(visible) { ch in
                                OnNowCard(channel: ch, show: ch.airing(at: now, in: model.guide.listings[ch.id] ?? []), now: now,
                                          watch: { watch(ch) }, star: { model.toggleFavorite(ch, cue) })
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    if channels.count > showing {
                        LazyVStack {
                            Color.clear.frame(height: 40).onAppear { showing += 40 }.id(showing)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        PageTitle(text: "Live TV")
                        DimText("Live TV isn’t set up yet. The owner can add a TV provider in Cue’s settings on the web.")
                    }
                    .padding(.horizontal, 16)
                }
            } else if !model.problem.isEmpty {
                LoadProblem(message: model.problem) { Task { await model.load(cue) } }
            } else {
                VStack(spacing: 14) {
                    Skeleton(radius: 16).frame(height: 223)
                    ForEach(0..<6, id: \.self) { _ in Skeleton().frame(height: 56) }
                }
            }
        }
        .refreshable { await model.load(cue) }
        .task { if model.data == nil { await model.load(cue) } }
        .task {
            // Keep "now", the line and the bars current.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .task(id: "\(start.timeIntervalSince1970)|\(visible.map(\.id).joined(separator: ","))") {
            await model.listings(cue, visible.map(\.id), from: start)
        }
        .onChange(of: "\(list)|\(find)|\(sort)|\(country)|\(language)|\(topic)") { _, _ in showing = 40 }
        .sheet(item: $picked) { p in
            ShowSheet(picked: p, model: model) { watch(p.channel) }
                .environmentObject(cue)
        }
    }

    // ---- Which channels ----

    private var inPlace: [Channel] {
        var out = model.channels(in: list)
        if list == "all" {
            if !place.isEmpty { out = out.filter { $0.country == place || $0.country?.isEmpty != false } }
            if !language.isEmpty { out = out.filter { $0.language == language || $0.language?.isEmpty != false } }
        }
        return out
    }

    private var shown: [Channel] {
        var out = inPlace
        if list == "all", !topic.isEmpty { out = out.filter { $0.topic == topic } }
        let q = find.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty { out = out.filter { $0.name.lowercased().contains(q) || $0.now?.title.lowercased().contains(q) == true || String($0.num) == q } }
        if list == "recent" || list == "fav" || list.hasPrefix("list:") { return out }
        func number(_ c: Channel) -> Int { c.num > 0 ? c.num : Int.max }
        switch sort {
        case "num": return out.sorted { number($0) < number($1) }
        case "az": return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default:
            return out.sorted { a, b in
                let ra = a.rank ?? 1, rb = b.rank ?? 1
                if ra != rb { return ra < rb }
                if (a.now == nil) != (b.now == nil) { return a.now != nil }
                return number(a) < number(b)
            }
        }
    }

    private var topNow: [Channel] {
        Array(inPlace.filter { $0.now != nil && ($0.rank ?? 1) < 2 }.sorted {
            ($0.rank ?? 1, $0.num > 0 ? $0.num : Int.max) < ($1.rank ?? 1, $1.num > 0 ? $1.num : Int.max)
        }.prefix(12))
    }

    private func watch(_ ch: Channel) {
        typing = false
        model.remember(ch)
        PlayerHost.shared.playLive(ch, cue: cue, list: shown)
    }

    // What's on now plays; anything else opens its details.
    private func pick(_ ch: Channel, _ p: Programme) {
        if p.playbackNotice(at: Date()) == nil { watch(ch) } else { picked = PickedShow(channel: ch, show: p) }
    }

    // ---- The controls ----

    private func controls(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            listMenu
            if list == "all" { filters }
            if grid { steps }
            HStack(spacing: 14) {
                CueIcon("search", size: 14).foregroundStyle(Color.cueText)
                TextField("", text: $find, prompt: Text("Search channels").foregroundColor(Color.cueDim))
                    .font(CueType.body(14.4))
                    .focused($typing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                if !find.isEmpty {
                    Button { find = "" } label: { CueIcon("x", size: 14).foregroundStyle(Color.cueDim).frame(width: 30, height: 36) }
                        .accessibilityLabel("Clear")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 38)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                if list != "recent" {
                    Menu {
                        Picker("Order", selection: $sort) {
                            Text("Top channels").tag("top")
                            Text("Sorted A–Z").tag("az")
                            Text("By channel number").tag("num")
                        }
                    } label: {
                        HStack(spacing: 14) {
                            Text(sort == "az" ? "Sorted A–Z" : sort == "num" ? "By channel number" : "Top channels")
                            CueIcon("chevron-down", size: 14, line: 3)
                        }
                        .font(CueType.body(13))
                        .foregroundStyle(Color.cueDim)
                        .frame(height: 44)
                    }
                }
                HStack(spacing: 0) {
                    mode("On now", on: !grid) { grid = false }
                    mode("Guide", on: grid) { grid = true }
                }
                .padding(3)
                .frame(height: 46)
                .background(Capsule().fill(Color.white.opacity(0.06)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func mode(_ title: String, on: Bool, _ set: @escaping () -> Void) -> some View {
        Button {
            set()
            UserDefaults.standard.set(grid ? "guide" : "now", forKey: "phoneLiveView")
        } label: {
            Text(title)
                .font(CueType.body(12.48, 600))
                .foregroundStyle(on ? Color.black : Color.white.opacity(0.7))
                .padding(.horizontal, 13)
                .frame(maxHeight: .infinity)
                .background { if on { Capsule().fill(.white) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct Entry: Identifiable, Hashable { let id: String; let name: String }

    private var entries: [[Entry]] {
        func count(_ id: String) -> Int { model.channels(in: id).count }
        var yours: [Entry] = []
        if count("recent") > 0 { yours.append(Entry(id: "recent", name: "Recent")) }
        if count("fav") > 0 { yours.append(Entry(id: "fav", name: "Favourites (\(count("fav")))")) }
        yours += (model.data?.lists ?? []).map { Entry(id: "list:\($0.id)", name: $0.name) }
        let used = Set(model.channels.filter { $0.divider != true && $0.hidden != true }.map(\.category))
        let rest = (model.data?.categories ?? []).filter { used.contains($0.id) }.map { Entry(id: $0.id, name: $0.name) }
        let hidden = count("hidden")
        return [yours, [Entry(id: "all", name: "All channels")], rest, hidden > 0 ? [Entry(id: "hidden", name: "Hidden (\(hidden))")] : []].filter { !$0.isEmpty }
    }

    private var listMenu: some View {
        let groups = entries
        return Menu {
            ForEach(groups.indices, id: \.self) { i in
                Section {
                    ForEach(groups[i]) { e in
                        Button { chosen = e.id; topic = "" } label: {
                            if e.id == list { Label(e.name, systemImage: "checkmark") } else { Text(e.name) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 16) {
                CueIcon("list", size: 14)
                HStack(spacing: 18) {
                    Text(groups.flatMap { $0 }.first { $0.id == list }?.name ?? "All channels").lineLimit(1)
                    CueIcon("chevron-down", size: 14, line: 3)
                }
                Spacer(minLength: 0)
            }
            .font(CueType.body(13, 600))
            .foregroundStyle(Color.cueText)
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
    }

    @ViewBuilder
    private var filters: some View {
        let countries = model.data?.countries ?? [], languages = model.data?.languages ?? []
        let used = Set(inPlace.compactMap(\.topic))
        let topics = (model.data?.topics ?? []).filter { used.contains($0.key) }
        if countries.count > 1 || languages.count > 1 || !topics.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if countries.count > 1 {
                        PickPill(options: [("", "Every country")] + countries.map { ($0.code, $0.name) },
                                 value: Binding(get: { place }, set: { country = $0; topic = ""; UserDefaults.standard.set($0, forKey: "phoneLiveCountry") }), size: 13)
                    }
                    if languages.count > 1 {
                        PickPill(options: [("", "Every language")] + languages.map { ($0.name, $0.name) },
                                 value: Binding(get: { language }, set: { language = $0; topic = ""; UserDefaults.standard.set($0, forKey: "phoneLiveLanguage") }), size: 13)
                    }
                    if !topics.isEmpty {
                        PickPill(options: [("", "Every topic")] + topics.map { ($0.key, $0.name) }, value: $topic, size: 13)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var steps: some View {
        HStack(spacing: 4) {
            step(CueIcon("chevron-left", size: 16), "Earlier", off: shift <= 0) { shift -= 1 }
            step(Text("Now").font(CueType.body(16, 600)).padding(.horizontal, 12), "Now", off: shift == 0) { shift = 0 }
            step(CueIcon("chevron-right", size: 16), "Later", off: shift >= 56) { shift += 1 }
            Menu {
                Picker("Day", selection: Binding(get: { day }, set: { shift = GuideGrid.shift(toDay: $0, now: now) })) {
                    ForEach(0..<7, id: \.self) { d in Text(Self.dayName(d)).tag(d) }
                }
            } label: {
                HStack {
                    Text(Self.dayName(day))
                    Spacer(minLength: 0)
                    CueIcon("chevron-down", size: 14, line: 3)
                }
                .font(CueType.body(16, 600))
                .foregroundStyle(Color.cueText)
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .frame(width: day > 1 ? 140 : 120, height: 42)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            }
        }
    }

    private func step<L: View>(_ label: L, _ name: String, off: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .foregroundStyle(Color.cueText)
                .frame(minWidth: 34, minHeight: 40)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .opacity(off ? 0.4 : 1)
        }
        .buttonStyle(PressStyle())
        .disabled(off)
        .accessibilityLabel(name)
    }

    private var day: Int {
        let cal = Calendar.current
        let start = GuideGrid.start(now, shift: shift)
        return max(0, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: start)).day ?? 0)
    }

    private static func dayName(_ d: Int) -> String {
        switch d {
        case 0: return "Today"
        case 1: return "Tomorrow"
        default: return (Calendar.current.date(byAdding: .day, value: d, to: Date()) ?? Date()).formatted(.dateTime.weekday(.wide))
        }
    }
}

// ---- A channel's logo ----

// Its logo, or its initials in a colour of its own (the web's same colours).
struct ChannelLogo: View {
    let channel: Channel
    var width: CGFloat = 56
    var height: CGFloat = 32
    var radius: CGFloat = 6

    var body: some View {
        Group {
            if let logo = channel.logo, !logo.isEmpty {
                Art(source: logo, edge: max(width, height), card: false, fit: true)
                    .padding(height * 0.1)
                    .background(Color.white.opacity(0.04))
            } else {
                let hue = Double(Self.hue(channel.name)) / 360
                Text(Self.initials(channel.name))
                    .font(CueType.body(min(13.6, height * 0.42), 800))
                    .tracking(0.54)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LinearGradient.corner([Self.hsl(hue, 0.55, 0.38), Self.hsl(hue, 0.6, 0.24)]))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }

    private static func hsl(_ h: Double, _ s: Double, _ l: Double) -> Color {
        let v = l + s * min(l, 1 - l)
        return Color(hue: h, saturation: v == 0 ? 0 : 2 * (1 - l / v), brightness: v)
    }

    private static func hue(_ name: String) -> Int {
        var h: UInt32 = 0
        for unit in name.utf16 { h = h &* 31 &+ UInt32(unit) }
        return [174, 205, 262, 330, 14, 38, 140, 190][Int(h % 8)]
    }

    // "US: ESPN 2 FHD" is "E2".
    static func initials(_ name: String) -> String {
        let clean = name
            .replacingOccurrences(of: #"^[A-Za-z]{2,3}\s*[:|-]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\b(FHD|UHD|HD|SD|4K|HEVC|H265|RAW|VIP|\d{3,4}P)\b"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s&+]"#, with: " ", options: .regularExpression)
        let words = clean.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return String(name.prefix(2)).uppercased() }
        if words.count == 1 { return String(first.prefix(3)).uppercased() }
        return String(words.prefix(3).map { $0.allSatisfy(\.isNumber) ? $0 : String($0.prefix(1)) }.joined().prefix(3)).uppercased()
    }
}

// ---- The card at the top ----

// What's on the biggest channels, one after another. Tap to watch.
@MainActor
private struct LiveSpotlight: View {
    let channels: [Channel]
    let now: Date
    let watch: (Channel) -> Void
    @State private var at = 0

    var body: some View {
        let ch = channels[at % channels.count]
        Button { watch(ch) } label: {
            ZStack { card(ch).id(ch.id).transition(.opacity) }
        }
        .buttonStyle(PressStyle())
        .task(id: channels.map(\.id)) {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                withAnimation(.easeInOut(duration: 0.5)) { at += 1 }
            }
        }
    }

    private func card(_ ch: Channel) -> some View {
        let show = ch.now
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ChannelLogo(channel: ch, width: 84, height: 48, radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ch.name).font(CueType.body(15.2, 700)).lineLimit(1)
                    Text(verbatim: "Channel \(ch.num)").font(CueType.body(12.48)).foregroundStyle(Color.cueDim)
                }
                LivePill().padding(.leading, 4)
                Spacer(minLength: 0)
            }
            Text(show?.title ?? ch.name)
                .font(CueType.display(25.6, 600))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 10)
            if let show {
                Text(Self.line(show, now)).font(CueType.body(15.2, 600)).lineLimit(1).padding(.top, 5)
                Text(show.desc ?? " ")
                    .font(CueType.body(16))
                    .lineSpacing(3)
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(2, reservesSpace: true)
                    .padding(.top, 8)
                ProgressLine(fraction: show.progress(at: now), accent: .white, height: 4)
                    .frame(width: 253)
                    .padding(.top, 12)
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.cueText)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 223, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(RadialGradient(colors: [.white.opacity(0.1), .white.opacity(0.02)], center: .topLeading, startRadius: 0, endRadius: 360))
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }

    // "1h · Started at 12:30 PM · 20m left"
    private static func line(_ p: Programme, _ now: Date) -> String {
        guard let a = p.startDate, let b = p.stopDate else { return "" }
        let long = CueDates.short(minutes: Int(b.timeIntervalSince(a) / 60))
        let left = max(0, Int((b.timeIntervalSince(now) / 60).rounded()))
        return "\(long)  ·  Started at \(Programme.clock.string(from: a))  ·  \(CueDates.short(minutes: left)) left"
    }
}

extension CueDates {
    // "20m", "1h", "1h 30m".
    static func short(minutes m: Int) -> String {
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }
}

struct LivePill: View {
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(.white).frame(width: 7, height: 7)
            Text("LIVE").font(CueType.body(11.2, 800)).tracking(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Capsule().fill(Color.cueLive))
    }
}

struct FavouriteStar: View {
    let on: Bool
    var size: CGFloat = 16
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CueIcon("star", size: size, filled: on)
                .foregroundStyle(on ? Color(rgb: 0xFACC15) : Color.white.opacity(0.35))
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(on ? "Remove from Favourites" : "Add to Favourites")
    }
}

// ---- On now ----

@MainActor
private struct OnNowCard: View {
    let channel: Channel
    let show: Programme?
    let now: Date
    let watch: () -> Void
    let star: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: watch) {
                HStack(spacing: 14) {
                    ChannelLogo(channel: channel, width: 72, height: 52, radius: 10)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Circle().fill(Color(rgb: 0xFF3B52)).frame(width: 7, height: 7)
                                .background(Circle().fill(Color(rgb: 0xFF3B52).opacity(0.18)).padding(-3))
                            Text(channel.name.uppercased())
                                .font(CueType.body(10.56, 700)).tracking(0.84)
                                .foregroundStyle(Color.white.opacity(0.7))
                        }
                        Text(show?.title ?? channel.name).font(CueType.body(15.2, 700)).foregroundStyle(Color.cueText)
                        if let d = show?.desc, !d.isEmpty {
                            Text(d).font(CueType.body(12.16)).foregroundStyle(Color.cueDim)
                        }
                        if let show, let stop = show.stopDate {
                            HStack(spacing: 10) {
                                ProgressLine(fraction: show.progress(at: now), accent: .white.opacity(0.85))
                                Text("\(CueDates.short(minutes: max(0, Int((stop.timeIntervalSince(now) / 60).rounded())))) left")
                                    .font(CueType.body(10.88)).foregroundStyle(Color.cueDim).fixedSize()
                            }
                            .padding(.top, 4)
                        }
                    }
                    .lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            FavouriteStar(on: channel.favorite, action: star).padding(.horizontal, 8)
        }
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.07)))
    }
}

// ---- The Guide ----

// Channels stay put on the left; the hours and shows scroll beside them as
// one strip, so it moves with your finger and glides on like any iPhone
// list.
@MainActor
struct GuideGrid: View {
    let channels: [Channel]
    let listings: [String: [Programme]]
    let start: Date
    let now: Date
    let reminding: (Channel, Programme) -> Bool
    let watch: (Channel) -> Void
    let pick: (Channel, Programme) -> Void
    let star: (Channel) -> Void

    static let hours = 6
    static let perMinute: CGFloat = 5
    static let row: CGFloat = 62
    static let head: CGFloat = 38
    static let column: CGFloat = 114
    static var width: CGFloat { CGFloat(hours * 60) * perMinute }

    // The half hour before now, moved on by steps of three hours.
    static func start(_ now: Date, shift: Int) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        parts.minute = (parts.minute ?? 0) < 30 ? 0 : 30
        return (Calendar.current.date(from: parts) ?? now).addingTimeInterval(Double(shift) * 3 * 3600)
    }

    // A later day opens at about six in the evening.
    static func shift(toDay day: Int, now: Date) -> Int {
        guard day > 0 else { return 0 }
        let evening = Calendar.current.startOfDay(for: now).addingTimeInterval(Double(day) * 86400 + 18 * 3600)
        return Int((evening.timeIntervalSince(start(now, shift: 0)) / (3 * 3600)).rounded())
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                Text(Programme.clock.string(from: now))
                    .font(CueType.body(16.8, 600))
                    .lineLimit(1)
                    .frame(width: Self.column, height: Self.head)
                ForEach(channels) { ch in
                    HStack(spacing: 2) {
                        Button { watch(ch) } label: {
                            VStack(spacing: 2) {
                                ChannelLogo(channel: ch, width: 56, height: 32, radius: 8)
                                Text(ch.name).font(CueType.body(11.52, 600)).foregroundStyle(Color.cueText).lineLimit(1)
                                    .frame(maxWidth: 74)
                            }
                            .frame(width: 80, height: 56)
                            .background(Color.white.opacity(0.06), in: UnevenRoundedRectangle(bottomTrailingRadius: 10, topTrailingRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Watch \(ch.name)")
                        FavouriteStar(on: ch.favorite) { star(ch) }
                    }
                    .frame(width: Self.column, height: Self.row, alignment: .leading)
                }
            }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    hoursRow
                    ForEach(channels) { ch in
                        GuideRow(channel: ch, shows: listings[ch.id] ?? [ch.now, ch.next].compactMap { $0 }, start: start, now: now,
                                 reminding: reminding, watch: watch, pick: pick)
                    }
                }
                .overlay(alignment: .topLeading) { line }
            }
            .scrollIndicators(.hidden)
            .id(start)
        }
        .padding(.top, 8)
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.08), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.1)))
                .allowsHitTesting(false)
        }
    }

    private var hoursRow: some View {
        HStack(spacing: 0) {
            ForEach(0..<(Self.hours * 2), id: \.self) { i in
                Text(Programme.clock.string(from: start.addingTimeInterval(Double(i) * 1800)))
                    .font(CueType.body(13.6, 600))
                    .foregroundStyle(Color.cueDim)
                    .padding(.leading, 10)
                    .frame(width: 30 * Self.perMinute, height: Self.head, alignment: .leading)
            }
        }
    }

    // The line at now.
    @ViewBuilder
    private var line: some View {
        let x = CGFloat(now.timeIntervalSince(start) / 60) * Self.perMinute
        if x >= 0, x <= Self.width {
            Rectangle()
                .fill(Color.white.opacity(0.85))
                .frame(width: 2)
                .shadow(color: .white.opacity(0.6), radius: 5)
                .padding(.top, Self.head - 3)
                .offset(x: x)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

@MainActor
private struct GuideRow: View {
    let channel: Channel
    let shows: [Programme]
    let start: Date
    let now: Date
    let reminding: (Channel, Programme) -> Bool
    let watch: (Channel) -> Void
    let pick: (Channel, Programme) -> Void

    var body: some View {
        let end = start.addingTimeInterval(Double(GuideGrid.hours) * 3600)
        let list = shows.filter { ($0.stopDate ?? .distantPast) > start && ($0.startDate ?? .distantFuture) < end }
        ZStack(alignment: .leading) {
            if list.isEmpty {
                Button { watch(channel) } label: { block(channel.name, "No guide for this channel", GuideGrid.width - 4, false, false) }
                    .buttonStyle(.plain)
            }
            ForEach(list, id: \.start) { p in
                let from = max(p.startDate ?? start, start), to = min(p.stopDate ?? end, end)
                let width = max(CGFloat(to.timeIntervalSince(from) / 60) * GuideGrid.perMinute - 4, 4)
                let airing = (p.startDate ?? .distantFuture) <= now && now < (p.stopDate ?? .distantPast)
                Button { pick(channel, p) } label: {
                    block(p.title, p.times.replacingOccurrences(of: " – ", with: "–"), width, airing, reminding(channel, p))
                }
                .buttonStyle(.plain)
                .opacity((p.stopDate ?? now) <= now ? 0.5 : 1)
                .offset(x: CGFloat(from.timeIntervalSince(start) / 60) * GuideGrid.perMinute + 1)
            }
        }
        .frame(width: GuideGrid.width, height: GuideGrid.row, alignment: .leading)
    }

    private func block(_ title: String, _ times: String, _ width: CGFloat, _ airing: Bool, _ clock: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                if clock { CueIcon("clock", size: 12) }
                Text(title).font(CueType.body(14.4, 700))
            }
            Text(times).font(CueType.body(12)).foregroundStyle(Color.cueDim)
        }
        .lineLimit(1)
        .foregroundStyle(Color.cueText)
        .padding(.horizontal, width > 30 ? 10 : 0)
        .frame(width: width, height: 56, alignment: .leading)
        .clipped()
        .background(Color.white.opacity(airing ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }
}

// ---- A show in the guide ----

struct PickedShow: Identifiable {
    let channel: Channel
    let show: Programme
    var id: String { channel.id + show.start }
}

@MainActor
private struct ShowSheet: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    let picked: PickedShow
    @ObservedObject var model: LiveModel
    let watch: () -> Void

    var body: some View {
        let p = picked.show
        let coming = (p.startDate ?? .distantPast) > Date()
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ChannelLogo(channel: picked.channel, width: 72, height: 42, radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(picked.channel.name).font(CueType.body(15.2, 700))
                    Text(SearchPage.when(p, false)).font(CueType.body(13.6)).foregroundStyle(Color.cueDim)
                }
            }
            SectionTitle(text: p.title, size: 24)
            if let d = p.desc, !d.isEmpty { DimText(d) }
            if !coming { DimText(p.playbackNotice(at: Date()) ?? "") }
            HStack(spacing: 10) {
                if coming {
                    let on = model.reminding(picked.channel, p)
                    Button { model.toggleReminder(picked.channel, p, cue) } label: { IconLabel(on ? "Reminder set" : "Remind me", on ? "check" : "clock") }
                        .buttonStyle(PhonePill(primary: !on))
                }
                Button { dismiss(); watch() } label: { IconLabel("Watch channel", "play") }
                    .buttonStyle(PhonePill(primary: !coming))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.cueText)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(rgb: 0x18181B))
        .presentationCornerRadius(28)
        .preferredColorScheme(.dark)
    }
}
