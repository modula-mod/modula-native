import SwiftUI

/// The Identities surface (identity-transfer DESIGN.md §8): the account's
/// identities, creating a company identity, outgoing and incoming
/// ownership transfers, and the transfer history (the deeds). Built on the
/// canonical Settings design system. Entry points: the Profile tab's
/// context actions and the Settings root row; both present this view.
///
/// Every control wires to the real endpoint through `IdentityStore` —
/// there are no placeholder actions. Step-up follows the Security Center
/// pattern: a `STEP_UP_REQUIRED` error opens `PasswordStepUpSheet` and
/// the action retries once confirmed.
struct IdentitiesView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var detailIdentity: OwnedIdentity?
    @State private var incomingDetail: IdentityTransfer?
    @State private var outgoingDetail: IdentityTransfer?
    @State private var showsCreate = false

    private var store: IdentityStore { app.identities }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Identities",
                subtitle: "The identities this account owns. A company identity can be transferred to another account; your personal identity never can.",
                symbol: "person.2.badge.gearshape"
            )

            if let error = store.lastError {
                SettingsGroup(title: "Something went wrong") {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    SettingsTileRow(title: "Try Again", symbol: "arrow.clockwise", showsChevron: false) {
                        Task { await store.load() }
                    }
                }
            }

            SettingsGroup(title: "Your identities") {
                if store.isLoading && store.identities.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading identities…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else if store.identities.isEmpty && store.lastError == nil {
                    Text("No identities found for this account yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                // Bots are not identities a person lists or opens: a
                // service actor has no profile and an empty handle,
                // and its row went nowhere. They still count against
                // the ten secondaries, which the founding flow states.
                let listed = store.identities.filter(\.isListedIdentity)
                ForEach(listed) { identity in
                    SettingsTileRow(
                        title: identity.displayName,
                        subtitle: identitySubtitle(identity),
                        value: identity.presentation.kindLabel,
                        symbol: symbol(for: identity)
                    ) {
                        detailIdentity = identity
                    }
                    if identity.actorId != listed.last?.actorId { SettingsDivider() }
                }
            }

            SettingsGroup(title: "Create", subtitle: "A company identity is an asset of this account: it has its own handle, followers and posts, and it can be transferred later.") {
                SettingsTileRow(title: "Found an Identity", subtitle: "Organisation or team, with a page if you want one", symbol: "building.2") {
                    showsCreate = true
                }
            }

            SettingsGroup(title: "Incoming transfers") {
                if store.incomingTransfers.isEmpty {
                    Text("No one has offered you an identity.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(store.incomingTransfers) { transfer in
                    SettingsTileRow(
                        title: transfer.identityDisplayName,
                        subtitle: "From @\(transfer.fromHandle) · \(transfer.state.capitalized)",
                        value: transfer.isPending ? "Action needed" : nil,
                        symbol: "tray.and.arrow.down"
                    ) {
                        incomingDetail = transfer
                    }
                    if transfer.transferId != store.incomingTransfers.last?.transferId { SettingsDivider() }
                }
            }

            // Company Pages §7: the affiliation invites inbox sits
            // beside the transfer inbox — same surface family, its own
            // contract (GET /v1/me/affiliation-invites).
            PageInvitesSection()

            SettingsGroup(title: "Transfer history", subtitle: "Completed transfers are the permanent record of the change of ownership — the deed — visible to both parties.") {
                if store.transfers.isEmpty {
                    Text("No transfers yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                ForEach(store.transfers) { transfer in
                    transferHistoryRow(transfer)
                    if transfer.transferId != store.transfers.last?.transferId { SettingsDivider() }
                }
            }
        }
        .navigationTitle("Identities")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadIfNeeded() }
        .refreshable { await store.load() }
        .sheet(item: $detailIdentity) { identity in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        IdentityDetailView(identity: identity)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $incomingDetail) { transfer in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        IncomingTransferDetailView(transfer: transfer)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $outgoingDetail) { transfer in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        OutgoingTransferDetailView(transfer: transfer)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsCreate) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        CreateIdentityView()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("settings.identities")
    }

    private func identitySubtitle(_ identity: OwnedIdentity) -> String {
        if identity.isPrimary {
            return "@\(identity.handle) · Personal — cannot be transferred"
        }
        // Counts only when the read sent them: this list sends none,
        // and "0 followers · 0 posts" was a fabrication.
        var parts = ["@\(identity.handle)"]
        if let followers = identity.followerCount { parts.append("\(followers) followers") }
        if let posts = identity.postCount { parts.append("\(posts) posts") }
        return parts.joined(separator: " · ")
    }

    private func symbol(for identity: OwnedIdentity) -> String {
        if identity.isPrimary { return "person.fill" }
        return identity.kind == "team" ? "person.3.fill" : "building.2.fill"
    }


    @ViewBuilder
    private func transferHistoryRow(_ transfer: IdentityTransfer) -> some View {
        if store.incomingTransfers.contains(where: { $0.transferId == transfer.transferId }) {
            SettingsTileRow(
                title: transfer.identityDisplayName,
                subtitle: "@\(transfer.fromHandle) → @\(transfer.toHandle) · \(transfer.state.capitalized)",
                value: Self.dayLabel(transfer.completedAt ?? transfer.initiatedAt),
                symbol: transfer.state == "accepted" ? "doc.text.fill" : "arrow.left.arrow.right"
            ) {
                incomingDetail = transfer
            }
        } else if transfer.isPending {
            // A pending outgoing transfer is still actionable: the
            // initiator can cancel it for the whole pending window, so
            // its history row opens the outgoing detail with Cancel.
            SettingsTileRow(
                title: transfer.identityDisplayName,
                subtitle: "@\(transfer.fromHandle) → @\(transfer.toHandle) · \(transfer.state.capitalized)",
                value: "Action needed",
                symbol: "arrow.left.arrow.right"
            ) {
                outgoingDetail = transfer
            }
        } else {
            // Closed outgoing deeds are records, not actions: a plain row,
            // never a tappable tile that goes nowhere.
            HStack(spacing: 12) {
                SettingsIconTile(symbol: transfer.state == "accepted" ? "doc.text.fill" : "arrow.left.arrow.right")
                VStack(alignment: .leading, spacing: 1) {
                    Text(transfer.identityDisplayName).foregroundStyle(.primary)
                    Text("@\(transfer.fromHandle) → @\(transfer.toHandle) · \(transfer.state.capitalized)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let day = Self.dayLabel(transfer.completedAt ?? transfer.initiatedAt) {
                    Text(day).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(minHeight: 52)
        }
    }

    /// ISO-8601 string → short day label; falls back to nothing when the
    /// server sent no date (never a fabricated one).
    static func dayLabel(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        guard let date else { return nil }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Identity detail

/// What one identity holds (from the server summary) and, for secondaries,
/// the Transfer ownership action.
struct IdentityDetailView: View {
    let identity: OwnedIdentity
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var summary: IdentitySummary?
    @State private var summaryFailed = false
    @State private var showsTransfer = false
    @State private var showsPageManagement = false
    @State private var showsTeam = false
    @State private var showsPeople = false

    private var store: IdentityStore { app.identities }
    private var pagesStore: CompanyPagesStore { app.companyPages }
    /// Only organisation/team identities can have a page (§1.1, Q2).
    private var canHavePage: Bool { identity.kind == "organisation" || identity.kind == "team" }
    private var page: ProfilePageBlock? { pagesStore.pageBlock(actorId: identity.actorId) }
    private var pageLoaded: Bool { pagesStore.hasLoadedPageBlock(actorId: identity.actorId) }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: identity.displayName,
                subtitle: "@\(identity.handle)",
                symbol: identity.isPrimary ? "person.fill" : (identity.kindValue == .team ? "person.3.fill" : "building.2.fill")
            )

            if identity.isPrimary {
                SettingsGroup(title: "Personal identity") {
                    Text("Personal — cannot be transferred. Your personal identity is you: it stays with this account always.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }

            if !identity.isPrimary {
                // Kind-true management: the facts the server holds,
                // and the honest reason there is no editor for them.
                // No disabled text fields pretending to be editable,
                // no logo picker that cannot save -- the monogram
                // seal is the mark until a server write path exists.
                SettingsGroup(title: "Identity") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            IdentityMarkView(shape: identity.presentation.markShape,
                                             name: identity.displayName,
                                             handle: identity.handle, size: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(identity.presentation.kindLabel)
                                    .font(.subheadline.weight(.semibold))
                                Text("@\(identity.handle) · Public")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        Text("Its name, bio and handle were set when it was founded and cannot be edited yet. Page fields below can.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                    SettingsDivider()
                    SettingsTileRow(title: "View Identity", subtitle: "Its own surface", symbol: "eye") {
                        dismiss()
                        app.navigation.open(.profile(identity.handle, .overview))
                    }
                    if identity.isActableIdentity {
                        SettingsDivider()
                        if app.actingActor.actingActorId == identity.actorId {
                            SettingsTileRow(title: "Act as Yourself", subtitle: "Posts and comments carry your own name again", symbol: "person.crop.circle") {
                                app.actingActor.setActingAsPrimary()
                            }
                        } else {
                            SettingsTileRow(title: "Act as \(identity.displayName)", subtitle: "Posts and comments will carry this name", symbol: "person.crop.circle.badge.checkmark") {
                                Task { await app.actingActor.setActingActor(actorId: identity.actorId, handle: identity.handle) }
                            }
                        }
                    }
                }
            }

            SettingsGroup(title: "What this identity holds") {
                if let summary {
                    IdentityMoveCountsRows(moves: summary.moves)
                } else if !summaryFailed {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    Text("The summary isn't available right now.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    SettingsTileRow(title: "Try Again", symbol: "arrow.clockwise", showsChevron: false) {
                        Task { await reloadSummary() }
                    }
                }
            }

            if canHavePage {
                // Company Pages §7: page management lives inside the
                // identity detail. Rows exist only for what the
                // contract supports: fields always (create or edit),
                // Team/People only once a page exists.
                SettingsGroup(title: "Page", subtitle: pageLoaded && page == nil
                    ? "This identity has no page yet. A page adds a category, an About section, public links, a team and a public People roster."
                    : "The page is this identity's public company face: category, About, links, team and affiliations.") {
                    if !pageLoaded {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading…").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if let page {
                        SettingsTileRow(
                            title: "Page Fields",
                            subtitle: "\(PageCategory.label(for: page.category)) · \(page.links.count) links",
                            symbol: "building.2"
                        ) {
                            showsPageManagement = true
                        }
                        SettingsDivider()
                        SettingsTileRow(title: "Team", subtitle: "Roles: who can act as this page", symbol: "person.2.badge.gearshape") {
                            showsTeam = true
                        }
                        SettingsDivider()
                        SettingsTileRow(title: "People", subtitle: "Affiliations: who is shown with this page", symbol: "person.2") {
                            showsPeople = true
                        }
                    } else {
                        SettingsTileRow(title: "Create Page", subtitle: "Category, About and public links", symbol: "building.2") {
                            showsPageManagement = true
                        }
                    }
                }
            }

            if identity.transferable && !identity.isPrimary {
                SettingsGroup(title: "Ownership") {
                    SettingsTileRow(title: "Transfer Ownership", subtitle: "Give this identity to another account", symbol: "arrow.left.arrow.right") {
                        showsTransfer = true
                    }
                }
                Text("The transfer is recorded and both sides must agree. Final once accepted — there is no undo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
            }
        }
        .navigationTitle(identity.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
        .task {
            await reloadSummary()
            if canHavePage, !pagesStore.hasLoadedPageBlock(actorId: identity.actorId) {
                await pagesStore.loadPageBlock(actorId: identity.actorId, handle: identity.handle)
            }
        }
        .sheet(isPresented: $showsTransfer) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        TransferFlowView(identity: identity)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsPageManagement) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PageManagementView(identity: identity)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsTeam) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PageTeamView(pageActorId: identity.actorId, pageName: identity.displayName, access: "owner")
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsPeople) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PagePeopleView(pageActorId: identity.actorId, pageName: identity.displayName, access: "owner")
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    private func reloadSummary() async {
        summaryFailed = false
        summary = await store.loadSummary(actorId: identity.actorId)
        summaryFailed = summary == nil
    }
}

// MARK: - Shared summary rows

/// The itemised "moves" counts, shared by the detail, initiate and
/// incoming screens so both parties read the same list.
struct IdentityMoveCountsRows: View {
    let moves: IdentityMoveCounts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Handle", value: nil, symbol: "at")
            if let followers = moves.followers { row("Followers", value: followers, symbol: "person.2") }
            if let following = moves.following { row("Following", value: following, symbol: "person.badge.plus") }
            if let posts = moves.posts { row("Posts", value: posts, symbol: "doc.text") }
            if let communities = moves.communities { row("Communities", value: communities, symbol: "person.3") }
            if let channels = moves.channels { row("Channels", value: channels, symbol: "megaphone") }
            if let publishers = moves.publishers { row("Publishers", value: publishers, symbol: "shippingbox") }
            if moves.isEmpty {
                Text("Nothing is recorded against this identity yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }
        }
    }

    private func row(_ title: String, value: Int?, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 24)
                .foregroundStyle(.secondary)
            Text(title).font(.body)
            Spacer()
            if let value {
                Text("\(value)").foregroundStyle(.secondary)
            } else {
                Text("Moves with the identity").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 44)
    }
}

/// The "does not move" block: the server's explicit list when it sent one,
/// with the design's fixed truths (§5) always stated in plain words.
struct IdentityDoesNotMoveGroup: View {
    let serverList: [String]

    /// Server entries that restate the fixed truths below are not repeated.
    private var extraItems: [String] {
        serverList.filter { item in
            let lower = item.lowercased()
            return !lower.contains("verification") && !lower.contains("signing") && !lower.contains("personal account")
        }
    }

    var body: some View {
        SettingsGroup(title: "Does not move") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(extraItems, id: \.self) { item in
                    Label(item, systemImage: "lock")
                }
                Label("Verification status", systemImage: "lock")
                Label("Signing authorizations", systemImage: "lock")
                Label("Your personal account and everything on it", systemImage: "lock")
            }
            .font(.subheadline)
            .padding(.vertical, 6)
        }
    }
}

// Creation is the stepped founding flow in IdentityFoundingView
// (Andrei, 2026-12-14 10:03): kind cards in their own silhouettes, a
// live handle check, the real header previewing, an optional page,
// and a landing on the new identity's surface.

// MARK: - Step-up retry plumbing

/// One pending step-up retry, mirroring `SettingsSecurityCenter`: the
/// sheet confirms identity, then the action runs again.
struct IdentityStepUpRetry: Identifiable {
    let id = UUID()
    let reason: String
    let action: @MainActor () async -> Void
}

extension View {
    /// Presents the shared password step-up sheet for an identity flow.
    func identityStepUpSheet(_ retry: Binding<IdentityStepUpRetry?>) -> some View {
        sheet(item: retry) { item in
            Group {
                ModulaSheet(sizing: .form) {
                    PasswordStepUpSheet(reason: item.reason) { Task { await item.action() } }
                }
            }
            .modulaSheetStyle()
        }
    }
}

// MARK: - Transfer flow (initiate)

/// Recipient handle → server summary → confirm (step-up) → pending with
/// Cancel. The finality wording is on the confirm screen, in plain words.
struct TransferFlowView: View {
    let identity: OwnedIdentity
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var recipientHandle = ""
    @State private var summary: IdentitySummary?
    @State private var working = false
    @State private var error: String?
    @State private var createdTransfer: IdentityTransfer?
    @State private var stepUpRetry: IdentityStepUpRetry?
    /// Bumped whenever the offer did not go through, so the committed slide
    /// never locks the person out of retrying (or out of a dismissed step-up).
    @State private var slideReset = 0

    private var store: IdentityStore { app.identities }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Transfer \(identity.displayName)",
                subtitle: "Ownership of @\(identity.handle) moves to another account. Your personal account is never part of a transfer.",
                symbol: "arrow.left.arrow.right"
            )

            if let transfer = createdTransfer {
                SettingsGroup(title: "Transfer pending") {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Offered to @\(transfer.toHandle)", systemImage: "tray.and.arrow.up")
                        Text("Nothing has moved yet. The transfer completes only if @\(transfer.toHandle) accepts it; until then you can cancel it here or from Transfer history.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button(role: .destructive) {
                            Task {
                                await store.cancelTransfer(transferId: transfer.transferId)
                                dismiss()
                            }
                        } label: {
                            Label("Cancel Transfer", systemImage: "xmark.circle")
                        }
                    }
                }
            } else if let summary {
                SettingsGroup(title: "Moves to @\(recipientHandle.trimmingCharacters(in: .whitespaces))") {
                    IdentityMoveCountsRows(moves: summary.moves)
                }
                IdentityDoesNotMoveGroup(serverList: summary.doesNotMove)
                SettingsGroup(title: "Before you confirm") {
                    Text("Final once accepted — there is no undo. The other account must accept; nothing moves until they do.")
                        .font(.subheadline)
                        .padding(.vertical, 6)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    // Deliberateness for a final, no-undo offer — never a
                    // replacement for authentication: the server's step-up
                    // sheet still runs after, exactly as it did for the tap.
                    // The foundation control carries its own always-visible
                    // standard confirm button and accessibility action.
                    ModulaSlideToConfirm(
                        title: "Slide to send transfer offer",
                        confirmTitle: working ? "Sending…" : "Send Transfer Offer",
                        isEnabled: !working,
                        resetToken: slideReset
                    ) { Task { await initiate() } }
                    .padding(.vertical, 6)
                }
            } else {
                SettingsGroup(title: "Recipient", subtitle: "Enter the handle of the account that will own this identity.") {
                    TextField("Recipient handle, e.g. new-owner", text: $recipientHandle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.vertical, 8)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button {
                            Task { await loadSummary() }
                        } label: {
                            Text(working ? "Loading…" : "Review What Moves")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .disabled(working || recipientHandle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .navigationTitle("Transfer Ownership")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        }
        .identityStepUpSheet($stepUpRetry)
    }

    private func loadSummary() async {
        working = true
        defer { working = false }
        error = nil
        summary = await store.loadSummary(actorId: identity.actorId)
        if summary == nil {
            error = store.actionError ?? "Unable to load what this identity holds."
        }
    }

    private func initiate() async {
        guard !working else { return }
        working = true
        defer { working = false }
        error = nil
        do {
            createdTransfer = try await store.initiateTransfer(
                actorId: identity.actorId,
                recipientHandle: recipientHandle.trimmingCharacters(in: .whitespaces).lowercased()
            )
            HapticEngine.shared.play(.success)
        } catch {
            // Nothing was sent: unlock the slide. The step-up sheet is modal
            // while it is up, its retry re-runs this under `working`, and a
            // dismissed sheet leaves a usable control instead of a dead one.
            slideReset += 1
            if APIError.requiresStepUp(error) != nil {
                stepUpRetry = IdentityStepUpRetry(
                    reason: "Confirm it's you to offer this transfer. It's valid for a short window."
                ) {
                    await initiate()
                }
            } else {
                self.error = store.actionError ?? IdentityStore.message(error, fallback: "Unable to start that transfer.")
                HapticEngine.shared.play(.failure)
            }
        }
    }
}

// MARK: - Outgoing transfer detail

/// The initiator's side of a transfer, reached from Transfer history:
/// the summary, the state and the expiry, and — while the transfer is
/// still pending — the Cancel action the design (§4) gives the initiator
/// for the whole pending window. This is the path the transfer flow's
/// pending screen promises ("cancel it here or from Transfer history").
struct OutgoingTransferDetailView: View {
    let transfer: IdentityTransfer
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var error: String?
    @State private var confirmsCancel = false

    private var store: IdentityStore { app.identities }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: transfer.identityDisplayName,
                subtitle: "You offered ownership of @\(transfer.identityHandle) to @\(transfer.toHandle).",
                symbol: "tray.and.arrow.up"
            )

            SettingsGroup(title: "Transfer") {
                VStack(alignment: .leading, spacing: 0) {
                    detailRow("From", value: "@\(transfer.fromHandle)", symbol: "person")
                    detailRow("To", value: "@\(transfer.toHandle)", symbol: "tray.and.arrow.up")
                    detailRow("State", value: transfer.state.capitalized, symbol: "arrow.left.arrow.right")
                    if let initiated = IdentitiesView.dayLabel(transfer.initiatedAt) {
                        detailRow("Offered", value: initiated, symbol: "calendar")
                    }
                    if transfer.isPending, let expiry = IdentitiesView.dayLabel(transfer.expiresAt) ?? transfer.expiresAt {
                        detailRow("Expires", value: expiry, symbol: "clock")
                    }
                }
            }

            SettingsGroup(title: "What will move") {
                IdentityMoveCountsRows(moves: transfer.summary.moves)
            }
            IdentityDoesNotMoveGroup(serverList: transfer.summary.doesNotMove)

            if transfer.isPending {
                SettingsGroup(title: "Before it completes") {
                    Text("Nothing has moved yet. The transfer completes only if @\(transfer.toHandle) accepts it; until then you can cancel it here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button(role: .destructive) { confirmsCancel = true } label: {
                            Label(working ? "Cancelling…" : "Cancel Transfer", systemImage: "xmark.circle")
                        }
                        .disabled(working)
                    }
                }
            } else {
                SettingsGroup(title: "State") {
                    Text("This transfer is \(transfer.state). Nothing further can happen with it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("Outgoing Transfer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        }
        .onAppear { store.clearActionError() }
        .confirmationDialog("Cancel this transfer?", isPresented: $confirmsCancel, titleVisibility: .visible) {
            Button("Cancel Transfer", role: .destructive) {
                Task { await cancel() }
            }
        } message: {
            Text("The offer to @\(transfer.toHandle) is withdrawn and the identity stays with this account.")
        }
    }

    private func detailRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 24)
                .foregroundStyle(.secondary)
            Text(title).font(.body)
            Spacer()
            Text(value).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(minHeight: 44)
    }

    private func cancel() async {
        working = true
        defer { working = false }
        error = nil
        await store.cancelTransfer(transferId: transfer.transferId)
        // cancelTransfer reloads the store on success (so Transfer
        // history and the pending state refresh) and sets actionError
        // on failure; only dismiss when the cancel actually went through.
        if let actionError = store.actionError {
            error = actionError
            HapticEngine.shared.play(.failure)
        } else {
            HapticEngine.shared.play(.success)
            dismiss()
        }
    }
}

// MARK: - Incoming transfer detail

/// The recipient's side: the same itemised summary, Accept (step-up) /
/// Decline, with the same finality wording.
struct IncomingTransferDetailView: View {
    let transfer: IdentityTransfer
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var error: String?
    @State private var stepUpRetry: IdentityStepUpRetry?
    @State private var confirmsDecline = false
    /// Bumped whenever acceptance did not go through, so the committed slide
    /// never locks the person out of retrying (or out of a dismissed step-up).
    @State private var slideReset = 0

    private var store: IdentityStore { app.identities }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: transfer.identityDisplayName,
                subtitle: "@\(transfer.fromHandle) offers you ownership of @\(transfer.identityHandle).",
                symbol: "tray.and.arrow.down"
            )

            SettingsGroup(title: "Moves to you") {
                IdentityMoveCountsRows(moves: transfer.summary.moves)
            }
            IdentityDoesNotMoveGroup(serverList: transfer.summary.doesNotMove)

            if transfer.isPending {
                SettingsGroup(title: "Before you decide") {
                    Text("Final once accepted — there is no undo. Accepting makes this identity yours: its handle, followers, posts, communities, channels and publishers.")
                        .font(.subheadline)
                        .padding(.vertical, 6)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    // The irreversible side gets the deliberate control; the
                    // server's step-up sheet still runs after it, and Decline
                    // keeps its proportionate confirmation dialog below.
                    ModulaSlideToConfirm(
                        title: "Slide to accept transfer",
                        confirmTitle: working ? "Accepting…" : "Accept Transfer",
                        isEnabled: !working,
                        resetToken: slideReset
                    ) { Task { await accept() } }
                    .padding(.vertical, 6)
                    SettingsToggleCard {
                        Button(role: .destructive) { confirmsDecline = true } label: {
                            Label("Decline", systemImage: "xmark.circle")
                        }
                        .disabled(working)
                    }
                }
            } else {
                SettingsGroup(title: "State") {
                    Text("This transfer is \(transfer.state). Nothing further can happen with it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("Incoming Transfer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        }
        .identityStepUpSheet($stepUpRetry)
        .confirmationDialog("Decline this transfer?", isPresented: $confirmsDecline, titleVisibility: .visible) {
            Button("Decline Transfer", role: .destructive) {
                Task {
                    await store.declineTransfer(transferId: transfer.transferId)
                    dismiss()
                }
            }
        } message: {
            Text("The identity stays with @\(transfer.fromHandle). Declining is final for this offer.")
        }
    }

    private func accept() async {
        guard !working else { return }
        working = true
        defer { working = false }
        error = nil
        do {
            _ = try await store.acceptTransfer(transferId: transfer.transferId)
            HapticEngine.shared.play(.success)
            dismiss()
        } catch {
            // Nothing was accepted: unlock the slide (see the offer flow).
            slideReset += 1
            if APIError.requiresStepUp(error) != nil {
                stepUpRetry = IdentityStepUpRetry(
                    reason: "Confirm it's you to accept this transfer. It's valid for a short window."
                ) {
                    await accept()
                }
            } else {
                self.error = store.actionError ?? IdentityStore.message(error, fallback: "Unable to accept that transfer.")
                HapticEngine.shared.play(.failure)
            }
        }
    }
}
