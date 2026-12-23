import SwiftUI

// Cue's own icons and logo, the same shapes as the web app's
// (CueIconPaths.swift), drawn as lines at any size.

// Reads the plain paths in CueIconPaths: M, L, C and Z, absolute.
@MainActor
enum CuePaths {
    private static var read: [String: Path] = [:]

    static func path(_ text: String) -> Path {
        if let hit = read[text] { return hit }
        var out = Path()
        var numbers: [CGFloat] = []
        var command: Character = "M"
        func finish() {
            switch command {
            case "M" where numbers.count >= 2: out.move(to: CGPoint(x: numbers[0], y: numbers[1]))
            case "L" where numbers.count >= 2: out.addLine(to: CGPoint(x: numbers[0], y: numbers[1]))
            case "C" where numbers.count >= 6:
                out.addCurve(to: CGPoint(x: numbers[4], y: numbers[5]),
                             control1: CGPoint(x: numbers[0], y: numbers[1]),
                             control2: CGPoint(x: numbers[2], y: numbers[3]))
            default: break
            }
            numbers.removeAll(keepingCapacity: true)
        }
        for word in text.split(separator: " ") {
            if let first = word.first, first.isLetter {
                finish()
                command = first
                if first == "Z" { out.closeSubpath() }
            } else if let n = Double(word) {
                numbers.append(CGFloat(n))
            }
        }
        finish()
        read[text] = out
        return out
    }
}

// A path made in a box of its own size, stretched to fit.
struct BoxedPath: Shape {
    let made: Path
    var box = CGSize(width: 24, height: 24)

    func path(in rect: CGRect) -> Path {
        made.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / box.width, y: rect.height / box.height))
    }
}

@MainActor
struct CueIcon: View {
    let name: String
    var size: CGFloat = 20
    var line: CGFloat = 2
    var filled = false

    init(_ name: String, size: CGFloat = 20, line: CGFloat = 2, filled: Bool = false) {
        self.name = name
        self.size = size
        self.line = line
        self.filled = filled
    }

    var body: some View {
        let shape = BoxedPath(made: CuePaths.path(CueIconPaths.all[name] ?? ""))
        ZStack {
            if filled { shape.fill() }
            shape.stroke(style: StrokeStyle(lineWidth: line * size / 24, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// Back and forward 10: a round arrow with the number inside.
@MainActor
struct SkipIcon: View {
    let back: Bool
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            CueIcon("skip-back-arrow", size: size)
                .scaleEffect(x: back ? 1 : -1, y: 1)
            Text("10")
                .font(CueType.body(size / 3, 700))
                .offset(y: size * 0.035)
        }
        .frame(width: size, height: size)
    }
}

// The logo: the mark and the word, as in the web app's top bar.
@MainActor
struct CueLockup: View {
    var height: CGFloat = 27

    var body: some View {
        let box = CGSize(width: 652, height: 256)
        ZStack {
            BoxedPath(made: CuePaths.path(CueIconPaths.mark), box: box)
                .fill(LinearGradient(colors: [Color(rgb: 0xF4F4F5), Color(rgb: 0xA1A1AA)],
                                     startPoint: .topLeading, endPoint: UnitPoint(x: 0.4, y: 1)))
            BoxedPath(made: CuePaths.path(CueIconPaths.word), box: box)
                .fill(Color.cueText)
        }
        .frame(width: height * 652 / 256, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cue")
    }
}
