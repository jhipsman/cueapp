import SwiftUI

// The app once signed in: the tab bar along the top, as in Apple's own TV
// apps, and whatever is playing full screen over it.
@MainActor
struct MainTabs: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        TabView {
            BrowseStack { HomeView(only: nil) }
                .tabItem { Label("Home", systemImage: "house") }
            BrowseStack { HomeView(only: "tv") }
                .tabItem { Label("Shows", systemImage: "tv") }
            BrowseStack { HomeView(only: "movie") }
                .tabItem { Label("Movies", systemImage: "film") }
            LiveView()
                .tabItem { Label("Live TV", systemImage: "dot.radiowaves.left.and.right") }
            SportsView()
                .tabItem { Label("Sports", systemImage: "sportscourt") }
            BrowseStack { SearchView() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            BrowseStack { MyListView() }
                .tabItem { Label("My List", systemImage: "plus.square.on.square") }
            BrowseStack { CollectionsView() }
                .tabItem { Label("Browse", systemImage: "square.grid.2x2") }
            SettingsView()
                .tabItem { Label(cue.profileName.isEmpty ? "Profile" : cue.profileName, systemImage: "person.crop.circle") }
        }
        .fullScreenCover(item: $cue.playing) { r in
            VODPlayerScreen(request: r).environmentObject(cue)
        }
        // A live TV reminder switching to its channel (LiveReminders.swift).
        .background {
            Color.clear.fullScreenCover(item: $cue.livePlaying) { ch in
                PlayerScreen(channel: ch).environmentObject(cue)
            }
        }
    }
}
