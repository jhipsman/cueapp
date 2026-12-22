import SwiftUI

// Live TV: your channels with what's on now (and how far through it is)
// and what's next, a row of lists along the top (Favorites, Recent, each
// category), and a channel search. A tap plays it full screen; swipe to
// add or take away a favorite.

@MainActor
struct LiveTab: View {
    @EnvironmentObject var cue: Cue
    @State private var all: [Channel] = []
    @State private var categories: [Category] = []
    @State private var configured = true
    @State private var loaded = false
    @State private var problem = ""
    @State private var list = "all"
    @State private var filter = ""
    @State private var guide = GuideRefresh(listings: [:])
    @State private var now = Date()
    @AppStorage("phoneRecentChannels") private var recentIds = ""

    var body: some View {
        NavigationStack {
            Group {
                if !loaded && problem.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !problem.isEmpty && all.isEmpty {
                    LoadProblem(message: problem) { Task { await load() } }
                        .frame(maxHeight: .infinity)
                } else if !configured {
                    VStack(spacing: 10) {
                        Image(systemName: "tv").font(.system(size: 40)).foregroundStyle(Color.cueDim)
                        Text("Live TV isn’t set up").font(.title3.bold())
                        Text("Add your TV provider in Cue’s settings in a browser.")
                            .font(.subheadline)
                            .foregroundStyle(Color.cueDim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    channelList
                }
            }
            .background(CueBackdrop())
            .navigationTitle("Live TV")
            .searchable(text: $filter, prompt: "Channels")
            .refreshable { await load() }
        }
        .task { if !loaded { await load() } }
        .task {
            // Keep "now" and the progress bars current while the tab is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .task(id: list) { await loadGuide() }
    }

    private var lists: [ChannelList] {
        var out = [ChannelList(id: "all", name: "All")]
        if all.contains(where: \.favorite) { out.append(ChannelList(id: "fav", name: "Favorites")) }
        if !recent.isEmpty { out.append(ChannelList(id: "recent", name: "Recent")) }
        let used = Set(all.map(\.category))
        out += categories.filter { used.contains($0.id) }.map { ChannelList(id: $0.id, name: $0.name) }
        return out
    }

    private var recent: [String] { recentIds.split(separator: ",").map(String.init) }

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

    private var channelList: some View {
        List {
            Section {
                ForEach(shown) { ch in
                    Button { watch(ch) } label: { ChannelRow(channel: ch, shows: guide.listings[ch.id] ?? [], now: now) }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .swipeActions(edge: .trailing) {
                            Button { toggleFavorite(ch) } label: {
                                Label(ch.favorite ? "Unfavorite" : "Favorite", systemImage: ch.favorite ? "star.slash" : "star.fill")
                            }
                            .tint(.yellow)
                        }
                        .contextMenu {
                            Button { toggleFavorite(ch) } label: {
                                Label(ch.favorite ? "Remove from Favorites" : "Add to Favorites", systemImage: ch.favorite ? "star.slash" : "star")
                            }
                        }
                }
                if shown.isEmpty {
                    Text(filter.isEmpty ? "No channels here." : "No channels match “\(filter)”.")
                        .foregroundStyle(Color.cueDim)
                        .listRowBackground(Color.clear)
                }
            } header: {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(lists) { l in
                            Button(l.name) { withAnimation(.cueSettle(0.25)) { list = l.id } }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundStyle(list == l.id ? Color.cueInk : Color.cueWhite)
                                .background(list == l.id ? Color.cueWhite : Color.white.opacity(0.1), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
                .listRowInsets(EdgeInsets())
                .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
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
            if list == "all", chans.contains(where: \.favorite) { list = "fav" }
            loaded = true
            await loadGuide()
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
            loaded = true
        }
    }

    // The next few hours for the channels in the list shown.
    private func loadGuide() async {
        let ids = shown.prefix(150).map(\.id).filter { guide.listings[$0] == nil }
        guard !ids.isEmpty else { return }
        let reply = try? await cue.guide(ids: Array(ids), from: Date().addingTimeInterval(-3600), hours: 5)
        guard !Task.isCancelled else { return }
        guide.include(reply, for: Array(ids))
    }

    private func watch(_ ch: Channel) {
        remember(ch)
        PlayerHost.shared.show(PhonePlayback(.live(ch), cue: cue) {})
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

// A channel: its logo, number and name, what's on with a progress bar,
// and what's next.
@MainActor
private struct ChannelRow: View {
    let channel: Channel
    let shows: [Programme]
    let now: Date

    var body: some View {
        let current = channel.airing(at: now, in: shows)
        let next = upNext(after: current)
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08))
                Text(initials).font(.caption.bold()).foregroundStyle(Color.cueDim)
                Art(source: channel.logo, edge: 56, card: false, fit: true).padding(6)
            }
            .frame(width: 58, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(channel.num)").font(.caption.monospacedDigit()).foregroundStyle(Color.cueDim)
                    Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if channel.favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                }
                if let current {
                    Text(current.title).font(.footnote).foregroundStyle(Color.cueWhite.opacity(0.85)).lineLimit(1)
                    ProgressLine(fraction: current.progress(at: now), accent: Color.cueWhite.opacity(0.8))
                        .frame(maxWidth: 160)
                }
                if let next, let start = next.startDate {
                    Text("Next \(Programme.clock.string(from: start)) · \(next.title)")
                        .font(.caption)
                        .foregroundStyle(Color.cueDim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var initials: String {
        channel.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    private func upNext(after current: Programme?) -> Programme? {
        let edge = current?.stopDate ?? now
        if let n = shows.first(where: { ($0.startDate ?? .distantPast) >= edge }) { return n }
        return channel.next
    }
}
