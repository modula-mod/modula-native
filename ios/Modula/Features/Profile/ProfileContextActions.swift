import Foundation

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
    }

    static let production = Capabilities()

    static func moreMenu(
        isOwn: Bool,
        capabilities: Capabilities = Capabilities()
    ) -> [ModulaContextAction] {
        if isOwn {
            var items: [ModulaContextAction] = []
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
