import SwiftUI

// My List (from Home's rows, so it's the same list everywhere) and You:
// the profile, switching profile, playback choices, the server and
// signing out.

@MainActor
struct MyListTab: View {
    @EnvironmentObject var cue: Cue

    var body: some View {
        NavigationStack {
            MyListPage(catalog: cue.catalog)
                .navigationTitle("My List")
                .cueDestinations()
        }
    }
}

@MainActor
private struct MyListPage: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var catalog: HomeCatalog

    var body: some View {
        let rows = catalog.home?.visibleRows(only: nil) ?? []
        let list = rows.first { $0.key == "my-list" }?.items ?? []
        let going = rows.first { $0.key == "continue" }
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let going, !going.items.isEmpty {
                    Shelf(row: going)
                }
                if !list.isEmpty {
                    PosterGrid(cards: list)
                } else if catalog.home == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 160)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "bookmark").font(.system(size: 36)).foregroundStyle(Color.cueDim)
                        Text("Nothing on your list yet").font(.headline)
                        Text("Tap My List on any film or show to keep it here.")
                            .font(.subheadline)
                            .foregroundStyle(Color.cueDim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                }
            }
            .padding(.vertical, 12)
        }
        .background(CueBackdrop())
        .refreshable {
            cue.homeChanges += 1
            catalog.refresh(cue)
        }
        .onAppear { catalog.refresh(cue) }
    }
}

@MainActor
struct YouTab: View {
    @EnvironmentObject var cue: Cue
    @AppStorage("autoNext") private var autoNext = true
    @State private var confirmSignOut = false
    @State private var me: Profile?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        if let me {
                            ProfileFace(profile: me, size: 56)
                        } else {
                            RoundedRectangle(cornerRadius: 12).fill(cue.accentColor).frame(width: 56, height: 56)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cue.profileName).font(.headline)
                            Text(cue.server.replacingOccurrences(of: "https://", with: ""))
                                .font(.footnote)
                                .foregroundStyle(Color.cueDim)
                        }
                    }
                    .padding(.vertical, 4)
                    Button { cue.switchProfile() } label: {
                        Label("Switch Profile", systemImage: "person.2")
                    }
                }
                Section("Playback") {
                    Toggle("Play the next episode automatically", isOn: $autoNext)
                }
                Section {
                    Button { cue.changeServer() } label: {
                        Label("Change Server", systemImage: "server.rack")
                    }
                    Button(role: .destructive) { confirmSignOut = true } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } footer: {
                    Text("Cue \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                }
            }
            .scrollContentBackground(.hidden)
            .background(CueBackdrop())
            .navigationTitle("You")
            .confirmationDialog("Sign out of Cue on this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { Task { await cue.signOut() } }
            }
            .task {
                if let all = try? await cue.profiles() {
                    me = all.profiles.first { $0.id == all.active }
                }
            }
        }
    }
}
