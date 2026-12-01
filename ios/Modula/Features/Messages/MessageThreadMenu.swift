import Foundation
import SwiftUI

/// Builds the long-press menu for a chat bubble: essentials first, overflow in a "More"
/// submenu, and no duplicated actions (Translate used to appear twice because two
/// builders both added it).
enum MessageThreadMenu {
    /// Visible rows in the focus card, including a single "More" row when overflow exists.
    struct Result: Equatable, Sendable {
        var primary: [ModulaContextAction]
        var more: [ModulaContextAction]

        var menuItems: [ModulaContextAction] {
            guard !more.isEmpty else { return primary }
            return primary + [moreAction]
        }

        var moreAction: ModulaContextAction {
            ModulaContextAction(id: Self.moreID, title: "More", systemImage: "ellipsis", children: more)
        }

        /// Rows the focus overlay should reserve height for (More counts as one).
        var layoutCount: Int { menuItems.count }

        static let moreID = "more"
    }

    /// Primary row, in order. React lives on the bar above the bubble, not in this list.
    static let primaryOrder = ["reply", "retry", "copy", "forward", "pinMessage", "star", "delete", "report"]

    /// "More" submenu, in order. Anything else that isn't primary or excluded lands after these.
    static let moreOrder = ["selectText", "translate", "speak", "remind", "shareMessage", "edit", "editHistory", "transcript", "replayEffect"]

    /// Dropped from the visual menu (the reaction bar already offers these).
    static let excluded = Set(["react"])

    static func organize(_ raw: [ModulaContextAction]) -> Result {
        let unique = dedupe(raw)
        var byID: [String: ModulaContextAction] = [:]
        byID.reserveCapacity(unique.count)
        for item in unique { byID[item.id] = item }

        var primary: [ModulaContextAction] = []
        primary.reserveCapacity(primaryOrder.count)
        for id in primaryOrder {
            if let item = byID.removeValue(forKey: id) { primary.append(item) }
        }

        var more: [ModulaContextAction] = []
        more.reserveCapacity(moreOrder.count + byID.count)
        for id in moreOrder {
            if let item = byID.removeValue(forKey: id) { more.append(item) }
        }
        // Anything unexpected (future actions) goes in More, never on the first screen.
        for item in unique where byID[item.id] != nil {
            if excluded.contains(item.id) || item.id.hasPrefix("react:") { continue }
            more.append(item)
            byID.removeValue(forKey: item.id)
        }
        return Result(primary: primary, more: more)
    }

    /// First occurrence of each `id` wins. Also drops the "react" parent (and its children),
    /// which belong on the reaction bar.
    static func dedupe(_ items: [ModulaContextAction]) -> [ModulaContextAction] {
        var seen = Set<String>()
        var result: [ModulaContextAction] = []
        result.reserveCapacity(items.count)
        for item in items {
            if excluded.contains(item.id) || item.id.hasPrefix("react:") { continue }
            if seen.contains(item.id) { continue }
            seen.insert(item.id)
            result.append(item)
        }
        return result
    }

    /// Reply is first whenever the server (or local composer) allows it.
    static func replyIsFirst(_ items: [ModulaContextAction]) -> Bool {
        items.first?.id == "reply" || !items.contains(where: { $0.id == "reply" })
    }
}
