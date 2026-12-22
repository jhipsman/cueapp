import SwiftUI

// Who's watching?, and Manage profiles: add, rename, recolor, lock with a
// PIN, remove.

@MainActor
struct PhoneProfiles: View {
    @EnvironmentObject var cue: Cue
    @State private var profiles: [Profile] = []
    @State private var problem = ""
    @State private var asking: Profile?
    @State private var pin = ""
    @State private var choosing: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack { CueLockup(height: 27); Spacer() }.padding(.horizontal, 20).padding(.top, 14)
            ScrollView {
                VStack(spacing: 32) {
                    Text("Who’s watching?").font(CueType.display(28.8, 600))
                    if !problem.isEmpty && profiles.isEmpty {
                        LoadProblem(message: problem) { Task { await load() } }
                    } else if profiles.isEmpty {
                        Spinner()
                    } else {
                        TileGrid {
                            ForEach(profiles) { p in
                                Button { if p.hasPin { asking = p } else { choose(p, pin: "") } } label: {
                                    ProfileTile(name: p.name, avatar: p.avatar) {
                                        if choosing == p.id {
                                            Spinner(size: 40)
                                        } else if p.hasPin {
                                            CueIcon("key", size: 16).padding(7).background(Circle().fill(.black.opacity(0.55)))
                                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(6)
                                        }
                                    }
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                        if !problem.isEmpty {
                            Text(problem).font(CueType.body(15)).foregroundStyle(Color(rgb: 0xF87171)).multilineTextAlignment(.center)
                        }
                    }
                    Button { Task { await cue.signOut() } } label: {
                        Text("SIGN OUT")
                            .font(CueType.body(16)).tracking(1.6)
                            .padding(.horizontal, 24).frame(height: 48)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.5)))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Sign out")
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            }
            .defaultScrollAnchor(.center)
            .scrollBounceBehavior(.basedOnSize)
        }
        .task { await load() }
        .alert("Enter the PIN for \(asking?.name ?? "")", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            SecureField("PIN", text: $pin).keyboardType(.numberPad)
            Button("OK") {
                if let p = asking { choose(p, pin: pin) }
                pin = ""
            }
            Button("Cancel", role: .cancel) { pin = "" }
        }
    }

    private func load() async {
        problem = ""
        do { profiles = try await cue.profiles().profiles }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }

    private func choose(_ p: Profile, pin: String) {
        guard choosing == nil else { return }
        choosing = p.id
        problem = ""
        Task {
            do { try await cue.choose(p, pin: pin) }
            catch is CancellationError {}
            catch { problem = error.localizedDescription }
            choosing = nil
        }
    }
}

private struct TileGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.fixed(120), spacing: 28), GridItem(.fixed(120))], spacing: 28, content: content)
    }
}

private struct ProfileTile<Over: View>: View {
    let name: String
    let avatar: String
    var note = ""
    @ViewBuilder let over: () -> Over

    var body: some View {
        VStack(spacing: 12) {
            ProfileFace(name: name, avatar: avatar, size: 120).overlay { over() }
            (Text(name) + Text(note).font(CueType.body(12.8)))
                .font(CueType.body(16)).foregroundStyle(Color.cueDim).lineLimit(1)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
    }
}

// ---- Manage profiles ----

@MainActor
struct ManageProfiles: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: PhoneNav
    @EnvironmentObject var family: Household
    @State private var editing: Edit?

    private enum Edit { case new, old(Household.Member) }

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                Text("Manage profiles").font(CueType.display(28.8, 600))
                if let editing {
                    switch editing {
                    case .new: ProfileEditor(profile: nil) { self.editing = nil }
                    case .old(let p): ProfileEditor(profile: p) { self.editing = nil }.id(p.id)
                    }
                } else if let all = family.answer {
                    TileGrid {
                        ForEach(all.profiles) { p in
                            Button { editing = .old(p) } label: {
                                ProfileTile(name: p.name, avatar: p.avatar, note: p.main == true ? " (main)" : "") {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.5))
                                        CueIcon("sliders", size: 28)
                                    }
                                }
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel("Edit \(p.name)")
                        }
                        if all.profiles.count < all.max ?? 5 {
                            Button { editing = .new } label: {
                                VStack(spacing: 12) {
                                    CueIcon("plus", size: 48)
                                        .frame(width: 120, height: 120)
                                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    Text("Add profile").font(CueType.body(16))
                                }
                                .foregroundStyle(Color.cueDim)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                    Button("Done") { nav.back() }.buttonStyle(PhonePill(primary: true))
                } else {
                    Spinner()
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(editing == nil ? .center : .top)
        .scrollDismissesKeyboard(.interactively)
        .background(CueBackdrop())
        .task { await family.load(cue) }
    }
}

@MainActor
private struct ProfileEditor: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var family: Household
    let profile: Household.Member?
    let done: () -> Void
    @State private var name = ""
    @State private var colour = "red"
    @State private var picture = ""
    @State private var limit = ""
    @State private var pin = ""
    @State private var busy = false
    @State private var problem = ""
    @State private var deleting = false

    private struct Saved: Decodable { let token: String? }
    private struct Made: Decodable { let id: Int }

    private static let limits = [("", "None: everything"), ("G", "Little kids: G, TV-Y and TV-G"), ("PG", "Kids: up to PG and TV-PG"),
                                 ("PG-13", "Teens: up to PG-13 and TV-14"), ("R", "Adults: up to R and TV-MA")]

    private var avatar: String { picture.isEmpty ? colour : "\(colour)/\(picture)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ProfileFace(name: name.isEmpty ? "?" : name, avatar: avatar, size: 120).frame(maxWidth: .infinity)
            label("Name")
            TextField("", text: $name, prompt: Text("Name").foregroundColor(Color.cueDim)).modifier(FieldLook())
                .onChange(of: name) { _, v in if v.count > 30 { name = String(v.prefix(30)) } }
            if let icons = family.answer?.icons, !icons.isEmpty {
                label("Picture")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                    choice(picture.isEmpty, "The first letter of the name") { picture = "" } content: {
                        Text(String(name.first ?? "A").uppercased()).font(CueType.body(20, 800))
                    }
                    ForEach(icons.filter { ProfileFace.pictures[$0] != nil }, id: \.self) { i in
                        choice(picture == i, i) { picture = i } content: { Text(ProfileFace.pictures[i] ?? "").font(.system(size: 24)) }
                    }
                }
            }
            label("Color")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(family.answer?.avatars ?? [], id: \.self) { c in
                    Button { colour = c } label: {
                        Circle().fill(Color(rgb: ProfileFace.colours[c] ?? 0x52525B)).frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(.white, lineWidth: colour == c ? 3 : 0).padding(-3))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(c)
                    .accessibilityAddTraits(colour == c ? .isSelected : [])
                }
            }
            if profile?.main != true {
                label("Age limit")
                PickPill(options: Self.limits, value: $limit)
                Text("Titles above it don’t show on this profile and won’t play. Lock the main profile with a PIN so it can’t be switched to.")
                    .font(CueType.body(13)).foregroundStyle(Color.cueDim)
            }
            if let profile {
                label(profile.hasPin ? "New PIN (4 digits)" : "Lock with a PIN (4 digits, optional)")
                SecureField("", text: $pin, prompt: Text("••••").foregroundColor(Color.cueDim)).keyboardType(.numberPad).modifier(FieldLook())
                    .onChange(of: pin) { _, v in
                        let tidy = String(v.filter(\.isNumber).prefix(4))
                        if tidy != v { pin = tidy }
                    }
            }
            if !problem.isEmpty { Text(problem).font(CueType.body(15)).foregroundStyle(Color(rgb: 0xF87171)) }
            HStack(spacing: 12) {
                Button("Save") { run(save) }.buttonStyle(PhonePill(primary: true))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (!pin.isEmpty && pin.count != 4))
                Button("Cancel", action: done).buttonStyle(PhonePill())
            }
            HStack(spacing: 12) {
                if profile?.hasPin == true { Button("Remove PIN") { run { try await put(["pin": ""]) } }.buttonStyle(PhonePill(compact: true)) }
                if let profile, profile.main != true { Button("Delete profile") { deleting = true }.buttonStyle(PhonePill(compact: true)) }
            }
        }
        .disabled(busy)
        .onAppear {
            let parts = (profile?.avatar ?? family.answer?.avatars?.dropFirst().first ?? "red").split(separator: "/", maxSplits: 1).map(String.init)
            name = profile?.name ?? ""
            colour = parts.first ?? "red"
            picture = parts.count == 2 ? parts[1] : ""
            limit = profile?.maxRating ?? ""
        }
        .confirmationDialog("Delete \(profile?.name ?? "")? Their Continue Watching and My List go too.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete profile", role: .destructive) {
                run { if let profile { let _: Empty? = try await cue.send("DELETE", "/api/profiles/\(profile.id)", body: nil) } }
            }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(CueType.body(16)).foregroundStyle(Color.cueDim).padding(.bottom, -10)
    }

    private func choice<C: View>(_ on: Bool, _ title: String, _ pick: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
        Button(action: pick) {
            content()
                .frame(width: 46, height: 46)
                .background(Color.white.opacity(on ? 0.2 : 0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white, lineWidth: on ? 2 : 0))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func save() async throws {
        guard let profile else {
            let made: Made = try await cue.send("POST", "/api/profiles", body: ["name": name, "avatar": avatar])
            if !limit.isEmpty { let _: Empty? = try await cue.send("PUT", "/api/profiles/\(made.id)", body: ["maxRating": limit]) }
            return
        }
        var body: [String: Any] = ["name": name, "avatar": avatar]
        if !pin.isEmpty { body["pin"] = pin }
        if profile.main != true { body["maxRating"] = limit }
        try await put(body)
    }

    private func put(_ body: [String: Any]) async throws {
        guard let profile else { return }
        let saved: Saved = try await cue.send("PUT", "/api/profiles/\(profile.id)", body: body)
        // A new PIN signs this phone out of the main profile, and answers
        // with the token that signs it back in.
        if profile.id == family.answer?.active { await cue.profileEdited(token: saved.token) }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        problem = ""
        Task {
            do {
                try await work()
                await family.load(cue)
                done()
            } catch is CancellationError {} catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
