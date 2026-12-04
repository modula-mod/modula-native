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

/// List density (A14): comfortable is the 3-line row as shipped in A1;
/// compact tightens the row so more threads fit on screen. Persisted in
/// Mail Preferences (Display) via `@AppStorage("inmail.listDensity")`,
/// the same pattern as `showCategoryTabs`. The raw values are the stored
/// values — never rename a case without a migration.
enum InMailListDensity: String, CaseIterable, Sendable {
    case comfortable, compact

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
/// `groupsOnly` is client-side only — there is no server `?groups=` param,
/// so the store filters the loaded page locally (the same as search).
/// Group mail is rare today (compose is single-recipient), so the filter is
/// usually empty; it still belongs here, because a group thread must be
/// findable when one exists.
/// `nil` as a whole means "no folder params" — the plain unfiltered list the
/// server serves while the folders flag is off.
struct InMailListFilter: Hashable, Sendable, Equatable {
    var folder: InMailFolderFilter = .system(.inbox)
    var category: InMailCategory? = .primary
    var importantOnly = false
    var unreadOnly = false
    var groupsOnly = false

    /// Copy for the inbox empty state, narrowed to the filter actually
    /// showing. Nil means the plain inbox - the caller keeps the global
    /// "Your In-Mail is clear". A selected category, folder, flag or search
    /// gets its own copy, so an empty Social tab never claims the whole
    /// In-Mail is clear (list bug 2026-12-02: tapping Social showed the
    /// global copy even though Primary still had threads). Flags beat the
    /// folder (Sent + Important says "No important mail"); a custom folder
    /// names itself from `folders`, falling back to "Folder" when it no
    /// longer resolves, instead of the global copy.
    static func emptyCopy(for filter: InMailListFilter, query: String, folders: [InMailFolder] = []) -> (title: String, message: String)? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            return ("No matches", "Nothing in In-Mail matches that search.")
        }
        if filter.importantOnly {
            return ("No important mail", "Mark a message as Important to find it here.")
        }
        if filter.unreadOnly {
            if filter.folder.isInbox, let category = filter.category, category != .primary {
                return ("All caught up", "No unread mail in \(category.title).")
            }
            return ("All caught up", "No unread mail in this view.")
        }
        if filter.groupsOnly {
            return ("No group mail", "Threads with more than one person will show up here.")
        }
        if case .system(.sent) = filter.folder {
            return ("No sent mail yet", "Mail you send will show up here.")
        }
        if filter.folder.isInbox, let category = filter.category, category != .primary {
            return ("Nothing in \(category.title)", "No mail in this category yet.")
        }
        if case .custom = filter.folder {
            return ("\(filter.folder.title(folders: folders)) is empty", "Move mail here to find it later.")
        }
        return nil
    }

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

// MARK: - Mail identity (A9)
//
// The account's own Modula mailbox: `GET /v1/accounts/me/modula-mail`
// (`MailIdentitySummary` in the API's `identity-service.ts`). The native
// app shows the user's own @modula.digital address nowhere in In-Mail
// today; this is the data behind the Account section in More.
// The endpoint returns `null` (no identity yet) instead of an object.
// `quotaBytes`/`storageUsedBytes` are null in practice (provisioning
// inserts null) — shown only when both are present. The DTO carries no
// display name, so none is shown.

/// Forwarding state of the account's Modula mailbox.
struct InMailMailForwarding: Hashable, Sendable, Equatable {
    var enabled: Bool
    var destination: String?
    var keepLocalCopy: Bool
}

/// `MailIdentityState` from the API (`identity-service.ts`).
enum InMailMailIdentityStatus: String, Hashable, Sendable {
    case pending, queued, provisioning, active, suspended, released, failed
    case adoptionRequired = "adoption_required"

    /// User-facing label. Provisioning states read as one "Setting up" —
    /// the distinction between pending/queued/provisioning is server
    /// bookkeeping, not something the user acts on.
    var label: String {
        switch self {
        case .pending, .queued, .provisioning: "Setting up"
        case .active: "Active"
        case .suspended: "Suspended"
        case .released: "Released"
        case .failed: "Couldn't be set up"
        case .adoptionRequired: "Needs attention"
        }
    }
}

/// The account's own Modula mailbox identity (`MailIdentitySummary`).
struct InMailMailIdentity: Hashable, Sendable, Equatable {
    let id: String
    let address: String
    let localPart: String
    let domain: String
    let status: InMailMailIdentityStatus
    let provider: String?
    let providerReference: String?
    let forwarding: InMailMailForwarding
    let quotaBytes: Int?
    let storageUsedBytes: Int?
    let requiresOperatorAdoption: Bool
    let activatedAt: Date?
    let updatedAt: Date

    /// "1 GB of 5 GB used" — nil unless both numbers are present, so a
    /// null quota (the provisioning default) shows no storage row at all
    /// instead of a misleading "0 of 0".
    var storageSummary: String? {
        guard let used = storageUsedBytes, let quota = quotaBytes, quota > 0 else { return nil }
        let usedText = ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .file)
        let quotaText = ByteCountFormatter.string(fromByteCount: Int64(quota), countStyle: .file)
        return "\(usedText) of \(quotaText) used"
    }

    /// One line for the forwarding row: off, on with its destination, or
    /// on with no destination recorded.
    var forwardingSummary: String {
        guard forwarding.enabled else { return "Forwarding off" }
        if let destination = forwarding.destination, !destination.isEmpty {
            return "Forwards to \(destination)" + (forwarding.keepLocalCopy ? " · keeps a copy" : "")
        }
        return "Forwarding on"
    }
}

// MARK: - External mail (server Phase 4 PR 5 read DTOs)
//
// Inbound mail has no actor: `sender_actor_id` is NULL and the sender is an
// address. The message DTO gains `externalSender: {address, displayName} |
// null`, `sendStatus`/`sendError` (outbound only, piece (c)), `hasFullBody`,
// and an `attachments` list. Bodies are plain text only in v1; the message
// row carries an excerpt (≤20,000 chars, with a trailing marker when
// truncated) and the full plain text lives server-side. Decoders tolerate
// both current payloads (no external fields) and future PR-5 payloads.

struct InMailExternalSender: Hashable, Sendable, Equatable {
    let address: String
    let displayName: String?

    /// Display name when the sender gave one, else the bare address.
    /// Never a profile lookup — external correspondents are never actors.
    var display: String { displayName?.isEmpty == false ? displayName! : address }

    /// Initials for the avatar circle: from the display name when present,
    /// else from the address ("msjoy.andre@gmail.com" -> "MA"). Same rule as
    /// `ModulaAvatar.initials(from:)` — kept here so domain tests can cover it.
    var initials: String { ModulaAvatar.initials(from: display) }
}

struct InMailAttachment: Identifiable, Hashable, Sendable {
    let id: String
    let filename: String
    let mimeType: String?
    let byteSize: Int?
    /// Download URL when the server provides one; nil until PR-5 serves it.
    let url: URL?

    var displaySize: String? {
        guard let byteSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file)
    }

    var symbol: String {
        guard let mimeType else { return "doc" }
        if mimeType.hasPrefix("image/") { return "photo" }
        if mimeType.hasPrefix("video/") { return "film" }
        if mimeType.hasPrefix("audio/") { return "music.note" }
        if mimeType == "application/pdf" { return "doc.richtext" }
        return "doc"
    }

    /// Platform attachment for the shared viewer. Only usable when a URL is
    /// present; otherwise the row is listed but not openable.
    var platformAttachment: ModulaAttachment? {
        guard let url else { return nil }
        return ModulaAttachment(
            id: id,
            kind: AttachmentKind.resolve(mimeType: mimeType, filename: filename),
            remoteURL: url,
            mimeType: mimeType,
            filename: filename,
            byteSize: byteSize.map(Int64.init)
        )
    }
}

struct InMailThread: Identifiable, Hashable, Sendable {
    let id: InMailThreadID
    let subject: String
    let participants: [ConversationParticipant]
    let preview: String
    /// Mutable so the store can flip read state optimistically (mark read /
    /// mark unread swipes) and revert on failure — same as `important`.
    var unread: Bool
    let updatedAt: Date
    /// Server folder state (migration 106). Absent on older payloads.
    var folder: String? = nil
    var category: InMailCategory? = nil
    var important: Bool = false
    var trashedAt: Date? = nil
    /// External correspondent for inbound-mail threads (Phase 4 PR 5).
    /// Internal threads carry participants instead.
    var externalSender: InMailExternalSender? = nil
    /// True when any message in the thread carries a mail attachment
    /// (server S0 `hasAttachments`, PR #301). Absent on older payloads.
    var hasAttachments: Bool = false

    /// Who to show in the list: the first participant, else the external
    /// sender, else a generic label.
    var displaySenderName: String {
        participants.first?.displayName ?? externalSender?.display ?? "In-Mail"
    }
}

struct InMailMessage: Identifiable, Hashable, Sendable {
    let id: InMailMessageID
    let subject: String?
    let body: String
    let sender: ConversationParticipant
    let createdAt: Date
    let isOwn: Bool
    /// External sender for inbound mail (Phase 4 PR 5). Nil for internal mail.
    var externalSender: InMailExternalSender? = nil
    /// True when `body` is the full plain text, false when it is the excerpt.
    var hasFullBody: Bool = false
    /// Imported attachments (≤10 per message in v1). Empty for internal mail.
    var attachments: [InMailAttachment] = []
    /// Total attachment count when the server reports more than it imported
    /// (an 11th attachment is counted, not silently dropped).
    var attachmentCount: Int? = nil

    var isExternal: Bool { externalSender != nil }

    var totalAttachmentCount: Int { attachmentCount ?? attachments.count }

    /// Who to show as the sender: the external address when present, else
    /// the participant (internal mail).
    var senderDisplayName: String {
        externalSender?.display ?? sender.displayName
    }

    /// Outbound send-as state (piece (c)). Nil for internal/inbound mail.
    var sendStatus: InMailSendStatus? = nil
    var sendError: String? = nil
}

/// One reply this device tried to send, owned by the attempt itself rather
/// than by the live reply field (COMPOSER-DESIGN section 2.4). The exact
/// words and the idempotency key are fixed when Send is tapped: typing the
/// next reply can never overwrite them, a failure keeps this card in the
/// thread, and Retry re-sends this payload with this key. That is the
/// native half only: the server honours the key on the external reply
/// path, but the internal path ignores it today, so no lost-response
/// dedupe and no exactly-once delivery is claimed for internal In-Mail
/// until server #439 lands and deploys. Until then an ambiguous outcome
/// is `unknown`, never a false "couldn't send": the person checks the
/// authoritative thread first and only then may explicitly send again,
/// always with this same key. Attempts are memory-only in this
/// change; durable reply drafts are the next, separate piece of work. A
/// server message that failed external delivery is not an attempt and
/// never gains this local Retry.
struct InMailReplyAttempt: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case sending
        /// Definitively not executed (for example a 4xx refusal other
        /// than 408/409), so Retry cannot duplicate a committed reply.
        case failed
        /// The outcome could not be confirmed: the reply may have sent.
        /// `checked` becomes true only after the thread itself has been
        /// reloaded successfully for this card; no body or time matching
        /// is ever used to guess whether it landed.
        case unknown(checked: Bool)
    }

    let id: String
    let threadID: InMailThreadID
    let body: String
    let idempotencyKey: String
    let createdAt: Date
    var state: State
}

/// A Gmail-shaped quoted block inside a plain-text body, split out by
/// `InMailQuoteParser` so the thread view can render it collapsed.
/// `lines` have one `>` level stripped; a line that still starts with `>`
/// is a quote-within-a-quote (nested one level, then stops — no recursion).
struct InMailQuote: Equatable, Sendable {
    var header: String
    var lines: [String]
}

/// A plain-text body split into its new text and its quoted history.
/// `quote` is nil when the body carries no Gmail-shaped quote.
struct InMailParsedBody: Equatable, Sendable {
    var main: String
    var quote: InMailQuote?
}

/// Splits a Gmail-shaped quote out of a plain-text body (A3).
/// The shape is an "On <date>, <name> <address> wrote:" line followed by
/// `> `-prefixed lines. Only the rendering changes — the stored body is
/// untouched, and a body with no such shape parses to itself.
/// Deliberately narrow: `> ` lines with no "On … wrote:" header (code,
/// diffs, pasted text) are NOT a quote and stay in the main text.
enum InMailQuoteParser {
    static func parse(_ body: String) -> InMailParsedBody {
        let lines = body.components(separatedBy: "\n")
        for index in lines.indices {
            guard isQuoteHeader(lines[index]) else { continue }
            var end = index + 1
            var quoted: [String] = []
            while end < lines.count {
                let line = lines[end]
                if line.hasPrefix(">") {
                    quoted.append(stripOneLevel(line))
                    end += 1
                } else if line.trimmingCharacters(in: .whitespaces).isEmpty,
                          end + 1 < lines.count, lines[end + 1].hasPrefix(">") {
                    // Blank line inside the quote (some clients emit a bare
                    // empty line instead of `>`); keep it only when another
                    // quoted line follows, so trailing blanks end the quote.
                    quoted.append("")
                    end += 1
                } else {
                    break
                }
            }
            guard !quoted.isEmpty else { continue }
            let main = (Array(lines[..<index]) + Array(lines[end...]))
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return InMailParsedBody(main: main, quote: InMailQuote(header: lines[index], lines: quoted))
        }
        return InMailParsedBody(main: body, quote: nil)
    }

    /// "On Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:"
    /// (Gmail) or "On Dec 1, 2026, at 2:56 PM, Andrei milea wrote:" (Apple Mail).
    private static func isQuoteHeader(_ line: String) -> Bool {
        line.hasPrefix("On ") && line.hasSuffix("wrote:") && line.count > 12
    }

    /// Strips one `>` level: "> Hi" -> "Hi", ">> Hi" -> "> Hi", ">" -> "".
    private static func stripOneLevel(_ line: String) -> String {
        var rest = line.dropFirst()
        if rest.hasPrefix(" ") { rest = rest.dropFirst() }
        return String(rest)
    }
}

// MARK: - Thread header participants (A4)
//
// A thread can name nobody on the DTO: `participants` empty and no
// `externalSender` (the B1/S0 server derivation notwithstanding). The header
// then falls back to the loaded messages - the most recent external sender
// first, else the most frequent other (non-own) sender - and only shows
// nothing when genuinely nothing is known. The literal
// "Participants unavailable" string never appears.

/// One person (or correspondent) the header can name: display name, initials
/// for the avatar stack, and the real photo URL when one exists.
struct InMailThreadHeaderParticipant: Hashable, Sendable {
    let name: String
    let initials: String
    let avatarURL: URL?

    static func participant(_ participant: ConversationParticipant) -> Self {
        Self(name: participant.displayName, initials: participant.initials, avatarURL: participant.avatarURL)
    }

    static func external(_ sender: InMailExternalSender) -> Self {
        Self(name: sender.display, initials: sender.initials, avatarURL: nil)
    }
}

enum InMailThreadHeader {
    /// Ordered header participants: DTO participants first, else the DTO
    /// external sender, else derived from the loaded messages.
    static func resolve(
        participants: [ConversationParticipant],
        externalSender: InMailExternalSender?,
        messages: [InMailMessage]
    ) -> [InMailThreadHeaderParticipant] {
        if !participants.isEmpty { return participants.map(InMailThreadHeaderParticipant.participant) }
        if let externalSender { return [.external(externalSender)] }
        // Most recent external sender first - the correspondent on the latest
        // inbound mail is who the thread is with.
        if let external = messages.sorted(by: { $0.createdAt > $1.createdAt }).compactMap(\.externalSender).first {
            return [.external(external)]
        }
        // Else the most frequent other sender; ties break to the most recent.
        // Own messages never nominate anyone: a thread of only own sends has
        // no other party to name.
        var counts: [String: (count: Int, latest: Date, sender: ConversationParticipant)] = [:]
        for message in messages where !message.isOwn {
            let key = message.sender.id
            if var entry = counts[key] {
                entry.count += 1
                entry.latest = max(entry.latest, message.createdAt)
                counts[key] = entry
            } else {
                counts[key] = (1, message.createdAt, message.sender)
            }
        }
        if let best = counts.values.max(by: {
            $0.count < $1.count || ($0.count == $1.count && $0.latest < $1.latest)
        }) {
            return [.participant(best.sender)]
        }
        return []
    }

    /// Header line: names joined, or "" when nothing is known - never the
    /// literal "Participants unavailable".
    static func displayLine(for participants: [InMailThreadHeaderParticipant]) -> String {
        participants.map(\.name).joined(separator: ", ")
    }
}

struct InMailDraft: Equatable, Sendable {
    var toHandle: String = ""
    var subject: String = ""
    var body: String = ""
    /// Send-as mode (piece (c)): composing to external email addresses,
    /// not to a Modula handle. No BCC in v1.
    var isExternal: Bool = false
    /// Comma-separated addresses as typed; parsed by `InMailValidation`.
    var toEmailText: String = ""
    var ccEmailText: String = ""

    var parsedToEmails: [String] { InMailValidation.emailList(toEmailText) }
    var parsedCcEmails: [String] { InMailValidation.emailList(ccEmailText) }
    var totalRecipients: Int { parsedToEmails.count + parsedCcEmails.count }
}

/// Delivery state of an outbound send-as message (DESIGN.md §3).
/// Nil for internal and inbound messages; only outbound send-as rows
/// carry it. The API returns the thread immediately with `queued`; the
/// worker flips it to `sent`/`failed` (with a user-facing `sendError`).
enum InMailSendStatus: String, Hashable, Sendable {
    case queued, sending, sent, failed

    var label: String {
        switch self {
        case .queued: "Queued"
        case .sending: "Sending…"
        case .sent: "Sent"
        case .failed: "Couldn't send"
        }
    }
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
        /// The account's own Modula mailbox identity (A9). No list/thread
        /// capability gate: the route is account-scoped, not In-Mail-list
        /// scoped, and a null body means "no mailbox yet".
        static let mailIdentity = "/v1/accounts/me/modula-mail"
        static func folder(_ id: String) -> String { "/v1/in-mail/folders/\(escape(id))" }
        static func move(_ id: String) -> String { "/v1/in-mail/\(escape(id))/move" }
        static func important(_ id: String) -> String { "/v1/in-mail/\(escape(id))/important" }
        /// A12: mark read (ungated) and mark unread (server-gated by
        /// MODULA_MESSAGING_MARK_UNREAD_ENABLED — 403 CAPABILITY_DISABLED
        /// when off). GET /v1/in-mail/:id already marks read silently.
        static func read(_ id: String) -> String { "/v1/in-mail/\(escape(id))/read" }
        static func unread(_ id: String) -> String { "/v1/in-mail/\(escape(id))/unread" }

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
            trashedAt: trashedAt,
            externalSender: externalSender(from: value),
            hasAttachments: value["hasAttachments"]?.bool ?? false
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
            isOwn: viewerID != nil && sender.id == viewerID,
            externalSender: externalSender(from: value),
            hasFullBody: value["hasFullBody"]?.bool ?? false,
            attachments: (value["attachments"]?.array ?? []).compactMap(attachment),
            attachmentCount: value["attachmentCount"]?.int ?? value["totalAttachments"]?.int,
            sendStatus: (value["sendStatus"]?.string ?? value["send_status"]?.string).flatMap(InMailSendStatus.init(rawValue:)),
            sendError: value["sendError"]?.string ?? value["send_error"]?.string
        )
    }

    /// `externalSender: {address, displayName} | null` (PR-5 DTO), with a
    /// flat `senderMailAddress` fallback for payloads that carry the address
    /// without the wrapper object. Nil for internal mail either way.
    static func externalSender(from value: JSONValue) -> InMailExternalSender? {
        if let object = value["externalSender"], object != .null {
            guard let address = object["address"]?.string else { return nil }
            return InMailExternalSender(address: address, displayName: object["displayName"]?.string)
        }
        if let address = value["senderMailAddress"]?.string ?? value["sender_mail_address"]?.string {
            return InMailExternalSender(address: address, displayName: value["senderDisplayName"]?.string)
        }
        return nil
    }

    /// One entry of the `attachments` list. Field names are aliased because
    /// the PR-5 read DTO is not final yet; unknown entries are dropped, never
    /// fatal. `id` falls back to the filename so a list is still renderable.
    static func attachment(_ value: JSONValue) -> InMailAttachment? {
        let filename = value["filename"]?.string ?? value["name"]?.string
        guard let filename else { return nil }
        let urlString = value["url"]?.string ?? value["downloadUrl"]?.string ?? value["href"]?.string
        return InMailAttachment(
            id: value["id"]?.string ?? value["attachmentId"]?.string ?? value["attachment_id"]?.string ?? filename,
            filename: filename,
            mimeType: value["mimeType"]?.string ?? value["contentType"]?.string ?? value["mime_type"]?.string,
            byteSize: value["byteSize"]?.int ?? value["size"]?.int ?? value["sizeBytes"]?.int,
            url: urlString.flatMap(URL.init(string:))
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

    /// `MailIdentitySummary` (`identity-service.ts:18-36`, serialized
    /// `:507-529`). Nil for a null payload (no identity yet) and for a
    /// payload with no usable id/address — never fatal. `forwarding`
    /// defaults to off when absent; unknown `status` values read as
    /// pending rather than dropping the whole identity.
    static func mailIdentity(_ value: JSONValue) -> InMailMailIdentity? {
        if value == .null { return nil }
        let identity = value["identity"] ?? value
        guard let id = identity["mailIdentityId"]?.string ?? identity["id"]?.string,
              let address = identity["address"]?.string else { return nil }
        let forwarding = identity["forwarding"]
        return InMailMailIdentity(
            id: id,
            address: address,
            localPart: identity["localPart"]?.string ?? "",
            domain: identity["domain"]?.string ?? "",
            status: identity["status"]?.string.flatMap(InMailMailIdentityStatus.init(rawValue:)) ?? .pending,
            provider: identity["provider"]?.string,
            providerReference: identity["providerReference"]?.string,
            forwarding: InMailMailForwarding(
                enabled: forwarding?["enabled"]?.bool ?? false,
                destination: forwarding?["destination"]?.string,
                keepLocalCopy: forwarding?["keepLocalCopy"]?.bool ?? false
            ),
            quotaBytes: identity["quotaBytes"]?.int,
            storageUsedBytes: identity["storageUsedBytes"]?.int,
            requiresOperatorAdoption: identity["requiresOperatorAdoption"]?.bool ?? false,
            activatedAt: identity["activatedAt"]?.string.flatMap(MessagingPayloadDecoder.decodeDate),
            updatedAt: MessagingPayloadDecoder.decodeDate(identity["updatedAt"]?.string) ?? Date()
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

    /// Server send-as caps (DESIGN.md §3): ≤10 recipients total in v1,
    /// no BCC. Addresses are comma-separated as typed.
    static let maxRecipients = 10

    /// Splits comma-separated addresses, trims, drops empties.
    static func emailList(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// RFC-5322-ish check (local part @ domain with a dot), plus the length
    /// cap. Reuse the API's `normalizeEmail` server-side; this is the
    /// client-side guard so a typo fails before the send.
    static func isValidEmail(_ value: String) -> Bool {
        guard value.count <= 254 else { return false }
        return value.range(of: "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Validates an external draft: ≥1 To address, every address valid,
    /// ≤10 recipients across To + Cc.
    static func externalRecipients(_ draft: InMailDraft) -> String? {
        let to = draft.parsedToEmails
        let cc = draft.parsedCcEmails
        if to.isEmpty { return "Add at least one email address." }
        if to.contains(where: { !isValidEmail($0) }) || cc.contains(where: { !isValidEmail($0) }) {
            return "Check the email addresses — one doesn’t look right."
        }
        if to.count + cc.count > maxRecipients {
            return "Send to at most \(maxRecipients) people at once."
        }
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

    /// Inbound external thread (DESIGN.md §4): no participants — external
    /// correspondents are never actors — and an external sender instead.
    static let external = InMailThread(
        id: "mail-external",
        subject: "Invoice INV-2041",
        participants: [],
        preview: "Please find attached the invoice for November.",
        unread: true,
        updatedAt: now.addingTimeInterval(-1800),
        folder: "inbox",
        category: .primary,
        important: false,
        externalSender: InMailExternalSender(address: "billing@acme.example", displayName: "Acme Billing")
    )

    static func externalChain(threadID: InMailThreadID = "mail-external") -> [InMailMessage] {
        [
            InMailMessage(
                id: "im-ext1",
                subject: "Invoice INV-2041",
                body: "Please find attached the invoice for November.\n\nKind regards,\nAcme Billing",
                sender: ConversationParticipant(id: "unknown", handle: "", displayName: "Member", avatarURL: nil),
                createdAt: now.addingTimeInterval(-1800),
                isOwn: false,
                externalSender: InMailExternalSender(address: "billing@acme.example", displayName: "Acme Billing"),
                hasFullBody: true,
                attachments: [
                    InMailAttachment(id: "att-1", filename: "INV-2041.pdf", mimeType: "application/pdf", byteSize: 182_400, url: nil)
                ],
                attachmentCount: 1
            ),
            InMailMessage(
                id: "im-ext2",
                subject: "Re: Invoice INV-2041",
                body: "Thanks — received and filed.",
                sender: MessagingFixtures.me,
                createdAt: now.addingTimeInterval(-900),
                isOwn: true
            )
        ]
    }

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

    /// DEBUG fixture identity (A9): an active mailbox with forwarding off
    /// and a 5 GB quota, so the Account section in More has something to
    /// render under `--uitest-inmail-fixture`.
    static let mailIdentity = InMailMailIdentity(
        id: "mail-identity-fixture",
        address: "you@modula.digital",
        localPart: "you",
        domain: "modula.digital",
        status: .active,
        provider: nil,
        providerReference: nil,
        forwarding: InMailMailForwarding(enabled: false, destination: nil, keepLocalCopy: false),
        quotaBytes: 5_368_709_120,
        storageUsedBytes: 1_073_741_824,
        requiresOperatorAdoption: false,
        activatedAt: now.addingTimeInterval(-86_400 * 30),
        updatedAt: now
    )
}
