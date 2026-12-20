import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct MultiviewLayout: Identifiable {
    let id: String
    let name: String
    let rects: [CGRect] // fractions of the screen

    static let third: CGFloat = 1.0 / 3

    static func grid(_ cols: Int, _ rows: Int) -> [CGRect] {
        (0..<rows).flatMap { y in
            (0..<cols).map { x in
                CGRect(x: CGFloat(x) / CGFloat(cols), y: CGFloat(y) / CGFloat(rows), width: 1 / CGFloat(cols), height: 1 / CGFloat(rows))
            }
        }
    }

    static let all: [MultiviewLayout] = {
        let t = third
        return [
            MultiviewLayout(id: "two", name: "Two", rects: [CGRect(x: 0, y: 0.25, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.5)]),
            MultiviewLayout(id: "four", name: "Four", rects: grid(2, 2)),
            MultiviewLayout(id: "big3", name: "One big, three small", rects: [
                CGRect(x: 0, y: 0, width: 2 * t, height: 1),
                CGRect(x: 2 * t, y: 0, width: t, height: t), CGRect(x: 2 * t, y: t, width: t, height: t), CGRect(x: 2 * t, y: 2 * t, width: t, height: t),
            ]),
            MultiviewLayout(id: "six", name: "Six", rects: grid(3, 2)),
            MultiviewLayout(id: "big5", name: "One big, five small", rects: [
                CGRect(x: 0, y: 0, width: 2 * t, height: 2 * t),
                CGRect(x: 2 * t, y: 0, width: t, height: t), CGRect(x: 2 * t, y: t, width: t, height: t),
                CGRect(x: 0, y: 2 * t, width: t, height: t), CGRect(x: t, y: 2 * t, width: t, height: t), CGRect(x: 2 * t, y: 2 * t, width: t, height: t),
            ]),
            MultiviewLayout(id: "nine", name: "Nine", rects: grid(3, 3)),
        ]
    }()

    // Use the destination's actual indices, including the empty suffix
    // when the new layout is smaller. Never construct e.g. 9..<2.
    func changes(from old: MultiviewLayout) -> (added: Range<Int>, removed: Range<Int>) {
        (rects.indices.dropFirst(old.rects.count), old.rects.indices.dropFirst(rects.count))
    }

    static func named(_ id: String) -> MultiviewLayout { all.first { $0.id == id } ?? all[0] }
}

extension LivePlay {
    // Only try a direct stream and a distinct, server-relative relay.
    // An absent relay must not tune the root of the Cue server.
    func sources(server: String) -> [URL] {
        var result: [URL] = []
        if let direct, let source = URL(string: direct), source.host != nil,
           ["http", "https"].contains(source.scheme?.lowercased() ?? "") {
            result.append(source)
        }
        if url.hasPrefix("/"), let relay = URL(string: server + url),
           relay.host != nil, !result.contains(relay) {
            result.append(relay)
        }
        return result
    }
}

// A sample every three seconds. The longer grace period for starting a
// conversion expires on the first real movement. Pauses never time out.
struct PlaybackWatchdog {
    enum Event { case playing, stalled, timeout }

    private var previous = 0.0
    private var stalled = 0
    private var started = false
    private var announcedStall = false
    private let initialLimit: Int
    private let limit: Int

    init(live: Bool, converted: Bool = false) {
        limit = live ? 18 : 30
        initialLimit = converted ? 60 : limit
    }

    mutating func sample(time: Double, paused: Bool) -> Event? {
        defer { if time.isFinite { previous = time } }
        if paused {
            stalled = 0
            return nil
        }
        if time.isFinite, abs(time - previous) > 0.05 {
            let report = !started || announcedStall
            stalled = 0
            announcedStall = false
            started = true
            return report ? .playing : nil
        }
        stalled += 3
        if stalled >= (started ? limit : initialLimit) { return .timeout }
        if stalled == 6 {
            announcedStall = true
            return .stalled
        }
        return nil
    }
}
