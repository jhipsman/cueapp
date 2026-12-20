import SwiftUI

// The side menu, as on Fire TV / Google TV: icons down the left; moving onto
// it opens it over the page (the names fade in and the page dims), and the
// page follows the highlight. Right goes back into the page, Back from a
// page comes here.

extension Page {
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
}

// For a page to put a title's picture behind the whole screen (Home does).
private struct BackdropKey: EnvironmentKey {
    static let defaultValue: (String?) -> Void = { _ in }
}

// A page calls this as its controls appear, including a retry button.
private struct PageReadyKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

// A one-shot request to focus page controls, distinct from previewing
// a page while the viewer is still moving through the menu.
private struct PageEntryKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var pageEntry: UUID? {
        get { self[PageEntryKey.self] }
        set { self[PageEntryKey.self] = newValue }
    }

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

// Simple pages and retry buttons have one unambiguous remote landing
// point. Returning from a detail screen must not replay an old request.
private struct EntryControl: ViewModifier {
    @Environment(\.pageEntry) private var entry
    @State private var handled: UUID?
    @FocusState private var focused: Bool
    let first: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .task(id: entry) {
                guard first, let entry, handled != entry else { return }
                handled = entry
                focused = true
            }
    }
}

extension View {
    func entryControl(_ first: Bool = true) -> some View {
        modifier(EntryControl(first: first))
    }
}

@MainActor
struct SideMenu: View {
    @EnvironmentObject var cue: Cue
    let page: Page
    var focus: FocusState<Page?>.Binding
    let open: Bool
    let pending: Page?
    let onPick: (Page) -> Void

    var body: some View {
        ZStack(alignment: .leading) {
            // The closed rail's gradient ends before the page starts.
            LinearGradient(colors: [Look.background.opacity(0.95), Look.background.opacity(0.55), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: Rail.closed)
                .opacity(open ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
            .frame(width: open ? Rail.open : Rail.closed, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
        .focusSection()
    }

    private func item<Icon: View>(_ p: Page, @ViewBuilder icon: () -> Icon) -> some View {
        let namedProfile = p == .profile && !cue.profileName.isEmpty
        return Button { pick(p) } label: {
            HStack(spacing: 32) {
                icon().frame(width: 44)
                Text(namedProfile ? cue.profileName : p.name)
                    .font(.system(size: 28, weight: page == p ? .bold : .medium))
                    .lineLimit(1)
                    .opacity(open ? 1 : 0)
                if open && pending == p {
                    ProgressView().tint(Look.ink).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(RailStyle(selected: page == p, open: open, accent: cue.accentColor))
        .accessibilityLabel(Text(namedProfile ? "Profile, \(cue.profileName)" : p.name))
        .accessibilityIdentifier("rail.\(p.name)")
        .accessibilityValue(pending == p ? "Loading" : "")
        .accessibilityAddTraits(page == p ? .isSelected : [])
        // From anywhere on the page, Left must land on its own item.
        .disabled(!open && page != p)
        .focused(focus, equals: p)
        .onMoveCommand { direction in
            guard focus.wrappedValue == p else { return }
            // tvOS can already have made this move. Only the button
            // receiving the original press may advance focus.
            let items = Page.menu + [.profile]
            guard let index = items.firstIndex(of: p) else { return }
            switch direction {
            case .up where index > 0: focus.wrappedValue = items[index - 1]
            case .down where index + 1 < items.count: focus.wrappedValue = items[index + 1]
            case .right: pick(p)
            default: break
            }
        }
    }

    private func pick(_ p: Page) {
        CueTrace.note(.pick)
        onPick(p)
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

// Cue's mark: a C around a play button (the real one, as on Fire TV).
struct CueMark: View {
    var body: some View {
        CueMarkShape().fill(Color.white).frame(width: 48, height: 48)
    }
}
