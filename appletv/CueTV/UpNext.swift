import AVKit
import SwiftUI

// Up Next at the credits, the way the big streaming apps do it on Apple TV:
// as an episode's credits start, the picture steps back into the left of
// the screen and the next episode appears beside it, its picture, name and
// story, with Next Episode counting down from 20. Then it plays straight on.
// Watch Credits (or Menu on the remote) puts the picture back full size.
// Built on Apple's own content proposals, so the player does the moving.

struct UpNextInfo {
    let line: String      // "S2:E5 · The Long Night"
    let overview: String
    let still: String?
}

final class UpNextProposal: AVContentProposalViewController {
    private let info: UpNextInfo
    private let accent: Color
    private var host: UIHostingController<UpNextCard>?

    init(info: UpNextInfo, accent: Color) {
        self.info = info
        self.accent = accent
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    // The picture, smaller, on the left; the card takes the right.
    override var preferredPlayerViewFrame: CGRect {
        let b = view.bounds
        let w = (b.width * 0.48).rounded()
        let h = (w * 9 / 16).rounded()
        return CGRect(x: 80, y: ((b.height - h) / 2).rounded(), width: w, height: h)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let card = UpNextCard(
            info: info, accent: accent,
            due: { [weak self] in self?.dateOfAutomaticAcceptance },
            next: { [weak self] in self?.dismissContentProposal(for: .accept, animated: true, completion: nil) },
            credits: { [weak self] in self?.dismissContentProposal(for: .reject, animated: true, completion: nil) }
        )
        let h = UIHostingController(rootView: card)
        h.view.backgroundColor = .clear
        addChild(h)
        view.addSubview(h.view)
        h.didMove(toParent: self)
        host = h
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let left = preferredPlayerViewFrame.maxX + 60
        host?.view.frame = CGRect(x: left, y: 0, width: view.bounds.width - left - 80, height: view.bounds.height)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        host.map { [$0] } ?? []
    }
}

// The card beside the picture.
struct UpNextCard: View {
    let info: UpNextInfo
    let accent: Color
    var due: () -> Date?
    var next: () -> Void
    var credits: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer()
            Text("UP NEXT").font(.caption.weight(.heavy)).foregroundStyle(.white.opacity(0.6))
            Artwork(url: info.still, label: info.line)
                .frame(width: 520, height: 292)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Text(info.line).font(.title3.weight(.bold)).lineLimit(2)
            if !info.overview.isEmpty {
                Text(info.overview).font(.callout).foregroundStyle(.white.opacity(0.8)).lineLimit(3)
                    .frame(maxWidth: 760, alignment: .leading)
            }
            HStack(spacing: 30) {
                Button(action: next) {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Label(label(at: ctx.date), systemImage: "play.fill")
                    }
                }
                .buttonStyle(PillStyle(primary: true))
                Button("Watch Credits", action: credits)
                    .buttonStyle(PillStyle())
            }
            .padding(.top, 10)
            Spacer()
        }
    }

    private func label(at now: Date) -> String {
        guard let d = due() else { return "Next Episode" }
        let left = max(0, Int(d.timeIntervalSince(now).rounded(.up)))
        return left > 0 ? "Next Episode in \(left)" : "Next Episode"
    }
}

// Infuse (Firecore's player), for files Apple's player can't open.
@MainActor
enum Infuse {
    static var installed: Bool {
        guard let u = URL(string: "infuse://") else { return false }
        return UIApplication.shared.canOpenURL(u)
    }

    // Opens Infuse on the file. Infuse remembers where it was left itself.
    static func play(_ file: URL, from start: Double) {
        // Everything but letters and digits escaped, so the "&" and "=" in
        // the file's own link reach Infuse as part of it.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let escaped = file.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed),
              let u = URL(string: "infuse://x-callback-url/play?url=" + escaped) else { return }
        UIApplication.shared.open(u)
    }
}
