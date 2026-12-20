import Foundation

@main
struct MenuTests {
    static func main() {
        precondition(Page.menu + [.profile] == Page.allCases)
        var nav = PageNavigation()
        precondition(!nav.menuReady)
        nav.appeared(nav.visit, highlight: nil, active: true)
        precondition(!nav.menuReady && nav.entry != nil)
        let launch = nav.entry
        nav.enableMenu()
        precondition(nav.entry == launch)
        precondition(nav.menuReady && nav.entry != nil)

        for page in Page.allCases {
            nav.moved(to: page)
            precondition(!nav.allowsContent(while: page))
            nav.preview(page)
            nav.appeared(nav.visit, highlight: page, active: true)
            // Settling over the already loaded page still stays on the rail.
            precondition(nav.ready && nav.entry == nil && !nav.allowsContent(while: page))
            nav.pick(page)
            let first = nav.entry
            precondition(first != nil && nav.allowsContent(while: page))
            nav.moved(to: nil)
            nav.appeared(nav.visit, highlight: nil, active: true)
            precondition(nav.entry == first)
            nav.moved(to: page)
            precondition(!nav.allowsContent(while: page))
            nav.pick(page)
            precondition(nav.entry != nil && nav.entry != first)
        }

        // Select before the preview debounce, move on, then return before
        // the first load completes. Only the latest visit can hand off.
        nav.moved(to: .browse)
        nav.pick(.browse)
        let stale = nav.visit
        precondition(nav.pending == .browse && !nav.allowsContent(while: .browse))
        nav.moved(to: .sports)
        precondition(nav.pending == nil)
        nav.preview(.sports)
        nav.moved(to: .browse)
        nav.pick(.browse)
        nav.appeared(stale, highlight: .browse, active: true)
        precondition(nav.pending == .browse && !nav.ready && nav.entry == nil)
        nav.appeared(nav.visit, highlight: .browse, active: true)
        precondition(nav.pending == nil && nav.ready && nav.entry != nil)

        for page in Page.allCases {
            nav.pick(page)
            nav.cancel()
            nav.appeared(nav.visit, highlight: page, active: true)
            precondition(nav.pending == nil && nav.entry == nil)
        }
        nav.pick(.movies)
        nav.appeared(nav.visit, highlight: .movies, active: false)
        precondition(nav.entry == nil && nav.pending == nil)
        nav.pick(.live)
        nav.moved(to: nil)
        nav.appeared(nav.visit, highlight: nil, active: true)
        precondition(nav.entry == nil && nav.pending == nil)

        var cold = PageNavigation()
        cold.enableMenu()
        cold.appeared(cold.visit, highlight: .home, active: true)
        precondition(cold.menuReady && cold.entry == nil)
        print("Menu preview, entry, cancellation and late page checks passed")
    }
}
