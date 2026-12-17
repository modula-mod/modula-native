import Foundation
import SwiftUI

/// Who the signed-in person is to the identity on screen (Andrei,
/// 2026-12-14: his acting company identity offered Follow, Message,
/// Mute, Block and Report, as if it were a stranger).
///
/// This is deliberately not one "own" flag. The primary identity alone
/// carries the account's private surfaces -- Saved, Drafts, the
/// creator dashboard, Edit Identity (which reads and writes the `.me`
/// session) -- so calling an acting or owned identity "own" would
/// leak the main account into it and offer an editor for the wrong
/// identity. Acting, owned and role-held identities are managed
/// identities: never stranger actions, never the primary's private
/// ones, whatever the identity's kind.
enum ProfileViewerRelationship: Equatable, Sendable {
    case primary
    case acting
    case owned
    /// A page the account holds an Admin/Editor role on, not owned.
    case pageRole
    case other

    /// Follow, Message, Mute, Block, Report, Subscribe and Tip belong
    /// to someone else's identity only.
    var showsStrangerActions: Bool { self == .other }
    /// The identity is the person's to manage, in some standing.
    var isManaged: Bool { self != .other }
    /// Posting from this page would post as this identity.
    var isCurrentVoice: Bool { self == .primary || self == .acting }

    /// Resolved from facts the client actually holds: the acting
    /// context, `GET /v1/me/identities` (secondaries only) and
    /// `GET /v1/me/pages`. Actor ids first, handles (case-insensitive)
    /// where a DTO carried no actor id. Nothing is guessed from kind.
    static func resolve(
        isPrimary: Bool,
        actorID: String?,
        handle: String,
        actingActorID: String?,
        actingHandle: String?,
        owned: [(actorID: String, handle: String)],
        pages: [(actorID: String, handle: String)]
    ) -> ProfileViewerRelationship {
        if isPrimary { return .primary }
        func matches(_ candidateID: String?, _ candidateHandle: String?) -> Bool {
            if let actorID, !actorID.isEmpty, let candidateID, !candidateID.isEmpty {
                return actorID == candidateID
            }
            guard !handle.isEmpty, let candidateHandle, !candidateHandle.isEmpty else { return false }
            return handle.caseInsensitiveCompare(candidateHandle) == .orderedSame
        }
        if actingActorID != nil, matches(actingActorID, actingHandle) { return .acting }
        if owned.contains(where: { matches($0.actorID, $0.handle) }) { return .owned }
        if pages.contains(where: { matches($0.actorID, $0.handle) }) { return .pageRole }
        return .other
    }
}

/// The viewer's mute fact for one identity. The profile DTO carries no
/// mute flag, so this is read from the server's own mutes list
/// (`GET /v1/accounts/me/mutes`) and never guessed: a list that could
/// not load is `failed`, and an identity absent from a truncated list
/// (production stops at 500; server #543 adds paging, still held) is
/// `unconfirmed`, not unmuted. Muting is idempotent on the server, so
/// an unconfirmed identity may still be muted -- after which its state
/// is known and Unmute is real.
enum IdentityMuteState: Equatable, Sendable {
    case loading
    case failed
    case unmuted
    case muted
    case unconfirmed

    var isMuted: Bool { self == .muted }
    /// What a tap should ask the server for, or nil when the honest
    /// next step is loading the state again.
    var requestedMuted: Bool? {
        switch self {
        case .muted: false
        case .unmuted, .unconfirmed: true
        case .loading, .failed: nil
        }
    }
}

/// One read of the server mutes list.
struct IdentityMuteList: Equatable, Sendable {
    var profileIDs: Set<String>
    var truncated: Bool

    static let productionLimit = 500

    enum DecodeError: Error, Equatable {
        case malformed
    }

    /// Strict, because a guessed empty list reads as "unmuted": the
    /// items array must be there, every row must carry a real
    /// profileId, and hasMore, when sent, must be a bool. Anything
    /// else throws, so the store lands in its failed state and the
    /// menu offers the retry row instead of a fabricated fact.
    static func decode(_ value: JSONValue) throws -> IdentityMuteList {
        guard let rows = value["items"]?.array else { throw DecodeError.malformed }
        var ids: Set<String> = []
        for row in rows {
            guard let id = row["profileId"]?.string,
                  !id.isEmpty,
                  id.trimmingCharacters(in: .whitespacesAndNewlines) == id
            else { throw DecodeError.malformed }
            ids.insert(id)
        }
        if let hasMore = value["hasMore"], hasMore.bool == nil {
            throw DecodeError.malformed
        }
        // #543's additive hasMore when it lands; until then a full
        // production page is the only truncation signal there is.
        return IdentityMuteList(
            profileIDs: ids,
            truncated: value["hasMore"]?.bool ?? (rows.count >= productionLimit))
    }

    func state(profileID: String) -> IdentityMuteState {
        if profileIDs.contains(profileID) { return .muted }
        return truncated ? .unconfirmed : .unmuted
    }
}

/// Ownership- and capability-aware Profile menus. Only Greenfield-backed actions appear.
enum ProfileContextActions {
    struct Capabilities: Sendable, Equatable {
        var canMute = true
        var canBlock = true
        var canReport = true
        var canEdit = true
        var canShare = true
        var canCopyLink = true
        var canShowModulaCode = true
        var canPreviewAsVisitor = true
        var canOpenSettings = true
        var canChangeMedia = true
        var canRemoveMedia = true
        var canRepositionCover = true
        var canShowAbout = true
    }

    static let production = Capabilities()

    /// Message belongs to a personal stranger alone. Messaging a
    /// secondary actor (team, organisation, page, unknown) is
    /// unproven in production -- IdentitySurfaceActions deliberately
    /// carries no message for exactly that reason -- so the panel
    /// must not offer a door the kind surfaces withhold. Follow is
    /// unaffected: it is proven for secondaries.
    static func identityMessageTitle(
        relationship: ProfileViewerRelationship,
        presentation: IdentityPresentation,
        availableTitle: String?
    ) -> String? {
        guard relationship.showsStrangerActions, presentation.isPersonal else { return nil }
        return availableTitle
    }

    /// Facts the identity screen actually holds, so the panel offers
    /// only doors that open: a shelf only where the shelf set can open
    /// it, Message only where a send capability exists, media only
    /// where there is media. Defaults are the established bare menu.
    struct IdentityOptions: Sendable, Equatable {
        var muteState: IdentityMuteState = .unmuted
        var muteBusy = false
        var isFollowing = false
        var canFollow = false
        var messageTitle: String?
        var shelves: [String] = []
        var hasPhoto = false
        var hasCover = false
        var canCopyHandle = false
        var canShowCode = false
        var canShowInsights = false
        var canShowDashboard = false
    }

    private static func shelfItems(_ options: IdentityOptions) -> [ModulaContextAction] {
        let known: [(String, String, String)] = [
            ("posts", "Posts", "text.bubble"),
            ("media", "Media", "photo.on.rectangle"),
            ("modules", "Modules", "shippingbox"),
            ("followers", "Followers", "person.2"),
            ("following", "Following", "person.crop.circle.badge.checkmark"),
            ("connections", "Connections", "person.2.wave.2"),
            ("links", "Links", "link"),
        ]
        return known.filter { options.shelves.contains($0.0) }
            .map { .init(id: "shelf-" + $0.0, title: $0.1, systemImage: $0.2) }
    }

    private static func commonItems(_ options: IdentityOptions) -> [ModulaContextAction] {
        var items = shelfItems(options)
        if options.hasPhoto {
            items.append(.init(id: "view-photo", title: "View identity picture", systemImage: "person.crop.circle"))
        }
        if options.hasCover {
            items.append(.init(id: "view-cover", title: "View cover", systemImage: "photo"))
        }
        if options.canCopyHandle {
            items.append(.init(id: "copy-handle", title: "Copy handle", systemImage: "at"))
        }
        return items
    }

    private static func muteItem(_ options: IdentityOptions) -> ModulaContextAction {
        if options.muteBusy {
            return .init(id: "mute", title: options.muteState.isMuted ? "Muting…" : "Updating mute…",
                         systemImage: "speaker.slash", role: .loading)
        }
        switch options.muteState {
        case .muted:
            return .init(id: "mute", title: "Unmute", systemImage: "speaker.wave.2",
                         accessibilityLabel: "Unmute this identity")
        case .loading:
            return .init(id: "mute", title: "Mute", systemImage: "speaker.slash", role: .loading,
                         accessibilityLabel: "Loading mute state")
        case .failed:
            return .init(id: "mute-retry", title: "Load mute state again", systemImage: "arrow.clockwise")
        case .unmuted, .unconfirmed:
            return .init(id: "mute", title: "Mute", systemImage: "speaker.slash",
                         accessibilityLabel: "Mute this identity")
        }
    }

    static func moreMenu(
        isOwn: Bool,
        capabilities: Capabilities = Capabilities(),
        options: IdentityOptions = IdentityOptions()
    ) -> [ModulaContextAction] {
        if isOwn {
            var items: [ModulaContextAction] = []
            if capabilities.canShowAbout {
                items.append(.init(id: "about-identity", title: "About this identity", systemImage: "info.circle"))
            }
            if capabilities.canShare {
                items.append(.init(id: "share", title: "Share Identity", systemImage: "square.and.arrow.up"))
            }
            if capabilities.canCopyLink {
                items.append(.init(id: "copy-link", title: "Copy Identity Link", systemImage: "link"))
            }
            items.append(.init(id: "saved", title: "Saved", systemImage: "bookmark"))
            items.append(.init(id: "drafts", title: "Drafts", systemImage: "doc.text"))
            items.append(.init(id: "profiles", title: "Profiles", systemImage: "person.crop.rectangle.stack"))
            items.append(.init(id: "identities", title: "Identities", systemImage: "person.2.badge.gearshape"))
            if capabilities.canShowModulaCode {
                items.append(.init(id: "modula-code", title: "My modula Code", systemImage: "qrcode"))
            }
            if capabilities.canPreviewAsVisitor {
                items.append(.init(id: "preview-visitor", title: "Preview as Visitor", systemImage: "eye"))
            }
            if capabilities.canOpenSettings {
                items.append(.init(id: "settings", title: "Identity Settings", systemImage: "gearshape"))
            }
            if capabilities.canEdit {
                items.append(.init(id: "edit", title: "Edit Identity", systemImage: "pencil"))
            }
            if options.canShowInsights {
                items.append(.init(id: "insights", title: "Creator insights", systemImage: "chart.line.uptrend.xyaxis"))
            }
            if options.canShowDashboard {
                items.append(.init(id: "dashboard", title: "Monetisation", systemImage: "heart.circle"))
            }
            items += commonItems(options)
            return ModulaContextMenuOrder.normalized(items)
        }

        var items: [ModulaContextAction] = []
        if capabilities.canShowAbout {
            items.append(.init(id: "about-identity", title: "About this identity", systemImage: "info.circle"))
        }
        if capabilities.canShare {
            items.append(.init(id: "share", title: "Share Identity", systemImage: "square.and.arrow.up"))
        }
        if capabilities.canCopyLink {
            items.append(.init(id: "copy-link", title: "Copy Identity Link", systemImage: "link"))
        }
        if let messageTitle = options.messageTitle {
            items.append(.init(id: "message", title: messageTitle, systemImage: "bubble.left.and.bubble.right"))
        }
        if options.canFollow {
            items.append(.init(
                id: "follow-toggle",
                title: options.isFollowing ? "Unfollow" : "Follow",
                systemImage: options.isFollowing ? "person.badge.minus" : "person.badge.plus"))
        }
        if options.canShowCode, capabilities.canShowModulaCode {
            items.append(.init(id: "modula-code", title: "modula Code", systemImage: "qrcode"))
        }
        items += commonItems(options)
        if capabilities.canMute {
            items.append(muteItem(options))
        }
        if capabilities.canBlock {
            items.append(.init(
                id: "block",
                title: "Block",
                systemImage: "hand.raised",
                role: .destructive,
                accessibilityLabel: "Block identity"
            ))
        }
        if capabilities.canReport {
            items.append(.init(
                id: "report",
                title: "Report",
                systemImage: "exclamationmark.bubble",
                role: .destructive,
                accessibilityLabel: "Report identity"
            ))
        }
        return ModulaContextMenuOrder.normalized(items)
    }

    /// The identity menu for every standing. Primary and stranger keep
    /// their established menus; a managed non-primary identity gets
    /// only what is real for it -- share, its code, the identity
    /// detail that manages its page fields, team and ownership (owned
    /// identities), and acting as it or back as yourself. No Edit
    /// Identity: the editor is the primary's, and no native write path
    /// edits a secondary identity's own fields yet.
    static func moreMenu(
        relationship: ProfileViewerRelationship,
        canManageIdentity: Bool = false,
        canActAs: Bool = false,
        capabilities: Capabilities = Capabilities(),
        options: IdentityOptions = IdentityOptions()
    ) -> [ModulaContextAction] {
        switch relationship {
        case .primary:
            return moreMenu(isOwn: true, capabilities: capabilities, options: options)
        case .other:
            return moreMenu(isOwn: false, capabilities: capabilities, options: options)
        case .acting, .owned, .pageRole:
            var items: [ModulaContextAction] = []
            if capabilities.canShowAbout {
                items.append(.init(id: "about-identity", title: "About this identity", systemImage: "info.circle"))
            }
            if capabilities.canShare {
                items.append(.init(id: "share", title: "Share Identity", systemImage: "square.and.arrow.up"))
            }
            if capabilities.canCopyLink {
                items.append(.init(id: "copy-link", title: "Copy Identity Link", systemImage: "link"))
            }
            if capabilities.canShowModulaCode {
                items.append(.init(id: "modula-code", title: "modula Code", systemImage: "qrcode"))
            }
            if canManageIdentity {
                items.append(.init(id: "manage-identity", title: "Manage Identity",
                                   systemImage: "person.2.badge.gearshape"))
            }
            if relationship == .acting {
                items.append(.init(id: "act-as-yourself", title: "Act as Yourself",
                                   systemImage: "person.crop.circle"))
            } else if canActAs {
                items.append(.init(id: "act-as", title: "Act as This Identity",
                                   systemImage: "person.crop.circle.badge.checkmark"))
            }
            items += commonItems(options)
            return ModulaContextMenuOrder.normalized(items)
        }
    }

    static func avatarMenu(
        isOwn: Bool,
        hasPhoto: Bool,
        capabilities: Capabilities = Capabilities()
    ) -> [ModulaContextAction] {
        var items: [ModulaContextAction] = []
        if hasPhoto {
            items.append(.init(id: "view-photo", title: "View Photo", systemImage: "photo"))
        }
        if isOwn {
            if capabilities.canChangeMedia {
                items.append(.init(id: "change-photo", title: hasPhoto ? "Change Photo" : "Add Photo", systemImage: "camera"))
            }
            if capabilities.canRepositionCover, hasPhoto {
                items.append(.init(id: "edit-photo", title: "Edit Photo", systemImage: "crop"))
            }
            if capabilities.canRemoveMedia, hasPhoto {
                items.append(.init(id: "remove-photo", title: "Remove Photo", systemImage: "trash", role: .destructive))
            }
        } else {
            items.append(.init(id: "share", title: "Share Identity", systemImage: "square.and.arrow.up"))
            items.append(.init(id: "copy-link", title: "Copy Identity Link", systemImage: "link"))
        }
        return ModulaContextMenuOrder.normalized(items)
    }

    static func coverMenu(
        isOwn: Bool,
        hasCover: Bool,
        capabilities: Capabilities = Capabilities()
    ) -> [ModulaContextAction] {
        var items: [ModulaContextAction] = []
        if hasCover {
            items.append(.init(id: "view-cover", title: "View Cover", systemImage: "photo"))
        }
        if isOwn {
            if capabilities.canChangeMedia {
                items.append(.init(id: "change-cover", title: hasCover ? "Change Cover" : "Add Cover", systemImage: "camera"))
            }
            if capabilities.canRepositionCover, hasCover {
                items.append(.init(id: "reposition-cover", title: "Reposition Cover", systemImage: "arrow.up.and.down.and.arrow.left.and.right"))
            }
            if capabilities.canRemoveMedia, hasCover {
                items.append(.init(id: "remove-cover", title: "Remove Cover", systemImage: "trash", role: .destructive))
            }
        } else {
            items.append(.init(id: "share", title: "Share Identity", systemImage: "square.and.arrow.up"))
        }
        return ModulaContextMenuOrder.normalized(items)
    }

    static func postMenu(isOwn: Bool, saved: Bool = false) -> [ModulaContextAction] {
        PostContextActions.menu(isOwn: isOwn, saved: saved, capabilities: .production)
    }
}

// MARK: - The identity panel (Andrei, 2026-12-16: "the dropdown must
// better / add much more options / Make them better")
//
// One liquid panel in modula's own chrome material, anchored under the
// ellipsis it grows from -- not the stock menu, and not the stock
// popovers Block and Report used to borrow. The identity itself leads
// (its mark, name, handle, kind and the viewer's real standing), quick
// doors sit in one row, and every other row says what it does before it
// is tapped. Destructive rows keep their own room at the end. Block
// explains exactly what the server does; Report offers only the six
// categories the server accepts, with the optional detail it stores.
// Nothing here invents a capability: the caller builds the action list
// from facts it holds, and a row that cannot act is never drawn.

enum IdentityMenuMode: Equatable, Sendable {
    case menu, block, report
}

/// The report categories production accepts
/// (`REPORT_CATEGORIES` in the moderation repository), in person words.
struct IdentityReportReason: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var detail: String
    var symbol: String

    static let all: [IdentityReportReason] = [
        .init(id: "spam", title: "Spam", detail: "Unwanted, repeated or misleading posts", symbol: "tray.full"),
        .init(id: "harassment", title: "Harassment", detail: "Targeted abuse, threats or intimidation", symbol: "exclamationmark.bubble"),
        .init(id: "impersonation", title: "Impersonation", detail: "Pretending to be another person or organisation", symbol: "person.crop.circle.badge.questionmark"),
        .init(id: "privacy", title: "Privacy", detail: "Private information shared without consent", symbol: "lock.shield"),
        .init(id: "illegal-content", title: "Illegal content", detail: "Content that may break the law", symbol: "scalemass"),
        .init(id: "other", title: "Something else", detail: "Tell the reviewers what happened", symbol: "ellipsis.bubble"),
    ]
}

struct IdentityMenuPanel: View {
    let profile: ModulaProfile
    let presentation: IdentityPresentation
    /// "Team · Following · Muted", from real state only.
    let standingLine: String
    let layout: ProfileMoreMenuLayout
    let subtitle: (ModulaContextAction) -> String?
    let onAction: (ModulaContextAction) -> Void
    let onBlock: () async -> Bool
    let onReport: (String, String?) async -> Bool
    let onClose: () -> Void

    @State private var mode: IdentityMenuMode
    @State private var reason: IdentityReportReason?
    @State private var details = ""
    @State private var busy = false
    @State private var failure: String?
    @ModulaLivePalette private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(profile: ModulaProfile,
         presentation: IdentityPresentation,
         standingLine: String,
         layout: ProfileMoreMenuLayout,
         initialMode: IdentityMenuMode = .menu,
         subtitle: @escaping (ModulaContextAction) -> String?,
         onAction: @escaping (ModulaContextAction) -> Void,
         onBlock: @escaping () async -> Bool,
         onReport: @escaping (String, String?) async -> Bool,
         onClose: @escaping () -> Void) {
        self.profile = profile
        self.presentation = presentation
        self.standingLine = standingLine
        self.layout = layout
        self.subtitle = subtitle
        self.onAction = onAction
        self.onBlock = onBlock
        self.onReport = onReport
        self.onClose = onClose
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                switch mode {
                case .menu: menu
                case .block: blockFlow
                case .report: reportFlow
                }
            }
            .padding(14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 360)
        .frame(maxHeight: 620)
        .modulaChromePanel(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: mode)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.identityMenu")
    }

    private var header: some View {
        HStack(spacing: 12) {
            if presentation.isPersonal {
                ProfileAvatarContent(profile: profile, size: 52)
            } else {
                IdentityMarkView(shape: presentation.markShape, name: profile.displayName,
                                 handle: profile.handle, imageURL: profile.avatarURL, size: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                    .font(.headline)
                    .lineLimit(2)
                Text("@\(profile.handle)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !standingLine.isEmpty {
                    Text(standingLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.07), in: Circle())
            .accessibilityLabel("Close identity options")
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var menu: some View {
        if !layout.row.isEmpty {
            HStack(spacing: 8) {
                ForEach(layout.row) { action in
                    quickButton(action)
                }
            }
            .padding(.bottom, 6)
        }
        ForEach(Array(layout.sections.enumerated()), id: \.offset) { index, section in
            if index < layout.sectionTitles.count, !layout.sectionTitles[index].isEmpty {
                Text(layout.sectionTitles[index])
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 2) {
                ForEach(section) { action in
                    row(action)
                }
            }
            .padding(4)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func quickButton(_ action: ModulaContextAction) -> some View {
        Button {
            select(action)
        } label: {
            VStack(spacing: 5) {
                if action.role == .loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: action.systemImage ?? "ellipsis")
                        .font(.body.weight(.semibold))
                }
                Text(ProfileMoreMenuLayout.shortTitle(action))
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 58)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .background(palette.accent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .disabled(!action.isInteractive)
        .accessibilityLabel(action.resolvedAccessibilityLabel)
        .accessibilityHint(subtitle(action) ?? "")
        .accessibilityIdentifier("profile.identityMenu.\(action.id)")
    }

    private func row(_ action: ModulaContextAction) -> some View {
        let destructive = action.role == .destructive
        return Button {
            select(action)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(destructive ? Color.red.opacity(0.12) : palette.accent.opacity(0.12))
                    if action.role == .loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: action.systemImage ?? "ellipsis")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(destructive ? Color.red : palette.accent)
                    }
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(action.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(destructive ? Color.red : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = subtitle(action), !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if action.id == "block" || action.id == "report" {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(minHeight: 52)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.985, haptic: nil))
        .disabled(!action.isInteractive)
        .accessibilityLabel(action.resolvedAccessibilityLabel)
        .accessibilityHint(subtitle(action) ?? "")
        .accessibilityIdentifier("profile.identityMenu.\(action.id)")
    }

    private func select(_ action: ModulaContextAction) {
        guard action.isInteractive, !busy else { return }
        failure = nil
        switch action.id {
        case "block":
            HapticEngine.shared.play(.selection)
            mode = .block
        case "report":
            HapticEngine.shared.play(.selection)
            mode = .report
        default:
            onAction(action)
        }
    }

    private func flowTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                mode = .menu
                reason = nil
                failure = nil
            } label: {
                Label("All options", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(busy)
            Text(title).font(.title3.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var blockFlow: some View {
        flowTitle(
            "Block @\(profile.handle)?",
            "Blocking removes the follow between you in both directions and cancels follow requests. Their posts leave your feeds, and this identity becomes unavailable to you. They are not told by this screen.")
        Button(role: .destructive) {
            Task {
                busy = true
                let done = await onBlock()
                busy = false
                if done { onClose() } else { failure = "That block did not go through. Nothing was changed — try again." }
            }
        } label: {
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(busy ? "Blocking…" : "Block this identity").fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(busy)
        .accessibilityIdentifier("profile.identityMenu.blockConfirm")
        Button("Keep this identity") { mode = .menu }
            .frame(maxWidth: .infinity, minHeight: 48)
            .disabled(busy)
    }

    @ViewBuilder
    private var reportFlow: some View {
        flowTitle(
            "Report @\(profile.handle)",
            "Choose what happened. A reviewer sees the identity, the reason and anything you add — reporting does not mute or block them for you.")
        VStack(spacing: 2) {
            ForEach(IdentityReportReason.all) { item in
                Button {
                    reason = item
                    failure = nil
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(palette.accent)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.body.weight(.medium))
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: reason == item ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(reason == item ? palette.accent : Color.secondary.opacity(0.5))
                    }
                    .padding(10)
                    .frame(minHeight: 54)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .background(reason == item ? palette.accent.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel("\(item.title). \(item.detail)")
                .accessibilityAddTraits(reason == item ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        TextField("Anything reviewers should know (optional)", text: $details, axis: .vertical)
            .lineLimit(2...5)
            .textFieldStyle(.roundedBorder)
            .padding(.top, 12)
            .disabled(busy)
            .accessibilityLabel("Report details, optional")
        Button {
            guard let reason else { return }
            Task {
                busy = true
                let clean = details.trimmingCharacters(in: .whitespacesAndNewlines)
                let done = await onReport(reason.id, clean.isEmpty ? nil : String(clean.prefix(2_000)))
                busy = false
                if done { onClose() } else { failure = "That report did not go through. Nothing was sent — try again." }
            }
        } label: {
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(busy ? "Sending…" : "Send report").fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .disabled(busy || reason == nil)
        .padding(.top, 12)
        .accessibilityIdentifier("profile.identityMenu.reportSubmit")
    }
}
