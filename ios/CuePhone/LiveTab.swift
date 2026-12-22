import SwiftUI

// Live TV, as on Cue's phone website and Fire TV: what you last watched in
// a big card with LIVE on it, your lists (Favorites, Recent, each
// category), a channel search, and two ways to look: On Now (each
// channel's show with how far through it is and what's next) or the Guide
// (a grid of the next hours with a line at now, swiped sideways).

@MainActor
struct LiveTab: View {
    @EnvironmentObject var cue: Cue
    let go: (PhoneRoute) -> Void
    @State private var all: [Channel] = []
    @State private var categories: [Category] = []
    @State private var configured = true
    @State private var loaded = false
    @State private var problem = ""
    @State private var list = "all"
    @State private var filter = ""
    @State private var guide = GuideRefresh(listings: [:])
    @State private var now = Date()
    @State private var grid = UserDefaults.standard.string(forKey: "shot") == "guide"
    @AppStorage("phoneRecentChannels") private var recentIds = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                if !loaded && problem.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 200)
                } else if !problem.isEmpty && all.isEmpty {
                    LoadProblem(message: problem) { Task { await load() } }.padding(.top, 120)
                } else if !configured {
                    VStack(spacing: 10) {
                        Image(systemName: "tv").font(.system(size: 40)).foregroundStyle(Color.cueDim)
                        Text("Live TV isn’t set up").font(CueType.display(20, 700))
                        Text("Add your TV provider in Cue’s settings in a browser.")
                            .font(CueType.body(14))
                            .foregroundStyle(Color.cueDim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                } else {
                    if let last = lastWatched {
                        NowPlayingCard(channel: last, shows: guide.listings[last.id] ?? [], now: now) { watch(last) }
                    }
                    Section {
                        if grid {
                            GuideGrid(channels: shown, listings: guide.listings, now: now, watch: watch)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(shown) { ch in
                                    Button { watch(ch) } label: {
                                        ChannelRow(channel: ch, shows: guide.listings[ch.id] ?? [], now: now)
                                    }
                                    .buttonStyle(PressStyle())
                                    .contextMenu {
                                        Button { toggleFavorite(ch) } label: {
                                            Label(ch.favorite ? "Remove from Favorites" : "Add to Favorites", systemImage: ch.favorite ? "star.slash" : "star")
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        if shown.isEmpty {
                            Text(filter.isEmpty ? "No channels here." : "No channels match “\(filter)”.")
                                .font(CueType.body(14))
                                .foregroundStyle(Color.cueDim)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }
                    } header: {
                        controls
                    }
                }
            }
            .tabBarRoom()
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) { PhoneHeader(go: go) }
        .background(AmbientBackdrop(tint: Color.cueLive.opacity(0.35)))
        .refreshable { await load() }
        .task { if !loaded { await load() } }
        .task {
            // Keep "now", the line and the progress bars current.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .task(id: "\(list)|\(filter)") { await loadGuide() }
    }

    // The lists menu, the search and On Now / Guide, pinned under the
    // header while the channels scroll.
    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Menu {
                    Picker("List", selection: $list) {
                        ForEach(lists) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(lists.first { $0.id == list }?.name ?? "All")
                            .font(CueType.display(17, 650))
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(Color.cueText)
                }
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    mode("On now", on: !grid) { grid = false }
                    mode("Guide", on: grid) { grid = true }
                }
                .padding(3)
                .background(Color.white.opacity(0.08), in: Capsule())
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.cueDim)
                TextField("", text: $filter, prompt: Text("Search channels").foregroundColor(.cueDim))
                    .font(CueType.body(15))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.cueDim) }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.cueBackground.opacity(0.92))
    }

    private func mode(_ title: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button { withAnimation(.cueSettle(0.25)) { pick() } } label: {
            Text(title)
                .font(CueType.body(13, 600))
                .foregroundStyle(on ? Color.cueInk : Color.cueText)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background { if on { Capsule().fill(Color.cueWhite) } }
        }
        .buttonStyle(.plain)
    }

    private var lists: [ChannelList] {
        var out = [ChannelList(id: "all", name: "All channels")]
        if all.contains(where: \.favorite) { out.append(ChannelList(id: "fav", name: "Favorites")) }
        if !recent.isEmpty { out.append(ChannelList(id: "recent", name: "Recent")) }
        let used = Set(all.map(\.category))
        out += categories.filter { used.contains($0.id) }.map { ChannelList(id: $0.id, name: $0.name) }
        return out
    }

    private var recent: [String] { recentIds.split(separator: ",").map(String.init) }

    private var lastWatched: Channel? {
        guard filter.isEmpty else { return nil }
        if let id = recent.first, let ch = all.first(where: { $0.id == id }) { return ch }
        return all.first { $0.favorite && $0.hidden != true }
    }

    private var shown: [Channel] {
        var chans = all.filter { $0.hidden != true }
        switch list {
        case "all": break
        case "fav":
            chans = chans.filter(\.favorite).sorted { ($0.favPos ?? Int.max) < ($1.favPos ?? Int.max) }
        case "recent":
            let order = recent
            chans = order.compactMap { id in chans.first { $0.id == id } }
        default:
            chans = chans.filter { $0.category == list }
        }
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            chans = chans.filter { $0.name.lowercased().contains(q) || String($0.num) == q || ($0.now?.title.lowercased().contains(q) ?? false) }
        }
        return chans
    }

    private func load() async {
        problem = ""
        do {
            let reply = try await cue.channels()
            configured = reply.configured
            categories = reply.categories ?? []
            var chans = reply.channels ?? []
            chans.sort { $0.num < $1.num }
            all = chans
            if !loaded, list == "all", chans.contains(where: \.favorite) { list = "fav" }
            loaded = true
            await loadGuide()
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
            loaded = true
        }
    }

    // The next hours for the channels in the list shown.
    private func loadGuide() async {
        var ids = shown.prefix(150).map(\.id)
        if let last = lastWatched { ids.append(last.id) }
        ids = ids.filter { guide.listings[$0] == nil }
        guard !ids.isEmpty else { return }
        let reply = try? await cue.guide(ids: Array(ids), from: GuideGrid.start(now), hours: 6)
        guard !Task.isCancelled else { return }
        guide.include(reply, for: Array(ids))
    }

    private func watch(_ ch: Channel) {
        remember(ch)
        PlayerHost.shared.show(PhonePlayback(.live(ch), cue: cue, channels: shown) {})
    }

    private func remember(_ ch: Channel) {
        var ids = recent.filter { $0 != ch.id }
        ids.insert(ch.id, at: 0)
        recentIds = ids.prefix(20).joined(separator: ",")
    }

    private func toggleFavorite(_ ch: Channel) {
        guard let i = all.firstIndex(where: { $0.id == ch.id }) else { return }
        let on = !ch.favorite
        all[i].favorite = on
        Task {
            do {
                try await cue.setFavorite(ch.id, on)
            } catch {
                if let j = all.firstIndex(where: { $0.id == ch.id }) { all[j].favorite = !on }
                cue.say("Couldn’t update Favorites. Try again.")
            }
        }
    }
}

struct ChannelList: Identifiable, Hashable {
    let id: String
    let name: String
}

// A channel's logo, or its initials while there's none.
struct ChannelLogo: View {
    let channel: Channel
    var width: CGFloat = 58
    var height: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08))
            Text(initials).font(CueType.body(12, 700)).foregroundStyle(Color.cueDim)
            Art(source: channel.logo, edge: max(width, height), card: false, fit: true).padding(6)
        }
        .frame(width: width, height: height)
    }

    private var initials: String {
        channel.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

// What you last watched, big, ready to go back to.
@MainActor
private struct NowPlayingCard: View {
    let channel: Channel
    let shows: [Programme]
    let now: Date
    let watch: () -> Void

    var body: some View {
        let current = channel.airing(at: now, in: shows)
        Button(action: watch) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle().fill(.white).frame(width: 6, height: 6)
                        Text("LIVE").font(CueType.body(11, 800))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Color.cueLive, in: Capsule())
                    Text("\(channel.num) · \(channel.name)")
                        .font(CueType.body(13, 600))
                        .foregroundStyle(Color.cueText.opacity(0.8))
                        .lineLimit(1)
                    Spacer()
                }
                HStack(spacing: 14) {
                    ChannelLogo(channel: channel, width: 76, height: 56)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(current?.title ?? channel.name)
                            .font(CueType.display(20, 700))
                            .foregroundStyle(Color.cueText)
                            .lineLimit(2)
                        if let current {
                            Text(current.times).font(CueType.body(12)).foregroundStyle(Color.cueDim)
                            ProgressLine(fraction: current.progress(at: now), accent: .cueWhite)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.cueInk)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(Color.cueWhite))
                }
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .background(
                LinearGradient(colors: [Color.cueLive.opacity(0.28), Color.cuePanel.opacity(0.9)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        }
        .buttonStyle(PressStyle())
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }
}

// On Now: a channel, what's on with a progress bar, and what's next.
@MainActor
private struct ChannelRow: View {
    let channel: Channel
    let shows: [Programme]
    let now: Date

    var body: some View {
        let current = channel.airing(at: now, in: shows)
        let next = upNext(after: current)
        HStack(spacing: 12) {
            ChannelLogo(channel: channel)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(channel.num)").font(CueType.body(12, 500).monospacedDigit()).foregroundStyle(Color.cueDim)
                    Text(channel.name).font(CueType.body(14, 600)).foregroundStyle(Color.cueText).lineLimit(1)
                    if channel.favorite { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow) }
                }
                if let current {
                    Text(current.title).font(CueType.display(15, 600)).foregroundStyle(Color.cueText).lineLimit(1)
                    ProgressLine(fraction: current.progress(at: now), accent: Color.cueWhite.opacity(0.85))
                        .frame(maxWidth: 170)
                }
                if let next, let start = next.startDate {
                    Text("Next \(Programme.clock.string(from: start)) · \(next.title)")
                        .font(CueType.body(12))
                        .foregroundStyle(Color.cueDim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .padding(10)
        .background(Color.cuePanel.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.05)))
        .contentShape(Rectangle())
    }

    private func upNext(after current: Programme?) -> Programme? {
        let edge = current?.stopDate ?? now
        if let n = shows.first(where: { ($0.startDate ?? .distantPast) >= edge }) { return n }
        return channel.next
    }
}

// The Guide: channels down the left, their shows along a timeline with a
// line at now. Swipe sideways to move through the hours; the logos and
// the times stay put.
@MainActor
struct GuideGrid: View {
    let channels: [Channel]
    let listings: [String: [Programme]]
    let now: Date
    let watch: (Channel) -> Void
    @State private var offset: CGFloat = 0 // minutes from the start shown at the left edge, in points
    @GestureState private var drag: CGFloat = 0

    static let perMinute: CGFloat = 3.4
    static let rowHeight: CGFloat = 62
    static let logoColumn: CGFloat = 70
    static let hours = 6

    // The guide starts on the half hour before now.
    static func start(_ now: Date) -> Date {
        let cal = Calendar.current
        let m = cal.component(.minute, from: now)
        let base = cal.date(bySetting: .second, value: 0, of: now) ?? now
        return base.addingTimeInterval(-Double((m % 30) * 60))
    }

    var body: some View {
        let start = Self.start(now)
        GeometryReader { g in
            let visible = g.size.width - Self.logoColumn
            let maxScroll = max(0, CGFloat(Self.hours * 60) * Self.perMinute - visible)
            let x = min(max(offset - drag, 0), maxScroll)
            VStack(spacing: 0) {
                timeHeader(start: start, x: x)
                LazyVStack(spacing: 0) {
                    ForEach(channels) { ch in
                        HStack(spacing: 0) {
                            Button { watch(ch) } label: {
                                ChannelLogo(channel: ch, width: 56, height: 42)
                                    .frame(width: Self.logoColumn, height: Self.rowHeight)
                            }
                            .buttonStyle(PressStyle())
                            programmes(ch, start: start, x: x)
                                .frame(width: visible, height: Self.rowHeight, alignment: .leading)
                                .clipped()
                        }
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                // The line at now.
                let at = CGFloat(now.timeIntervalSince(start) / 60) * Self.perMinute - x
                if at >= 0, at <= visible {
                    Rectangle()
                        .fill(Color.cueLive)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .offset(x: Self.logoColumn + at - 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 14)
                    .updating($drag) { v, state, _ in
                        if abs(v.translation.width) > abs(v.translation.height) { state = v.translation.width }
                    }
                    .onEnded { v in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        let flung = v.predictedEndTranslation.width
                        withAnimation(.cueSettle(0.45)) {
                            offset = min(max(offset - flung, 0), maxScroll)
                        }
                    }
            )
        }
        .frame(height: 30 + Self.rowHeight * CGFloat(channels.count))
    }

    private func timeHeader(start: Date, x: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text("Today")
                .font(CueType.body(12, 700))
                .foregroundStyle(Color.cueDim)
                .frame(width: Self.logoColumn)
            ZStack(alignment: .leading) {
                ForEach(0..<(Self.hours * 2), id: \.self) { i in
                    Text(Programme.clock.string(from: start.addingTimeInterval(Double(i) * 1800)))
                        .font(CueType.body(12, 600))
                        .foregroundStyle(Color.cueText.opacity(0.85))
                        .fixedSize()
                        .offset(x: CGFloat(i * 30) * Self.perMinute - x + 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .frame(height: 30)
    }

    private func programmes(_ ch: Channel, start: Date, x: CGFloat) -> some View {
        let shows = listings[ch.id] ?? [ch.now, ch.next].compactMap { $0 }
        let end = start.addingTimeInterval(Double(Self.hours) * 3600)
        return ZStack(alignment: .leading) {
            if shows.isEmpty {
                Text(ch.name)
                    .font(CueType.body(13))
                    .foregroundStyle(Color.cueDim)
                    .padding(.horizontal, 10)
            }
            ForEach(shows.filter { ($0.stopDate ?? .distantPast) > start && ($0.startDate ?? .distantFuture) < end }, id: \.self) { p in
                let from = max(p.startDate ?? start, start)
                let to = min(p.stopDate ?? end, end)
                let left = CGFloat(from.timeIntervalSince(start) / 60) * Self.perMinute - x
                let width = max(CGFloat(to.timeIntervalSince(from) / 60) * Self.perMinute - 3, 4)
                let airing = (p.startDate ?? .distantFuture) <= now && now < (p.stopDate ?? .distantPast)
                Button { if airing { watch(ch) } } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(CueType.body(13, 600)).lineLimit(1)
                        Text(p.times).font(CueType.body(11)).foregroundStyle(Color.cueDim).lineLimit(1)
                    }
                    .foregroundStyle(Color.cueText)
                    .padding(.horizontal, 8)
                    .frame(width: width, height: Self.rowHeight - 8, alignment: .leading)
                    .background(airing ? Color.white.opacity(0.16) : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .offset(x: left)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
