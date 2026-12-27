import SwiftUI

// Live TV, laid out as on Fire TV: the highlighted programme big at the top
// (its channel, name, times, story and how far through), the lists down the
// left (Favorites, Recent, the groups, each with its colour and count, then
// Multiview and the Planner), and beside them the guide: each
// channel down the left and its shows across a timeline, as wide as they
// are long, with a line at now. A channel or its show on now plays it full
// screen; press and hold a channel to add it to (or take it off) Favorites.
//
// The guide is one list of rows, built only as they come on screen, so a
// provider with thousands of channels opens at once. The timeline shows
// what fits across the screen and moves on an hour when the highlight
// reaches its right edge (back an hour at its left).

@MainActor
struct LiveView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.pageReady) private var pageReady
    @Environment(\.pageEntry) private var entry
    @Environment(\.scenePhase) private var phase
    @State private var channels: [Channel] = []
    @State private var categories: [Category] = []
    @State private var groups: [ChannelGroup] = []
    @State private var rows: [Channel] = []
    @State private var group = ""
    @State private var handledEntry: UUID?
    @FocusState private var focusedGroup: String?
    @State private var problem = ""
    @State private var loading = true
    @State private var savingChannels = false
    @State private var playing: Channel?
    @State private var guide: [String: [Programme]] = [:]
    // What the guide covers (from half an hour back), and the part of it
    // on screen, from viewStart, spanMinutes wide.
    @State private var windowStart = LiveView.startOfWindow()
    @State private var viewStart = LiveView.startOfWindow()
    @State private var spanMinutes: Double = 120
    @State private var now = Date()
    // What the banner shows: the highlighted show (or the channel's show on now).
    @State private var spot: (channel: Channel, show: Programme?)?
    // The channels last played here, newest first (Recent).
    @State private var recent: [String] = RecentChannels.ids
    @FocusState private var focusedShow: ShowKey?

    static let favorites = "★"
    static let all = "*"
    static let hiddenGroup = "hidden"
    static let recentGroup = "recent"
    static let listsWidth: CGFloat = 300
    static let perMinute: CGFloat = 10 // points of timeline a minute
    static let rowHeight: CGFloat = 88
    static let tileWidth: CGFloat = 340
    static let gap: CGFloat = 16 // between a channel and its shows
    static let hours = 5
    static let maxRows = 300

    var body: some View {
        let guideIDs = phase == .active ? rows.map(\.id) : []
        VStack(alignment: .leading, spacing: 0) {
            if loading && channels.isEmpty {
                LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !problem.isEmpty {
                VStack(spacing: 30) {
                    Text(problem).multilineTextAlignment(.center).foregroundStyle(Look.dim).frame(width: 1000)
                    Button("Try Again") { Task { await load() } }.buttonStyle(PillStyle(primary: true))
                        .accessibilityIdentifier("live.retry")
                        .entryControl()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { pageReady() }
            } else {
                banner
                HStack(alignment: .top, spacing: 0) {
                    lists.onAppear { pageReady() }
                    grid
                }
            }
        }
        .background { glow }
        .task { await load() }
        .task(id: guideIDs) { await watchGuide(guideIDs) }
        .onChange(of: group) { _, _ in updateRows() }
        .onChange(of: focusedShow) { _, key in
            guard let key, let ch = rows.first(where: { $0.id == key.channel }) else { return }
            follow(key)
            let list = guide[ch.id] ?? []
            spot = (ch, list.indices.contains(key.index) ? list[key.index] : nil)
        }
        .fullScreenCover(item: $playing) { ch in
            PlayerScreen(channel: ch).environmentObject(cue)
        }
    }

    // ---- The top: the highlighted programme ----

    // A soft light in the highlighted channel's colour over the top left,
    // easing from one channel's colour to the next.
    private var glow: some View {
        let ch = spot?.channel ?? rows.first
        return ZStack {
            Look.background
            RadialGradient(colors: [(ch.map { channelColor($0.id) } ?? .clear).opacity(0.55), .clear],
                           center: UnitPoint(x: 0.12, y: 0.05), startRadius: 0, endRadius: 1100)
                .animation(.easeInOut(duration: 0.6), value: ch?.id)
        }
        .ignoresSafeArea()
    }

    private var banner: some View {
        let ch = spot?.channel ?? rows.first
        let show = spot?.show ?? ch.flatMap { $0.airing(at: now, in: guide[$0.id] ?? []) }
        let live = show.map { ($0.startDate ?? .distantFuture) <= now && now < ($0.stopDate ?? .distantPast) } ?? false
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 18) {
                if live {
                    HStack(spacing: 8) {
                        Circle().fill(Color.red).frame(width: 12, height: 12)
                        Text("LIVE").font(.system(size: 20, weight: .heavy))
                    }
                }
                if let ch {
                    Text((ch.num > 0 ? "\(ch.num)  " : "") + ch.name).lineLimit(1)
                        .font(.system(size: 22, weight: .medium)).foregroundStyle(Look.dim)
                }
            }
            Text(show?.title ?? ch?.name ?? "")
                .font(.system(size: 64, weight: .bold))
                .lineLimit(1).traceFrame(.liveTitle)
            Text(showTimes(show, live: live))
                .font(.system(size: 22)).foregroundStyle(.white.opacity(0.75))
                .traceFrame(.liveTime)
            Text(show?.desc ?? " ")
                .font(.system(size: 22)).foregroundStyle(.white.opacity(0.85))
                .lineLimit(2).traceFrame(.liveDetail).frame(width: 1100, alignment: .leading)
            if live, let show {
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2))
                    Capsule().fill(Color.white.opacity(0.9)).frame(width: 480 * show.progress(at: now))
                }
                .frame(width: 480, height: 6)
                .padding(.top, 6)
            }
        }
        .padding(.leading, Look.gutter)
        .padding(.top, 50)
        .frame(height: 380, alignment: .topLeading)
        .animation(nil, value: show?.title)
    }

    private func showTimes(_ p: Programme?, live: Bool) -> String {
        guard let p, let a = p.startDate, let b = p.stopDate else { return " " }
        let mins = Int(b.timeIntervalSince(a) / 60)
        let length = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins)m"
        let when = live ? "Started at \(Programme.clock.string(from: a))" : p.times
        return "\(length) · \(when)"
    }

    static func startOfWindow(at date: Date = Date()) -> Date {
        // Half an hour back, on the half hour: what just ended shows too.
        let t = date.addingTimeInterval(-30 * 60).timeIntervalSince1970
        return Date(timeIntervalSince1970: (t / 1800).rounded(.down) * 1800)
    }

    // ---- The groups ----

    fileprivate struct ChannelGroup: Hashable {
        let id: String
        let name: String
        let count: Int
        var color: Color? = nil
    }

    // The recent channels still on the list and not hidden.
    private var recentList: [Channel] {
        recent.compactMap { id in channels.first { $0.id == id && $0.hidden != true } }
    }

    // Plays a channel and keeps it at the top of Recent.
    private func play(_ ch: Channel) {
        RecentChannels.add(ch.id)
        recent = RecentChannels.ids
        groups = makeGroups()
        playing = ch
    }

    // The channels this profile hasn't hidden.
    private var visible: [Channel] { channels.filter { $0.hidden != true } }

    // Favorites in the profile's own order (Move up / Move down keeps it).
    private var favoriteList: [Channel] {
        func place(_ c: Channel) -> Int { if let p = c.favPos, p > 0 { return p }; return Int.max }
        // (Swift's sort isn't stable: the list's own order breaks ties.)
        return channels.filter { $0.hidden != true && $0.favorite }.enumerated()
            .sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }
            .map(\.element)
    }

    private func makeGroups() -> [ChannelGroup] {
        // Count once. Only the open Favorites tab needs a sorted list.
        var hidden = 0, favs = 0
        var counts: [String: Int] = [:]
        for c in channels {
            if c.hidden == true { hidden += 1; continue }
            if c.favorite { favs += 1 }
            counts[c.category, default: 0] += 1
        }
        var out: [ChannelGroup] = []
        if favs > 0 { out.append(ChannelGroup(id: LiveView.favorites, name: "Favorites", count: favs, color: .yellow)) }
        let recents = recentList.count
        if recents > 0 { out.append(ChannelGroup(id: LiveView.recentGroup, name: "Recent", count: recents, color: Color(hue: 0.57, saturation: 0.6, brightness: 0.85))) }
        out.append(ChannelGroup(id: LiveView.all, name: "All channels", count: channels.count - hidden))
        for c in categories where counts[c.id, default: 0] > 0 {
            out.append(ChannelGroup(id: c.id, name: c.name, count: counts[c.id, default: 0], color: listColor(c.id)))
        }
        if hidden > 0 { out.append(ChannelGroup(id: LiveView.hiddenGroup, name: "Hidden", count: hidden)) }
        return out
    }

    // The lists down the left, each with its colour and count; the one
    // picked has a bar in the profile's colour. Multiview and the Planner
    // come after them.
    private var lists: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(groups, id: \.id) { g in
                    Button { group = g.id } label: {
                        HStack(spacing: 14) {
                            Circle().fill(g.color ?? .clear).frame(width: 12, height: 12)
                            Text(g.name).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 8)
                            Text("\(g.count)").monospacedDigit().opacity(0.6)
                        }
                    }
                    .buttonStyle(LiveListStyle(selected: group == g.id, accent: cue.accentColor))
                    .accessibilityIdentifier(g.id == LiveView.favorites ? "live.favorites" : "live.group")
                    .focused($focusedGroup, equals: g.id)
                }
                LiveTools(channels: channels)
                    .padding(.top, 18)
            }
            .padding(.leading, Look.gutter - 20)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
        }
        .scrollClipDisabled()
        .frame(width: LiveView.listsWidth + Look.gutter - 8)
        .focusSection()
        .task(id: entry) {
            // Enter only on Select or Right from the rail. A preview or
            // returning from a channel must leave the current focus alone.
            guard let entry, entry != handledEntry, !group.isEmpty else { return }
            handledEntry = entry
            focusedGroup = group
        }
    }

    // ---- The guide ----

    private var shown: [Channel] {
        let list: [Channel]
        switch group {
        case LiveView.favorites: list = favoriteList
        case LiveView.hiddenGroup: list = channels.filter { $0.hidden == true }
        case LiveView.recentGroup: list = recentList
        case LiveView.all, "": list = visible
        default: list = visible.filter { $0.category == group }
        }
        return Array(list.prefix(LiveView.maxRows))
    }

    private func updateRows() {
        rows = shown
        if let spot, !rows.contains(where: { $0.id == spot.channel.id }) { self.spot = nil }
    }

    private func updateGroups() {
        groups = makeGroups()
        // Favorites is first only when it contains visible channels.
        if group.isEmpty { group = groups.first?.id ?? LiveView.all }
        else if !groups.contains(where: { $0.id == group }) { group = LiveView.all }
        updateRows()
    }

    private var viewEnd: Date { viewStart.addingTimeInterval(spanMinutes * 60) }

    private var grid: some View {
        GeometryReader { geo in
            let timeline = max(geo.size.width - LiveView.tileWidth - LiveView.gap - 12 - 40, 300)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: LiveView.gap) {
                        Text(dayLabel).font(.system(size: 22, weight: .semibold)).foregroundStyle(Look.dim)
                            .frame(width: LiveView.tileWidth, alignment: .leading)
                            .padding(.leading, 8)
                        ruler.frame(width: timeline, alignment: .leading).clipped()
                    }
                    .frame(height: 44)
                    ForEach(rows) { ch in
                        HStack(spacing: LiveView.gap) {
                            ChannelTile(channel: ch, inFavorites: group == LiveView.favorites) { play(ch) }
                                onFavorite: { Task { await toggleFavorite(ch) } }
                                onFocus: { spot = (ch, nil) }
                                onHide: { Task { await toggleHidden(ch) } }
                                onMove: { by in Task { await moveFavorite(ch, by: by) } }
                                .equatable()
                                .frame(width: LiveView.tileWidth, height: LiveView.rowHeight)
                            GuideRow(channel: ch, shows: guide[ch.id] ?? [], start: viewStart, end: viewEnd, now: now,
                                     focus: $focusedShow) { play(ch) }
                                .equatable()
                                .frame(width: timeline, height: LiveView.rowHeight, alignment: .leading)
                        }
                    }
                }
                .padding(.leading, 12)
                .padding(.top, 10)
                .padding(.bottom, 60)
                .padding(.trailing, 40)
            }
            .scrollClipDisabled(false)
            .clipped()
            .overlay(alignment: .topLeading) { nowLine(height: geo.size.height) }
            .onAppear { spanMinutes = Double(timeline / LiveView.perMinute) }
            .onChange(of: timeline) { _, w in spanMinutes = Double(w / LiveView.perMinute) }
        }
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d"
        return f
    }()

    private var dayLabel: String { LiveView.dayFormat.string(from: viewStart) }

    // Times along the top, every half hour (viewStart is always on one).
    private var ruler: some View {
        HStack(spacing: 0) {
            ForEach(0..<(Int(spanMinutes / 30) + 1), id: \.self) { i in
                let t = viewStart.addingTimeInterval(Double(i) * 1800)
                let onHour = Calendar.current.component(.minute, from: t) == 0
                Text(Programme.clock.string(from: t))
                    .font(.system(size: 22, weight: onHour ? .semibold : .regular))
                    .foregroundStyle(onHour ? Color.white.opacity(0.85) : Look.dim)
                    .frame(width: 30 * LiveView.perMinute, alignment: .leading)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func nowLine(height: CGFloat) -> some View {
        let minutes = now.timeIntervalSince(viewStart) / 60
        if minutes >= 0 && minutes <= spanMinutes {
            let x = Look.gutter - 8 + LiveView.tileWidth + LiveView.gap + CGFloat(minutes) * LiveView.perMinute
            Rectangle().fill(Color.white.opacity(0.55)).frame(width: 3)
                .frame(height: max(0, height - 54))
                .offset(x: x - 1, y: 54)
            .allowsHitTesting(false)
        }
    }

    // Moves the timeline an hour on when the focused show reaches into the
    // last half hour on screen, and back an hour when it starts in the
    // first, so the next show over is always there to move to.
    private func follow(_ key: ShowKey) {
        guard let a = key.start, let b = key.stop else { return }
        let hour: TimeInterval = 3600, half: TimeInterval = 1800
        let span = spanMinutes * 60
        let covered = Double(LiveView.hours) * hour
        let latest = windowStart.addingTimeInterval(max(0, ((covered - span) / half).rounded(.up) * half))
        var s = viewStart
        while b > s.addingTimeInterval(span - half), s < latest, s.addingTimeInterval(hour) <= b.addingTimeInterval(-half) {
            s = min(s.addingTimeInterval(hour), latest)
        }
        if s == viewStart {
            while a < s.addingTimeInterval(half), s > windowStart {
                s = max(s.addingTimeInterval(-hour), windowStart)
            }
        }
        if s != viewStart {
            withAnimation(.easeInOut(duration: 0.25)) { viewStart = s }
        }
    }

    // ---- Loading ----

    private func load() async {
        loading = true
        problem = ""
        defer { loading = false }
        do {
            let live = try await cue.channels()
            guard live.configured else {
                problem = "Live TV isn't set up on this Cue yet: add your IPTV provider in Cue's settings."
                return
            }
            channels = live.channels ?? []
            categories = live.categories ?? []
            updateGroups()
        } catch {
            if Task.isCancelled { return }
            problem = error.localizedDescription
        }
    }

    // One request loop owns the visible rows. Changing group, hiding a
    // channel or leaving the foreground cancels all its unfinished batches.
    private func watchGuide(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        let session = cue.sessionID
        var refresh = true
        while !Task.isCancelled, session == cue.sessionID {
            now = Date()
            let start = LiveView.startOfWindow(at: now)
            if refresh || start != windowStart {
                // Preserve still-useful listings across a window change
                // until the new request for each channel succeeds.
                let cached = start == windowStart ? guide : guide.mapValues {
                    $0.filter { ($0.stopDate ?? .distantPast) > start }
                }
                var batch = GuideRefresh(listings: cached)
                for chunk in stride(from: 0, to: ids.count, by: 150) {
                    let part = Array(ids[chunk..<min(chunk + 150, ids.count)])
                    let reply = try? await cue.guide(ids: part, from: start, hours: LiveView.hours + 1)
                    guard !Task.isCancelled, session == cue.sessionID else { return }
                    batch.include(reply, for: part)
                }
                guide = batch.listings
                refresh = batch.needsRetry
                windowStart = start
                if viewStart < start || viewStart >= start.addingTimeInterval(Double(LiveView.hours) * 3600) {
                    viewStart = start
                }
            }
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }

    // A later change must not overtake a slow write. Keep the highlighted
    // tile in place until Cue confirms the update for this profile.
    private func saveChange(_ change: () async throws -> Void) async -> Bool {
        guard !savingChannels else {
            cue.say("Still saving the last channel change. Try again in a moment.")
            return false
        }
        let session = cue.sessionID
        savingChannels = true
        defer { savingChannels = false }
        do {
            try await change()
            return !Task.isCancelled && cue.sessionID == session
        } catch {
            if !Task.isCancelled, cue.sessionID == session { cue.say("Couldn’t save the channel change. Try again.") }
            return false
        }
    }

    private func toggleHidden(_ ch: Channel) async {
        let on = ch.hidden != true
        guard await saveChange({ try await cue.setHidden(ch.id, on) }),
              let i = channels.firstIndex(where: { $0.id == ch.id }) else { return }
        channels[i].hidden = on
        updateGroups()
    }

    // Moves a channel up (-1) or down (1) in Favorites, kept for the profile.
    private func moveFavorite(_ ch: Channel, by: Int) async {
        var order = favoriteList
        guard let i = order.firstIndex(where: { $0.id == ch.id }), order.indices.contains(i + by) else { return }
        order.swapAt(i, i + by)
        let ids = order.map(\.id)
        guard await saveChange({ try await cue.setFavoriteOrder(ids) }) else { return }
        channels.applyFavoriteOrder(ids)
        rows = shown
    }

    private func toggleFavorite(_ ch: Channel) async {
        let on = !ch.favorite
        guard await saveChange({ try await cue.setFavorite(ch.id, on) }),
              let i = channels.firstIndex(where: { $0.id == ch.id }) else { return }
        channels[i].favorite = on
        let last = channels.compactMap(\.favPos).max() ?? 0
        channels[i].favPos = on ? min(last, Int.max - 1) + 1 : nil
        updateGroups()
    }
}

// A show in the guide, for following focus along the timeline.
struct ShowKey: Hashable {
    let channel: String
    let index: Int
    let start: Date?
    let stop: Date?
}

// A colour for each channel, so its shows stand apart in the guide.
func channelColor(_ id: String) -> Color {
    var h: UInt32 = 5381
    for b in id.utf8 { h = (h &* 33) &+ UInt32(b) }
    // Stirred, so channels numbered one after another (as providers number
    // them) get colours far apart, not shades of one.
    h ^= h >> 15
    h = h &* 0x2C1B3C6D
    h ^= h >> 12
    return Color(hue: Double(h % 360) / 360, saturation: 0.55, brightness: 0.36)
}

// Moving the highlight through the guide changes the banner above it.
// Rows whose channel and shows are unchanged skip laying out again. The
// actions are left out: each redraw makes new ones that do the same.
extension ChannelTile: Equatable {
    nonisolated static func == (a: ChannelTile, b: ChannelTile) -> Bool {
        a.channel == b.channel && a.inFavorites == b.inFavorites
    }
}

extension GuideRow: Equatable {
    nonisolated static func == (a: GuideRow, b: GuideRow) -> Bool {
        a.channel == b.channel && a.start == b.start && a.end == b.end && a.now == b.now && a.shows == b.shows
    }
}

// A channel down the guide's left: its number, logo and name; white with
// dark words when highlighted, as Fire TV's are.
@MainActor
struct ChannelTile: View {
    let channel: Channel
    var inFavorites = false
    var onPlay: () -> Void
    var onFavorite: () -> Void
    var onFocus: () -> Void = {}
    var onHide: () -> Void = {}
    var onMove: (Int) -> Void = { _ in }
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 16) {
                Text(channel.num > 0 ? "\(channel.num)" : "")
                    .font(.system(size: 20, weight: .medium)).monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
                    .opacity(0.6)
                if channel.logo?.isEmpty == false {
                    Logo(channel: channel).frame(width: 72, height: 44)
                } else {
                    // No logo: its initials on its colour ("N24", as on Fire TV and the web).
                    Text(channelInitials(channel.name))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 44)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(channelColor(channel.id).gradient))
                }
                Text(channel.name).font(.system(size: 24, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if channel.favorite {
                    Image(systemName: "star.fill").font(.system(size: 18)).foregroundStyle(.yellow)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(GuideStyle(live: false))
        .accessibilityIdentifier("live.channel.\(channel.num)")
        .focused($focused)
        .onChange(of: focused) { if focused { onFocus() } }
        .contextMenu {
            Button(channel.favorite ? "Remove from Favorites" : "Add to Favorites", action: onFavorite)
            if inFavorites {
                Button("Move Up in Favorites") { onMove(-1) }
                Button("Move Down in Favorites") { onMove(1) }
            }
            Button(channel.hidden == true ? "Show This Channel Again" : "Hide This Channel", action: onHide)
        }
    }
}

// A guide cell: faint grey with a thin edge, the show on now a little
// brighter, and white with dark words when highlighted.
struct GuideStyle: ButtonStyle {
    let live: Bool

    func makeBody(configuration: Configuration) -> some View {
        GuideBody(configuration: configuration, live: live)
    }

    private struct GuideBody: View {
        let configuration: ButtonStyleConfiguration
        let live: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            configuration.label
                .foregroundStyle(focused ? Look.ink : .white.opacity(live ? 0.95 : 0.7))
                .background(shape.fill(focused ? Color.white : Color.white.opacity(live ? 0.09 : 0.05)))
                .overlay(shape.strokeBorder(Color.white.opacity(focused ? 0 : 0.1), lineWidth: 2))
                // Focus uses the white fill. Expanding a long programme
                // would cover the text in the neighbouring time slot.
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Look.settle, value: focused)
        }
    }
}

// One channel's shows across the part of the timeline on screen.
@MainActor
struct GuideRow: View {
    @EnvironmentObject var cue: Cue
    let channel: Channel
    let shows: [Programme]
    let start: Date
    let end: Date
    let now: Date
    var focus: FocusState<ShowKey?>.Binding
    var onPlay: () -> Void

    var body: some View {
        let tint = channelColor(channel.id)
        HStack(spacing: 0) {
            let cells = layout()
            if cells.isEmpty {
                ShowCell(title: channel.airing(at: now, in: shows)?.title ?? "No guide for this channel", times: "", tint: tint, live: true, progress: 0, onPlay: onPlay)
                    .focused(focus, equals: ShowKey(channel: channel.id, index: -1, start: nil, stop: nil))
            } else {
                ForEach(cells, id: \.index) { c in
                    if c.gap > 0 { Color.clear.frame(width: c.gap) }
                    let live = (c.show.startDate ?? .distantFuture) <= now && now < (c.show.stopDate ?? .distantPast)
                    ShowCell(title: c.show.title, times: Programme.clock.string(from: c.show.startDate ?? start), tint: tint,
                             live: live, progress: live ? c.show.progress(at: now) : 0) {
                        if let notice = c.show.playbackNotice(at: Date()) { cue.say(notice) }
                        else { onPlay() }
                    }
                        .frame(width: max(c.width - 8, 30))
                        .padding(.trailing, 8)
                        .focused(focus, equals: ShowKey(channel: channel.id, index: c.index, start: c.show.startDate, stop: c.show.stopDate))
                }
            }
            Spacer(minLength: 0)
        }
    }

    private struct Cell {
        let index: Int
        let show: Programme
        let gap: CGFloat
        let width: CGFloat
    }

    private func layout() -> [Cell] {
        var out: [Cell] = []
        var x: CGFloat = 0
        for (i, p) in shows.enumerated() {
            guard let a = p.startDate, let b = p.stopDate, a < b, b > start, a < end else { continue }
            let from = max(a, start), to = min(b, end)
            let left = CGFloat(from.timeIntervalSince(start) / 60) * LiveView.perMinute
            let w = CGFloat(to.timeIntervalSince(from) / 60) * LiveView.perMinute
            // The last minutes of a show cut off at the edge: too thin to read or pick.
            if w < 90 && a < start { continue }
            out.append(Cell(index: i, show: p, gap: max(left - x, 0), width: w))
            x = left + w
        }
        return out
    }
}

@MainActor
struct ShowCell: View {
    let title: String
    let times: String
    let tint: Color
    let live: Bool
    let progress: Double
    var onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            ZStack(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 24, weight: live ? .semibold : .regular)).lineLimit(1)
                    if !times.isEmpty {
                        Text(times).font(.system(size: 18)).lineLimit(1).opacity(0.6)
                    }
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                if live && progress > 0 {
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.35))
                            .frame(width: max(g.size.width - 40, 0) * progress, height: 4)
                            .offset(x: 20, y: g.size.height - 12)
                    }
                }
            }
            .clipped()
        }
        .accessibilityLabel(Text(title))
        .buttonStyle(GuideStyle(live: live))
    }
}

// A list's colour in the column, the same every time for its id; brighter
// than a channel's so the dot reads on black.
func listColor(_ id: String) -> Color {
    var h: UInt32 = 7
    for b in id.utf8 { h = (h &* 31) &+ UInt32(b) }
    let hues: [Double] = [174, 205, 262, 330, 14, 38, 140, 190, 290, 100]
    return Color(hue: hues[Int(h % UInt32(hues.count))] / 360, saturation: 0.6, brightness: 0.85)
}

// A channel's initials for when it has no logo, as the web and Fire TV
// make them: no country prefix ("US: ") or picture tags (HD, 4K), the first
// letter of up to three words, numbers kept whole ("News 24" is N24).
func channelInitials(_ name: String) -> String {
    var s = name.replacingOccurrences(of: #"^[A-Za-z]{2,3}\s*[:|-]\s*"#, with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: #"(?i)\b(FHD|UHD|HD|SD|4K|HEVC|H265|RAW|VIP|\d{3,4}P)\b"#, with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: #"[^\p{L}\p{N}\s&+]"#, with: " ", options: .regularExpression)
    let words = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if words.isEmpty { return String(name.prefix(2)).uppercased() }
    if words.count == 1 { return String(words[0].prefix(3)).uppercased() }
    let joined = words.prefix(3).map { w in w.allSatisfy(\.isNumber) ? w : String(w.prefix(1)) }.joined()
    return String(joined.prefix(3)).uppercased()
}

// The channels last played from Live TV on this Apple TV, newest first.
enum RecentChannels {
    private static let key = "recentLiveChannels"
    static var ids: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ id: String) {
        guard !id.isEmpty else { return }
        UserDefaults.standard.set(Array(([id] + ids.filter { $0 != id }).prefix(12)), forKey: key)
    }
}

// A line in Live TV's lists: faint when not picked, a bar in the profile's
// colour on the one picked, white with dark words when highlighted.
struct LiveListStyle: ButtonStyle {
    var selected: Bool
    var accent: Color

    func makeBody(configuration: Configuration) -> some View {
        ListBody(configuration: configuration, selected: selected, accent: accent)
    }

    private struct ListBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let accent: Color
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            configuration.label
                .font(.system(size: 24, weight: selected ? .semibold : .medium))
                .foregroundStyle(focused ? Look.ink : (selected ? .white : .white.opacity(0.7)))
                .padding(.horizontal, 20)
                .frame(width: LiveView.listsWidth, height: 58, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(focused ? Color.white : (selected ? Color.white.opacity(0.1) : Color.clear)))
                .overlay(alignment: .leading) {
                    if selected && !focused {
                        Capsule().fill(accent).frame(width: 5, height: 26).offset(x: -10)
                    }
                }
                .scaleEffect(focused && !still ? 1.03 : 1)
                .opacity(still && configuration.isPressed ? 0.8 : 1)
                .animation(still ? nil : Look.settle, value: focused)
        }
    }
}
