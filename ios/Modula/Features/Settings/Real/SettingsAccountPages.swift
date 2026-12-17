import SwiftUI

// MARK: - Digests (`/v1/accounts/me/app-preferences`)

/// Digests state above navigation and bound to one account (audit
/// S03). There is no device-global copy any more: the toggles show
/// only a server state loaded for this account, overlaid with any
/// change still syncing, so a previous account's choices can never
/// appear and a failed save is kept visibly unsynced instead of
/// silently reverting through a reload.
@MainActor @Observable
final class DigestsSettingsModel {
    static let shared = DigestsSettingsModel()
    static let path = "/v1/accounts/me/app-preferences"

    private(set) var remote: AppPreferencesResponse?
    private(set) var accountID: String?
    var error: String?

    private var pendingPatch: [String: JSONValue] = [:]
    private var inFlightPatch: [String: JSONValue]?
    /// Token of the flush that owns the in-flight slot. Binding a
    /// different account revokes it, so a late flush from the previous
    /// account can neither mutate this account's state nor clear the
    /// ownership of a flush this account started meanwhile.
    private var flushOwner: UUID?
    private var flushing: Bool { flushOwner != nil }
    private var flushTask: Task<Void, Never>?
    private var transport: SettingsTransport?

    var unsynced: Bool { !pendingPatch.isEmpty || inFlightPatch != nil }
    var loaded: Bool { remote != nil }

    private func intent(_ key: String) -> JSONValue? { pendingPatch[key] ?? inFlightPatch?[key] }
    var weekly: Bool { intent("digests.weekly")?.bool ?? remote?.digests.weeklyEnabled ?? false }
    var morning: Bool { intent("digests.morning")?.bool ?? remote?.digests.morningEnabled ?? false }
    var timeZone: String { intent("digests.timeZone")?.string ?? remote?.digests.timeZone ?? "UTC" }

    /// The Newsroom `announcements` app preference — a different
    /// store from `adminAnnouncementEnabled` in notification
    /// preferences. Server main: the strict app-preference allowlist
    /// defaults it to true, and the Newsroom audience predicate
    /// excludes only an explicit false from an announcement sent to
    /// everyone (both the In-Mail thread and the email leg).
    /// Test-group sends and module release notes are not gated by it.
    nonisolated static let announcementsKey = "announcements"
    var announcements: Bool {
        Self.announcementsValue(intent: intent(Self.announcementsKey),
                                stored: remote?.preferences[Self.announcementsKey])
    }

    /// A missing key still receives announcements, exactly as the
    /// server predicate reads it; a change still syncing wins.
    nonisolated static func announcementsValue(intent: JSONValue?, stored: JSONValue?) -> Bool {
        intent?.bool ?? stored?.bool ?? true
    }

    private func bind(accountID: String?) {
        guard self.accountID != accountID else { return }
        flushTask?.cancel(); flushTask = nil
        remote = nil; error = nil; pendingPatch = [:]; inFlightPatch = nil; flushOwner = nil
        self.accountID = accountID
    }

    func load(transport: @escaping SettingsTransport, accountID: String?) async {
        bind(accountID: accountID)
        self.transport = transport
        guard accountID != nil else { return }
        do {
            let account = self.accountID
            let value = try await transport("GET", Self.path, nil)
            guard account == self.accountID else { return }
            let decoded = try GreenfieldValueDecoder.decode(AppPreferencesResponse.self, from: value)
            if remote == nil || decoded.version >= remote!.version { remote = decoded }
            if pendingPatch.isEmpty { error = nil } else { await flush() }
        } catch {
            self.error = remote == nil
                ? "Digest settings couldn’t load. Pull to try again."
                : "Couldn’t refresh digest settings. What you see may not be the latest."
        }
    }

    func set(_ patch: [String: JSONValue], transport: @escaping SettingsTransport, accountID: String?) {
        bind(accountID: accountID)
        self.transport = transport
        guard loaded else { return }
        pendingPatch = SettingsPatch.merging(pendingPatch, patch)
        guard !flushing else { return }
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    func flushNow() async {
        flushTask?.cancel(); flushTask = nil
        await flush()
    }

    private func flush() async {
        guard !flushing, let transport else { return }
        let owner = UUID()
        flushOwner = owner
        defer { if flushOwner == owner { flushOwner = nil } }
        let account = accountID
        while !pendingPatch.isEmpty, account == accountID, flushOwner == owner {
            inFlightPatch = pendingPatch
            pendingPatch = [:]
            do {
                // The server merges app preferences key by key under
                // a row lock, so only the named keys are sent.
                let value = try await transport("PATCH", Self.path, .object(["preferences": .object(inFlightPatch!)]))
                guard account == accountID, flushOwner == owner else { return }
                let decoded = try GreenfieldValueDecoder.decode(AppPreferencesResponse.self, from: value)
                inFlightPatch = nil
                if remote == nil || decoded.version >= remote!.version { remote = decoded }
                error = nil
            } catch {
                guard account == accountID, flushOwner == owner else { return }
                pendingPatch = SettingsPatch.merging(inFlightPatch ?? [:], pendingPatch)
                inFlightPatch = nil
                self.error = SettingsRemoteError.message(error, fallback: SettingsPatch.unsyncedMessage)
                return
            }
        }
    }
}

struct DigestsSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var model = DigestsSettingsModel.shared

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Digests", subtitle: "A short email summary of what happened around you.", symbol: "envelope.open")
            // No decorative waveform: the toggles are the page, and a
            // graphic that measures nothing only made it jump.
            // Nothing of a previous account renders before the task
            // below binds this one, exactly like the Push page: a
            // disabled toggle still shows the previous choices.
            if !app.auth.isSignedIn {
                // Signed out, the model holds defaults, not choices:
                // disabled toggles would still have shown them as yours.
                ModulaEmptyState(title: "Sign in required", message: "Sign in to choose your email summaries.", symbol: "envelope.open", fillsHeight: false)
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if model.accountID == app.auth.account?.accountId {
                SettingsToggleCard {
                    Toggle("Weekly recap", isOn: binding(\.weekly, key: "digests.weekly"))
                        .accessibilityHint("Emails a summary every Monday morning")
                    Toggle("Morning summary", isOn: binding(\.morning, key: "digests.morning"))
                        .accessibilityHint("Emails a summary each morning when something happened")
                }
                .disabled(!model.loaded || model.accountID != app.auth.account?.accountId || !app.auth.isSignedIn)
                SettingsGroup(title: "Announcements from Modula", subtitle: "Separate from announcements in Activity, under Notifications, and from module release notes.") {
                    SettingsToggleCard {
                        Toggle(isOn: binding(\.announcements, key: DigestsSettingsModel.announcementsKey)) {
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text("Announcement messages")
                                Text("Modula announcements sent to everyone, in In-Mail and by email where possible")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("settings.digests.announcements")
                    }
                    .disabled(!model.loaded || model.accountID != app.auth.account?.accountId || !app.auth.isSignedIn)
                }
                if let digests = model.accountID == app.auth.account?.accountId ? model.remote?.digests : nil {
                    SettingsGroup(title: "Delivery") {
                        VStack(alignment: .leading, spacing: 10) {
                            LabeledContent("Sent to", value: digests.deliveryEmail ?? "No email on this account")
                            if digests.deliveryEmail != nil && !digests.emailVerified {
                                Text("Verify your email to receive digests.").font(.caption).foregroundStyle(.orange)
                            }
                            LabeledContent("Time zone", value: model.timeZone)
                            if model.timeZone != TimeZone.current.identifier {
                                Button("Use this iPhone’s time zone (\(TimeZone.current.identifier))") {
                                    model.set(["digests.timeZone": .string(TimeZone.current.identifier)], transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
                                }
                                .accessibilityIdentifier("settings.digests.useDeviceTimeZone")
                            }
                            Text("Morning: \(digests.schedule.morning.lowercasedFirst). Weekly: \(digests.schedule.weekly.lowercasedFirst).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !digests.recent.isEmpty {
                        SettingsGroup(title: "Recent") {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(digests.recent) { delivery in
                                    HStack {
                                        Image(systemName: delivery.outcome == "queued" ? "paperplane.fill" : "moon.zzz")
                                            .foregroundStyle(delivery.outcome == "queued" ? AnyShapeStyle(app.appearance.liveAccent) : AnyShapeStyle(.secondary))
                                            .frame(width: 28)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(delivery.kind == "weekly" ? "Weekly recap · \(delivery.period)" : "Morning summary · \(delivery.period)")
                                                .font(.subheadline.weight(.medium))
                                            Text(Self.outcomeLabel(delivery.outcome)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 8)
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                }
                if let error = model.error {
                    SettingsAPIFootnote(text: error)
                    Button("Try Again") { Task { await load() } }
                } else {
                    SettingsAPIFootnote(text: "Saved to your account. Quiet periods with nothing new are skipped, so you won’t get an empty email.")
                }
            }
        }
        .navigationTitle("Digests")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.auth.account?.accountId) { await load() }
        .modulaRefreshable { await load() }
        .onDisappear { Task { await model.flushNow() } }
    }

    nonisolated static func outcomeLabel(_ outcome: String) -> String {
        switch outcome {
        case "queued": "Sent"
        case "quiet": "Skipped — nothing new"
        case "no-email": "Skipped — no verified email"
        default: outcome.capitalized
        }
    }

    private func binding(_ value: KeyPath<DigestsSettingsModel, Bool>, key: String) -> Binding<Bool> {
        Binding(
            get: { model[keyPath: value] },
            set: { newValue in
                // Audit S04: a digest toggle no longer restamps the
                // saved time zone with this iPhone's; that is the
                // explicit button in Delivery.
                model.set([key: .bool(newValue)], transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
            }
        )
    }

    private func load() async {
        guard app.auth.isSignedIn else { return }
        await model.load(transport: app.client.settingsTransport, accountID: app.auth.account?.accountId)
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - Muted / Blocked (`/v1/accounts/me/mutes|blocks`)

enum RelationshipListKind: String, Sendable {
    case muted, blocked

    var title: String { self == .muted ? "Muted" : "Blocked Accounts" }
    var path: String { self == .muted ? "/v1/accounts/me/mutes" : "/v1/accounts/me/blocks" }
    var actionTitle: String { self == .muted ? "Unmute" : "Unblock" }
    var symbol: String { self == .muted ? "speaker.slash" : "nosign" }
    var emptyMessage: String {
        self == .muted
            ? "Mute someone from their identity or a post’s menu. Their posts leave your feeds, and they aren’t told."
            : "Block someone from their identity or a post’s menu. They can’t see your identity or contact you."
    }
    func undoPath(profileID: String) -> String {
        let escaped = profileID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? profileID
        return "/v1/profiles/\(escaped)/\(self == .muted ? "mute" : "block")"
    }
}

/// Finds 637 (search-primary half only) and 534, this list only.
/// The server response carries no cursor, but that alone does not prove
/// an unpaginated complete set, so no system section index or
/// alphabetical completeness is claimed: search filters exactly the
/// authorised rows this page loaded, in the server's own order. The
/// result count is announced once the typing settles; focus never moves.
enum RelationshipListSearch {
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "@")) }
            .filter { !$0.isEmpty }
    }

    static func filtered(_ items: [RelationshipListResponse.Item], query: String) -> [RelationshipListResponse.Item] {
        let terms = terms(query)
        guard !terms.isEmpty else { return items }
        return items.filter { item in
            terms.allSatisfy { term in
                [item.displayName, item.handle].contains {
                    $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
        }
    }

    /// Nil when not searching, so clearing never announces a stale count.
    static func announcement(matches: Int, total: Int, query: String) -> String? {
        guard !terms(query).isEmpty else { return nil }
        if matches == 0 { return "No matches in this list" }
        return "\(matches) of \(total) \(total == 1 ? "account" : "accounts")"
    }
}

struct RelationshipListView: View {
    let kind: RelationshipListKind
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var items: [RelationshipListResponse.Item] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var working: Set<String> = []
    @State private var pendingUndo: RelationshipListResponse.Item?
    @State private var query = ""

    private var visibleItems: [RelationshipListResponse.Item] {
        RelationshipListSearch.filtered(items, query: query)
    }

    var body: some View {
        // Batch I: while searching, visibleItems runs a case- and
        // diacritic-insensitive range search over every loaded row.
        // The count, empty check, list, every row divider check and
        // the announcement task each ran it again.
        let visibleItems = self.visibleItems
        // Empty, signed out or failed centres; the skeleton and any
        // real rows stay at the top (find 634).
        SettingsScrollCanvas(centresShortContent: loaded && items.isEmpty) {
            if !loaded {
                ModulaSkeletonCards(cards: 3, height: 60)
                    .frame(maxWidth: .infinity, minHeight: 220, alignment: .top)
                    .accessibilityLabel("Loading")
            } else if !app.auth.isSignedIn {
                // Signed out is not an empty list, and must never read as one.
                ModulaEmptyState(title: "Sign in required", message: "Sign in to see who you have \(kind == .muted ? "muted" : "blocked").", symbol: kind.symbol, fillsHeight: false)
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else if items.isEmpty && error == nil {
                ModulaEmptyState(title: kind == .muted ? "No muted accounts" : "No blocked accounts", message: kind.emptyMessage, symbol: kind.symbol, fillsHeight: false)
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else if !items.isEmpty {
                // Search stays primary and visible (find 637); it reads
                // only the rows already loaded for this account.
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Search name or @handle", text: $query)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("settings.relationships.search")
                    if !query.isEmpty {
                        Button("Clear") { query = "" }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("settings.relationships.search.clear")
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .background(Color.primary.opacity(0.06), in: Capsule())

                if let count = RelationshipListSearch.announcement(matches: visibleItems.count, total: items.count, query: query) {
                    Text(count)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.relationships.search.count")
                }

                if visibleItems.isEmpty {
                    ModulaEmptyState(title: "No matches in this list", message: "Try another name or handle, or clear the search.", symbol: "magnifyingglass", fillsHeight: false)
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    SettingsGroup(title: kind.title, subtitle: kind == .muted ? "Unmuting brings their posts back to your feeds." : "Unblocking lets them see your identity again. They aren’t notified.") {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                                row(item)
                                if index < visibleItems.count - 1 { SettingsDivider() }
                            }
                        }
                    }
                }
            }
            if let error {
                ModulaNotice(tone: .error, message: error, actionTitle: "Try Again", action: { Task { await load() } })
            }
        }
        .animation(ModulaMotion.animation(.contentTransition, personality: app.appearance.motion, reduceMotion: reduceMotion), value: items)
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // Find 534: announce the settled count, never move focus, and
        // never speak on every keystroke (a new query cancels this task).
        .task(id: "\(query)|\(visibleItems.count)|\(items.count)") {
            guard let message = RelationshipListSearch.announcement(matches: visibleItems.count, total: items.count, query: query) else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            AccessibilityNotification.Announcement(message).post()
        }
        .modulaRefreshable { await load() }
        .confirmationDialog("\(kind.actionTitle) @\(pendingUndo?.handle ?? "")?", isPresented: Binding(get: { pendingUndo != nil }, set: { if !$0 { pendingUndo = nil } }), titleVisibility: .visible) {
            if let item = pendingUndo {
                Button(kind.actionTitle) { Task { await undo(item) } }
            }
        }
    }

    private func row(_ item: RelationshipListResponse.Item) -> some View {
        HStack(spacing: 12) {
            ModulaAvatar(initials: String(item.displayName.prefix(1)).uppercased(), url: item.avatarUrl.flatMap(URL.init(string:)), size: 40, name: item.displayName)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                Text("@\(item.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if working.contains(item.id) {
                ProgressView()
            } else {
                Button(kind.actionTitle) { pendingUndo = item }
                    .buttonStyle(.modulaSecondary)
                    .controlSize(.small)
            }
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text(kind.actionTitle)) { pendingUndo = item }
    }

    private func load() async {
        guard app.auth.isSignedIn else { loaded = true; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: kind.path)
            items = try GreenfieldValueDecoder.decode(RelationshipListResponse.self, from: value).items
            error = nil
        } catch {
            self.error = "Couldn’t load this list."
        }
        loaded = true
    }

    private func undo(_ item: RelationshipListResponse.Item) async {
        working.insert(item.id)
        defer { working.remove(item.id) }
        if kind == .muted {
            // Through ProfileStore, never a direct DELETE: the store
            // owns the once-per-account mute cache every identity
            // screen reads, and a write around it left the identity
            // saying Muted until relaunch (review 6382779046).
            guard await app.profile.setMuted(false, profileID: item.profileId) else {
                error = "Couldn’t unmute @\(item.handle). Try again."
                return
            }
            items.removeAll { $0.id == item.id }
            error = nil
            return
        }
        do {
            _ = try await app.client.authenticatedJSON("DELETE", path: kind.undoPath(profileID: item.profileId))
            items.removeAll { $0.id == item.id }
            HapticEngine.shared.play(.success)
            error = nil
        } catch {
            self.error = SettingsRemoteError.message(error, fallback: "Couldn’t \(kind.actionTitle.lowercased()) @\(item.handle). Try again.")
        }
    }
}

// MARK: - Password step-up (`/v1/auth/step-up/password`)

struct PasswordStepUpSheet: View {
    var reason: String
    var onConfirmed: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            SettingsScrollCanvas {
                SettingsGroup(title: "Confirm it’s you", subtitle: reason) {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit { Task { await confirm() } }
                        .frame(minHeight: 52)
                        .accessibilityIdentifier("settings.stepup.password")
                }
                // An error group only when there is an error: the empty
                // card under every step-up was a grey slab saying nothing.
                if let error {
                    ModulaNotice(tone: .error, message: error)
                }
            }
            .navigationTitle("Enter Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button("Confirm") { Task { await confirm() } }.disabled(password.isEmpty)
                    }
                }
            }
            .onAppear { focused = true }
        }
    }

    private func confirm() async {
        guard !password.isEmpty, !working else { return }
        working = true
        defer { working = false }
        do {
            _ = try await app.client.authenticatedJSON("POST", path: "/v1/auth/step-up/password", body: .object(["password": .string(password)]))
            password = ""
            HapticEngine.shared.play(.success)
            dismiss()
            onConfirmed()
        } catch {
            HapticEngine.shared.play(.failure)
            if case APIError.rejected(_, "VALIDATION_FAILED") = error {
                self.error = "That password isn’t correct."
            } else if case APIError.rejected(_, "CONFLICT") = error {
                self.error = "This account doesn’t use a password. Sign out and back in to confirm, then try again within 10 minutes."
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn’t confirm. Check your connection and try again.")
            }
        }
    }
}

// MARK: - Delete account (re-auth + 7-day grace)

struct DeleteAccountView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var status: DeletionStatusResponse?
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var acknowledged = false
    @State private var confirmText = ""
    @State private var showStepUp = false
    @State private var working = false
    @State private var error: String?
    @State private var idempotencyKey = "delete-\(UUID().uuidString.lowercased())"

    var body: some View {
        // Signed out or a failed status check centres; the deletion
        // form, its keyboard and the scheduled state never do.
        SettingsScrollCanvas(centresShortContent: !app.auth.isSignedIn || loadFailed) {
            if !app.auth.isSignedIn {
                ModulaEmptyState(title: "Sign in required", message: "Sign in to manage your account.", symbol: "person.crop.circle.badge.questionmark", fillsHeight: false)
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else if let request = status?.request {
                scheduled(request)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if loadFailed {
                // Unknown is not "not scheduled": the deletion form only
                // appears once the server has really answered.
                ModulaNotice(tone: .error, message: error ?? "Couldn’t check your account status.", actionTitle: "Try Again", action: { Task { await load() } })
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .top)
            } else if loaded {
                intro
                    .transition(.opacity)
            } else {
                ModulaSkeletonCards(cards: 2, height: 88)
                    .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)
                    .accessibilityLabel("Checking your account")
            }
            if let error, !loadFailed { ModulaNotice(tone: .error, message: error) }
        }
        .animation(ModulaMotion.animation(.contentTransition, personality: app.appearance.motion, reduceMotion: reduceMotion), value: status)
        .navigationTitle("Delete Account")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $showStepUp) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    PasswordStepUpSheet(reason: "We ask for your password before scheduling deletion. It’s valid for 10 minutes.") {
                        Task { await requestDeletion() }
                    }
                }
                }
            .modulaSheetStyle()
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsHeroBanner(title: "Delete your account", subtitle: "Scheduled for 7 days from now. You can cancel any time before then.", symbol: "trash")
            SettingsGroup(title: "What happens") {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Your account is scheduled for deletion in 7 days.", systemImage: "calendar.badge.clock")
                    Label("Until then, cancel here to keep everything.", systemImage: "arrow.uturn.backward")
                    Label("After that, your posts, identity, messages and files are removed. Records we must keep by law are retained only as long as required.", systemImage: "doc.text.magnifyingglass")
                    Label("Download your data first from Data & Storage → Export.", systemImage: "square.and.arrow.down")
                }
                .font(.subheadline)
            }
            SettingsToggleCard {
                Toggle("I understand this can’t be undone after 7 days", isOn: $acknowledged)
                TextField("Type DELETE to confirm", text: $confirmText)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .accessibilityHint("Type the word DELETE in capitals")
            }
            Button(role: .destructive) {
                showStepUp = true
            } label: {
                HStack {
                    if working { ProgressView() }
                    Text("Schedule Deletion").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.modulaPrimary)
            .tint(.red)
            .controlSize(.large)
            .disabled(!canSubmit || working)
        }
    }

    private var canSubmit: Bool { acknowledged && confirmText.trimmingCharacters(in: .whitespaces) == "DELETE" && app.auth.isSignedIn }

    private func scheduled(_ request: DeletionStatusResponse.Request) -> some View {
        let date = SettingsISODate.parse(request.scheduledFor)
        return VStack(alignment: .leading, spacing: 18) {
            SettingsHeroBanner(title: "Deletion scheduled", subtitle: date.map { "Your account will be deleted after \($0.formatted(date: .complete, time: .shortened))." } ?? "Your account is scheduled for deletion.", symbol: "hourglass")
            if let date {
                SettingsGroup(title: "Time left") {
                    Text(date, style: .relative)
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .accessibilityLabel("Time left: \(date.formatted(.relative(presentation: .named)))")
                }
            }
            Button {
                Task { await cancel(request) }
            } label: {
                HStack {
                    if working { ProgressView() }
                    Text("Keep My Account").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.modulaPrimary)
            .controlSize(.large)
            .disabled(working)
            SettingsAPIFootnote(text: "Deletion runs after the grace period ends. Until it does, you can keep using Modula and cancel here.")
        }
    }

    private func load() async {
        guard app.auth.isSignedIn else { loaded = true; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/account/deletion-requests/current")
            status = try GreenfieldValueDecoder.decode(DeletionStatusResponse.self, from: value)
            error = nil
            loadFailed = false
        } catch {
            self.error = "Couldn’t check your account status."
            loadFailed = status == nil
        }
        loaded = true
    }

    private func requestDeletion() async {
        working = true
        defer { working = false }
        do {
            _ = try await app.client.authenticatedJSON("POST", path: "/v1/account/deletion-requests", body: .object(["confirm": .bool(true)]), idempotencyKey: idempotencyKey)
            HapticEngine.shared.play(.warning)
            await load()
        } catch {
            self.error = SettingsRemoteError.message(error, fallback: "Couldn’t schedule deletion. Nothing has changed.")
        }
    }

    private func cancel(_ request: DeletionStatusResponse.Request) async {
        working = true
        defer { working = false }
        let id = request.requestId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? request.requestId
        do {
            _ = try await app.client.authenticatedJSON("POST", path: "/v1/account/data-requests/\(id)/cancel", body: .object([:]))
            HapticEngine.shared.play(.success)
            idempotencyKey = "delete-\(UUID().uuidString.lowercased())"
            acknowledged = false
            confirmText = ""
            await load()
        } catch {
            self.error = SettingsRemoteError.message(error, fallback: "Couldn’t cancel. Try again.")
        }
    }
}

// MARK: - Username (`POST /v1/accounts/me/handle`)

struct UsernameChangeView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var handle = ""
    @State private var working = false
    @State private var message: String?
    @State private var succeeded = false
    /// Live answer from `GET /v1/accounts/handles/:handle/availability`, kept with the
    /// candidate it was asked about so it can never be read as an answer for other text.
    @State private var availability: UsernameAvailability?
    @State private var checkingHandle: String?
    /// Bumped by every change attempt, so an availability answer asked before one
    /// can never land after it, even if the attempt finished first.
    @State private var changeGeneration = 0

    private var shownAvailability: UsernameAvailability? {
        guard let availability, availability.handle == handle else { return nil }
        return availability
    }

    private var isCheckingCurrent: Bool { checkingHandle == handle && !handle.isEmpty }

    /// This page is saving, or an earlier page's change POST is still
    /// unsettled in the store: either way the field and button stay locked,
    /// so a reopened page cannot submit a second change over the first.
    private var changeInFlight: Bool { working || app.auth.accountChangeInFlight }

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "Username", subtitle: "The handle your personal identity is known by.") {
                SettingsToggleCard {
                    LabeledContent("Current", value: "@\(app.auth.account?.primaryHandle ?? "—")")
                    TextField("new-username", text: $handle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        // The field is locked while a change is in flight; the snapshot
                        // taken in save() is the real defence, this just says so.
                        .disabled(changeInFlight)
                        .onChange(of: handle) { _, value in
                            let cleaned = UsernameRules.sanitize(value)
                            if cleaned != value { handle = cleaned }
                            message = nil
                            succeeded = false
                            availability = nil
                        }
                        .task(id: handle) { await checkAvailability() }
                    if isCheckingCurrent || shownAvailability != nil {
                        Label(isCheckingCurrent ? "Checking…" : (shownAvailability?.isAvailable == true ? "@\(handle) is available" : "@\(handle) isn’t available"),
                              systemImage: isCheckingCurrent ? "hourglass" : (shownAvailability?.isAvailable == true ? "checkmark.circle.fill" : "xmark.circle.fill"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(isCheckingCurrent ? Color.secondary : (shownAvailability?.isAvailable == true ? Color.green : Color.red))
                            .accessibilityIdentifier("settings.username.availability")
                    }
                }
            }
            Text(UsernameRules.problem(handle) ?? "Your old username stops working straight away and links to it won’t redirect.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
            // Said only when there is something to say — no empty card
            // waiting under the field.
            if let message {
                ModulaNotice(tone: succeeded ? .success : .error, message: message)
            }
            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 8) {
                    if changeInFlight { ProgressView() }
                    Text("Change Username").font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
            .disabled(changeInFlight || UsernameRules.problem(handle) != nil || handle == app.auth.account?.primaryHandle || shownAvailability?.isAvailable == false)
            .accessibilityIdentifier("settings.username.save")
        }
        .navigationTitle("Username")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Debounced live check so people learn a name is unavailable before submitting (error prevention).
    private func checkAvailability() async {
        let candidate = handle
        let generation = changeGeneration
        guard !candidate.isEmpty, UsernameRules.problem(candidate) == nil, candidate != app.auth.account?.primaryHandle else { return }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, candidate == handle, !working, generation == changeGeneration else { return }
        checkingHandle = candidate
        defer { if checkingHandle == candidate { checkingHandle = nil } }
        let escaped = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidate
        guard let value = try? await app.client.json("GET", path: "/v1/accounts/handles/\(escaped)/availability"),
              !Task.isCancelled, candidate == handle, !working, generation == changeGeneration,
              candidate != app.auth.account?.primaryHandle else { return }
        availability = UsernameAvailability.parse(response: value, candidate: candidate)
    }

    /// S11: everything after the first await reads the submission snapshot or the
    /// server's answer, never the live field. The old code discarded the response,
    /// refreshed, then named whatever the (still editable) field held by then, so
    /// the page could show "Current @A" above "Your username is now @B".
    private func save() async {
        guard !working, let account = app.auth.account,
              UsernameRules.problem(handle) == nil, handle != account.primaryHandle,
              shownAvailability?.isAvailable != false else { return }
        let submission = UsernameChangeSubmission(
            accountID: account.accountId,
            previousHandle: account.primaryHandle,
            submittedHandle: handle
        )
        // The store's single change flight, taken with the snapshot: while
        // an earlier page's POST is unsettled this returns nil and nothing
        // is submitted, so two POSTs can never commit out of order. The
        // button is already locked then; this is the defence.
        guard let change = app.auth.beginAccountChange() else { return }
        working = true
        changeGeneration += 1
        availability = nil
        message = nil
        succeeded = false
        // The flight is released explicitly the moment the POST settles,
        // below; this only covers a path that somehow leaves without
        // settling, and a repeat release clears nothing.
        defer { app.auth.endAccountChange(change); working = false }
        do {
            let response = try await app.client.authenticatedJSON(
                "POST", path: "/v1/accounts/me/handle",
                body: .object(["handle": .string(submission.submittedHandle)])
            )
            // Settled. Releasing here and entering the refresh below run in
            // one main-actor segment with no suspension between them, so
            // the refresh starts before any next change can be submitted.
            app.auth.endAccountChange(change)
            guard app.auth.account?.accountId == submission.accountID else { resetAfterAccountChange(); return }
            switch UsernameChangeOutcome.resolve(response: response, submission: submission) {
            case .confirmed(let serverHandle):
                let refresh = await app.auth.refreshAccount()
                guard let current = app.auth.account, current.accountId == submission.accountID else {
                    resetAfterAccountChange(); return
                }
                // Nil only for a superseded refresh: a newer change already
                // judged Current, so this page applies nothing, claims
                // nothing, and plays no haptic for the older handle.
                guard let final = UsernameChangeOutcome.finalHandle(confirmed: serverHandle, refresh: refresh) else { return }
                if final != current.primaryHandle {
                    app.auth.applyConfirmedHandle(final, accountID: submission.accountID)
                }
                succeeded = true
                message = "Your username is now @\(final)."
                HapticEngine.shared.play(.success)
            case .unconfirmed:
                // A 2xx that does not name this account and a valid handle proves
                // neither that the change landed nor that it did not. Refresh for
                // the best Current available and claim no username.
                let refresh = await app.auth.refreshAccount()
                guard app.auth.account?.accountId == submission.accountID else { resetAfterAccountChange(); return }
                // Superseded by a newer change: inert, as in the confirmed arm.
                guard refresh != .superseded else { return }
                succeeded = false
                message = UsernameChangeOutcome.unconfirmedMessage(submission: submission)
                HapticEngine.shared.play(.failure)
            }
        } catch {
            // Settled with an error, definitive or not: release the flight
            // before the uncertain arm's refresh, in the same segment.
            app.auth.endAccountChange(change)
            // A switch or sign-out during the flight: the departing account's
            // submission is not shown to whoever is signed in now. Past this guard
            // the same account is signed in, so even accountChanged (signed out and
            // back in during the POST, which may have committed) is unconfirmed
            // and refreshed below, never a definitive failure.
            guard app.auth.account?.accountId == submission.accountID else { resetAfterAccountChange(); return }
            if UsernameChangeOutcome.isUncertain(error) {
                // The change may have landed before the answer was lost. Refresh
                // for the best Current available; the copy claims no outcome.
                let refresh = await app.auth.refreshAccount()
                guard app.auth.account?.accountId == submission.accountID else { resetAfterAccountChange(); return }
                // Superseded by a newer change: no stale failure copy either.
                guard refresh != .superseded else { return }
            }
            succeeded = false
            if UsernameChangeOutcome.isUnavailable(error) {
                availability = UsernameAvailability(handle: submission.submittedHandle, isAvailable: false)
            }
            message = UsernameChangeOutcome.failureMessage(error, submission: submission)
            HapticEngine.shared.play(.failure)
        }
    }

    private func resetAfterAccountChange() {
        handle = ""
        availability = nil
        checkingHandle = nil
        message = nil
        succeeded = false
    }
}

/// An availability answer bound to the candidate it was asked about.
struct UsernameAvailability: Equatable {
    let handle: String
    let isAvailable: Bool

    /// The server answers `{handle, available, reason?}` (envelope already
    /// unwrapped). Anything that does not name the candidate is no answer.
    nonisolated static func parse(response: JSONValue, candidate: String) -> UsernameAvailability? {
        guard response["handle"]?.string == candidate,
              let isAvailable = response["available"]?.bool else { return nil }
        return UsernameAvailability(handle: candidate, isAvailable: isAvailable)
    }
}

/// What was actually submitted, for whom, and what it replaced. Taken before the
/// first await so later edits, refreshes or account changes cannot rewrite it.
struct UsernameChangeSubmission: Equatable {
    let accountID: String
    let previousHandle: String
    let submittedHandle: String
}

enum UsernameChangeOutcome: Equatable {
    /// The handle the server itself returned for this account.
    case confirmed(String)
    /// A success status whose body does not prove the change: claim nothing.
    case unconfirmed

    /// `POST /v1/accounts/me/handle` returns `{handle, accountId}` where the handle
    /// is the server's canonical form (trimmed, lowercased, validated). That handle
    /// wins over the submitted text; a missing, invalid or other-account answer is
    /// unconfirmed rather than a guess.
    nonisolated static func resolve(response: JSONValue, submission: UsernameChangeSubmission) -> UsernameChangeOutcome {
        guard response["accountId"]?.string == submission.accountID,
              let handle = response["handle"]?.string,
              UsernameRules.problem(handle) == nil else { return .unconfirmed }
        return .confirmed(handle)
    }

    /// Which handle the page may call current after the refresh that follows a
    /// confirmed change, or nil when it may call none. Only a proven network
    /// read may outrank the handle the server confirmed — the revalidation
    /// starts its own request rather than joining a coalesced GET already in
    /// flight, so it is newer than the change itself, for example another
    /// device changed it again. A failed or discarded refresh proves nothing: the
    /// confirmed handle stands. (The refresh never serves the offline cache, so a
    /// cache left at A by an earlier offline refresh cannot reappear as a supposed
    /// newer read after B to C.) A superseded refresh is neither: a newer
    /// change started while this one was in flight and already judged
    /// Current, so the older confirmed handle must not be applied or claimed
    /// — nil, and the page returns without a message.
    nonisolated static func finalHandle(confirmed: String, refresh: AccountRefreshOutcome) -> String? {
        switch refresh {
        case .network(let account): return account.primaryHandle
        case .failed, .discarded: return confirmed
        case .superseded: return nil
        }
    }

    nonisolated static func unconfirmedMessage(submission: UsernameChangeSubmission) -> String {
        "Modula didn’t confirm @\(submission.submittedHandle). Check Current above before trying again."
    }

    /// The server sends one CONFLICT for a claimed handle and for a reserved one,
    /// so the copy may say unavailable, never taken.
    nonisolated static func isUnavailable(_ error: Error) -> Bool {
        guard case APIError.rejected(_, let code) = error else { return false }
        return code == "CONFLICT" || code == "HANDLE_TAKEN" || code == "HANDLE_UNAVAILABLE"
    }

    /// The outcome is unknown, so neither success nor failure may be claimed for
    /// the handle. Only reached once the submission's account is known to still be
    /// signed in, which is what makes accountChanged uncertain rather than a
    /// switch: the client can throw it after a successful response whose epoch moved
    /// (signed out and back into the same account during the POST), so the change
    /// may have committed. Every transport error counts, not just the connectivity
    /// list — a badServerResponse or a cancellation also cannot prove the server
    /// did not commit — as do an unreadable body, a 5xx, and any error this code
    /// does not recognise. Definitive is only the server (or the client, before
    /// sending) saying no: a 4xx rejection, step-up, unauthenticated, unconfigured.
    nonisolated static func isUncertain(_ error: Error) -> Bool {
        if error is URLError || error is CancellationError { return true }
        guard let api = error as? APIError else { return true }
        switch api {
        case .invalidResponse, .routeNotFound, .accountChanged, .secureStorage:
            return true
        case .rejected(let status, _), .dependencyRejected(let status, _, _),
             .reasonRejected(let status, _, _):
            return status >= 500
        case .unconfigured, .unauthenticated, .stepUpRequired:
            return false
        }
    }

    nonisolated static func failureMessage(_ error: Error, submission: UsernameChangeSubmission) -> String {
        if isUncertain(error) { return unconfirmedMessage(submission: submission) }
        if isUnavailable(error) {
            return "@\(submission.submittedHandle) isn’t available. Try another."
        }
        return SettingsRemoteError.message(error, fallback: "Couldn’t change your username. Try again.")
    }
}

enum UsernameRules {
    nonisolated static func sanitize(_ value: String) -> String {
        String(value.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }.prefix(30))
    }

    /// Mirrors the server rule: 3–30 lowercase letters/numbers with single `.`, `_` or `-` separators inside.
    nonisolated static func problem(_ value: String) -> String? {
        if value.isEmpty { return "Use 3–30 lowercase letters or numbers. Dots, dashes and underscores can go in between." }
        if value.count < 3 { return "Usernames need at least 3 characters." }
        if value.range(of: "^[a-z0-9](?:[a-z0-9]|[._-](?![._-])){1,28}[a-z0-9]$", options: .regularExpression) == nil {
            return "Start and end with a letter or number, with one separator at a time."
        }
        return nil
    }
}
