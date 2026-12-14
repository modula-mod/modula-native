import Foundation
import ImageIO
import SwiftUI

// MARK: - Versioned, customisable composer dock (slice A, 2026-12-14)
//
// Andrei's version doctrine applied to the composer: v1 is the fixed
// layout the composer shipped with and stays choosable forever; v2 is
// the customisable dock (local favourites first, tools you hide stay
// hidden). Layouts are kept per account, per identity and per context
// (post / company), on this device only. The chat tray is deliberately
// NOT a dock context: it shipped with Round 26 pins first, then
// most-used ordering, with badges (ComposerAttachUsage), and that live
// behaviour stays exactly as shipped -- a static favourites list cannot
// faithfully migrate a most-used ordering that keeps moving, so this
// customisation lives only where it regresses nothing. The whole blob
// names its account, and AccountScopedDefaultsPurge removes it (with the
// in-memory store reset first) on every account change, so account-keying
// is never a way for layouts to survive a switch. Nothing here is synced and
// no tool is invented: callers pass only tools that really exist on
// that surface right now (built-ins the capabilities allow, plus
// verified installed Forge composer panels from the panel registry).

enum ComposerDockContext: String, Codable, Hashable, Sendable, CaseIterable {
    case post, company

    var title: String {
        switch self {
        case .post: "Post"
        case .company: "Company"
        }
    }
}

enum ComposerLayoutVersion: String, Codable, Hashable, Sendable, CaseIterable {
    /// The fixed order the composer shipped with. Never removed.
    case v1
    /// Favourites first, hidden tools hidden.
    case v2

    var title: String {
        switch self {
        case .v1: "Composer v1"
        case .v2: "Composer v2"
        }
    }

    var detail: String {
        switch self {
        case .v1: "The original fixed tool order."
        case .v2: "Your favourites first; tools you hide stay out of the dock."
        }
    }
}

struct ComposerDockScope: Hashable, Sendable {
    var accountID: String
    /// Acting actor id, or "primary". Two identities of one account
    /// never share a layout.
    var identityID: String
    var context: ComposerDockContext

    init(accountID: String, actingActorID: String?, context: ComposerDockContext) {
        self.accountID = accountID
        self.identityID = (actingActorID?.isEmpty == false ? actingActorID! : "primary")
        self.context = context
    }

    var storageKey: String { "\(context.rawValue)|\(identityID)" }
}

struct ComposerDockPrefs: Codable, Equatable, Sendable {
    var version: ComposerLayoutVersion = .v2
    var favourites: [String] = []
    var hidden: [String] = []

    /// v1 returns the shipped order untouched. v2 puts favourites (in
    /// the order they were favourited) first and drops hidden tools.
    /// Ids that no longer exist (a module uninstalled, a capability
    /// gone) simply do not render; the preference is kept so a tool
    /// that comes back returns to its place.
    func ordered(_ ids: [String]) -> [String] {
        guard version == .v2 else { return ids }
        let visible = ids.filter { !hidden.contains($0) }
        let favs = favourites.filter { visible.contains($0) }
        return favs + visible.filter { !favs.contains($0) }
    }

    mutating func toggleFavourite(_ id: String) {
        if let index = favourites.firstIndex(of: id) {
            favourites.remove(at: index)
        } else {
            favourites.append(id)
            hidden.removeAll { $0 == id }
        }
    }

    mutating func setHidden(_ id: String, _ isHidden: Bool) {
        if isHidden {
            if !hidden.contains(id) { hidden.append(id) }
            favourites.removeAll { $0 == id }
        } else {
            hidden.removeAll { $0 == id }
        }
    }
}

@MainActor @Observable
final class ComposerDockStore {
    static let shared = ComposerDockStore()
    static let storageKey = "composer.dock.v1"

    private struct Blob: Codable {
        var accountID: String
        var entries: [String: ComposerDockPrefs]
    }

    private(set) var accountID: String?
    private(set) var entries: [String: ComposerDockPrefs] = [:]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let blob = try? JSONDecoder().decode(Blob.self, from: data) {
            accountID = blob.accountID
            entries = blob.entries
        }
    }

    /// Account change: drop the departing account's layouts in memory
    /// first, so a later save cannot resurrect them after
    /// AccountScopedDefaultsPurge removes the blob from disk.
    func resetForAccountChange() {
        defaults.removeObject(forKey: Self.storageKey)
        entries = [:]
        accountID = nil
    }

    /// Call when a composer appears. Defence in depth behind the
    /// central purge: a different (or no) account still purges any
    /// previous account's layouts from disk and memory, so they are
    /// never read for, or shown to, the next account.
    func activate(accountID newAccountID: String?) {
        let next = (newAccountID?.isEmpty == false) ? newAccountID : nil
        guard next != accountID else { return }
        defaults.removeObject(forKey: Self.storageKey)
        entries = [:]
        accountID = next
    }

    func prefs(for scope: ComposerDockScope) -> ComposerDockPrefs {
        guard !scope.accountID.isEmpty, scope.accountID == accountID else { return ComposerDockPrefs() }
        return entries[scope.storageKey] ?? ComposerDockPrefs()
    }

    func update(_ scope: ComposerDockScope, _ change: (inout ComposerDockPrefs) -> Void) {
        guard !scope.accountID.isEmpty else { return }
        if scope.accountID != accountID { activate(accountID: scope.accountID) }
        var prefs = entries[scope.storageKey] ?? ComposerDockPrefs()
        change(&prefs)
        entries[scope.storageKey] = prefs
        if let data = try? JSONEncoder().encode(Blob(accountID: scope.accountID, entries: entries)) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

struct ComposerDockToolDescriptor: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var symbol: String
    /// True only for a verified installed Forge composer panel.
    var isForge: Bool = false
}

// MARK: - Identity lens

/// Who is looking, for the lens. A company or page identity is an
/// actor like any other on the server: it sees a followers post only
/// if it actually follows the author, which the composer does not
/// know and must not assume.
enum ComposerLensViewer: String, CaseIterable, Sendable {
    case everyone, follower, nonFollower, companyOrPage, you

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .follower: "A follower"
        case .nonFollower: "Someone who does not follow you"
        case .companyOrPage: "A company or page identity"
        case .you: "You"
        }
    }
}

enum ComposerLensVerdict: Equatable, Sendable {
    case yes, no, depends(String)

    var label: String {
        switch self {
        case .yes: "Can see it"
        case .no: "Cannot see it"
        case .depends(let why): why
        }
    }
}

/// The lens, derived only from rules verified against the server
/// (modula-latest main 03185d78, read 2026-12-14): post audience is
/// exactly public / followers / private; comment create is gated by
/// the visibility policy plus reply_permission, and this composer
/// sends no reply restriction, so the server default (everyone who
/// can see it) stands; quote create requires the policy to let the
/// quoter see the post; there is no download permission for posts at
/// all. Anything not established is said plainly, never guessed.
enum ComposerIdentityLens {
    static func verdict(_ viewer: ComposerLensViewer, audience: AudienceSelection) -> ComposerLensVerdict {
        switch audience {
        case .everyone:
            return .yes
        case .followers:
            switch viewer {
            case .follower, .you: return .yes
            case .everyone, .nonFollower: return .no
            case .companyOrPage:
                return .depends("Only if that identity follows you — the composer does not assume it does")
            }
        case .onlyMe:
            return viewer == .you ? .yes : .no
        }
    }

    struct Row: Identifiable, Equatable, Sendable {
        var id: String
        var question: String
        var answer: String
    }

    static func rows(
        audience: AudienceSelection,
        identityName: String,
        identityKind: String,
        hasMedia: Bool,
        scheduled: Bool
    ) -> [Row] {
        let see: String
        switch audience {
        case .everyone:
            see = "Anyone on Modula, subject to blocks and server policy."
        case .followers:
            see = "People and identities that follow \(identityName), and you."
        case .onlyMe:
            see = "Only you."
        }
        let reply = audience == .onlyMe
            ? "Only you. Nobody else can see it to reply."
            : "People who can see it. This composer sets no separate reply limit, so the server default stands."
        let quote = audience == .onlyMe
            ? "Nobody else. The server only lets someone quote a post it lets them see."
            : "People the server lets see it. A quote is a new post by them; the original keeps this audience."
        let download = hasMedia
            ? "Modula has no download switch for posts. Anyone who can see the media may be able to save or screenshot it."
            : "No media is attached. Text can still be copied or screenshotted by anyone who can see it."
        var rows = [
            Row(id: "as", question: "Posting as", answer: "\(identityName) · \(identityKind)"),
            Row(id: "see", question: "Who can see it", answer: see),
            Row(id: "reply", question: "Who can reply", answer: reply),
            Row(id: "quote", question: "Who can quote it", answer: quote),
            Row(id: "download", question: "Who can download it", answer: download),
        ]
        if scheduled {
            rows.append(Row(
                id: "scheduled", question: "When",
                answer: "Scheduled. It is not visible to anyone else until the server publishes it."
            ))
        }
        return rows
    }
}

// MARK: - Wrong-identity guard

/// A draft records the identity it was composed under, but two real
/// paths could still publish it under another name (verified in code
/// 2026-12-14): a primary draft's direct-create fallback sends no
/// explicit actor, so the client's current acting identity wins; and
/// the scheduled-posts endpoint resolves no acting identity at all,
/// so a company draft would schedule as the primary identity. The
/// guard blocks both instead of letting either happen quietly.
enum ComposerIdentityGuard {
    enum Problem: Equatable, Sendable {
        case identityChanged
        case scheduledAsNonPrimary
        case accountChanged

        var message: String {
            switch self {
            case .identityChanged:
                "This draft was written under a different identity than the one you are acting as now. Switch back to that identity to post it — it will not be posted under the wrong name. Your draft is safe."
            case .scheduledAsNonPrimary:
                "Scheduling does not carry the identity you are acting as yet, so this would go out under your main identity. Remove the schedule to post it as this identity now. Your draft is safe."
            case .accountChanged:
                "This draft belongs to a different account. It will not be posted from this one. Your draft is safe."
            }
        }
    }

    static func problem(
        draftAccountID: String,
        currentAccountID: String?,
        draftActorID: String?,
        currentActorID: String?,
        scheduled: Bool
    ) -> Problem? {
        guard !draftAccountID.isEmpty, draftAccountID == currentAccountID else { return .accountChanged }
        let draft = (draftActorID?.isEmpty == false) ? draftActorID : nil
        let current = (currentActorID?.isEmpty == false) ? currentActorID : nil
        if draft != current { return .identityChanged }
        if scheduled, draft != nil { return .scheduledAsNonPrimary }
        return nil
    }
}

// MARK: - Privacy preflight

/// Local, honest checks only. Metadata presence is read from the
/// actual files that would upload; screenshot and private-text
/// findings are heuristics and say "may". Nothing leaves the device,
/// nothing is scanned by a model, and a warning never rewrites the
/// draft — the person decides.
enum ComposerPrivacyPreflight {
    struct Finding: Identifiable, Equatable, Sendable {
        var id: String
        var title: String
        var detail: String
    }

    struct ImageMetadata: Equatable, Sendable {
        var hasLocation = false
        var hasCamera = false
    }

    static func imageMetadata(at url: URL) -> ImageMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return ImageMetadata()
        }
        var result = ImageMetadata()
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty {
            result.hasLocation = true
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFModel] != nil {
            result.hasCamera = true
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           exif[kCGImagePropertyExifDateTimeOriginal] != nil {
            result.hasCamera = true
        }
        return result
    }

    /// Conservative: a name that says screenshot, or a PNG at a phone
    /// screen size. A photo the composer re-encoded is a JPEG and
    /// does not trip the size rule.
    static func mayBeScreenshot(_ media: CreationMedia) -> Bool {
        let names = [media.originalFilename, media.filename].compactMap { $0?.lowercased() }
        if names.contains(where: { $0.contains("screenshot") || $0.contains("screen shot") }) { return true }
        guard media.mimeType == "image/png", let width = media.pixelWidth, let height = media.pixelHeight else { return false }
        let phoneWidths: Set<Int> = [750, 828, 1170, 1179, 1242, 1290, 1320]
        return phoneWidths.contains(width) && Double(height) > Double(width) * 1.8
    }

    static func privateTextKinds(_ text: String) -> [String] {
        var kinds: [String] = []
        if text.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, options: .regularExpression) != nil {
            kinds.append("an email address")
        }
        let lower = text.lowercased()
        if ["password is", "password:", "passcode is", "verification code", "one-time code", "otp is", "seed phrase", "private key"]
            .contains(where: { lower.contains($0) }) {
            kinds.append("a password or code")
        }
        // 12+ digits allowing spaces or dashes between groups: card,
        // account or long phone numbers. Short numbers never trip it.
        if let match = text.range(of: #"\d[\d -]{10,}\d"#, options: .regularExpression),
           text[match].filter(\.isNumber).count >= 12 {
            kinds.append("a long number, like a card or account number")
        }
        return kinds
    }

    private static func width(_ audience: AudienceSelection) -> Int {
        switch audience {
        case .onlyMe: 0
        case .followers: 1
        case .everyone: 2
        }
    }

    static func findings(
        draft: CreationDraft,
        imageMetadata: [String: ImageMetadata],
        chosenDefaultAudience: AudienceSelection?,
        isCompanyIdentity: Bool
    ) -> [Finding] {
        var findings: [Finding] = []
        let shared = draft.audience != .onlyMe

        if shared, draft.media.contains(where: { imageMetadata[$0.id]?.hasLocation == true }) {
            findings.append(.init(
                id: "exif-location", title: "A photo still carries its location",
                detail: "Most photos are re-encoded without metadata, but a file in this draft (an original or a GIF) still has GPS data in it. Anyone who saves it could read where it was taken."))
        } else if shared, draft.media.contains(where: { imageMetadata[$0.id]?.hasCamera == true }) {
            findings.append(.init(
                id: "exif-camera", title: "A photo still carries camera details",
                detail: "A file in this draft still has camera or capture-time metadata in it."))
        }
        if shared, draft.media.contains(where: { $0.kind == .video }) {
            findings.append(.init(
                id: "video-metadata", title: "Video files are uploaded as they are",
                detail: "Photos are usually re-encoded, videos are not checked or stripped here, so metadata inside the video file may travel with it."))
        }
        if let location = draft.location, draft.audience == .everyone {
            findings.append(.init(
                id: "public-location", title: "Public, with a place attached",
                detail: "Anyone on Modula can see this post and its place, \(location.name)."))
        }
        if shared, draft.media.contains(where: mayBeScreenshot) {
            findings.append(.init(
                id: "screenshot", title: "An image may be a screenshot",
                detail: "Checked only by name and size on this device. Screenshots can carry names, chats, notifications or balances at the edges — worth a look before it goes out."))
        }
        let kinds = privateTextKinds(draft.text)
        if shared, !kinds.isEmpty {
            findings.append(.init(
                id: "private-text", title: "The text may contain something private",
                detail: "It looks like it includes \(kinds.joined(separator: " and ")). This was checked on this device only."))
        }
        if let chosenDefaultAudience, width(draft.audience) > width(chosenDefaultAudience) {
            findings.append(.init(
                id: "wider-than-default", title: "Wider than your usual audience",
                detail: "Your chosen default is \(chosenDefaultAudience.title); this post is \(draft.audience.title)."))
        }
        if isCompanyIdentity, draft.audience == .onlyMe {
            findings.append(.init(
                id: "company-private", title: "A company post only you can see",
                detail: "This identity's followers will not see it. That is fine for a test, and easy to do by accident."))
        }
        return findings
    }
}

// MARK: - Sheets

struct ComposerLensSheet: View {
    var audience: AudienceSelection
    var identityName: String
    var identityKind: String
    var hasMedia: Bool
    var scheduled: Bool
    var findings: [ComposerPrivacyPreflight.Finding]
    var onCustomise: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Identity lens") {
                    ForEach(ComposerIdentityLens.rows(
                        audience: audience, identityName: identityName,
                        identityKind: identityKind, hasMedia: hasMedia, scheduled: scheduled
                    )) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.question).font(.subheadline.weight(.semibold))
                            Text(row.answer).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("compose.lens.\(row.id)")
                    }
                }
                Section("Seen as") {
                    ForEach(ComposerLensViewer.allCases, id: \.self) { viewer in
                        let verdict = ComposerIdentityLens.verdict(viewer, audience: audience)
                        HStack(alignment: .firstTextBaseline) {
                            Text(viewer.title)
                            Spacer()
                            Text(verdict.label)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                        .accessibilityIdentifier("compose.lens.viewer.\(viewer.rawValue)")
                    }
                }
                Section("Privacy check") {
                    if findings.isEmpty {
                        Label("Nothing to flag. Checked on this device: photo metadata, place, screenshots by name and size, and private-looking text.",
                              systemImage: "checkmark.shield")
                            .font(.subheadline)
                    } else {
                        ForEach(findings) { finding in
                            VStack(alignment: .leading, spacing: 3) {
                                Label(finding.title, systemImage: "exclamationmark.triangle")
                                    .font(.subheadline.weight(.semibold))
                                Text(finding.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .accessibilityIdentifier("compose.preflight.\(finding.id)")
                        }
                    }
                }
                Section {
                    Button("Customise composer dock", systemImage: "slider.horizontal.3") {
                        dismiss()
                        onCustomise()
                    }
                    .accessibilityIdentifier("compose.lens.customise")
                }
            }
            .navigationTitle("Who sees this")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("compose.lens.done")
                }
            }
        }
        .accessibilityIdentifier("compose.lens.sheet")
    }
}

struct ComposerDockCustomiseSheet: View {
    var scope: ComposerDockScope
    var tools: [ComposerDockToolDescriptor]
    var forgeTools: [ComposerDockToolDescriptor]

    @State private var store = ComposerDockStore.shared
    @Environment(\.dismiss) private var dismiss

    private var prefs: ComposerDockPrefs { store.prefs(for: scope) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ModulaSegmentedControl(
                        segments: ComposerLayoutVersion.allCases.map { .init(id: $0, title: $0.title) },
                        selection: Binding(
                            get: { prefs.version },
                            set: { version in store.update(scope) { $0.version = version } }
                        ),
                        accessibilityLabel: "Layout",
                        identifier: { "compose.dock.version.\($0.rawValue)" }
                    )
                    .accessibilityIdentifier("compose.dock.version")
                    Text(prefs.version.detail + " Saved on this device for this identity's \(scope.context.title.lowercased()) composer only. v1 stays available; security fixes apply to both.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Tools") {
                    ForEach(tools) { tool in toolRow(tool) }
                }
                Section("Forge tools") {
                    if forgeTools.isEmpty {
                        Text("No Forge composer tools are installed for this identity. Verified, installed module panels appear here and in the dock — nothing is listed before it exists.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("compose.dock.forge.empty")
                    } else {
                        ForEach(forgeTools) { tool in toolRow(tool) }
                    }
                }
            }
            .navigationTitle("Composer dock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("compose.dock.done")
                }
            }
        }
        .accessibilityIdentifier("compose.dock.sheet")
    }

    @ViewBuilder
    private func toolRow(_ tool: ComposerDockToolDescriptor) -> some View {
        let isFavourite = prefs.favourites.contains(tool.id)
        let isHidden = prefs.hidden.contains(tool.id)
        HStack {
            Label(tool.title, systemImage: tool.symbol)
            Spacer()
            Button {
                store.update(scope) { $0.toggleFavourite(tool.id) }
            } label: {
                Image(systemName: isFavourite ? "star.fill" : "star")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavourite ? "Remove \(tool.title) from favourites" : "Make \(tool.title) a favourite")
            .accessibilityIdentifier("compose.dock.favourite.\(tool.id)")
            Button(isHidden ? "Show" : "Hide") {
                store.update(scope) { $0.setHidden(tool.id, !isHidden) }
            }
            .font(.subheadline)
            .accessibilityIdentifier("compose.dock.hide.\(tool.id)")
        }
        .opacity(isHidden ? 0.55 : 1)
        .disabled(prefs.version == .v1)
    }
}
