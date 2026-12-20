import AVKit
import SwiftUI

// The Planner on the Apple TV (Fire TV's Planner): every recording and
// reminder in one place. Coming up (recordings with their padding, a
// warning where too many overlap, reminders), Recorded (to play or delete)
// and Repeats (a show every time it airs, or a channel's time slot). Select
// a line for what can be done with it.
//
// It opens from Live TV's Planner button (LiveTools, below), beside
// Multiview.

// ---- What the server says (GET /api/live/planner)

struct PlanRecording: Decodable, Identifiable, Hashable {
    let id: Int
    let channelId: String
    let channel: String
    let title: String
    let start: String
    let stop: String
    let status: String // scheduled, recording, done, failed, skipped
    let size: Int64?
    let problem: String?
    let padBefore: Int?
    let padAfter: Int?
    let ruleId: Int?
    let clash: String?

    var startDate: Date? { Programme.date(start) }
    var stopDate: Date? { Programme.date(stop) }
    var early: Int { ((padBefore ?? 60) + 30) / 60 }
    var late: Int { ((padAfter ?? 120) + 30) / 60 }
    var fromRepeat: Bool { (ruleId ?? 0) != 0 }
    var clashes: Bool { !(clash ?? "").isEmpty && status == "scheduled" }
}

struct PlanReminder: Decodable, Hashable {
    let channelId: String
    let channel: String?
    let title: String
    let start: String
    let stop: String
    let switchTo: Bool?

    private enum CodingKeys: String, CodingKey {
        case channelId, channel, title, start, stop
        case switchTo = "switch"
    }

    var startDate: Date? { Programme.date(start) }
}

struct PlanRepeat: Decodable, Identifiable, Hashable {
    let id: Int
    let kind: String // show or slot
    let title: String
    let channelId: String
    let channel: String?
    let anyChannel: Bool?
    let days: Int?
    let time: String?
    let minutes: Int?
    let padBefore: Int?
    let padAfter: Int?
    let next: String?
    let coming: Int?

    var early: Int { ((padBefore ?? 60) + 30) / 60 }
    var late: Int { ((padAfter ?? 120) + 30) / 60 }
}

struct Plan: Decodable {
    let recordings: [PlanRecording]
    let reminders: [PlanReminder]
    let repeats: [PlanRepeat]
    let connections: Int?
    let canRecord: Bool?
}

// What a line of the Planner is.
enum PlanItem: Identifiable, Hashable {
    case recording(PlanRecording)
    case reminder(PlanReminder)
    case repeating(PlanRepeat)

    var id: String {
        switch self {
        case .recording(let r): return "r\(r.id)"
        case .reminder(let m): return "m\(m.channelId)|\(m.start)"
        case .repeating(let x): return "x\(x.id)"
        }
    }
}

enum Plans {
    static let early = [0, 1, 2, 5, 10, 15, 30]
    static let late = [0, 2, 5, 10, 15, 30, 60, 120]
    static let lengths = [30, 60, 90, 120, 150, 180, 240]
    static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    // The next step after now (round to the first).
    static func step(_ list: [Int], after now: Int) -> Int { list.first(where: { $0 > now }) ?? list[0] }

    static func days(_ d: Int) -> String {
        switch d & 127 {
        case 127: return "Every day"
        case 0b0111110: return "Weekdays"
        case 0b1000001: return "Weekends"
        default: return dayNames.enumerated().filter { d & (1 << $0.offset) != 0 }.map(\.element).joined(separator: ", ")
        }
    }

    static func when(_ date: Date?) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        let day: String
        if cal.isDateInToday(date) { day = "Today" }
        else if cal.isDateInTomorrow(date) { day = "Tomorrow" }
        else if cal.isDateInYesterday(date) { day = "Yesterday" }
        else { day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        return "\(day) \(Programme.clock.string(from: date))"
    }

    static func size(_ bytes: Int64) -> String {
        bytes >= 1 << 30 ? String(format: "%.1f GB", Double(bytes) / Double(1 << 30)) : "\(max(1, bytes >> 20)) MB"
    }

    static func describe(_ x: PlanRepeat) -> String {
        if x.kind == "show" {
            return x.anyChannel == false ? "Every episode on \(x.channel ?? "its channel")" : "Every episode, on any channel"
        }
        return "\(x.channel ?? "") · \(days(x.days ?? 127)) at \(x.time ?? "") · \(x.minutes ?? 0) min"
    }
}

extension Cue {
    func planner() async throws -> Plan { try await get("/api/live/planner") }

    // Records a show (again: new padding, or an episode a repeat skipped).
    func record(channelId: String, title: String, start: String, stop: String, early: Int? = nil, late: Int? = nil) async throws -> String {
        struct Answer: Decodable { let clash: String? }
        var body: [String: Any] = ["channelId": channelId, "title": title, "start": start, "stop": stop]
        if let early { body["earlyMin"] = early }
        if let late { body["lateMin"] = late }
        let a: Answer = try await send("PUT", "/api/live/recordings", body: body)
        return a.clash ?? ""
    }

    func dropRecording(_ id: Int) async throws {
        let _: Empty? = try await send("DELETE", "/api/live/recordings/\(id)", body: nil)
    }

    func addRepeat(_ body: [String: Any]) async throws {
        let _: Empty? = try await send("PUT", "/api/live/recording-rules", body: body)
    }

    func stopRepeat(_ id: Int) async throws {
        let _: Empty? = try await send("DELETE", "/api/live/recording-rules/\(id)", body: nil)
    }
}

// ---- The screen

@MainActor
struct PlannerView: View {
    @EnvironmentObject var cue: Cue
    @State private var plan: Plan?
    @State private var problem = ""
    @State private var tab = 0 // Coming up, Recorded, Repeats
    @State private var picked: PlanItem?
    @State private var note = ""
    @State private var makingSlot = false
    @State private var playing: PlayingRecording?
    @State private var opening: Task<Void, Never>?

    private let tabs = ["Coming up", "Recorded", "Repeats"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Planner").font(.system(size: 64, weight: .bold))
            Text("Recordings and reminders, here and on every Cue").font(.system(size: 26)).foregroundStyle(Look.dim)
            HStack(spacing: 4) {
                ForEach(tabs.indices, id: \.self) { i in
                    Button { tab = i } label: { Text(tabLabel(i)) }
                        .buttonStyle(ChoiceStyle(selected: tab == i, accent: cue.accentColor))
                }
            }
            .padding(.vertical, 20)
            .focusSection()
            if clashCount > 0 {
                HStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(clashText).lineLimit(2)
                }
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color(rgb: 0xFCD34D))
                .padding(.horizontal, 28).padding(.vertical, 18)
                .background(Color(rgb: 0xF59E0B).opacity(0.15), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.bottom, 16)
            }
            if plan?.canRecord == false {
                Text("This server can't record (ffmpeg isn't installed). Reminders still work.")
                    .font(.system(size: 24)).foregroundStyle(Color(rgb: 0xFCA5A5)).padding(.bottom, 12)
            }
            if !note.isEmpty {
                Text(note).font(.system(size: 24)).foregroundStyle(Look.dim).padding(.bottom, 12)
            }
            content
        }
        .padding(.horizontal, Look.gutter)
        .padding(.top, 50)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Look.background.ignoresSafeArea())
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .confirmationDialog(dialogTitle, isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }), titleVisibility: .visible) {
            if let item = picked { actions(item) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if case .recording(let r) = picked, r.clashes { Text(r.clash ?? "") }
        }
        .fullScreenCover(isPresented: $makingSlot) {
            SlotMaker { body in
                makingSlot = false
                act("Time slot set.") { try await cue.addRepeat(body) }
            } cancel: { makingSlot = false }
            .environmentObject(cue)
        }
        .onDisappear { opening?.cancel() }
        .fullScreenCover(item: $playing) { p in RecordingPlayer(recording: p).environmentObject(cue) }
        .cueNotices()
    }

    @ViewBuilder private var content: some View {
        if plan == nil && !problem.isEmpty {
            Text(problem).font(.system(size: 28)).foregroundStyle(Look.dim)
        } else if plan == nil {
            LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if lines.isEmpty && tab != 2 {
                        Text(tab == 0 ? "Nothing coming up. Pick a show in the guide on the web or Fire TV to record it, or add a repeat."
                                      : "Nothing recorded yet. Recordings are kept for 30 days.")
                            .font(.system(size: 28)).foregroundStyle(Look.dim)
                    }
                    ForEach(lines) { item in
                        Button { picked = item } label: { row(item) }
                            .buttonStyle(PlanRowStyle())
                    }
                    if tab == 2 {
                        Button { makingSlot = true } label: {
                            Label("Record a time slot", systemImage: "plus")
                        }
                        .buttonStyle(PillStyle())
                        .padding(.top, 10)
                    }
                }
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    // ---- What shows

    private var now: Date { Date() }

    private var lines: [PlanItem] {
        guard let p = plan else { return [] }
        switch tab {
        case 0:
            let recs = p.recordings.filter { ["scheduled", "recording", "skipped"].contains($0.status) && ($0.stopDate ?? .distantPast) > now }
                .map { (PlanItem.recording($0), $0.startDate ?? .distantPast) }
            let rems = p.reminders.map { (PlanItem.reminder($0), $0.startDate ?? .distantPast) }
            return (recs + rems).sorted { $0.1 < $1.1 }.map(\.0)
        case 1:
            return p.recordings.filter { $0.status == "done" || $0.status == "failed" }.map { .recording($0) }
        default:
            return p.repeats.map { .repeating($0) }
        }
    }

    private func tabLabel(_ i: Int) -> String {
        guard let p = plan else { return tabs[i] }
        let n: Int
        switch i {
        case 0: n = p.recordings.filter { ($0.status == "scheduled" || $0.status == "recording") && ($0.stopDate ?? .distantPast) > now }.count + p.reminders.count
        case 1: n = p.recordings.filter { $0.status == "done" }.count
        default: n = p.repeats.count
        }
        return n > 0 ? "\(tabs[i])  ·  \(n)" : tabs[i]
    }

    private var clashCount: Int {
        plan?.recordings.filter { $0.clashes && ($0.stopDate ?? .distantPast) > now }.count ?? 0
    }

    private var clashText: String {
        let n = plan?.connections ?? 1
        let plays = n == 1 ? "one channel" : "\(n) channels"
        let what = clashCount == 1 ? "A recording overlaps others" : "\(clashCount) recordings overlap others"
        return "\(what): your provider plays \(plays) at a time, and watching takes one too."
    }

    @ViewBuilder private func row(_ item: PlanItem) -> some View {
        let (title, sub, status, colour) = describe(item)
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 30, weight: .semibold)).lineLimit(1)
                Text(sub).font(.system(size: 22)).foregroundStyle(Look.dim).lineLimit(1)
            }
            Spacer(minLength: 20)
            Text(status).font(.system(size: 22, weight: .semibold)).foregroundStyle(colour).lineLimit(1)
        }
    }

    private func describe(_ item: PlanItem) -> (String, String, String, Color) {
        switch item {
        case .recording(let r):
            let mins = Int(((r.stopDate ?? .now).timeIntervalSince(r.startDate ?? .now)) / 60)
            var status: String
            var colour = Look.dim
            switch r.status {
            case "recording": status = "● Recording now"; colour = Color(rgb: 0xF87171)
            case "scheduled": status = r.fromRepeat ? "Recording · repeat" : "Recording"
            case "skipped": status = "Skipped"
            case "done": status = "Recorded · " + Plans.size(r.size ?? 0)
            default: status = "Didn't record"; colour = Color(rgb: 0xFCA5A5)
            }
            if r.clashes {
                status = "⚠ " + status + " · clashes"
                colour = Color(rgb: 0xFCD34D)
            }
            return (r.title, "\(r.channel) · \(Plans.when(r.startDate)) · \(mins) min", status, colour)
        case .reminder(let m):
            return (m.title, "\(m.channel ?? "") · \(Plans.when(m.startDate))", m.switchTo == true ? "Reminder · switches to it" : "Reminder", Look.dim)
        case .repeating(let x):
            let next = x.next.flatMap(Programme.date)
            let status = next.map { "Next: " + Plans.when($0) + ((x.coming ?? 0) > 1 ? " · \(x.coming ?? 0) coming up" : "") } ?? "Nothing in the guide yet"
            return (x.title.isEmpty ? (x.channel ?? "") : x.title, Plans.describe(x), status, Look.dim)
        }
    }

    private var dialogTitle: String {
        switch picked {
        case .recording(let r): return r.title
        case .reminder(let m): return m.title
        case .repeating(let x): return x.title.isEmpty ? (x.channel ?? "") : x.title
        case nil: return ""
        }
    }

    // ---- What can be done

    @ViewBuilder private func actions(_ item: PlanItem) -> some View {
        switch item {
        case .recording(let r):
            switch r.status {
            case "done":
                Button("Play") {
                    opening?.cancel()
                    opening = Task { await play(r) }
                }
                Button("Delete", role: .destructive) { act("Deleted \(r.title).") { try await cue.dropRecording(r.id) } }
            case "failed":
                Button("Delete", role: .destructive) { act("Deleted \(r.title).") { try await cue.dropRecording(r.id) } }
            case "skipped":
                Button("Record it after all") { act("\(r.title) will record.") { _ = try await again(r, r.early, r.late) } }
            case "recording":
                Button("Run on longer: \(r.late) min late") { act("") { _ = try await again(r, r.early, Plans.step(Plans.late, after: r.late)) } }
                Button("Stop recording", role: .destructive) { act("Stopped \(r.title).") { try await cue.dropRecording(r.id) } }
            default:
                Button("Start early: \(r.early) min") { act("") { _ = try await again(r, Plans.step(Plans.early, after: r.early), r.late) } }
                Button("Run on late: \(r.late) min") { act("") { _ = try await again(r, r.early, Plans.step(Plans.late, after: r.late)) } }
                if !r.fromRepeat {
                    Button("Record every episode") {
                        act("Every \(r.title) will record, on any channel.") {
                            try await cue.addRepeat(["kind": "show", "title": r.title, "channelId": r.channelId, "earlyMin": r.early, "lateMin": r.late])
                        }
                    }
                }
                Button(r.fromRepeat ? "Skip this episode" : "Cancel recording", role: .destructive) {
                    act(r.fromRepeat ? "Skipped this \(r.title)." : "Cancelled \(r.title).") { try await cue.dropRecording(r.id) }
                }
            }
        case .reminder(let m):
            Button(m.switchTo == true ? "Switches to it: turn off" : "Switch to it when it starts") {
                act("") {
                    let _: Empty? = try await cue.send("PUT", "/api/live/reminders", body: [
                        "channelId": m.channelId, "title": m.title, "start": m.start, "stop": m.stop, "switch": !(m.switchTo == true),
                    ])
                }
            }
            if plan?.canRecord != false {
                Button("Record it instead") { act("\(m.title) will record.") { _ = try await cue.record(channelId: m.channelId, title: m.title, start: m.start, stop: m.stop) } }
            }
            Button("Remove reminder", role: .destructive) {
                act("Reminder removed.") {
                    let _: Empty? = try await cue.send("DELETE", "/api/live/reminders?channel=\(cue.query(m.channelId))&start=\(cue.query(m.start))", body: nil)
                }
            }
        case .repeating(let x):
            Button("Start early: \(x.early) min") { act("") { try await cue.addRepeat(repeatBody(x, early: Plans.step(Plans.early, after: x.early))) } }
            Button("Run on late: \(x.late) min") { act("") { try await cue.addRepeat(repeatBody(x, late: Plans.step(Plans.late, after: x.late))) } }
            if x.kind == "show", let name = x.channel, !name.isEmpty {
                Button(x.anyChannel == false ? "Find it on any channel" : "Only on \(name)") {
                    act("") { try await cue.addRepeat(repeatBody(x, any: x.anyChannel == false)) }
                }
            }
            Button("Stop this repeat", role: .destructive) { act("Stopped. What's recorded stays.") { try await cue.stopRepeat(x.id) } }
        }
    }

    private func repeatBody(_ x: PlanRepeat, early: Int? = nil, late: Int? = nil, any: Bool? = nil) -> [String: Any] {
        var b: [String: Any] = ["kind": x.kind, "title": x.title, "channelId": x.channelId,
                                "earlyMin": early ?? x.early, "lateMin": late ?? x.late]
        if x.kind == "show" {
            b["anyChannel"] = any ?? (x.anyChannel != false)
        } else {
            b["days"] = x.days ?? 127
            b["time"] = x.time ?? ""
            b["minutes"] = x.minutes ?? 60
            b["tz"] = TimeZone.current.identifier
        }
        return b
    }

    private func again(_ r: PlanRecording, _ early: Int, _ late: Int) async throws -> String {
        try await cue.record(channelId: r.channelId, title: r.title, start: r.start, stop: r.stop, early: early, late: late)
    }

    private func act(_ done: String, _ f: @escaping () async throws -> Void) {
        Task {
            do {
                try await f()
                note = done
            } catch {
                note = error.localizedDescription
            }
            await load()
        }
    }

    private func load() async {
        do {
            plan = try await cue.planner()
            problem = ""
        } catch {
            if plan == nil { problem = error.localizedDescription }
        }
    }

    private func play(_ r: PlanRecording) async {
        struct Answer: Decodable { let url: String }
        do {
            let a: Answer = try await cue.get("/api/live/recordings/\(r.id)/play")
            guard !Task.isCancelled, playing == nil else { return }
            guard a.url.hasPrefix("/"), let u = cue.url(a.url) else {
                note = "Couldn't open this recording."
                return
            }
            playing = PlayingRecording(url: u, title: r.title, subtitle: "\(r.channel) · recorded \(Plans.when(r.startDate))")
        } catch {
            if !Task.isCancelled { note = error.localizedDescription }
        }
    }
}

struct PlanRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PlanRowBody(configuration: configuration) }

    private struct PlanRowBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(.white)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(focused ? 0.2 : 0.07)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(focused ? 0.9 : 0.08), lineWidth: focused ? 3 : 1))
                .scaleEffect(configuration.isPressed ? 0.99 : (focused ? 1.02 : 1))
                .animation(Look.settle, value: focused)
        }
    }
}

// ---- Playing a recording

struct PlayingRecording: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let subtitle: String
}

@MainActor
struct RecordingPlayer: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    let recording: PlayingRecording
    @State private var player: AVPlayer?
    @State private var monitor = PlayerMonitor()
    @State private var failed = false
    @State private var position: CMTime = .zero
    @State private var paused = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                SystemPlayer(player: player).ignoresSafeArea()
            } else if failed {
                VStack(spacing: 24) {
                    Text("This recording stopped playing.").font(.title2.bold())
                    HStack {
                        Button("Retry") { paused = false; start() }
                        Button("Back") { dismiss() }
                    }
                }
            } else { LoadingMark() }
        }
        .onAppear {
            cue.auxiliaryPlayers += 1
            if phase == .active { start() }
        }
        .onChange(of: phase) { _, next in
            if next == .background { stop() }
            if next == .active && !failed { start() }
        }
        .onDisappear {
            cue.auxiliaryPlayers -= 1
            stop()
        }
        .cueNotices()
    }

    private func start() {
        guard player == nil else { return }
        failed = false
        let item = AVPlayerItem(asset: SystemPlayer.asset(recording.url, cue: cue))
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = recording.title as NSString
        title.extendedLanguageTag = "und"
        let sub = AVMutableMetadataItem()
        sub.identifier = .iTunesMetadataTrackSubTitle
        sub.value = recording.subtitle as NSString
        sub.extendedLanguageTag = "und"
        item.externalMetadata = [title.copy() as! AVMetadataItem, sub.copy() as! AVMetadataItem]
        let p = AVPlayer(playerItem: item)
        player = p
        monitor.start(p, item: item, live: false) {
            stop()
            failed = true
        }
        if position.seconds > 0 { p.seek(to: position) }
        if !paused { p.play() }
    }

    private func stop() {
        guard let player else { return }
        monitor.stop()
        let time = player.currentTime()
        if time.seconds.isFinite, time.seconds > 0 { position = time }
        paused = player.timeControlStatus == .paused
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        self.player = nil
    }
}

// ---- Making a time slot with the remote

@MainActor
struct SlotMaker: View {
    @EnvironmentObject var cue: Cue
    let done: ([String: Any]) -> Void
    let cancel: () -> Void
    @State private var channels: [Channel] = []
    @State private var channel: Channel?
    @State private var picking = false
    @State private var days = 127
    @State private var at = 20 * 60 // minutes past midnight
    @State private var length = 60

    private var dayChoices: [Int] {
        let today = Calendar.current.component(.weekday, from: Date()) - 1
        return [127, 0b0111110, 0b1000001, 1 << today]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(picking ? "Pick a channel" : "Record a time slot").font(.system(size: 52, weight: .bold))
            if picking {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(channels) { c in
                            Button {
                                channel = c
                                picking = false
                            } label: {
                                Text(c.num > 0 ? "\(c.num)  \(c.name)" : c.name).font(.system(size: 28, weight: .medium))
                            }
                            .buttonStyle(PlanRowStyle())
                        }
                    }
                    .padding(.vertical, 10)
                }
                .scrollClipDisabled()
            } else {
                Text("The same channel at the same time, on the days you pick.").font(.system(size: 26)).foregroundStyle(Look.dim)
                Button(channel.map { $0.num > 0 ? "\($0.num)  \($0.name)" : $0.name } ?? "Pick a channel") { picking = true }
                    .buttonStyle(PillStyle(primary: channel == nil))
                Button(Plans.days(days)) {
                    let i = dayChoices.firstIndex(of: days) ?? -1
                    days = dayChoices[(i + 1) % dayChoices.count]
                }
                .buttonStyle(PillStyle())
                HStack(spacing: 24) {
                    Button("−15") { at = (at - 15 + 24 * 60) % (24 * 60) }.buttonStyle(PillStyle())
                    Text(String(format: "%02d:%02d", at / 60, at % 60)).font(.system(size: 40, weight: .bold)).monospacedDigit()
                    Button("+15") { at = (at + 15) % (24 * 60) }.buttonStyle(PillStyle())
                }
                Button("For \(lengthText)") { length = Plans.step(Plans.lengths, after: length) }.buttonStyle(PillStyle())
                HStack(spacing: 24) {
                    if let c = channel {
                        Button("Record it") {
                            done(["kind": "slot", "channelId": c.id, "days": days, "time": String(format: "%02d:%02d", at / 60, at % 60),
                                  "minutes": length, "tz": TimeZone.current.identifier])
                        }
                        .buttonStyle(PillStyle(primary: true))
                    }
                    Button("Cancel") { cancel() }.buttonStyle(PillStyle())
                }
                .padding(.top, 10)
            }
        }
        .padding(.horizontal, Look.gutter)
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Look.background.ignoresSafeArea())
        .onExitCommand { if picking { picking = false } else { cancel() } }
        .task { channels = (try? await cue.channels())?.channels ?? [] }
    }

    private var lengthText: String {
        if length < 60 { return "\(length) min" }
        return length % 60 == 0 ? "\(length / 60) h" : "\(length / 60) h \(length % 60) min"
    }
}

// ---- Live TV's buttons for the Planner and Multiview

@MainActor
struct LiveTools: View {
    @EnvironmentObject var cue: Cue
    let channels: [Channel]
    @State private var planner = false
    @State private var multiview = false

    var body: some View {
        HStack(spacing: 4) {
            Button { multiview = true } label: { Label("Multiview", systemImage: "square.grid.2x2") }
                .buttonStyle(ChoiceStyle(selected: false, accent: cue.accentColor))
                .disabled(!channels.contains { $0.hidden != true })
            Button { planner = true } label: { Label("Planner", systemImage: "calendar") }
                .buttonStyle(ChoiceStyle(selected: false, accent: cue.accentColor))
        }
        .fullScreenCover(isPresented: $planner) { PlannerView().environmentObject(cue) }
        .fullScreenCover(isPresented: $multiview) {
            MultiviewView(channels: channels.filter { $0.hidden != true }).environmentObject(cue)
        }
    }
}
