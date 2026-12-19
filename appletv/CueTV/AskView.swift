import SwiftUI

// Ask Cue on Apple TV: ask for something to watch with one of the ideas (one
// press, nothing to type) or in your own words, with Siri dictation on the
// keyboard. The answer and its picks show underneath; asking again carries
// on the conversation. Opened from the top of Search.

struct AskRoute: Hashable {}

@MainActor
struct AskView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    // For the screenshots: asks this at once.
    var first: String? = nil
    @State private var typed = ""
    @State private var turns: [(String, String)] = []
    @State private var answer: AskAnswer?
    @State private var thinking = false
    @State private var problem = ""
    @State private var ready: Bool?
    @State private var request: Task<Void, Never>?

    static let ideas = [
        "Something funny for tonight", "A film under 90 minutes", "Best sci-fi of the 90s",
        "What should I watch next?", "Something the whole family will like", "A great thriller series",
    ]

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 34) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ask Cue").font(.system(size: 56, weight: .bold))
                        .accessibilityIdentifier("ask.heading")
                        .onAppear { CueTrace.note(.askOpen) }
                        .traceFrame(.askTitle)
                    Text("Ask for anything: a mood, a length, an actor, \"like Severance but funnier\".")
                        .foregroundStyle(.secondary)
                        .traceFrame(.askHint)
                }
                if ready == false {
                    Text("Ask Cue isn't set up on this server yet. It's turned on in Settings on the web.")
                        .foregroundStyle(.secondary)
                } else {
                    if turns.isEmpty {
                        ideaButtons
                    }
                    HStack(spacing: 24) {
                        TextField(turns.isEmpty ? "Ask your own" : "Ask a follow-up", text: $typed)
                            .frame(width: 900)
                            .onSubmit { send(typed) }
                        Button { send(typed) } label: { Label("Ask", systemImage: "sparkles") }
                            .buttonStyle(PillStyle(primary: true))
                            .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                        if !turns.isEmpty {
                            Button { startOver() } label: { Label("New Question", systemImage: "arrow.counterclockwise") }
                                .buttonStyle(PillStyle())
                        }
                    }
                    if thinking {
                        HStack(spacing: 20) {
                            LoadingMark(size: 40)
                            Text("Thinking…").foregroundStyle(.secondary)
                        }
                    }
                    if !problem.isEmpty {
                        Text(problem).foregroundStyle(.secondary)
                    }
                    if let a = answer {
                        Text(a.reply).font(.title3).frame(maxWidth: 1400, alignment: .leading)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, Look.gutter)
            .padding(.top, 30)
            if let a = answer, !a.cards.isEmpty {
                CardRow(title: a.heading ?? "For you", items: a.cards) { openCard($0, cue: cue, nav: nav) }
                    .padding(.top, 20)
                    .transition(.opacity)
            }
        }
        .background(Look.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.3), value: answer?.reply)
        .task {
            let available = await cue.askReady()
            guard !Task.isCancelled else { return }
            ready = available
            if ready == true, let first, turns.isEmpty { send(first) }
        }
        .onDisappear { cancelRequest() }
    }

    private var ideaButtons: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(0..<2, id: \.self) { line in
                HStack(spacing: 24) {
                    ForEach(AskView.ideas[(line * 3)..<(line * 3 + 3)], id: \.self) { idea in
                        Button(idea) { send(idea) }.buttonStyle(PillStyle())
                    }
                }
            }
        }
    }

    private func startOver() {
        cancelRequest()
        turns = []
        answer = nil
        problem = ""
        typed = ""
    }

    private func cancelRequest() {
        request?.cancel()
        request = nil
        thinking = false
    }

    private func send(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !thinking else { return }
        typed = ""
        problem = ""
        thinking = true
        let asked = turns + [("user", q)]
        let identity = cue.sessionID
        request = Task {
            defer {
                if !Task.isCancelled { thinking = false; request = nil }
            }
            do {
                let a = try await cue.ask(asked)
                guard !Task.isCancelled, identity == cue.sessionID else { return }
                turns = asked + [("assistant", a.reply)]
                answer = a
                // "Play X" or "Open X": its page (Play is there; nothing starts by surprise).
                if let t = a.play ?? a.open {
                    let card = a.cards.first { $0.kind == t.kind && $0.tmdbId == t.tmdbId }
                    if let card { openCard(card, cue: cue, nav: nav) }
                }
            } catch {
                guard !Task.isCancelled, identity == cue.sessionID else { return }
                problem = error.localizedDescription
            }
        }
    }
}
