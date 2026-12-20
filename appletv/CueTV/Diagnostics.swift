import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if !FRAME_TEST
import SwiftUI
import UIKit
#if DEBUG
import CryptoKit
#endif
#endif

// Only fixed codes cross the network. Never accept a title, URL, key value,
// accessibility label, exception message or other arbitrary string.
enum CueEvent: String {
    case playerAction, playerScrub, playerMenu, playerOverlap
    case up, down, left, right, select, menu, focus, rail, content, pick, enter
    case search, home, movies, shows, live, sports, browse, profile, push, back
    case askFocus, askOpen, settingsEnter, playing, stalled, failed, gap, beat, paused
    case wideFocus, posterFocus, posterPressed, titleOpen, titleReady, titleError, posterOverlap, posterClipped, ignoredPoster
    case playFocus, listFocus, infoFocus, channelFocus, playAction, listAction, infoAction, channelAction
    case searchOverlap, settingsOverlap, ignoredSelect, bannerOverlap, liveOverlap, titleOverlap, askOverlap, narrow, blocked
}

#if DEBUG || FRAME_TEST
// A single missed click after scrolling can leave the highlight in place.
// Only monitor known targets. Settings toggles act in place and a long
// press can open a context menu instead of a title.
struct SelectionCheck {
    private var onRail = false
    private var pending: (since: TimeInterval, issue: CueEvent)?

    mutating func record(_ event: CueEvent, now: TimeInterval, posterVisible: Bool = false) {
        switch event {
        case .rail: onRail = true; pending = nil
        case .content, .push, .back, .paused, .playing, .titleOpen:
            onRail = false
            pending = nil
        case .pick, .enter, .focus, .posterPressed, .menu, .wideFocus, .posterFocus:
            pending = nil
        case .select where onRail: pending = (now, .ignoredSelect)
        case .select where posterVisible: pending = (now, .ignoredPoster)
        default: break
        }
    }

    mutating func warning(now: TimeInterval, posterVisible: Bool) -> CueEvent? {
        guard let request = pending, now - request.since > 1 else { return nil }
        pending = nil
        if request.issue == .ignoredPoster && !posterVisible { return nil }
        return request.issue
    }
}
#endif

enum CueRegion: Int {
    case banner, facts, synopsis, liveTitle, liveTime, liveDetail
    case titleLogo, titleFacts, titleText, askTitle, askHint
    case askButton, queryBox, sections, options
    case posterImage, posterTitle, posterEpisode, shelfViewport
    case playerTitle, playerEpisode, playerTime, playerActions, playerHint

    var warning: CueEvent {
        switch self {
        case .banner, .facts, .synopsis: return .bannerOverlap
        case .liveTitle, .liveTime, .liveDetail: return .liveOverlap
        case .titleLogo, .titleFacts, .titleText: return .titleOverlap
        case .askTitle, .askHint: return .askOverlap
        case .askButton, .queryBox: return .searchOverlap
        case .sections, .options: return .settingsOverlap
        case .posterImage, .posterTitle, .posterEpisode: return .posterOverlap
        case .shelfViewport: return .posterClipped
        case .playerTitle, .playerEpisode, .playerTime, .playerActions, .playerHint: return .playerOverlap
        }
    }
}

extension CueRegion {
    // These fixture screens always have a heading and supporting text.
    // An empty or incomplete set of measurements is not a passing check.
    static let expected: [String: Set<CueRegion>] = [
        "home": [.banner, .facts, .synopsis],
        "title": [.titleLogo, .titleFacts, .titleText],
        "ask": [.askTitle, .askHint],
        "live": [.liveTitle, .liveTime, .liveDetail],
    ]

    static func detect(_ frames: [CueRegion: CGRect]) -> Set<CueEvent> {
        var issues: Set<CueEvent> = []
        if frames.values.contains(where: { $0.width < 20 || $0.height < 12 }) {
            issues.insert(.narrow)
        }
        if let viewport = frames[.shelfViewport] {
            // The image lifts by up to 20 points. Its caption should stay
            // inside the visible part of the shelf, below the fixed banner.
            for region in [CueRegion.posterImage, .posterTitle, .posterEpisode] {
                guard let card = frames[region] else { continue }
                let bleed: CGFloat = region == .posterImage ? 22 : 5
                if !viewport.insetBy(dx: -bleed, dy: -bleed).contains(card) {
                    issues.insert(.posterClipped)
                }
            }
        }
        for (first, a) in frames {
            for (second, b) in frames where first.rawValue < second.rawValue &&
                first.warning == second.warning {
                let overlap = a.intersection(b)
                if !overlap.isNull && overlap.width > 8 && overlap.height > 5 {
                    issues.insert(first.warning)
                }
            }
        }
        return issues
    }
}

#if !FRAME_TEST
extension View {
    @MainActor @ViewBuilder
    func traceFrame(_ region: CueRegion, when visible: Bool = true) -> some View {
        #if DEBUG
        if CueTrace.measuring {
            // Insert only the measurement view when a poster gains focus.
            // Switching the content branch here would recreate the artwork.
            background {
                if visible { TraceBox(region: region).allowsHitTesting(false).accessibilityHidden(true) }
            }
        } else { self }
        #else
        self
        #endif
    }
}

@MainActor
enum CueTrace {
    static func note(_ event: CueEvent) {
        #if DEBUG
        guard enabled, active, queue.count < 80 else { return }
        let posterVisible = event == .select && visibleFrames()[.posterImage] != nil
        selection.record(event, now: ProcessInfo.processInfo.systemUptime, posterVisible: posterVisible)
        queue.append(event)
        #endif
    }

    static func page(_ page: Page) {
        #if DEBUG
        if let code = CueEvent(rawValue: String(describing: page)) {
            currentPage = code
            note(code)
        }
        #endif
    }

    static func press(_ button: UIPress.PressType) {
        #if DEBUG
        switch button {
        case .upArrow: note(.up)
        case .downArrow: note(.down)
        case .leftArrow: note(.left)
        case .rightArrow: note(.right)
        case .select: note(.select)
        case .menu: note(.menu)
        default: break
        }
        #endif
    }

    #if DEBUG
    private static let host = Bundle.main.object(forInfoDictionaryKey: "CueTraceHost") as? String ?? ""
    private static let secret = Bundle.main.object(forInfoDictionaryKey: "CueTraceKey") as? String ?? ""
    static let enabled = secret.count == 64 && host.split(separator: ".").count == 4 &&
        host.allSatisfy { $0.isNumber || $0 == "." }
    #if targetEnvironment(simulator)
    private static let fixture = UserDefaults.standard.bool(forKey: "checkLayout") ? Shot.name : nil
    static var measuring: Bool { enabled || fixture != nil }
    #else
    static var measuring: Bool { enabled }
    #endif
    static let boxes = NSHashTable<UIView>.weakObjects()
    private static var selection = SelectionCheck()
    private static var active = false
    private static var currentPage: CueEvent = .home
    private static var queue: [CueEvent] = []
    private static var sending = false
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 3
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func monitor() async {
        #if targetEnvironment(simulator)
        if let fixture {
            if let expected = CueRegion.expected[fixture] {
                await checkLayout(fixture, expected: expected)
            }
            return
        }
        #endif
        guard enabled, !active else { return }
        active = true
        note(currentPage)
        defer {
            note(.paused)
            flush()
            active = false
        }
        var previous = ProcessInfo.processInfo.systemUptime
        var previousIssues: Set<CueEvent> = []
        var reported: Set<CueEvent> = []
        var tick = 0
        while !Task.isCancelled {
            let now = ProcessInfo.processInfo.systemUptime
            if now - previous > 0.65 { note(.gap) }
            let frames = visibleFrames()
            if let warning = selection.warning(now: now, posterVisible: frames[.posterImage] != nil) {
                note(warning)
            }
            previous = now
            let issues = CueRegion.detect(frames)
            let stable = issues.intersection(previousIssues)
            for event in stable.subtracting(reported) { note(event) }
            reported = stable
            previousIssues = issues
            if tick % 8 == 0 { note(.beat) }
            flush()
            tick += 1
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
    }

    #if targetEnvironment(simulator)
    // The disposable screenshot runner reads a verdict from the app's
    // sandbox. No viewer, network connection, image or user data is used.
    private static func checkLayout(_ name: String, expected: Set<CueRegion>) async {
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CueLayout.txt")
        var previous = ""
        var written = ""
        while !Task.isCancelled {
            let frames = visibleFrames()
            let missing = expected.subtracting(frames.keys).map { String(describing: $0) }.sorted()
            let warnings = CueRegion.detect(frames).map(\.rawValue).sorted()
            let result = ([name] + missing.map { "missing-" + $0 } + warnings).joined(separator: " ")
            if result == previous, result != written {
                try? Data(result.utf8).write(to: file, options: .atomic)
                written = result
            }
            previous = result
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
    }
    #endif

    private static func visibleFrames() -> [CueRegion: CGRect] {
        var frames: [CueRegion: CGRect] = [:]
        for case let view as RegionView in boxes.allObjects {
            guard let window = view.window, window.isKeyWindow, !view.bounds.isEmpty else { continue }
            let rect = view.convert(view.bounds, to: window)
            guard rect.intersects(window.bounds) else { continue }
            frames[view.region] = rect
        }
        return frames
    }

    private static func flush() {
        guard !sending, !queue.isEmpty, let url = URL(string: "http://\(host):8799/events") else { return }
        let payload = "\(Int(Date().timeIntervalSince1970)) \(UUID().uuidString) " +
            queue.map(\.rawValue).joined(separator: " ")
        queue.removeAll(keepingCapacity: true)
        let body = Data(payload.utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: Data(secret.utf8)))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(Data(mac).base64EncodedString(), forHTTPHeaderField: "X-Cue-MAC")
        sending = true
        session.dataTask(with: request) { _, _, _ in
            Task { @MainActor in sending = false }
        }.resume()
    }
    #endif
}

#if DEBUG
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class RegionView: UIView {
    var region: CueRegion = .banner
}

private struct TraceBox: UIViewRepresentable {
    let region: CueRegion
    func makeUIView(context: Context) -> RegionView {
        let view = RegionView()
        view.isUserInteractionEnabled = false
        view.region = region
        CueTrace.boxes.add(view)
        return view
    }
    func updateUIView(_ view: RegionView, context: Context) { view.region = region }
}
#endif

#endif
