import Foundation

enum Page: Hashable, CaseIterable {
    case search, home, movies, shows, live, sports, browse, profile

    static let menu: [Page] = [.search, .home, .movies, .shows, .live, .sports, .browse]
}

// The Siri Remote can move again while a preview is loading. A visit owns
// its callbacks even if the viewer goes from Browse to Sports and back to
// Browse before the first request finishes.
struct PageNavigation {
    private(set) var page: Page = .home
    private(set) var visit = UUID()
    private(set) var ready = false

    private enum Phase: Equatable {
        case launching
        case browsing
        case waiting
        case entered(UUID)
    }
    private var phase: Phase = .launching

    var menuReady: Bool { phase != .launching }
    var pending: Page? { phase == .waiting ? page : nil }
    var entry: UUID? {
        if case .entered(let id) = phase { return id }
        return nil
    }

    func allowsContent(while highlight: Page?) -> Bool {
        highlight == nil || (highlight == page && entry != nil)
    }

    mutating func enableMenu() {
        if phase == .launching { phase = .browsing }
    }

    mutating func moved(to highlight: Page?) {
        // A nil highlight after entry means focus reached the page.
        if highlight == nil && phase != .waiting { return }
        if phase == .waiting && highlight == page { return }
        phase = .browsing
    }

    mutating func preview(_ target: Page) {
        guard target != page else { return }
        page = target
        visit = UUID()
        ready = false
        phase = .browsing
    }

    mutating func pick(_ target: Page) {
        preview(target)
        phase = ready ? .entered(UUID()) : .waiting
    }

    mutating func cancel() {
        if phase == .waiting { phase = .browsing }
    }

    mutating func appeared(_ owner: UUID, highlight: Page?, active: Bool) {
        guard owner == visit, !ready else { return }
        ready = true
        let initial = phase == .launching && highlight == nil
        let selected = phase == .waiting && highlight == page
        phase = active && (initial || selected) ? .entered(UUID()) : .browsing
    }
}
