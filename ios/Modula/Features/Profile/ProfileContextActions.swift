import Foundation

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

    static func moreMenu(
        isOwn: Bool,
        capabilities: Capabilities = Capabilities()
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
                items.append(.init(id: "modula-code", title: "My Modula Code", systemImage: "qrcode"))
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
        if capabilities.canMute {
            items.append(.init(id: "mute", title: "Mute", systemImage: "speaker.slash"))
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
        capabilities: Capabilities = Capabilities()
    ) -> [ModulaContextAction] {
        switch relationship {
        case .primary:
            return moreMenu(isOwn: true, capabilities: capabilities)
        case .other:
            return moreMenu(isOwn: false, capabilities: capabilities)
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
                items.append(.init(id: "modula-code", title: "Modula Code", systemImage: "qrcode"))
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
