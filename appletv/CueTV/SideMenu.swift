import SwiftUI

// The side menu, as on Fire TV / Google TV: icons down the left; moving onto
// it opens it over the page (the names fade in and the page dims), and the
// page follows the highlight. Right goes back into the page, Back from a
// page comes here.

enum Page: Hashable, CaseIterable {
    case search, home, movies, shows, live, sports, browse, profile

    var name: String {
        switch self {
        case .search: return "Search"
        case .home: return "Home"
        case .movies: return "Movies"
        case .shows: return "Shows"
        case .live: return "Live TV"
        case .sports: return "Sports"
        case .browse: return "Browse"
        case .profile: return "Profile"
        }
    }

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .home: return "house"
        case .movies: return "film"
        case .shows: return "tv"
        case .live: return "dot.radiowaves.left.and.right"
        case .sports: return "sportscourt"
        case .browse: return "square.grid.2x2"
        case .profile: return "person.crop.circle"
        }
    }

    static let menu: [Page] = [.search, .home, .movies, .shows, .live, .sports, .browse]
}

// For a page to put a title's picture behind the whole screen (Home does).
private struct BackdropKey: EnvironmentKey {
    static let defaultValue: (String?) -> Void = { _ in }
}

// For the first page to say it has something to highlight.
private struct PageReadyKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var pageReady: () -> Void {
        get { self[PageReadyKey.self] }
        set { self[PageReadyKey.self] = newValue }
    }

    var setBackdrop: (String?) -> Void {
        get { self[BackdropKey.self] }
        set { self[BackdropKey.self] = newValue }
    }
}

enum Rail {
    static let closed: CGFloat = 144
    static let open: CGFloat = 424
}

@MainActor
struct SideMenu: View {
    @EnvironmentObject var cue: Cue
    @Binding var page: Page
    var focus: FocusState<Page?>.Binding
    let open: Bool
    var onPick: () -> Void = {}

    var body: some View {
        ZStack(alignment: .leading) {
            // Closed: dark at the menu, fading out to the right.
            LinearGradient(colors: [Look.background.opacity(0.95), Look.background.opacity(0.55), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: Rail.open)
                .opacity(open ? 0 : 1)
            VStack(alignment: .leading, spacing: 8) {
                CueMark().padding(.leading, 28).padding(.bottom, 56)
                ForEach(Page.menu, id: \.self) { p in
                    item(p) { Image(systemName: p.icon).font(.system(size: 34, weight: .regular)) }
                }
                Spacer()
                item(.profile) {
                    Circle().fill(cue.accentColor)
                        .frame(width: 44, height: 44)
                        .overlay(Text(String(cue.profileName.prefix(1)).uppercased())
                            .font(.system(size: 22, weight: .bold)).foregroundStyle(.black))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 40)
            .padding(.bottom, 36)
            .frame(width: Rail.open, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
        .focusSection()
    }

    private func item<Icon: View>(_ p: Page, @ViewBuilder icon: () -> Icon) -> some View {
        Button { page = p; onPick() } label: {
            HStack(spacing: 32) {
                icon().frame(width: 44)
                Text(p == .profile ? (cue.profileName.isEmpty ? "Profile" : cue.profileName) : p.name)
                    .font(.system(size: 28, weight: page == p ? .bold : .medium))
                    .lineLimit(1)
                    .opacity(open ? 1 : 0)
            }
        }
        .buttonStyle(RailStyle(selected: page == p, open: open, accent: cue.accentColor))
        .focused(focus, equals: p)
    }
}

struct RailStyle: ButtonStyle {
    let selected: Bool
    let open: Bool
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        RailBody(configuration: configuration, selected: selected, open: open, accent: accent)
    }

    private struct RailBody: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let open: Bool
        let accent: Color
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .padding(.leading, 28)
                .frame(width: open ? Rail.open - 40 : Rail.closed - 40, height: 80, alignment: .leading)
                .foregroundStyle(focused ? Look.ink : (selected ? .white : .white.opacity(0.6)))
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(focused ? Color.white : .clear))
                .overlay(alignment: .leading) {
                    if selected {
                        Capsule().fill(accent).frame(width: 6, height: 36).offset(x: -16)
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
        }
    }
}

// Cue's mark: a C around a play button.
struct CueMark: View {
    var body: some View {
        ZStack {
            Circle().trim(from: 0.1, to: 0.9)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(0))
                .frame(width: 44, height: 44)
            Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).offset(x: 2)
        }
        .foregroundStyle(.white)
        .frame(width: 48, height: 48)
    }
}
