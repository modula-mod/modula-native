import Foundation

/// Canonical ranks for context-menu items so every menu is ordered the same way:
/// primary (Edit / View / Open), follow, share/copy, organize, secondary, then destructive last.
enum ModulaContextMenuRank: Int, Comparable, Sendable {
    case primary = 0
    case follow = 1
    case share = 2
    case organize = 3
    case secondary = 4
    case more = 5
    case destructive = 100

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum ModulaContextMenuOrder {
    /// Lowercased identity used to drop duplicate items (same id, or same title).
    static func dedupeKey(for action: ModulaContextAction) -> String {
        "id:\(action.id.lowercased())"
    }

    static func titleKey(for action: ModulaContextAction) -> String {
        "t:\(action.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    static func rank(for action: ModulaContextAction) -> ModulaContextMenuRank {
        if action.role == .destructive { return .destructive }
        switch action.id.lowercased() {
        case "edit", "view", "open", "view-profile": return .primary
        case "follow", "unfollow": return .follow
        case "share", "copy", "copy-link", "copy-handle": return .share
        case "saved", "drafts", "pin", "unpin", "folder": return .organize
        case "more": return .more
        case "mute", "settings", "preview-visitor", "modula-code": return .secondary
        default: break
        }
        let title = action.title.lowercased()
        if title.hasPrefix("edit") || title.hasPrefix("view") || title.hasPrefix("open") { return .primary }
        if title.contains("follow") { return .follow }
        if title.contains("share") || title.hasPrefix("copy") { return .share }
        if title.contains("save") || title.contains("draft") || title.contains("pin") { return .organize }
        if title.contains("delete") || title.contains("block") || title.contains("report")
            || title.contains("remove") || title.contains("log out") {
            return .destructive
        }
        if title.contains("more") { return .more }
        return .secondary
    }

    /// Drops duplicates (by id, then by title) and sorts by rank, keeping the original
    /// order when two items share a rank. Recurses into children.
    static func normalized(_ actions: [ModulaContextAction]) -> [ModulaContextAction] {
        var seen = Set<String>()
        var kept: [ModulaContextAction] = []
        for action in actions {
            let idKey = dedupeKey(for: action)
            let tKey = titleKey(for: action)
            if seen.contains(idKey) || seen.contains(tKey) { continue }
            seen.insert(idKey)
            seen.insert(tKey)
            let children = normalized(action.children)
            if children == action.children {
                kept.append(action)
            } else {
                kept.append(
                    ModulaContextAction(
                        id: action.id,
                        title: action.title,
                        systemImage: action.systemImage,
                        role: action.role,
                        accessibilityLabel: action.accessibilityLabel,
                        children: children
                    )
                )
            }
        }
        return kept.enumerated()
            .sorted { lhs, rhs in
                let l = rank(for: lhs.element)
                let r = rank(for: rhs.element)
                if l != r { return l < r }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    static func normalized(groups: [ModulaContextActionGroup]) -> [ModulaContextActionGroup] {
        groups.map { group in
            ModulaContextActionGroup(id: group.id, title: group.title, actions: normalized(group.actions))
        }
    }
}
