import Foundation
import SwiftUI

typealias InMailThreadID = String
typealias InMailMessageID = String
typealias InMailFolderID = String

// MARK: - Folders (server: migration 106, `inmail-folders.ts`)
//
// System folders: inbox, sent, drafts, spam, trash, archive. `all` is a view
// (everything except spam/trash), not a folder. Important is a boolean
// flag/view (`?important=`), not a folder. Categories apply to the inbox only;
// the server defaults an uncategorised inbox query to Primary (NULL reads as
// primary), so the client always sends a category with folder=inbox.
// All folder routes are gated by MODULA_MESSAGING_INMAIL_FOLDERS_ENABLED;
// when the flag is off the server answers 403 CAPABILITY_DISABLED and the UI
// degrades to the unfiltered inbox (see InMailStore.foldersDisabled).

enum InMailSystemFolder: String, CaseIterable, Hashable, Sendable {
    case inbox, sent, drafts, spam, trash, archive

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .sent: "Sent"
        case .drafts: "Drafts"
        case .spam: "Spam"
        case .trash: "Trash"
        case .archive: "Archive"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .sent: "paperplane"
        case .drafts: "doc.badge.plus"
        case .spam: "exclamationmark.octagon"
        case .trash: "trash"
        case .archive: "archivebox"
        }
    }
}

enum InMailCategory: String, CaseIterable, Hashable, Sendable {
    case primary, social, promotions, updates, forums

    var title: String { rawValue.capitalized }
}

enum InMailFolderFilter: Hashable, Sendable {
    case all
    case system(InMailSystemFolder)
    case custom(InMailFolderID)

    /// Value for `?folder=` — "all", a system name, or a custom-folder UUID.
    var queryValue: String {
        switch self {
        case .all: "all"
        case .system(let folder): folder.rawValue
        case .custom(let id): id
        }
    }

    /// Parses a `?folder=` value back: "all", a system name, or a custom UUID.
    init?(queryValue: String) {
        if queryValue == "all" { self = .all }
        else if let system = InMailSystemFolder(rawValue: queryValue) { self = .system(system) }
        else if !queryValue.isEmpty { self = .custom(queryValue) }
        else { return nil }
    }

    var isInbox: Bool {
        if case .system(.inbox) = self { return true }
        return false
    }

    func title(folders: [InMailFolder]) -> String {
        switch self {
        case .all: "All Mail"
        case .system(let folder): folder.title
        case .custom(let id): folders.first { $0.id == id }?.name ?? "Folder"
        }
    }
}

/// One list request: folder + (inbox only) category + important/unread flags.
/// `nil` as a whole means "no folder params" — the plain unfiltered list the
/// server serves while the folders flag is off.
struct InMailListFilter: Hashable, Sendable, Equatable {
    var folder: InMailFolderFilter = .system(.inbox)
    var category: InMailCategory? = .primary
    var importantOnly = false
    var unreadOnly = false

    /// Query items for `GET /v1/in-mail`. Category is only sent with
    /// folder=inbox (the server rejects it otherwise); the inbox always sends
    /// a category because an uncategorised inbox query silently means Primary.
    var queryItems: [(String, String)] {
        var items: [(String, String)] = [("folder", folder.queryValue)]
        if folder.isInbox, let category {
            items.append(("category", category.rawValue))
        }
        if importantOnly { items.append(("important", "true")) }
        if unreadOnly { items.append(("unread", "true")) }
        return items
    }
}

/// A folder's parent change. The server treats a missing `parentId` key as
/// "unchanged" and an explicit null as "top level", so the three states must
/// stay distinct — a plain optional cannot express "clear the parent".
enum InMailFolderParentChange: Hashable, Sendable {
    case unchanged
    case topLevel
    case folder(InMailFolderID)
}

struct InMailFolderCounts: Hashable, Sendable, Equatable {
    var total = 0
    var unread = 0
}

struct InMailFolder: Identifiable, Hashable, Sendable {
    let id: InMailFolderID
    let name: String
    let parentId: InMailFolderID?
    let colour: String?
    let counts: InMailFolderCounts
    let createdAt: Date
    let updatedAt: Date

    /// `#RRGGBB` colour as a SwiftUI colour, nil when unset or malformed.
    var colourValue: Color? {
        guard let colour else { return nil }
        return Color(inMailHex: colour)
    }

    /// Nesting depth (root = 0), derived from the parent chain in `folders`.
    /// A cycle reads as deep rather than looping forever.
    func depth(in folders: [InMailFolder]) -> Int {
        var depth = 0
        var current = parentId
        var seen = Set<InMailFolderID>([id])
        while let parent = current, !seen.contains(parent), depth < 5 {
            seen.insert(parent)
            depth += 1
            current = folders.first { $0.id == parent }?.parentId
        }
        return depth
    }
}

struct InMailFolderList: Sendable, Equatable {
    var folders: [InMailFolder] = []
    var system: [InMailSystemFolder: InMailFolderCounts] = [:]
}

/// Result of `POST /v1/in-mail/:id/move` — the thread's new folder state.
struct InMailThreadFolderState: Sendable, Equatable {
    var id: InMailThreadID
    var folder: String
    var category: InMailCategory?
    var important: Bool
    var trashedAt: Date?
}

struct InMailThread: Identifiable, Hashable, Sendable {
    let id: InMailThreadID
    let subject: String
    let participants: [ConversationParticipant]
    let preview: String
    let unread: Bool
    let updatedAt: Date
    /// Server folder state (migration 106). Absent on older payloads.
    var folder: String? = nil
    var category: InMailCategory? = nil
    var important: Bool = false
    var trashedAt: Date? = nil
}

struct InMailMessage: Identifiable, Hashable, Sendable {
    let id: InMailMessageID
    let subject: String?
    let body: String
    let sender: ConversationParticipant
    let createdAt: Date
    let isOwn: Bool
}

struct InMailDraft: Equatable, Sendable {
    var toHandle: String = ""
    var subject: String = ""
    var body: String = ""
}

struct InMailPage: Sendable, Equatable {
    var items: [InMailThread]
    var nextCursor: String?
    var hasMore: Bool
}

struct InMailBackendCapabilities: Sendable, Equatable {
    var list = false
    var thread = false
    var send = false
    var reply = false
    var attachments = false
    var privacySettings = false
    var unread = false
    var serverSearch = false

    /// Live on api.modula.digital since backend migration 075_greenfield_messaging.
    static let production = InMailBackendCapabilities(list: true, thread: true, send: true, reply: true, unread: true)

    enum Paths {
        static func inbox(cursor: String?, filter: InMailListFilter? = nil) -> String {
            var path = "/v1/in-mail?limit=30"
            if let filter {
                for (key, value) in filter.queryItems {
                    guard let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { continue }
                    path += "&\(key)=\(encoded)"
                }
            }
            if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                path += "&cursor=\(encoded)"
            }
            return path
        }
        static func thread(_ id: String) -> String { "/v1/in-mail/\(escape(id))" }
        static let compose = "/v1/in-mail"
        static func reply(_ id: String) -> String { "/v1/in-mail/\(escape(id))/replies" }
        static let folders = "/v1/in-mail/folders"
        static func folder(_ id: String) -> String { "/v1/in-mail/folders/\(escape(id))" }
        static func move(_ id: String) -> String { "/v1/in-mail/\(escape(id))/move" }
        static func important(_ id: String) -> String { "/v1/in-mail/\(escape(id))/important" }

        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }
}

enum InMailPayloadDecoder {
    static func page(from value: JSONValue) -> InMailPage {
        let items = (value["items"]?.array ?? value["threads"]?.array ?? []).compactMap(thread)
        let next = value["nextCursor"]?.string ?? value["next_cursor"]?.string
        return InMailPage(
            items: items,
            nextCursor: next,
            hasMore: value["hasMore"]?.bool ?? (next != nil)
        )
    }

    static func thread(_ value: JSONValue) -> InMailThread? {
        let id = value["id"]?.string ?? value["threadId"]?.string
        guard let id else { return nil }
        let participants = (value["participants"]?.array ?? []).compactMap(MessagingPayloadDecoder.participant)
        let category = value["category"]?.string.flatMap(InMailCategory.init(rawValue:))
        let trashedAt = value["trashedAt"]?.string.flatMap(MessagingPayloadDecoder.decodeDate)
        return InMailThread(
            id: id,
            subject: value["subject"]?.string ?? "(No subject)",
            participants: participants,
            preview: value["preview"]?.string ?? value["snippet"]?.string ?? "",
            unread: value["unread"]?.bool ?? false,
            updatedAt: MessagingPayloadDecoder.decodeDate(value["updatedAt"]?.string) ?? Date(),
            folder: value["folder"]?.string,
            category: category,
            important: value["important"]?.bool ?? false,
            trashedAt: trashedAt
        )
    }

    static func messages(from value: JSONValue, viewerID: String?) -> [InMailMessage] {
        let items = value["messages"]?.array ?? value["items"]?.array ?? []
        return items.compactMap { message($0, viewerID: viewerID) }
    }

    static func message(_ value: JSONValue, viewerID: String?) -> InMailMessage? {
        let id = value["id"]?.string
        let body = value["body"]?.string ?? value["text"]?.string
        guard let id, let body else { return nil }
        let sender = value["sender"].flatMap(MessagingPayloadDecoder.participant) ?? ConversationParticipant(
            id: "unknown", handle: "", displayName: "Member", avatarURL: nil
        )
        return InMailMessage(
            id: id,
            subject: value["subject"]?.string,
            body: body,
            sender: sender,
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date(),
            isOwn: viewerID != nil && sender.id == viewerID
        )
    }

    static func folders(from value: JSONValue) -> InMailFolderList {
        let folders = (value["folders"]?.array ?? []).compactMap(folder)
        var system: [InMailSystemFolder: InMailFolderCounts] = [:]
        for item in value["system"]?.array ?? [] {
            guard let id = item["id"]?.string.flatMap(InMailSystemFolder.init(rawValue:)) else { continue }
            system[id] = counts(from: item)
        }
        return InMailFolderList(folders: folders, system: system)
    }

    static func folder(_ value: JSONValue) -> InMailFolder? {
        guard let id = value["id"]?.string else { return nil }
        return InMailFolder(
            id: id,
            name: value["name"]?.string ?? "Folder",
            parentId: value["parentId"]?.string,
            colour: value["colour"]?.string,
            counts: counts(from: value["counts"] ?? .null),
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date(),
            updatedAt: MessagingPayloadDecoder.decodeDate(value["updatedAt"]?.string) ?? Date()
        )
    }

    static func folderState(from value: JSONValue) -> InMailThreadFolderState? {
        guard let id = value["id"]?.string else { return nil }
        return InMailThreadFolderState(
            id: id,
            folder: value["folder"]?.string ?? "inbox",
            category: value["category"]?.string.flatMap(InMailCategory.init(rawValue:)),
            important: value["important"]?.bool ?? false,
            trashedAt: value["trashedAt"]?.string.flatMap(MessagingPayloadDecoder.decodeDate)
        )
    }

    private static func counts(from value: JSONValue) -> InMailFolderCounts {
        InMailFolderCounts(
            total: value["total"]?.int ?? 0,
            unread: value["unread"]?.int ?? 0
        )
    }
}

enum InMailValidation {
    static func subject(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Add a subject." }
        if trimmed.count > 180 { return "Subject is too long." }
        return nil
    }

    static func recipient(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Add a recipient." }
        if trimmed.count > 80 { return "Recipient isn’t valid." }
        return nil
    }

    static func body(_ value: String) -> String? {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a message." }
        return nil
    }
}

enum InMailFolderValidation {
    /// Server: name is 1–40 chars, unique under the same parent (409 otherwise).
    static let maxNameLength = 40

    static func name(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Give the folder a name." }
        if trimmed.count > maxNameLength { return "Folder names are at most 40 characters." }
        return nil
    }

    /// Folder colour palette (server accepts any `#RRGGBB`).
    static let colours = ["#E5484D", "#F76B15", "#FFB224", "#46A758", "#0090FF", "#8E4EC6", "#D6409F", "#697177"]
}

extension Color {
    /// Parses `#RRGGBB`; nil when malformed. Used for folder colours.
    init?(inMailHex hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }
}

enum InMailFixtures {
    static let now = Date(timeIntervalSince1970: 1_784_000_000)

    static let unread = InMailThread(
        id: "mail-sophia",
        subject: "Partnership idea",
        participants: [MessagingFixtures.sophia],
        preview: "I wanted to ask whether we could collaborate on the module SDK.",
        unread: true,
        updatedAt: now.addingTimeInterval(-7200)
    )

    static let read = InMailThread(
        id: "mail-marcus",
        subject: "Re: Module SDK",
        participants: [MessagingFixtures.marcus],
        preview: "Sounds good — I’ll send the notes tomorrow.",
        unread: false,
        updatedAt: now.addingTimeInterval(-86_400)
    )

    static let longSubject = InMailThread(
        id: "mail-long",
        subject: "A substantially longer subject line that must wrap for Dynamic Type and still remain readable in the In-Mail list",
        participants: [MessagingFixtures.sophia],
        preview: String(repeating: "Long body preview. ", count: 8),
        unread: true,
        updatedAt: now.addingTimeInterval(-400)
    )

    static let important = InMailThread(
        id: "mail-important",
        subject: "Contract for review",
        participants: [MessagingFixtures.sophia],
        preview: "Please review the attached contract before Friday.",
        unread: true,
        updatedAt: now.addingTimeInterval(-3600),
        folder: "inbox",
        category: .primary,
        important: true
    )

    static let folders = InMailFolderList(
        folders: [
            InMailFolder(
                id: "folder-work", name: "Work", parentId: nil, colour: "#0090FF",
                counts: InMailFolderCounts(total: 3, unread: 1),
                createdAt: now.addingTimeInterval(-86_400), updatedAt: now
            ),
            InMailFolder(
                id: "folder-receipts", name: "Receipts", parentId: "folder-work", colour: "#46A758",
                counts: InMailFolderCounts(total: 1, unread: 0),
                createdAt: now.addingTimeInterval(-43_200), updatedAt: now
            )
        ],
        system: [
            .inbox: InMailFolderCounts(total: 5, unread: 2),
            .sent: InMailFolderCounts(total: 2, unread: 0),
            .trash: InMailFolderCounts(total: 1, unread: 0)
        ]
    )

    static func chain(threadID: InMailThreadID = "mail-sophia") -> [InMailMessage] {
        [
            InMailMessage(
                id: "im1",
                subject: "Partnership idea",
                body: "I wanted to ask whether we could collaborate on the module SDK.",
                sender: MessagingFixtures.sophia,
                createdAt: now.addingTimeInterval(-8_000),
                isOwn: false
            ),
            InMailMessage(
                id: "im2",
                subject: "Re: Partnership idea",
                body: "Yes — let’s keep this in In-Mail rather than chat.",
                sender: MessagingFixtures.me,
                createdAt: now.addingTimeInterval(-7_200),
                isOwn: true
            )
        ]
    }

    static let newDraft = InMailDraft(toHandle: "sophia.chen", subject: "", body: "")
}
