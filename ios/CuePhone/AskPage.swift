import SwiftUI

// Ask Cue: say what you're in the mood for, or ask about a film, a show or
// a person. The answer comes with posters; "play Dune" plays it.
@MainActor
struct AskPage: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @State private var turns: [Turn] = []
    @State private var text = ""
    @State private var busy = false
    @State private var ready: Bool?
    @State private var problem = ""
    @FocusState private var typing: Bool

    struct Turn: Identifiable {
        let id = UUID()
        let mine: Bool
        let text: String
        var heading: String?
        var cards: [WatchCard] = []
    }

    private static let ideas = ["Something funny for tonight", "A film under 90 minutes", "Best sci-fi of the 90s",
                                "What should I watch next?", "Something the whole family will like", "Who directed Dune?"]

    var body: some View {
        ScrollViewReader { proxy in
            CuePage(room: 230) {
                VStack(alignment: .leading, spacing: 18) {
                    head
                    if ready == false {
                        (Text("Ask Cue isn’t set up yet. The owner can turn it on in ") + Text("Settings › Movie info").bold() + Text(" with a Claude API key."))
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glass(20)
                    }
                    if turns.isEmpty, ready == true {
                        Text(cue.profileName.isEmpty ? "Hi! What are we watching?" : "Hi \(cue.profileName)! What are we watching?")
                            .font(CueType.body(22.4, 700))
                            .padding(.top, 12)
                    }
                }
                .padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(turns) { bubble($0).id($0.id) }
                    if busy {
                        Typing().padding(.horizontal, 16)
                    }
                    if !problem.isEmpty {
                        Text(problem).font(CueType.body(15)).foregroundStyle(Color(rgb: 0xF87171)).padding(.horizontal, 16)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.top, 22)
            }
            .onChange(of: turns.count) { _, _ in
                guard let last = turns.last else { return }
                withAnimation(.cueSettle(0.4)) { proxy.scrollTo(last.mine ? AnyHashable("end") : AnyHashable(last.id), anchor: last.mine ? .bottom : .center) }
            }
        }
        .overlay(alignment: .bottom) {
            bar.padding(.bottom, typing ? 8 : PhoneShell.barGap + 72 - ScreenSize.insets.bottom)
                .animation(.cueSettle(0.25), value: typing)
        }
        .task { if ready == nil { ready = await cue.askReady() } }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 14) {
            CueIcon("sparkles", size: 22)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Circle().fill(RadialGradient(colors: [.white.opacity(0.5), Color.cueAccent.opacity(0.8), Color(rgb: 0x8250FF).opacity(0.9)],
                                                         center: UnitPoint(x: 0.3, y: 0.3), startRadius: 0, endRadius: 40)))
                .shadow(color: Color(rgb: 0x8250FF).opacity(0.5), radius: 14)
            VStack(alignment: .leading, spacing: 4) {
                PageTitle(text: "Ask Cue", size: 22.4)
                DimText("Tell me what you’re in the mood for, or ask about any film, show or person.")
            }
        }
    }

    @ViewBuilder
    private func bubble(_ t: Turn) -> some View {
        VStack(alignment: t.mine ? .trailing : .leading, spacing: 16) {
            Text(t.text)
                .font(CueType.body(16, t.mine ? 600 : 400))
                .lineSpacing(3)
                .foregroundStyle(t.mine ? Color(rgb: 0x04110F) : Color.cueText)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background {
                    let shape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: t.mine ? 20 : 6,
                                                       bottomTrailingRadius: t.mine ? 6 : 20, topTrailingRadius: 20, style: .continuous)
                    if t.mine {
                        shape.fill(Color.cueAccent.opacity(0.85))
                    } else {
                        shape.fill(Color(rgb: 0x1C1E24).opacity(0.75)).overlay(shape.strokeBorder(Color.white.opacity(0.14)))
                    }
                }
                .frame(maxWidth: ScreenSize.width * 0.84, alignment: t.mine ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: t.mine ? .trailing : .leading)
                .padding(.horizontal, 16)
            if !t.cards.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    if let h = t.heading, !h.isEmpty { SectionTitle(text: h, size: 18).padding(.horizontal, 16) }
                    PosterGrid(cards: t.cards, row: "ask")
                }
            }
        }
    }

    private var bar: some View {
        VStack(spacing: 10) {
            if !typing {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.ideas, id: \.self) { idea in
                            Button { send(idea) } label: {
                                Text(idea)
                                    .font(CueType.body(13.6))
                                    .foregroundStyle(Color.cueText)
                                    .padding(.horizontal, 14)
                                    .frame(height: 40)
                                    .background(Capsule().fill(Color.white.opacity(0.06)))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16)))
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollIndicators(.hidden)
            }
            HStack(spacing: 8) {
                TextField("", text: $text, prompt: Text("Ask Cue, or tell it what to play").foregroundColor(Color.cueDim))
                    .font(CueType.body(16))
                    .foregroundStyle(Color.cueText)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit { send(text) }
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(Capsule().fill(Color.black.opacity(0.25)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
                let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
                Button { send(text) } label: {
                    CueIcon("send", size: 18)
                        .foregroundStyle(Color.cueInk)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(.white))
                }
                .buttonStyle(PressStyle())
                .opacity(empty || busy ? 0.4 : 1)
                .disabled(empty || busy)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 10)
        .glass(26)
        .padding(.horizontal, 10)
        .disabled(ready != true || busy)
    }

    private func send(_ said: String) {
        let s = String(said.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !s.isEmpty, !busy else { return }
        text = ""
        problem = ""
        typing = false
        turns.append(Turn(mine: true, text: s))
        busy = true
        Task {
            defer { busy = false }
            do {
                let a = try await cue.ask(turns.map { ($0.mine ? "user" : "assistant", $0.text) })
                turns.append(Turn(mine: false, text: a.reply, heading: a.heading, cards: a.cards))
                if let p = a.play {
                    cue.playing = PlayRequest(kind: p.kind, tmdbId: p.tmdbId, season: 1, episode: 1,
                                              title: a.cards.first { $0.tmdbId == p.tmdbId }?.title ?? "", subtitle: "", start: -1)
                } else if let o = a.open {
                    nav.go(.title(kind: o.kind, id: o.tmdbId, name: ""))
                }
            } catch is CancellationError {
            } catch {
                if turns.last?.mine == true { turns.removeLast() }
                text = s
                problem = error.localizedDescription
            }
        }
    }
}

// Three dots while Cue thinks.
private struct Typing: View {
    @State private var on = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Color.cueText)
                    .frame(width: 7, height: 7)
                    .opacity(on ? 1 : 0.25)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.17), value: on)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(Color(rgb: 0x1C1E24).opacity(0.75), in: Capsule())
        .onAppear { on = true }
        .accessibilityLabel("Thinking")
    }
}
