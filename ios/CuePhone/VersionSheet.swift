import SwiftUI

// The version list, as on the web: every version Cue found for a film or
// an episode, in the order Play tries them (the first is what Play picks
// by itself), each with its picture, HDR, sound, size and where it came
// from, to pick the one to play. Opened by Play with Streaming quality >
// Pick version myself on, from the player's Versions menu, and from a
// title page's Choose a version.
@MainActor
struct VersionSheet: View {
    @EnvironmentObject var cue: Cue
    let request: PlayRequest
    let current: Int // the option playing now; 0 before anything plays
    let pick: (VersionRow) -> Void
    let close: () -> Void
    @State private var list: VersionList?
    @State private var problem = ""
    @State private var fresh = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { close() }
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose a version").font(CueType.display(24, 700))
                Text([list?.title ?? request.title, count].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(CueType.body(15)).foregroundStyle(Color.cueDim)
                if let rows = list?.versions {
                    if rows.isEmpty {
                        Text("No versions were found.").font(CueType.body(15)).foregroundStyle(Color.cueDim)
                    } else {
                        ScrollViewReader { reader in
                            ScrollView {
                                LazyVStack(spacing: 8) {
                                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, v in
                                        row(v, best: i == 0).id(v.option)
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                            .onAppear { if current > 1 { reader.scrollTo(current, anchor: .center) } }
                        }
                    }
                } else if problem.isEmpty {
                    Skeleton().frame(height: 160)
                }
                if !problem.isEmpty { Text(problem).font(CueType.body(14)).foregroundStyle(Color(rgb: 0xF87171)) }
                HStack(spacing: 12) {
                    Button("Search again") { list = nil; problem = ""; fresh += 1 }
                        .buttonStyle(PhonePill())
                        .disabled(list == nil && problem.isEmpty)
                    Button("Close", action: close).buttonStyle(PhonePill())
                }
            }
            .padding(22)
            .frame(maxWidth: 560, maxHeight: 640)
            .fixedSize(horizontal: false, vertical: list == nil)
            .background(Color(rgb: 0x18181B), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(12)
        }
        .foregroundStyle(.white)
        .task(id: fresh) {
            do { list = try await cue.versions(request, fresh: fresh > 0) }
            catch is CancellationError {}
            catch { problem = error.localizedDescription }
        }
    }

    private var count: String {
        guard let n = list?.versions.count else { return "Finding every version…" }
        return n == 1 ? "1 version found" : "\(n) versions found"
    }

    private func row(_ v: VersionRow, best: Bool) -> some View {
        Button { pick(v) } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let r = v.resolution ?? (v.youtube == true ? "YouTube" : nil), !r.isEmpty { tag(r) }
                        if let h = v.hdr, !h.isEmpty { tag(h) }
                        if best { mark("BEST MATCH") }
                        if v.option == current { mark("PLAYING") }
                    }
                    if !v.details.isEmpty { Text(v.details).font(CueType.body(15, 700)).lineLimit(1) }
                    Text(v.release).font(CueType.body(12.5)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 3) {
                    if !v.size.isEmpty { Text(v.size).font(CueType.body(15, 700)) }
                    Text(v.source).font(CueType.body(12.5)).foregroundStyle(Color.white.opacity(0.65))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(v.option == current ? Color.cueAccent : Color.white.opacity(0.1), lineWidth: 1.5))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel([v.resolution, v.hdr, v.details, v.size, v.source].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(CueType.body(11, 700))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
    }

    private func mark(_ s: String) -> some View {
        Text(s).font(CueType.body(11, 700)).tracking(0.7).foregroundStyle(Color.cueAccent)
    }
}
