import SwiftUI

// Problems people reported while watching. The owner answers them;
// everyone else sees their own and the answers. The player's "Report a
// problem" (ReportSheet) sends them.

struct Report: Decodable, Identifiable {
    let id: Int
    let who: String?
    let kind: String
    let tmdbId: Int
    let season: Int?
    let episode: Int?
    let title: String
    let release: String?
    let problem: String
    let note: String?
    let status: String
    let reply: String?
    let createdAt: String

    var code: String {
        guard let episode, episode > 0 else { return "" }
        return " · S\(season ?? 1):E\(episode)"
    }

    static let problems = [
        ("sound", "Sound", "None, out of step, or too quiet"),
        ("subtitles", "Subtitles", "Missing or out of step"),
        ("picture", "Picture", "Blurry, frozen or squashed"),
        ("wrong", "Wrong video", "Not this title, or the wrong episode"),
        ("buffering", "Keeps stopping", "Pauses to load again and again"),
        ("other", "Something else", "Say what in a few words"),
    ]

    static func name(_ problem: String) -> String { problems.first { $0.0 == problem }?.1 ?? problem }
}

struct ReportList: Decodable {
    var reports: [Report]
    let open: Int?
    let owner: Bool?
}

@MainActor
struct ReportsPage: View {
    @EnvironmentObject var cue: Cue
    @State private var list: ReportList?
    @State private var problem = ""

    var body: some View {
        CuePage {
            VStack(alignment: .leading, spacing: 12) {
                PageTitle(text: "Reports")
                DimText(list?.owner == true ? "Problems people reported while watching. Answer one and whoever sent it hears back."
                                            : "Problems you reported, and what the owner said.")
                if !problem.isEmpty { LoadProblem(message: problem) { Task { await load() } } }
                if let list {
                    if list.reports.isEmpty { DimText("Nothing reported. Everything’s playing fine.") }
                    ForEach(list.reports) { r in
                        ReportCard(report: r, owner: list.owner == true) { changed in
                            if let i = self.list?.reports.firstIndex(where: { $0.id == changed.id }) { self.list?.reports[i] = changed }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .task { await load() }
    }

    private func load() async {
        problem = ""
        do { list = try await cue.get("/api/reports") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }
}

@MainActor
private struct ReportCard: View {
    @EnvironmentObject var cue: Cue
    let report: Report
    let owner: Bool
    let changed: (Report) -> Void
    @State private var reply = ""
    @State private var busy = false
    @State private var problem = ""

    var body: some View {
        let edge: Color = report.status == "open" ? .cueAccent : report.status == "fixed" ? Color(rgb: 0x2ECC71) : Color(rgb: 0x777777)
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink(value: PhoneRoute.title(kind: report.kind, id: report.tmdbId, name: report.title)) {
                Text(report.title + report.code).font(CueType.body(16, 700)).foregroundStyle(Color.cueText).multilineTextAlignment(.leading)
            }
            .buttonStyle(PressStyle())
            HStack(spacing: 8) {
                tag(Report.name(report.problem), Color.white.opacity(0.1), .white)
                tag(report.status == "open" ? "Open" : report.status == "fixed" ? "Fixed" : "Won’t fix",
                    report.status == "wontfix" ? Color.white.opacity(0.1) : edge, report.status == "wontfix" ? .white : Color(rgb: 0x101113))
            }
            Text([owner ? report.who ?? "" : "", CueDates.short(report.createdAt) ?? "", report.release ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(CueType.body(14)).foregroundStyle(Color.cueDim)
            if let n = report.note, !n.isEmpty { Text("“\(n)”").font(CueType.body(15)).italic() }
            if let r = report.reply, !r.isEmpty { Text(r).font(CueType.body(15)).foregroundStyle(Color(rgb: 0x9AE6B4)) }
            if owner, report.status == "open" { answers }
            if !problem.isEmpty { Text(problem).font(CueType.body(14)).foregroundStyle(Color(rgb: 0xF87171)) }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05))
        .overlay(alignment: .leading) { edge.frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(report.status == "open" ? 1 : 0.8)
        .disabled(busy)
    }

    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("", text: $reply, prompt: Text("Reply (optional)").foregroundColor(Color.cueDim)).modifier(FieldLook())
            if report.release?.isEmpty == false {
                Button("Wrong video: drop this version") { answer("fixed", wrong: true) }.buttonStyle(PhonePill(primary: true, compact: true))
            }
            HStack(spacing: 10) {
                Button("Mark fixed") { answer("fixed") }.buttonStyle(PhonePill(compact: true))
                Button("Can’t fix") { answer("wontfix") }.buttonStyle(PhonePill(compact: true))
            }
        }
        .padding(.top, 8)
    }

    private func tag(_ s: String, _ back: Color, _ words: Color) -> some View {
        Text(s).font(CueType.body(11.5, 700)).foregroundStyle(words).padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(back))
    }

    private func answer(_ status: String, wrong: Bool = false) {
        busy = true
        problem = ""
        let words = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let r: Report = try await cue.send("POST", "/api/reports/\(report.id)/resolve", body: [
                    "status": status, "wrongVideo": wrong,
                    "reply": words.isEmpty && wrong ? "That version won’t be used again: the next one plays now." : words,
                ])
                changed(r)
            } catch { problem = error.localizedDescription }
            busy = false
        }
    }
}

// What's wrong? Pick one, add a word if you like, send.
@MainActor
struct ReportSheet: View {
    @EnvironmentObject var cue: Cue
    let request: PlayRequest
    let release: String
    let close: (Bool) -> Void
    @State private var picked = ""
    @State private var note = ""
    @State private var busy = false
    @State private var problem = ""

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { close(false) }
            FitScroll {
                VStack(alignment: .leading, spacing: 12) {
                    Text("What’s wrong?").font(CueType.display(24, 700))
                    Text("\(request.title)\(request.kind == "tv" ? " · S\(request.season):E\(request.episode)" : ""). The owner hears about it and you’ll hear back.")
                        .font(CueType.body(15)).foregroundStyle(Color.cueDim)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        ForEach(Report.problems, id: \.0) { key, name, hint in
                            Button { picked = key } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name).font(CueType.body(15, 700))
                                    Text(hint).font(CueType.body(12.5)).foregroundStyle(Color.white.opacity(0.55))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .background(Color.white.opacity(picked == key ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(picked == key ? Color.cueAccent : Color.white.opacity(0.12), lineWidth: 1.5))
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityAddTraits(picked == key ? .isSelected : [])
                        }
                    }
                    TextField("", text: $note, prompt: Text(picked == "other" ? "What’s wrong?" : "Anything else? (optional)").foregroundColor(Color.cueDim)).modifier(FieldLook())
                    if !problem.isEmpty { Text(problem).font(CueType.body(14)).foregroundStyle(Color(rgb: 0xF87171)) }
                    HStack(spacing: 12) {
                        Button(busy ? "Sending…" : "Send", action: send).buttonStyle(PhonePill(primary: true)).disabled(busy || picked.isEmpty).opacity(picked.isEmpty ? 0.5 : 1)
                        Button("Cancel") { close(false) }.buttonStyle(PhonePill())
                    }
                }
                .padding(22)
            }
            .frame(maxWidth: 520)
            .background(Color(rgb: 0x18181B), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(12)
        }
        .foregroundStyle(.white)
    }

    private func send() {
        busy = true
        problem = ""
        var body: [String: Any] = ["kind": request.kind, "tmdbId": request.tmdbId, "title": request.title, "problem": picked,
                                   "note": note.trimmingCharacters(in: .whitespacesAndNewlines), "release": release]
        if request.kind == "tv" { body["season"] = request.season; body["episode"] = request.episode }
        Task {
            do {
                let _: Report = try await cue.send("POST", "/api/reports", body: body)
                close(true)
            } catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
