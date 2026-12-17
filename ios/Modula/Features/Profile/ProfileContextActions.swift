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

    /// The own-identity dashboard door names what it opens, never
    /// Money: the dashboard's money sections follow MoneyGate, so a
    /// normal user (minor included) must see no row, hint or teaser
    /// naming monetisation, subscriptions, tips or gifts until
    /// payments are real. Shared by the menu item and its subtitle
    /// so a test can pin both.
    static let dashboardMenuTitle = "Creator dashboard"
    static let dashboardMenuSubtitle = "Insights and creator tools"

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
            items.append(.init(id: "profiles", title: "Arrangements", systemImage: "square.grid.2x2"))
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
                items.append(.init(id: "dashboard", title: dashboardMenuTitle, systemImage: "heart.circle"))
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

// MARK: - The identity dropdown (Andrei, 2026-12-17: it needs to
// be a dropdown, not a panel -- and glass)
//
// The compact menu that replaced the settings slab still read as a
// panel on his phone: an identity header with a close button, a
// dimmed page behind it, and the chrome-panel stack (regular
// material, a canvas wash, then glass on top) compositing to an
// opaque white card -- the exact slab-under-glass the shared kit
// warns about for Spaces. This is a dropdown now, and only a
// dropdown: no header (the identity is the page under it), no
// close button, no dim, menu-wide, its trailing edge aligned to
// the measured ellipsis button it drops from, and one surface --
// the shared kit's regular Liquid Glass alone on iOS 26
// (`glassEffect`, never clear under real text), system material
// before that, opaque under Reduce Transparency. Plain 44 pt rows
// with bare symbols, a hairline where one group ends and the next
// begins, no cards, tiles or icon discs. A subtitle is drawn only
// where the row would otherwise be a guess (Mute's real state);
// counts sit quietly at the trailing edge. The shelves keep one
// Explore row that steps inside the same dropdown; it scrolls
// only when the room under its anchor genuinely runs out, sized
// to its measured content, never to a cap it then has to fill.
// Block explains exactly what the server does; Report offers only
// the six categories the server accepts, with the optional detail
// it stores. Nothing here invents a capability: the caller builds
// the action list from facts it holds, and a row that cannot act
// is never drawn.

enum IdentityMenuMode: Equatable, Sendable {
    case menu, explore, block, report
}

/// Dropdown geometry, pure so the panel cannot come back
/// unnoticed. Menu-wide, never screen-wide; on a small screen it
/// keeps its margins instead of clipping, and at accessibility
/// text sizes it takes the usable width and scrolls. The list is
/// exactly as tall as its measured rows, bounded by the room
/// actually left under its anchor -- a flexible scroll view
/// inside a maxHeight claimed the whole cap whatever the rows
/// needed, which is how six rows once became a 620 pt card.
enum IdentityMenuDropdownLayout {
    static let preferredWidth: CGFloat = 284
    /// Kept on every side whatever the screen: the margin a small
    /// screen shrinks the dropdown to preserve, and the closest
    /// its trailing edge may come to the edge it drops along.
    static let screenMargin: CGFloat = 12
    static let rowHeight: CGFloat = 44
    /// The air between the ellipsis button and the dropdown
    /// dropping from it -- attached, not overlapping the capsule.
    static let anchorGap: CGFloat = 8
    static let cornerRadius: CGFloat = 22

    static func width(availableWidth: CGFloat, accessibilitySize: Bool) -> CGFloat {
        let usable = max(availableWidth - screenMargin * 2, 0)
        return accessibilitySize ? usable : min(preferredWidth, usable)
    }

    /// Where the dropdown stands in its container, and how much
    /// height it may claim there.
    struct Placement: Equatable, Sendable {
        var leading: CGFloat
        var top: CGFloat
        var availableHeight: CGFloat
    }

    /// Anchored to the real ellipsis button, not to the corner of
    /// the screen: the dropdown's trailing edge lines up with the
    /// button's, its top sits one gap under the button, and its
    /// height is bounded by the room below that point, so a long
    /// menu scrolls inside the dropdown instead of running off
    /// the bottom. `anchor` is the button's measured frame in
    /// global coordinates; `containerOrigin` is the overlay's, so
    /// the same answer holds in a tab, pushed, and inside the
    /// identity panel, whose overlay does not start at the
    /// window's corner. An anchor that has not measured yet falls
    /// back to the trailing margin -- never to a guessed button.
    static func placement(containerSize: CGSize, containerOrigin: CGPoint,
                          anchor: CGRect, menuWidth: CGFloat) -> Placement {
        let furthestLeading = max(containerSize.width - screenMargin - menuWidth,
                                  screenMargin)
        guard anchor.width > 0, anchor.height > 0 else {
            return Placement(leading: furthestLeading, top: screenMargin,
                             availableHeight: max(containerSize.height - screenMargin * 2, 0))
        }
        let leading = min(max(anchor.maxX - containerOrigin.x - menuWidth,
                              screenMargin),
                          furthestLeading)
        let top = min(max(anchor.maxY - containerOrigin.y + anchorGap, screenMargin),
                      max(containerSize.height - screenMargin, screenMargin))
        return Placement(leading: leading, top: top,
                         availableHeight: max(containerSize.height - top - screenMargin, 0))
    }

    static func listHeight(measured: CGFloat, estimated: CGFloat, cap: CGFloat) -> CGFloat {
        min(max(measured > 0 ? measured : estimated, 0), max(cap, 0))
    }

    /// Before the first measurement, the rows' own minimums --
    /// never zero (a menu that flashes empty) and never the cap.
    static func estimatedListHeight(rowCount: Int, separatorCount: Int) -> CGFloat {
        CGFloat(max(rowCount, 0)) * rowHeight
            + CGFloat(max(separatorCount, 0)) * 11
            + 8
    }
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

struct IdentityMenuDropdown: View {
    let profile: ModulaProfile
    let layout: ProfileMoreMenuLayout
    /// The overlay's width and the room left under the anchor, so
    /// the dropdown fits the screen it is on instead of assuming one.
    let availableSize: CGSize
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
    @State private var contentHeight: CGFloat = 0
    @ModulaLivePalette private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(profile: ModulaProfile,
         layout: ProfileMoreMenuLayout,
         availableSize: CGSize,
         initialMode: IdentityMenuMode = .menu,
         subtitle: @escaping (ModulaContextAction) -> String?,
         onAction: @escaping (ModulaContextAction) -> Void,
         onBlock: @escaping () async -> Bool,
         onReport: @escaping (String, String?) async -> Bool,
         onClose: @escaping () -> Void) {
        self.profile = profile
        self.layout = layout
        self.availableSize = availableSize
        self.subtitle = subtitle
        self.onAction = onAction
        self.onBlock = onBlock
        self.onReport = onReport
        self.onClose = onClose
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        // Content-fitted, then bounded: the rows measure themselves
        // and the scroll view is exactly that tall, up to the room
        // under the anchor. No indicator riding the glass edge;
        // bouncing only where there is genuinely more than fits.
        ScrollView(showsIndicators: false) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    contentHeight = height
                }
        }
        .frame(height: IdentityMenuDropdownLayout.listHeight(
            measured: contentHeight,
            estimated: estimatedContentHeight,
            cap: availableSize.height))
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: IdentityMenuDropdownLayout.width(
            availableWidth: availableSize.width,
            accessibilitySize: typeSize.isAccessibilitySize))
        .clipShape(RoundedRectangle(cornerRadius: IdentityMenuDropdownLayout.cornerRadius,
                                    style: .continuous))
        // One surface: regular Liquid Glass alone, never clear
        // under real text and never a material-and-canvas slab
        // under the glass, which is what read as an opaque panel.
        // The shared kit answers material before iOS 26 and opaque
        // under Reduce Transparency, at identical geometry.
        .modulaGlass(in: RoundedRectangle(cornerRadius: IdentityMenuDropdownLayout.cornerRadius,
                                          style: .continuous),
                     interactive: false, specular: true, neverClear: true)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 8)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: mode)
        .onChange(of: mode) { _, _ in contentHeight = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.identityMenu")
        .accessibilityAction(.escape) { onClose() }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .menu: menu
        case .explore: explore
        case .block: blockFlow.padding(.horizontal, 16).padding(.vertical, 6)
        case .report: reportFlow.padding(.horizontal, 16).padding(.vertical, 6)
        }
    }

    /// Row minimums for the mode on screen, until the real rows
    /// have measured themselves.
    private var estimatedContentHeight: CGFloat {
        switch mode {
        case .menu:
            let rows = layout.groups.flatMap { $0 }.count
                + (layout.explore.isEmpty ? 0 : 1)
                + layout.safety.count
            let separators = max(layout.groups.count - 1, 0)
                + (layout.safety.isEmpty ? 0 : 1)
            return IdentityMenuDropdownLayout.estimatedListHeight(
                rowCount: rows, separatorCount: separators)
        case .explore:
            return IdentityMenuDropdownLayout.estimatedListHeight(
                rowCount: layout.explore.count + 1, separatorCount: 1)
        case .block:
            return 300
        case .report:
            return 640
        }
    }

    // MARK: - Menu

    private var menu: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(layout.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { groupSeparator }
                ForEach(group) { action in row(action) }
            }
            if !layout.explore.isEmpty {
                // The submenu door closes the ordinary groups, the
                // way a menu carries it -- not a section of its own.
                exploreRow
            }
            if !layout.safety.isEmpty {
                if !layout.groups.isEmpty || !layout.explore.isEmpty { groupSeparator }
                ForEach(layout.safety) { action in row(action) }
            }
        }
        .padding(.vertical, 4)
    }

    /// The shelves, one step inside the same dropdown: they already
    /// stand in the identity's own shelf bar, so the menu names
    /// the door instead of repeating every shelf down its length.
    private var exploreRow: some View {
        Button {
            HapticEngine.shared.play(.selection)
            mode = .explore
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack")
                    .font(.body)
                    .frame(width: 24)
                Text("Explore")
                    .font(.body)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: IdentityMenuDropdownLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
        .accessibilityLabel("Explore")
        .accessibilityHint(layout.explore.map(\.title).joined(separator: ", "))
        .accessibilityIdentifier("profile.identityMenu.explore")
    }

    private var explore: some View {
        VStack(alignment: .leading, spacing: 0) {
            backRow
            groupSeparator
            ForEach(layout.explore) { action in row(action) }
        }
        .padding(.vertical, 6)
    }

    private var backRow: some View {
        Button {
            HapticEngine.shared.play(.selection)
            mode = .menu
            reason = nil
            failure = nil
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
                    .frame(width: 24)
                Text("All options")
                    .font(.body.weight(.medium))
                Spacer(minLength: 8)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: IdentityMenuDropdownLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
        .disabled(busy)
        .accessibilityIdentifier("profile.identityMenu.back")
    }

    /// One hairline where a group ends, with air around it -- the
    /// whole of the section design. No cards, no captions.
    private var groupSeparator: some View {
        Divider()
            .padding(.vertical, 5)
    }

    /// A subtitle is drawn only where the row would otherwise be a
    /// guess: Mute's real state (muted, loading, failed, or what
    /// muting does). Every other row's explanation stays its
    /// VoiceOver hint, where it helps without doubling the menu.
    private func visibleDetail(_ action: ModulaContextAction) -> String? {
        guard action.id == "mute" || action.id == "mute-retry" else { return nil }
        return subtitle(action)
    }

    /// Real counts and the handle itself, at the trailing edge.
    private func trailingValue(_ action: ModulaContextAction) -> String? {
        guard ["shelf-posts", "shelf-followers", "shelf-following", "copy-handle"]
            .contains(action.id) else { return nil }
        return subtitle(action)
    }

    private func row(_ action: ModulaContextAction) -> some View {
        let destructive = action.role == .destructive
        return Button {
            select(action)
        } label: {
            HStack(spacing: 12) {
                if action.role == .loading {
                    ProgressView().controlSize(.small)
                        .frame(width: 24)
                } else {
                    Image(systemName: action.systemImage ?? "ellipsis")
                        .font(.body)
                        .frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(ProfileMoreMenuLayout.shortTitle(action))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = visibleDetail(action), !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if let value = trailingValue(action), !value.isEmpty {
                    Text(value)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if action.id == "block" || action.id == "report" {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(minHeight: IdentityMenuDropdownLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 1, haptic: nil))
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

    // MARK: - Block and Report, in the same dropdown

    private func flowTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                mode = .menu
                reason = nil
                failure = nil
            } label: {
                Label("All options", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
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
        .padding(.bottom, 8)
    }

    private var blockFlow: some View {
        VStack(alignment: .leading, spacing: 0) {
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
    }

    private var reportFlow: some View {
        VStack(alignment: .leading, spacing: 0) {
            flowTitle(
                "Report @\(profile.handle)",
                "Choose what happened. A reviewer sees the identity, the reason and anything you add — reporting does not mute or block them for you.")
            ForEach(IdentityReportReason.all) { item in
                Button {
                    reason = item
                    failure = nil
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.symbol)
                            .font(.body)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.body)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: reason == item ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(reason == item ? palette.accent : Color.secondary.opacity(0.5))
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                    .background(reason == item ? palette.accent.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel("\(item.title). \(item.detail)")
                .accessibilityAddTraits(reason == item ? [.isSelected] : [])
            }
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
}
