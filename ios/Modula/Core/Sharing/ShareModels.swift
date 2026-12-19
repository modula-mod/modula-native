import Foundation

/// Single source of truth for public share links. Every share surface
/// (post/profile models, share sheet, Product Hub, Reels) builds URLs here
/// so the format stays consistent and an odd id can never crash.
enum ModulaShareLink {
    static let base = URL(string: "https://modula.digital") ?? URL(fileURLWithPath: "/")

    static func link(_ components: String...) -> URL {
        components.reduce(base) { $0.appending(path: $1) }
    }

    /// A real identity only. "me" is a route, not a person, so it never
    /// becomes an address here; callers resolve the signed-in identity
    /// first (SharePayload.myIdentity) or offer no link at all.
    static func profile(_ identity: String) -> URL { link("profile", identity) }
    static func post(_ id: String) -> URL { link("post", id) }
    /// Product page (not `/module/:id`, which launches the module runtime).
    static func module(_ id: String) -> URL { link("product-hub", "module", id) }
    static func story(_ id: String) -> URL { link("stories", id) }
    static func reel(_ id: String) -> URL { link("reels", id) }
    static func conversation(_ id: String) -> URL { link("messages", id) }
    /// Feed page — the shared-link target (`GET /v1/feeds/:feedId`).
    /// A feed opened from this link can be followed from the detail view.
    static func feed(_ id: String) -> URL { link("feeds", id) }
    static func starterPack(_ id: String) -> URL { link("starter-packs", id) }
    /// Modula Number card/QR. Digits and a leading + only; there is no
    /// number resolver or native route yet, so opening one shows the
    /// honest in-app unavailable state rather than a web page.
    static func modulaNumber(_ number: String) -> URL {
        let cleaned = String(number.filter { $0.isASCII && ($0.isNumber || $0 == "+") })
        return cleaned.isEmpty ? base.appending(path: "n/") : link("n", cleaned)
    }
    /// Every route with a canonical path, for surfaces that hold a route
    /// rather than an id. Share *access* is still SharePayload's decision:
    /// building an address never makes it shareable.
    static func route(_ route: AppRoute) -> URL {
        let path = RouteSerializer.serialize(route)
        return URL(string: base.absoluteString + (path.hasPrefix("/") ? path : "/" + path)) ?? base
    }
}

/// What is being shared, in the words the sheet shows. One list, so a
/// reel never reads as a generic link and an identity never as a profile.
enum ShareKind: String, Hashable, Sendable, CaseIterable {
    // No comment or community case: neither has a canonical public
    // address today (a comment shares through its post, checked), and an
    // enum case with no real caller would only pretend otherwise.
    case identity, post, reel, story, event, module
    case game, panel, theme, tool, plugin, browserExtension, widget, connector, addon
    case moliboo, feed, starterPack, media, link

    var title: String {
        switch self {
        case .identity: "Identity"
        case .post: "Post"
        case .reel: "Reel"
        case .story: "Story"
        case .event: "Event"
        case .module: "Module"
        case .game: "Game"
        case .panel: "Panel"
        case .theme: "Theme"
        case .tool: "Power-Up"
        case .plugin: "Plugin"
        case .browserExtension: "Browser extension"
        case .widget: "Widget"
        case .connector: "Connector"
        case .addon: "Add-on"
        case .moliboo: "Moliboo"
        case .feed: "Feed"
        case .starterPack: "Starter pack"
        case .media: "Media"
        case .link: "Link"
        }
    }

    var symbol: String {
        switch self {
        case .identity: "person.crop.circle"
        case .post: "text.alignleft"
        case .reel: "play.rectangle"
        case .story: "circle.dashed"
        case .event: "calendar"
        case .module: "shippingbox"
        case .game: "gamecontroller"
        case .panel: "rectangle.inset.filled"
        case .theme: "paintpalette"
        case .tool: "wand.and.stars"
        case .plugin: "puzzlepiece.extension"
        case .browserExtension: "safari"
        case .widget: "square.dashed"
        case .connector: "link"
        case .addon: "plus.square.on.square"
        case .moliboo: "sparkles"
        case .feed: "list.bullet.rectangle"
        case .starterPack: "person.2.badge.plus"
        case .media: "photo"
        case .link: "safari"
        }
    }
}

/// Whether a link may leave this screen at all. Fail closed is the default
/// for anything whose audience has not been established: a followers-only
/// post must never become a QR code because a caller forgot a field.
enum ShareAccess: Hashable, Sendable {
    /// A real link the caller has established is safe to pass on.
    case link
    /// Audience not known yet; the sheet checks before offering anything.
    case checking
    /// A known audience or rule says no. The reason is shown in plain
    /// words; saving a known post to your own collection may remain.
    case restricted(String)
    /// Nothing was established: a failed check, an unknown audience, an
    /// invalid address. No link, and no save for an id that may not exist.
    case unavailable(String)

    var allowsLink: Bool { self == .link }
    var reason: String? {
        switch self {
        case .restricted(let why), .unavailable(let why): why
        case .link, .checking: nil
        }
    }
    var isKnownRestriction: Bool { if case .restricted = self { true } else { false } }
}

/// The one content description every sharing entry hands the sheet:
/// real title, real art where the caller already has it, and an explicit
/// access decision. No caller invents art, people or a link.
struct ShareContent: Hashable, Sendable {
    var kind: ShareKind
    var title: String
    var subtitle: String? = nil
    var url: URL
    var imageURL: URL? = nil
    /// Round art (an identity photo) rather than a rounded thumbnail.
    var imageIsAvatar = false
    /// A kind word the caller established (a registry kind the enum does
    /// not name); nil reads the enum's own title.
    var kindTitle: String? = nil
    /// Fail closed by default: forgetting the field can never mint a link.
    var access: ShareAccess = .unavailable("Modula could not check who can see this, so no link was made.")
}

/// What must be established before a file, image or link may leave a
/// viewer. Post attachments re-read the server post; blocked is the
/// default wherever no audience travelled with the content.
enum ShareGate: Hashable, Sendable {
    /// Safe to share from this screen, now — an everyone story, public
    /// identity art, a web page already open. It is never recorded
    /// with a download: a story expires and an audience can change, so
    /// "now" must not become "for ever" in Downloads.
    case established
    /// The person's own file (their mail). The one established source
    /// a download may record and re-use later.
    case ownFile
    case post(String)
    case blocked
}

/// Unified share payload: the single model behind the single sheet.
/// The named cases keep their identity (a post can be re-checked and
/// saved); everything else arrives as typed `ShareContent`.
enum SharePayload: Hashable, Sendable {
    case profile(identity: String, displayName: String?, handle: String?, avatarURL: URL?)
    case post(id: String, authorName: String?, excerpt: String?, hasMedia: Bool)
    case module(id: String, name: String?, publisher: String?)
    case link(url: URL, title: String?)
    case content(ShareContent)

    /// A shell route, honestly. A conversation is never a share link and
    /// a screen with no canonical address does not borrow the home page.
    static func route(_ route: AppRoute, ownIdentity: SharePayload? = nil) -> SharePayload {
        switch route {
        case .profile(let id, _):
            id == "me" ? (ownIdentity ?? .myIdentityUnavailable)
                : .profile(identity: id, displayName: nil, handle: nil, avatarURL: nil)
        case .me: ownIdentity ?? .myIdentityUnavailable
        case .post(let id, _): .post(id: id, authorName: nil, excerpt: nil, hasMedia: false)
        case .stories(.story(let id)):
            .content(.init(kind: .story, title: "Story", url: ModulaShareLink.story(id),
                           access: .restricted("Stories are shared from the story itself, where Modula can check who it was shared with.")))
        case .reels(.reel(let id)):
            // A reel id is not a post id, and its audience is not in the route.
            .content(.init(kind: .reel, title: "Reel", url: ModulaShareLink.reel(id),
                           access: .restricted("Modula could not check who can see this reel, so no link was made.")))
        case .productHub(.module(let id, _)):
            // A route id is not a published record: loading, missing,
            // local-development and placeholder products share nothing.
            .content(.init(kind: .module, title: "Product", url: ModulaShareLink.module(id),
                           access: .unavailable("Products are shared from the product itself, once Modula has the published record.")))
        // Feeds are public by design: the native model has no private
        // or followers-only feed, so there is no audience to check. If
        // one ever exists, this door and the feed detail share gain a
        // gate together.
        case .feeds(.feed(let id)): .content(.init(kind: .feed, title: "Feed", url: ModulaShareLink.feed(id), access: .link))
        case .messages:
            .content(.init(kind: .link, title: "Conversation", url: ModulaShareLink.base,
                           access: .restricted("Conversations do not have share links. Nothing from this chat was shared.")))
        default:
            .content(.init(kind: .link, title: "Modula", url: ModulaShareLink.base,
                           access: .restricted("This screen does not have a share link yet.")))
        }
    }

    /// No canonical event address exists, and a meeting link is never
    /// shared on someone's behalf.
    static func event(title: String, subtitle: String?) -> SharePayload {
        .content(.init(kind: .event, title: title, subtitle: subtitle, url: ModulaShareLink.base,
                       access: .restricted("Events do not have Modula share links yet, and meeting links are never shared for you.")))
    }

    static var myIdentityUnavailable: SharePayload {
        .content(.init(kind: .identity, title: "Your identity", url: ModulaShareLink.base,
                       access: .unavailable("Modula could not load your identity, so no link was made.")))
    }

    /// The signed-in person, or nothing. An empty handle and the route
    /// word "me" are not people and never become an address.
    static func myIdentity(handle: String?, displayName: String?, avatarURL: URL?) -> SharePayload {
        let handle = (handle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !handle.isEmpty, handle.lowercased() != "me" else { return .myIdentityUnavailable }
        return .profile(identity: handle, displayName: displayName, handle: handle, avatarURL: avatarURL)
    }

    /// An external link a person is already looking at (a web page, a
    /// website chip, a link in a chat). Only http(s) with a host; anything
    /// else is unavailable rather than borrowed or guessed.
    static func webLink(_ url: URL, title: String? = nil, kind: ShareKind = .link, imageURL: URL? = nil) -> SharePayload {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else {
            return .content(.init(kind: kind, title: title ?? "Link", url: ModulaShareLink.base,
                                  access: .unavailable("That is not a web link Modula can share, so no link was made.")))
        }
        return .content(.init(kind: kind, title: title ?? url.host ?? "Link",
                              subtitle: url.host, url: url, imageURL: imageURL, access: .link))
    }

    var kindTitle: String {
        if case .content(let content) = self, let title = content.kindTitle, !title.isEmpty { return title }
        return kind.title
    }

    var kind: ShareKind {
        switch self {
        case .profile: .identity
        case .post: .post
        case .module: .module
        case .link: .link
        case .content(let content): content.kind
        }
    }

    /// Access as the caller established it. A post is always re-checked
    /// against the server copy in the sheet, whatever the caller believed.
    var access: ShareAccess {
        switch self {
        case .post: .checking
        case .content(let content): content.access
        case .profile(let identity, _, _, _):
            identity.isEmpty || identity.lowercased() == "me"
                ? .unavailable("Modula could not load this identity, so no link was made.") : .link
        case .module, .link: .link
        }
    }

    var subtitle: String? {
        switch self {
        case .profile(_, _, let handle, _): handle.map { "@\($0)" }
        case .post(_, let author, _, _): author.map { "by \($0)" }
        case .module(_, _, let publisher): publisher
        case .link(let url, _): url.host
        case .content(let content): content.subtitle
        }
    }

    var imageURL: URL? {
        switch self {
        case .profile(_, _, _, let avatar): avatar
        case .content(let content): content.imageURL
        case .post, .module, .link: nil
        }
    }

    var imageIsAvatar: Bool {
        switch self {
        case .profile: true
        case .content(let content): content.imageIsAvatar
        case .post, .module, .link: false
        }
    }

    static func from(_ ref: SharePayloadRef, ownIdentity: SharePayload? = nil) -> SharePayload {
        switch ref {
        case .profile(let id):
            if id.lowercased() == "me" { return ownIdentity ?? .myIdentityUnavailable }
            return .profile(identity: id, displayName: nil, handle: nil, avatarURL: nil)
        case .post(let id):
            return .post(id: id, authorName: nil, excerpt: nil, hasMedia: false)
        case .module(let id):
            return .content(.init(kind: .module, title: "Product", url: ModulaShareLink.module(id),
                                  access: .unavailable("Products are shared from the product itself, once Modula has the published record.")))
        case .link(let raw):
            // Never the home page in a link's clothing.
            guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return .content(.init(kind: .link, title: "Link", url: ModulaShareLink.base,
                                      access: .unavailable("That is not a web link Modula can share, so no link was made.")))
            }
            return .webLink(url)
        }
    }

    var canonicalURL: URL {
        switch self {
        case .profile(let identity, _, _, _):
            return ModulaShareLink.profile(identity)
        case .post(let id, _, _, _):
            return ModulaShareLink.post(id)
        case .module(let id, _, _):
            return ModulaShareLink.module(id)
        case .link(let url, _):
            return url
        case .content(let content):
            return content.url
        }
    }

    var title: String {
        switch self {
        case .profile(_, let name, let handle, _):
            return name ?? handle.map { "@\($0)" } ?? "Identity"
        case .post(_, let author, let excerpt, _):
            if let excerpt, !excerpt.isEmpty { return ModulaRichText.plainText(excerpt) }
            return author.map { "Post by \($0)" } ?? "Post"
        case .module(_, let name, _):
            return name ?? "Module"
        case .link(_, let title):
            return title ?? "Link"
        case .content(let content):
            return content.title
        }
    }
}

enum ShareDestinationKind: String, CaseIterable, Sendable, Hashable {
    case copyLink
    case messages
    case inMail
    case systemShare
    case saveToCollection
    case qr
}

struct ShareDestination: Identifiable, Sendable, Hashable {
    let kind: ShareDestinationKind
    let title: String
    let subtitle: String?
    let icon: SemanticIcon
    let availability: CommandAvailability

    var id: String { kind.rawValue }
}

enum ShareDestinationRegistry {
    static func destinations(
        for payload: SharePayload,
        messagingSend: Bool,
        inMailCompose: Bool,
        collectionsAvailable: Bool,
        access: ShareAccess? = nil
    ) -> [ShareDestination] {
        // Fail closed: while the audience is unchecked, or once it is
        // restricted, no link-shaped destination exists at all. Saving a
        // post to your own collection is not sharing, so it may remain.
        guard (access ?? payload.access).allowsLink else {
            if case .post = payload, collectionsAvailable, (access ?? payload.access).isKnownRestriction {
                return [.init(kind: .saveToCollection, title: "Save to Collection",
                              subtitle: "On This Device",
                              icon: .init("rectangle.stack.badge.plus"), availability: .available)]
            }
            return []
        }
        var items: [ShareDestination] = [
            .init(
                kind: .copyLink,
                title: "Copy Link",
                subtitle: "Canonical Modula URL",
                icon: .init("link"),
                availability: .available
            ),
            .init(
                kind: .systemShare,
                title: "System Share",
                subtitle: "Share outside Modula",
                icon: .init("square.and.arrow.up"),
                availability: .available
            )
        ]

        items.append(.init(
            kind: .messages,
            title: "Messages",
            subtitle: "Share with a Modula conversation",
            icon: .init("bubble.left.and.bubble.right"),
            availability: messagingSend ? .available : .unavailable
        ))
        items.append(.init(
            kind: .inMail,
            title: "In-Mail",
            subtitle: "Prefill a private letter",
            icon: .init("envelope"),
            availability: inMailCompose ? .available : .unavailable
        ))

        switch payload {
        case .post, .link:
            items.append(.init(
                kind: .saveToCollection,
                title: "Save to Collection",
                subtitle: collectionsAvailable ? "On This Device" : nil,
                icon: .init("rectangle.stack.badge.plus"),
                availability: collectionsAvailable ? .available : .unavailable
            ))
        case .profile, .module, .content:
            break
        }

        items.append(.init(
            kind: .qr,
            title: "QR Code",
            subtitle: "Show a scannable link",
            icon: .init("qrcode"),
            availability: .available
        ))

        return items.filter { $0.availability == .available }
    }
}

@MainActor
enum ShareCoordinator {
    static func copyLink(_ payload: SharePayload) -> String {
        payload.canonicalURL.absoluteString
    }

    static func systemShareItems(for payload: SharePayload) -> [Any] {
        [payload.canonicalURL]
    }

    static func inMailPrefill(for payload: SharePayload) -> InMailDraft {
        var draft = InMailDraft()
        draft.subject = payload.title
        draft.body = payload.canonicalURL.absoluteString
        return draft
    }

    nonisolated static func messageBodyFallback(for payload: SharePayload) -> String {
        payload.canonicalURL.absoluteString
    }
}

/// Text actually posted to a DM. The note is the person's words; the link is the canonical share URL.
enum ShareOutboundMessage {
    static func text(note: String, payload: SharePayload) -> String {
        let link = ShareCoordinator.messageBodyFallback(for: payload)
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return link }
        return trimmed + "\n" + link
    }
}

/// One client message id per share attempt — a recipient plus the exact
/// outbound text — for as long as the share sheet lives (audit 15).
///
/// The server dedupes a plaintext send on (conversation, sender,
/// clientMessageId) and returns the original message, without comparing
/// the text. That contract decides every rule here:
///
/// - A retry of the same recipient and same text reuses the id, so a send
///   that committed but lost its response is recognised, not duplicated.
///   The id is keyed by recipient, never by conversation, so it survives
///   the conversation being created or rediscovered between attempts.
/// - Changed text is a different attempt with a fresh id. Reusing the old
///   id would make the server answer with the earlier message and silently
///   drop the edit. Editing back to an earlier text reuses that text's id,
///   because that earlier send may still have committed unseen.
/// - Two recipients never share an id, even for identical text.
/// - A confirmed success forgets the attempt. Server dedupe has no expiry,
///   so keeping it would swallow a deliberate second share of the same
///   text to the same person later in the same sheet.
///
/// Deliberately sheet-lifetime only, never persisted and never derived
/// from the content: a durable or deterministic id would make every later
/// intentional reshare of the same link a silent no-op. The cost, stated
/// plainly, is that dismissing the sheet (or the app dying) after a lost
/// response and sharing again can still duplicate.
///
/// Plaintext only. The E2EE relay assigns envelope ids itself and accepts
/// no client identity, and a retry re-encrypts under an advanced ratchet,
/// so no id held here can dedupe an encrypted share. That needs a server
/// envelope identity first; see the audit 15 pull request.
struct ShareAttemptLedger: Equatable, Sendable {
    private struct Attempt: Hashable, Sendable {
        var recipientKey: String
        var text: String
    }

    private var ids: [Attempt: String] = [:]

    /// The text as it goes on the wire: MessagingStore trims before sending,
    /// so whitespace-only edits are the same message, not a new attempt.
    private static func attempt(recipientKey: String, text: String) -> Attempt {
        Attempt(
            recipientKey: recipientKey,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// The id for this recipient and text, minted on first use. `mint` is a
    /// test seam; production ids are UUIDs, inside the server's 8-64
    /// URL-safe character rule for clientMessageId.
    mutating func attemptID(
        recipientKey: String,
        text: String,
        mint: () -> String = { UUID().uuidString }
    ) -> String {
        let key = Self.attempt(recipientKey: recipientKey, text: text)
        if let existing = ids[key] { return existing }
        let minted = mint()
        ids[key] = minted
        return minted
    }

    /// Drops a confirmed attempt so an intentional reshare sends for real.
    /// Failures keep their id: a failure may only be a lost response.
    mutating func forget(recipientKey: String, text: String) {
        ids[Self.attempt(recipientKey: recipientKey, text: text)] = nil
    }
}

/// One person on the share sheet. `conversationID` is set only when a direct chat already exists.
struct ShareRecipient: Identifiable, Hashable, Sendable {
    let personID: String
    let handle: String
    let displayName: String
    let avatarURL: URL?
    let conversationID: ConversationID?

    var id: String { key }

    var key: String {
        let handle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !handle.isEmpty { return handle.lowercased() }
        return personID.lowercased()
    }

    var hasDirectChat: Bool { conversationID != nil }

    var subtitle: String {
        let who = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = who.isEmpty ? displayName : "@\(who)"
        return hasDirectChat ? label : "\(label) · Start a chat"
    }
}

enum ShareAudience {
    /// Direct chats first (they can take a message), then other real people who are not already listed.
    static func recipients(
        conversations: [Conversation],
        suggestions: [DiscoverPerson],
        ownID: String?,
        ownHandle: String?
    ) -> [ShareRecipient] {
        var ordered: [ShareRecipient] = []
        var seen = Set<String>()

        for conversation in conversations where isDirectMessage(conversation) {
            let others = others(in: conversation, ownID: ownID, ownHandle: ownHandle)
            for person in others {
                guard !ModulaFixtureFilter.isFixture(name: person.displayName, handle: person.handle) else { continue }
                let recipient = ShareRecipient(
                    personID: person.id,
                    handle: person.handle,
                    displayName: person.displayName.isEmpty ? conversation.title : person.displayName,
                    avatarURL: person.avatarURL,
                    conversationID: conversation.id
                )
                append(recipient, to: &ordered, seen: &seen)
            }
        }

        for person in suggestions {
            guard !isOwn(id: person.id, handle: person.handle, ownID: ownID, ownHandle: ownHandle) else { continue }
            guard !ModulaFixtureFilter.isFixture(name: person.displayName, handle: person.handle) else { continue }
            let match = directConversationID(matching: person.handle.isEmpty ? person.id : person.handle, in: conversations)
            let recipient = ShareRecipient(
                personID: person.id,
                handle: person.handle,
                displayName: person.displayName,
                avatarURL: person.avatarURL,
                conversationID: match
            )
            append(recipient, to: &ordered, seen: &seen)
        }
        return ordered
    }

    /// The 1:1 thread for a handle or id, using the same match the inbox already uses for direct chats.
    static func directConversationID(matching token: String, in conversations: [Conversation]) -> ConversationID? {
        let key = token.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !key.isEmpty else { return nil }
        return conversations.first { conversation in
            isDirectMessage(conversation) && conversation.participants.contains {
                $0.handle.lowercased() == key || $0.id.lowercased() == key
            }
        }?.id
    }

    static func isDirectMessage(_ conversation: Conversation) -> Bool {
        switch conversation.kind {
        case .group, .request:
            return false
        case .direct, .tempo:
            // Tempo Chat is a one-to-one chat with a lifetime; for
            // sharing it is a direct message like any other.
            return conversation.participants.count <= 2
        case .unknown:
            return conversation.participants.count <= 2 && !conversation.participants.isEmpty
        }
    }

    private static func others(in conversation: Conversation, ownID: String?, ownHandle: String?) -> [ConversationParticipant] {
        conversation.participants.filter {
            !isOwn(id: $0.id, handle: $0.handle, ownID: ownID, ownHandle: ownHandle)
        }
    }

    private static func isOwn(id: String, handle: String, ownID: String?, ownHandle: String?) -> Bool {
        if let ownID, !ownID.isEmpty, id.caseInsensitiveCompare(ownID) == .orderedSame { return true }
        let own = ownHandle?.trimmingCharacters(in: CharacterSet(charactersIn: "@")) ?? ""
        if !own.isEmpty, handle.caseInsensitiveCompare(own) == .orderedSame { return true }
        return false
    }

    private static func append(_ recipient: ShareRecipient, to ordered: inout [ShareRecipient], seen: inout Set<String>) {
        guard !recipient.key.isEmpty else { return }
        // The same person arrives twice with different halves of the
        // truth: a chat knows the conversation, Discover knows the photo.
        // Keep the first position, fill in what it was missing, so a real
        // avatar is never dropped in favour of initials.
        if let index = ordered.firstIndex(where: { $0.key == recipient.key
            || (!recipient.personID.isEmpty && $0.personID.lowercased() == recipient.personID.lowercased()) }) {
            let kept = ordered[index]
            ordered[index] = ShareRecipient(
                personID: kept.personID.isEmpty ? recipient.personID : kept.personID,
                handle: kept.handle.isEmpty ? recipient.handle : kept.handle,
                displayName: kept.displayName.isEmpty ? recipient.displayName : kept.displayName,
                avatarURL: kept.avatarURL ?? recipient.avatarURL,
                conversationID: kept.conversationID ?? recipient.conversationID)
            return
        }
        guard seen.insert(recipient.key).inserted else { return }
        if !recipient.personID.isEmpty { seen.insert(recipient.personID.lowercased()) }
        ordered.append(recipient)
    }
}
