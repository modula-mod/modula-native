import SwiftUI
import UIKit

// Starter Packs UI (P11, FEATURES.md §12): list, pack detail with one-tap
// follow-all, share (link / QR code / preview image), and the create sheet.
// New user-visible text is en-GB. Packs are opened from the Feeds screen
// and from shared links (https://modula.digital/starter-packs/:id).

struct StarterPacksScreen: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showingCreate = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                switch app.starterPacks.myPacksState {
                case .loading where app.starterPacks.myPacks.isEmpty:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                        .accessibilityIdentifier("starter-packs.loading")
                case .failed(let message) where app.starterPacks.myPacks.isEmpty:
                    ModulaErrorState(message: message) {
                        Task { await app.starterPacks.refreshMyPacks() }
                    }
                    .padding(.top, 40)
                    .accessibilityIdentifier("starter-packs.error")
                case _ where app.starterPacks.myPacks.isEmpty:
                    ModulaEmptyState(
                        title: "No starter packs yet.",
                        message: "Create a pack of accounts and feeds to help new people find their way around.",
                        symbol: "person.2.badge.plus"
                    )
                    .padding(.top, 28)
                    .accessibilityIdentifier("starter-packs.empty")
                default:
                    myPacksSection
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Starter Packs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    guardSignedIn { showingCreate = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Create a starter pack")
                .accessibilityIdentifier("starter-packs.create")
            }
        }
        .task { await app.starterPacks.loadMyPacksIfNeeded() }
        .modulaRefreshable { await app.starterPacks.refreshMyPacks() }
        .sheet(isPresented: $showingCreate) {
            Group {
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        StarterPackCreateView { pack in
                            showingCreate = false
                            app.navigation.push(.starterPack(.detail(pack.id)))
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .overlay(alignment: .bottom) {
            if let message = app.starterPacks.actionError {
                ModulaErrorBanner(message: message, identifier: "starter-packs.banner") {
                    app.starterPacks.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("starter-packs.list")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Starter Packs")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Bundles of accounts and feeds. Share one, and a new user follows everyone in it with a single tap.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private var myPacksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "My Packs", style: .compact)
            ForEach(app.starterPacks.myPacks) { pack in
                StarterPackRow(pack: pack)
            }
        }
    }

    private func guardSignedIn(_ action: () -> Void) {
        if app.auth.isSignedIn {
            action()
        } else {
            app.navigation.requestAuthentication(returningTo: .starterPack(.list))
            HapticEngine.shared.play(.navigation)
        }
    }
}

// One My Packs row: title, description, account/feed counts, chevron.
// The row opens the pack detail.
struct StarterPackRow: View {
    @Environment(AppEnvironment.self) private var app
    let pack: StarterPack

    var body: some View {
        Button {
            app.navigation.push(.starterPack(.detail(pack.id)))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.2.badge.plus")
                    .font(.headline)
                    .foregroundStyle(app.appearance.liveAccent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if !pack.description.isEmpty {
                        Text(pack.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Text(pack.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        .accessibilityLabel("\(pack.title). \(pack.summary)")
        .accessibilityIdentifier("starter-packs.row.\(pack.id)")
    }
}

// MARK: - Pack detail

struct StarterPackDetailView: View {
    @Environment(AppEnvironment.self) private var app
    let packID: String
    @State private var showingDeleteConfirmation = false

    private var pack: StarterPack? { app.starterPacks.pack(id: packID) }
    private var isOwnPack: Bool { app.starterPacks.myPacks.contains { $0.id == packID } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                switch app.starterPacks.loadState(for: packID) {
                case .loading where pack == nil:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                        .accessibilityIdentifier("starter-pack.loading")
                case .failed(let message) where pack == nil:
                    ModulaErrorState(message: message) {
                        Task { await app.starterPacks.refreshPack(packID) }
                    }
                    .padding(.top, 40)
                    .accessibilityIdentifier("starter-pack.error")
                case _ where pack == nil:
                    ModulaEmptyState(
                        title: "This pack is unavailable.",
                        message: "It may have been deleted, or the link may be out of date.",
                        symbol: "person.2.badge.plus"
                    )
                    .padding(.top, 28)
                    .accessibilityIdentifier("starter-pack.empty")
                case _:
                    if let pack {
                        detailContent(pack)
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle(pack?.title ?? "Starter Pack")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.starterPacks.loadPackIfNeeded(packID) }
        .modulaRefreshable { await app.starterPacks.refreshPack(packID) }
        .overlay(alignment: .bottom) {
            if let message = app.starterPacks.actionError {
                ModulaErrorBanner(message: message, identifier: "starter-pack.banner") {
                    app.starterPacks.clearActionError()
                }
            }
        }
        .confirmationDialog(
            "Delete this starter pack?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete pack", role: .destructive) {
                guard let pack else { return }
                Task {
                    if await app.starterPacks.deletePack(pack) {
                        app.navigation.close()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Anyone with the link will no longer be able to open it.")
        }
        .accessibilityIdentifier("starter-pack.detail")
    }

    @ViewBuilder
    private func detailContent(_ pack: StarterPack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pack.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if !pack.description.isEmpty {
                Text(pack.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Text(pack.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !pack.authorHandle.isEmpty {
                    Text("· by @\(pack.authorHandle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)

        followSection(pack)

        if let result = app.starterPacks.followResult,
           app.starterPacks.followResultPackID == pack.id,
           app.starterPacks.followBusyID == nil {
            Text(result.confirmation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("starter-pack.follow-result")
        }

        membersSection(pack)
        feedsSection(pack)
        StarterPackShareSection(pack: pack)

        if isOwnPack {
            Button(role: .destructive) {
                showingDeleteConfirmation = true
            } label: {
                Label("Delete this pack", systemImage: "trash")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
            .disabled(app.starterPacks.deleteBusyID == pack.id)
            .accessibilityIdentifier("starter-pack.delete")
        }
    }

    private func followSection(_ pack: StarterPack) -> some View {
        let busy = app.starterPacks.followBusyID == pack.id
        // Members with no showable profile can never be followed; they do
        // not keep the button enabled after everything else is followed.
        let followableMembers = pack.members.filter { !$0.handle.isEmpty }
        let alreadyFollowingAll = followableMembers.allSatisfy { app.starterPacks.isFollowing(member: $0, in: pack) }
            && pack.feeds.allSatisfy { app.starterPacks.isFollowing(feed: $0, in: pack) }
        return Button {
            guardSignedIn {
                Task { await app.starterPacks.followPack(pack) }
                HapticEngine.shared.play(.selection)
            }
        } label: {
            HStack {
                if busy {
                    ProgressView()
                } else {
                    Image(systemName: alreadyFollowingAll ? "checkmark.circle.fill" : "person.2.badge.plus")
                }
                Text(busy ? "Following…" : alreadyFollowingAll ? "Following this pack" : "Follow all")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.modulaPrimary)
        .disabled(busy || alreadyFollowingAll)
        .accessibilityIdentifier("starter-pack.follow-all")
    }

    private func membersSection(_ pack: StarterPack) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Accounts (\(pack.memberCount))", style: .compact)
            if pack.members.isEmpty {
                Text("No accounts in this pack yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(pack.members) { member in
                    StarterPackMemberRow(member: member, pack: pack)
                }
            }
        }
    }

    private func feedsSection(_ pack: StarterPack) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Feeds (\(pack.feedCount))", style: .compact)
            if pack.feeds.isEmpty {
                Text("No feeds in this pack.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(pack.feeds) { feed in
                    StarterPackFeedRow(feed: feed, pack: pack)
                }
            }
        }
    }

    private func guardSignedIn(_ action: () -> Void) {
        if app.auth.isSignedIn {
            action()
        } else {
            app.navigation.requestAuthentication(returningTo: .starterPack(.detail(packID)))
            HapticEngine.shared.play(.navigation)
        }
    }
}

// One pack member: avatar, name, handle, Following state. Tapping opens
// the profile; the follow state itself comes from the one-tap follow-all
// (there is no per-member follow button — the pack is followed as a whole).
// A member whose profile cannot be shown (deleted / not visible) renders
// as an "Unavailable account" row with no profile to open.
struct StarterPackMemberRow: View {
    @Environment(AppEnvironment.self) private var app
    let member: DiscoverPerson
    let pack: StarterPack

    private var followLabel: String {
        if app.starterPacks.isFollowing(member: member, in: pack) { return "Following" }
        if app.starterPacks.isPending(member: member, in: pack) { return "Requested" }
        return "Follow in pack"
    }

    private var followLabelColour: Color {
        if app.starterPacks.isFollowing(member: member, in: pack) { return .secondary }
        if app.starterPacks.isPending(member: member, in: pack) { return .secondary }
        return app.appearance.liveAccent
    }

    var body: some View {
        if member.handle.isEmpty {
            HStack(spacing: 12) {
                StarterPackAvatar(person: member)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.displayName)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text("This account can't be shown.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            .accessibilityLabel("\(member.displayName), unavailable")
            .accessibilityIdentifier("starter-pack.member.unavailable")
        } else {
            Button {
                app.navigation.push(.profile(member.routeID, .overview))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: 12) {
                    StarterPackAvatar(person: member)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(member.displayName)
                                .font(.body.weight(.semibold))
                                .lineLimit(1)
                            if member.isVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.caption)
                                    .foregroundStyle(app.appearance.liveAccent)
                                    .accessibilityLabel("Verified")
                            }
                        }
                        Text("@\(member.handle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 4)
                    Text(followLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(followLabelColour)
                }
            }
            .buttonStyle(.plain)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            .accessibilityLabel("\(member.displayName), @\(member.handle)")
            .accessibilityIdentifier("starter-pack.member.\(member.routeID)")
        }
    }
}

struct StarterPackFeedRow: View {
    @Environment(AppEnvironment.self) private var app
    let feed: StarterPackFeed
    let pack: StarterPack

    var body: some View {
        Button {
            app.navigation.push(.feeds(.feed(feed.id)))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack")
                    .font(.headline)
                    .foregroundStyle(app.appearance.liveAccent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feed.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if !feed.description.isEmpty {
                        Text(feed.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 4)
                Text(app.starterPacks.isFollowing(feed: feed, in: pack) ? "Following" : "Follow in pack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(app.starterPacks.isFollowing(feed: feed, in: pack) ? .secondary : app.appearance.liveAccent)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        .accessibilityLabel("\(feed.title). \(feed.description)")
        .accessibilityIdentifier("starter-pack.feed.\(feed.id)")
    }
}

// Avatar with initials fallback: the photo loads over the initials, so a
// member without an avatar still has a recognisable mark.
struct StarterPackAvatar: View {
    let person: DiscoverPerson

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.secondary.opacity(0.2))
                .frame(width: 40, height: 40)
            Text(person.initials)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if let url = person.avatarURL {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        // Find 545: a real avatar photo is not recoloured
                        // by Smart Invert; initials underneath still are.
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: 40, height: 40)
                            .clipShape(Circle())
                            .accessibilityIgnoresInvertColors(true)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Share (link / QR / preview image)

struct StarterPackShareSection: View {
    @Environment(AppEnvironment.self) private var app
    let pack: StarterPack
    @State private var qrImage: UIImage?
    @State private var previewImage: UIImage?
    @State private var linkCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Share this pack", style: .compact)
            if let url = pack.shareURL {
                if let qrImage {
                    Image(uiImage: qrImage)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 180, height: 180)
                        .frame(maxWidth: .infinity, alignment: .center)
                        // A QR code must stay the code that was generated,
                        // not a Smart Invert recolour of it.
                        .accessibilityIgnoresInvertColors(true)
                        .accessibilityLabel("QR code for this starter pack link")
                        .accessibilityIdentifier("starter-pack.qr")
                }
                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = url.absoluteString
                        linkCopied = true
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Label(linkCopied ? "Link copied" : "Copy link", systemImage: "link")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("starter-pack.copy-link")
                    Button {
                        app.navigation.presented = .universalShare(.content(.init(
                            kind: .starterPack, title: pack.title, subtitle: pack.description, url: url, access: .link)))
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("starter-pack.share-link")
                }
                if let previewImage {
                    ShareLink(item: Image(uiImage: previewImage), preview: SwiftUI.SharePreview(pack.title, image: Image(uiImage: previewImage))) {
                        Label("Share preview image", systemImage: "photo")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("starter-pack.share-preview")
                }
                Text(url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("This pack has no shareable link yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            if let url = pack.shareURL, qrImage == nil {
                qrImage = StarterPackQRCode.image(for: url)
            }
            if previewImage == nil {
                previewImage = StarterPackPreviewImage.render(pack: pack)
            }
        }
    }
}

// The preview image: a static card (title, description, counts, first
// members) rendered off-screen with ImageRenderer for sharing outside
// Modula. It is a picture, not a live view — taps do nothing.
enum StarterPackPreviewImage {
    @MainActor
    static func render(pack: StarterPack) -> UIImage? {
        let renderer = ImageRenderer(content: StarterPackPreviewCard(pack: pack))
        renderer.scale = 3
        return renderer.uiImage
    }
}

struct StarterPackPreviewCard: View {
    let pack: StarterPack

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Starter Pack")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(pack.title)
                .font(.title2.bold())
                .lineLimit(2)
            if !pack.description.isEmpty {
                Text(pack.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: -8) {
                ForEach(Array(pack.members.prefix(5))) { member in
                    ZStack {
                        Circle().fill(Color.secondary.opacity(0.25))
                        Text(member.initials).font(.caption.weight(.semibold))
                    }
                    .frame(width: 32, height: 32)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                }
            }
            Text(pack.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("modula")
                .font(.caption.weight(.bold))
        }
        .padding(20)
        .frame(width: 600, height: 360, alignment: .topLeading)
        .background(Color(.systemBackground))
    }
}

// MARK: - Create

struct StarterPackCreateView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let onCreated: (StarterPack) -> Void

    @State private var draft = StarterPackDraft()
    @State private var searchQuery = ""
    @State private var searchResults: [DiscoverPerson] = []
    @State private var searching = false
    @State private var localError: String?

    private var customFeeds: [ModulaFeed] {
        app.feeds.myFeeds.filter { !StarterPackLimits.builtInFeedIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                detailsSection
                membersSection
                feedsSection
                if let error = localError ?? app.starterPacks.actionError {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("starter-pack.create-error")
                }
                createButton
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 24)
        }
        .modulaCanvas()
        .navigationTitle("New Starter Pack")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .task { await app.feeds.loadMyFeedsIfNeeded() }
        .accessibilityIdentifier("starter-pack.create")
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "About this pack", style: .compact)
            TextField("Title", text: $draft.title)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("starter-pack.title")
            TextField("Description (optional)", text: $draft.description, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3)
                .accessibilityIdentifier("starter-pack.description")
            Text("\(draft.trimmedTitle.count)/\(StarterPackLimits.maxTitleLength) characters")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var membersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(
                title: "Accounts (\(draft.members.count)/\(StarterPackLimits.maxMembers))",
                style: .compact
            )
            HStack {
                TextField("Search accounts by name or handle", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("starter-pack.member-search")
                    .onSubmit { Task { await runSearch() } }
                Button("Search") { Task { await runSearch() } }
                    .buttonStyle(.bordered)
                    .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching)
            }
            if searching {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if !searchResults.isEmpty {
                ForEach(searchResults) { person in
                    memberSearchRow(person)
                }
            } else if !searchQuery.isEmpty {
                Text("No accounts found. Try a different name or handle.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !draft.members.isEmpty {
                ForEach(draft.members) { member in
                    HStack(spacing: 12) {
                        StarterPackAvatar(person: member)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.displayName).font(.body.weight(.semibold)).lineLimit(1)
                            Text("@\(member.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            draft.members.removeAll { $0.id == member.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(member.displayName)")
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func memberSearchRow(_ person: DiscoverPerson) -> some View {
        let alreadyAdded = draft.members.contains { $0.id == person.id }
        return Button {
            guard !alreadyAdded, draft.members.count < StarterPackLimits.maxMembers else { return }
            draft.members.append(person)
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 12) {
                StarterPackAvatar(person: person)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.displayName).font(.body.weight(.semibold)).lineLimit(1)
                    Text("@\(person.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 4)
                Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle")
                    .foregroundStyle(alreadyAdded ? .secondary : app.appearance.liveAccent)
            }
        }
        .buttonStyle(.plain)
        .disabled(alreadyAdded)
        .accessibilityIdentifier("starter-pack.member-pick.\(person.routeID)")
    }

    private var feedsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(
                title: "Feeds (\(draft.feeds.count)/\(StarterPackLimits.maxFeeds))",
                style: .compact
            )
            if customFeeds.isEmpty {
                Text("No custom feeds yet. Create a custom feed first, then add up to \(StarterPackLimits.maxFeeds) to this pack.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(customFeeds) { feed in
                    let selected = draft.feeds.contains { $0.id == feed.id }
                    Button {
                        if selected {
                            draft.feeds.removeAll { $0.id == feed.id }
                        } else if draft.feeds.count < StarterPackLimits.maxFeeds {
                            draft.feeds.append(StarterPackFeed(feed: feed))
                        }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "rectangle.stack")
                                .foregroundStyle(app.appearance.liveAccent)
                            Text(feed.title)
                                .font(.body.weight(.semibold))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? app.appearance.liveAccent : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("starter-pack.feed-pick.\(feed.id)")
                }
            }
        }
    }

    private var createButton: some View {
        Button {
            Task {
                localError = nil
                if let error = draft.validationError {
                    localError = error
                    return
                }
                if let pack = await app.starterPacks.createPack(draft) {
                    onCreated(pack)
                }
            }
        } label: {
            HStack {
                if app.starterPacks.createBusy { ProgressView() }
                Text("Create starter pack")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.modulaPrimary)
        .disabled(app.starterPacks.createBusy || draft.validationError != nil)
        .accessibilityIdentifier("starter-pack.create-save")
    }

    private func runSearch() async {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        searching = true
        defer { searching = false }
        searchResults = await app.starterPacks.searchPeople(query: query)
    }
}
