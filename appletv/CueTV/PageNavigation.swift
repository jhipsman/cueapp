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
        case startingHome(UUID)
        case browsing
        case waiting
        case entered(UUID)
    }
    private var phase: Phase = .launching

    var menuReady: Bool {
        switch phase {
        case .launching, .startingHome: return false
        case .browsing, .waiting, .entered: return true
        }
    }
    var pending: Page? { phase == .waiting ? page : nil }
    // For the remote tests' failure messages (debug builds).
    var debugPhase: String { "\(phase)" }
    var entry: UUID? {
        switch phase {
        case .startingHome(let id), .entered(let id): return id
        case .launching, .browsing, .waiting: return nil
        }
    }

    func allowsContent(while highlight: Page?) -> Bool {
        highlight == nil || (highlight == page && entry != nil)
    }

    mutating func enableMenu() {
        switch phase {
        case .launching: phase = .browsing
        case .startingHome(let id): phase = .entered(id)
        default: break
        }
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
        if active && initial {
            phase = .startingHome(UUID())
        } else {
            phase = active && selected ? .entered(UUID()) : .browsing
        }
    }
}
