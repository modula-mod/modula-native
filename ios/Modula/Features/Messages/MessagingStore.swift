import AVFoundation
import Foundation
import Observation
import UniformTypeIdentifiers
import SwiftUI

/// Audit I02: one chat send, detached from the composer the moment it is
/// taken. The attempt owns the exact text, the reply preview and the
/// idempotency key for its whole life, so a completion that arrives late
/// (success, failure, a paused E2EE key change) can only settle its own
/// bubble and can never read or write whatever is in the live draft by
/// then. A failed bubble carries all three fields, so a retry rebuilds
/// the same attempt instead of round-tripping through the draft store,
/// which used to clobber the next message being typed and drop the reply.
struct ChatSendAttempt: Equatable, Sendable {
    let text: String
    let replyTo: MessageReplyPreview?
    let clientMessageId: String?

    init(text: String, replyTo: MessageReplyPreview?, clientMessageId: String?) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.replyTo = replyTo
        self.clientMessageId = clientMessageId
    }

    /// The same logical send again, from its failed bubble. Nil for a
    /// bubble that is not a failed text send with its words still on it.
    init?(failed message: Message) {
        guard message.delivery == .failed, let draft = message.localDraft,
              !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.init(text: draft, replyTo: message.replyTo, clientMessageId: message.clientMessageId)
    }

    /// A reply target the plain route can resolve. An encrypted
    /// envelope or a local bubble is not a server message row, so a
    /// standard reply to one keeps its local preview and sends no
    /// target, rather than failing the whole message.
    static func plainReplyID(_ id: MessageID?) -> MessageID? {
        guard let id, !id.hasPrefix("e2ee-"), !id.hasPrefix("local-") else { return nil }
        return id
    }

    /// The reply id only goes on the wire when the server offers replies;
    /// the preview stays on the bubble either way, exactly as a first send.
    func wireDraft(conversation: ConversationID, replyAllowed: Bool) -> MessageDraft {
        MessageDraft(conversationID: conversation, text: text,
                     replyToID: replyAllowed ? Self.plainReplyID(replyTo?.id) : nil,
                     clientMessageId: clientMessageId)
    }

    func optimisticMessage(id: MessageID, conversation: ConversationID,
                           sender: ConversationParticipant, sentAt: Date = Date()) -> Message {
        Message(id: id, conversationID: conversation, sender: sender, body: .text(text),
                sentAt: sentAt, delivery: .sending, isOwn: true, localDraft: text,
                replyTo: replyTo, clientMessageId: clientMessageId)
    }
}


/// One person chosen for a new group, by the only identity the
/// groups route accepts: the handle. `handle` is canonical (trimmed,
/// no "@", lowercased) once it has been through
/// `GroupCreationRules.candidates`, because production resolves a
/// handle by exact lowercase match and one unresolved handle fails
/// the whole request (Andrei's phone, 2026-12-16: "Chat group
/// aren't working" — six 404s in the sanitized log).
struct GroupCreationCandidate: Equatable, Hashable, Sendable {
    let handle: String
    let displayName: String
}

/// How a group creation ended. Typed, so the picker can tell "ask
/// before leaving anyone out" from "nobody can be added" from a
/// plain failure, instead of reading a global error string that a
/// stale failure could be wearing.
enum GroupCreationOutcome: Equatable {
    /// The group exists. `notAdded` names everyone chosen who is
    /// not in it (empty on a clean bulk create); `interrupted` is
    /// true when a failure that is not about a person stopped the
    /// one-by-one adds partway, so the words never claim those
    /// people were refused.
    case created(conversation: Conversation, notAdded: [GroupCreationCandidate], interrupted: Bool)
    /// Someone chosen cannot be added and the server does not say
    /// who. Nothing was created and nobody is dropped until the
    /// person making the group says so.
    case needsConfirmation
    case nobodyAvailable([GroupCreationCandidate])
    case failed(String)
}

enum GroupCreationRules {
    static func canonicalHandle(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("@") { value.removeFirst() }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Selection order, one row per canonical handle. Suggested
    /// people and search hits are two lists with two id spaces, so
    /// the same person can arrive twice under different ids; the
    /// handle is the identity. Empty handles and the person making
    /// the group never go on the wire.
    static func candidates(_ people: [GroupCreationCandidate], ownHandle: String?) -> [GroupCreationCandidate] {
        let own = ownHandle.map(canonicalHandle)
        var seen: Set<String> = []
        var result: [GroupCreationCandidate] = []
        for person in people {
            let handle = canonicalHandle(person.handle)
            guard !handle.isEmpty, handle != own, seen.insert(handle).inserted else { continue }
            let name = person.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(GroupCreationCandidate(handle: handle, displayName: name.isEmpty ? handle : name))
        }
        return result
    }

    static func cleanTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A whitespace-only description is no description, not a
    /// description made of spaces.
    static func cleanDescription(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    /// The two answers production gives for a person who cannot be
    /// in the group: the handle does not resolve to an active
    /// account (404 NOT_FOUND, all-or-nothing, offender unnamed),
    /// or the pair is refused (403 FORBIDDEN). Both stay one
    /// generic truth on screen — which one it was is the other
    /// person's business, never disclosed.
    static func isRecipientUnavailable(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return false }
        switch api {
        case .rejected(404, "NOT_FOUND"), .rejected(403, "FORBIDDEN"): return true
        default: return false
        }
    }

    /// Messaging words for a group failure. Never the global
    /// FORBIDDEN copy, which is about module records and false
    /// here. `creationMayHaveLanded` marks a create whose answer
    /// never arrived: the group may exist, so the words say check
    /// Chats rather than inviting a duplicate.
    static func failureMessage(_ error: Error, creationMayHaveLanded: Bool = false,
                               fallback: String = "Couldn't create the group.") -> String {
        if isRecipientUnavailable(error) {
            return "That person can't be added to a group right now."
        }
        let check = creationMayHaveLanded
            ? " Check Chats before trying again, so you don't make the group twice."
            : " Try again in a moment."
        guard let api = error as? APIError else {
            return "Couldn't reach modula.\(check)"
        }
        switch api {
        case .unauthenticated:
            return "Sign in to modula to continue."
        case .accountChanged:
            return "The account changed, so this group was not finished here."
        case .routeNotFound:
            return "Group chats aren't available on this server yet."
        case .rejected(_, "VALIDATION_FAILED"):
            return "Check the details, then try again."
        case .rejected(429, _), .rejected(_, "RATE_LIMITED"), .rejected(_, "TOO_MANY_REQUESTS"):
            return "Too many attempts. Try again shortly."
        case .rejected(let status, _) where status >= 500:
            return "modula is having trouble right now.\(check)"
        default:
            return "\(fallback)\(check)"
        }
    }

    static func notAddedMessage(_ people: [GroupCreationCandidate], interrupted: Bool) -> String {
        let names = people.map(\.displayName).joined(separator: ", ")
        if interrupted {
            return "Group created, but adding people was interrupted. Not added: \(names). You can add them from Group info."
        }
        return "Couldn't add \(names). Everyone else is in."
    }

    static func nobodyAvailableMessage(_ people: [GroupCreationCandidate]) -> String {
        let names = people.map(\.displayName).joined(separator: ", ")
        if people.count == 1 {
            return "\(names) can't be added to a group right now, so no group was created."
        }
        return "None of the people you chose can be added to a group right now (\(names)), so no group was created."
    }
}

/// Group creation against the production contract, with the two
/// server calls injected so every ending is testable without a
/// server. Bulk first and atomic: one request with everyone, and
/// a recipient refusal creates nothing and drops nobody. The
/// one-by-one recovery runs only after the person making the
/// group agrees to it.
@MainActor
enum GroupCreationFlow {
    typealias Create = @MainActor ([String]) async throws -> Conversation
    typealias Add = @MainActor (ConversationID, String) async throws -> Void

    static func bulk(candidates: [GroupCreationCandidate], create: Create) async -> GroupCreationOutcome {
        guard !candidates.isEmpty else { return .failed("Choose at least one person.") }
        do {
            let conversation = try await create(candidates.map(\.handle))
            return .created(conversation: conversation, notAdded: [], interrupted: false)
        } catch {
            guard GroupCreationRules.isRecipientUnavailable(error) else {
                return .failed(GroupCreationRules.failureMessage(error, creationMayHaveLanded: true))
            }
            // One person chosen: there is no partial group to ask
            // about, and who it was is not a guess.
            return candidates.count == 1 ? .nobodyAvailable(candidates) : .needsConfirmation
        }
    }

    /// With consent: candidates in selection order, one seed
    /// member until a create lands, then the rest one by one. A
    /// recipient refusal skips that person and no one else; any
    /// other failure stops where it stands. Once the group exists
    /// it is never created again, however the adds end, so an
    /// interruption can never make a duplicate.
    static func withAvailable(candidates: [GroupCreationCandidate],
                              create: Create, add: Add) async -> GroupCreationOutcome {
        guard !candidates.isEmpty else { return .failed("Choose at least one person.") }
        var notAdded: Set<String> = []
        var seed: (index: Int, conversation: Conversation)?
        for (index, candidate) in candidates.enumerated() {
            do {
                seed = (index, try await create([candidate.handle]))
                break
            } catch {
                guard GroupCreationRules.isRecipientUnavailable(error) else {
                    return .failed(GroupCreationRules.failureMessage(error, creationMayHaveLanded: true))
                }
                notAdded.insert(candidate.handle)
            }
        }
        guard let seed else { return .nobodyAvailable(candidates) }
        var interrupted = false
        let rest = Array(candidates.dropFirst(seed.index + 1))
        for (index, candidate) in rest.enumerated() {
            do {
                try await add(seed.conversation.id, candidate.handle)
            } catch {
                if GroupCreationRules.isRecipientUnavailable(error) {
                    notAdded.insert(candidate.handle)
                } else {
                    // The group exists; this person and everyone
                    // after them were not reached, and the words
                    // say interrupted, not refused.
                    interrupted = true
                    for unreached in rest.dropFirst(index) { notAdded.insert(unreached.handle) }
                    break
                }
            }
        }
        return .created(conversation: seed.conversation,
                        notAdded: candidates.filter { notAdded.contains($0.handle) },
                        interrupted: interrupted)
    }
}

/// One thread load's identity. The sequence is per conversation and
/// only ever moves forward (it survives an account reset on purpose,
/// so a repository cache write can always tell a newer load from an
/// older one); the generation is the account the load began under.
/// A result may land only while both still match: a load that timed
/// out, was superseded, or began under the previous account is
/// discarded whole when it finally arrives.
struct ThreadLoadTicket: Equatable, Sendable {
    let sequence: Int
    let accountGeneration: Int
}

enum ThreadLoadPolicy {
    /// Total bound on one chat open / refresh, every leg together
    /// (queue, warm cache, switch history, page, envelopes). Each
    /// network leg alone allows a 20 s idle timeout and envelopes can
    /// be many serial pages, so without this the skeleton could stand
    /// for minutes with no error and no retry (Andrei's phone,
    /// 2026-12-16: 6 s and counting). Eight seconds is long enough
    /// for a slow mobile round trip plus a normal envelope pass, and
    /// short enough that a hung leg becomes a visible, retryable
    /// failure. Content already on screen is never taken away by it,
    /// and the open chat's poll rescues a slow envelope pass after.
    static let deadline: Duration = .seconds(8)
    static let timeoutMessage = "Messages are taking too long to load."

    static func mayLand(_ ticket: ThreadLoadTicket, currentSequence: Int?, accountGeneration: Int) -> Bool {
        ticket.sequence == currentSequence && ticket.accountGeneration == accountGeneration
    }
}

/// A real deadline for MainActor work. A task group is NOT one: the
/// group waits for its hung child on exit, so the "timeout" returns
/// only when the hung request does. Here the work and the clock are
/// unstructured tasks racing to claim one continuation, so this
/// returns at the deadline even if the underlying request never
/// answers. `onDeadline` runs synchronously on the main actor before
/// the work is cancelled, so the caller can invalidate the work's
/// ticket first and nothing the cancellation shakes loose can land.
/// Returns whether the work finished in time.
@MainActor
enum ModulaMainActorDeadline {
    static func run(
        after duration: Duration,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        onDeadline: @escaping @MainActor () -> Void,
        operation: @escaping @MainActor () async -> Void
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            let race = Race()
            let work = Task { @MainActor in
                await operation()
                if race.claim() { continuation.resume(returning: true) }
            }
            Task { @MainActor in
                await sleep(duration)
                if race.claim() {
                    onDeadline()
                    work.cancel()
                    continuation.resume(returning: false)
                }
            }
        }
    }

    @MainActor
    private final class Race {
        private var claimed = false
        func claim() -> Bool {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

@MainActor @Observable
final class MessagingStore {
    private let repository: GreenfieldMessagingRepository
    private let client: GreenfieldClient
    /// P14 composer swap: sends in E2EE-enabled direct chats route
    /// through E2EEService; every other send takes the plaintext path
    /// below unchanged. See E2EEComposerRouter.
    private let e2eeRouter: E2EEComposerRouter
    private(set) var capabilities: MessagingBackendCapabilities
    /// People typing in each open chat (`GET /v1/conversations/:id/typing`, v2 only).
    private(set) var typingPeople: [ConversationID: [ConversationParticipant]] = [:]
    private var lastTypingPing: [ConversationID: Date] = [:]
    private var probedV2 = false
    /// The capability probe in flight, if any. A failed probe clears
    /// it without setting `probedV2`, so the next open probes again
    /// instead of the session staying capability-less because one
    /// launch-time request hung or failed.
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    /// Thread loads (chat P0 freeze): one flight per conversation,
    /// the sequence each conversation's current load owns, and the
    /// chats whose next load must start fresh requests rather than
    /// rejoin a coalesced GET that already hung once.
    @ObservationIgnored private var threadLoadSequences: [ConversationID: Int] = [:]
    @ObservationIgnored private var threadLoadFlights: [ConversationID: ThreadLoadFlight] = [:]
    @ObservationIgnored private var threadLoadsNeedingFreshRequest: Set<ConversationID> = []
    /// Bound on one thread load; a var only so tests can shorten it.
    @ObservationIgnored var threadLoadDeadline: Duration = ThreadLoadPolicy.deadline
    #if DEBUG
    /// Test seam (DEBUG only): replaces a thread load's network legs
    /// (conversation, markRead, freshRequest, ticket), so the
    /// deadline / single-flight / late-landing state machine can be
    /// exercised with a hung leg and no network.
    @ObservationIgnored var threadLoadWorkOverride: (@MainActor (ConversationID, Bool, Bool, ThreadLoadTicket) async -> Void)?
    #endif

    private struct ThreadLoadFlight {
        let ticket: ThreadLoadTicket
        let markRead: Bool
        let task: Task<Void, Never>
    }

    /// Whether a thread load may still land anything for this chat.
    func mayLandThreadLoad(_ ticket: ThreadLoadTicket, for id: ConversationID) -> Bool {
        ThreadLoadPolicy.mayLand(ticket, currentSequence: threadLoadSequences[id],
                                 accountGeneration: accountGeneration)
    }

    private func mayLandThreadLoad(_ ticket: ThreadLoadTicket?, for id: ConversationID) -> Bool {
        ticket.map { mayLandThreadLoad($0, for: id) } ?? true
    }
    /// Device-only personal touches (never synced, never shown to the other person).
    private(set) var nicknames: [ConversationID: String] = MessagingLocalStore.dictionary("messages.nicknames.v1")
    private(set) var wallpapers: [ConversationID: String] = MessagingLocalStore.dictionary("messages.wallpapers.v1")
    private(set) var starredIDs: Set<MessageID> = Set(UserDefaults.standard.stringArray(forKey: "messages.starred.v1") ?? [])

    /// Island notifications (2026-12-16), injected by AppEnvironment so
    /// the store never retains it: what only the shell knows (gate, open
    /// chat, quiet), and where a vetted descriptor goes. Both nil in
    /// tests, which suppresses rather than guesses.
    @ObservationIgnored var islandHostContext: (@MainActor (ConversationID) -> IncomingMessageNotificationPolicy.HostContext)?
    @ObservationIgnored var onIncomingMessageNotification: (@MainActor (IncomingMessageNotification) -> Void)?

    private(set) var conversations: [Conversation] = [] {
        didSet { conversationsRevision &+= 1 }
    }
    /// Bumped on every `conversations` write; keys the inbox sort cache below.
    @ObservationIgnored private var conversationsRevision = 0
    /// Inbox redraws (typing, presence, unread ticks) used to re-sort every chat each time.
    @ObservationIgnored private var newestFirstCache: (revision: Int, sorted: [Conversation])?
    private(set) var conversationCursor: String?
    private(set) var conversationHasMore = false
    private(set) var conversationState: MessagingLoadState = .idle
    var conversationQuery = ""

    private(set) var threads: [ConversationID: [Message]] = [:] {
        didSet { chronologicalCache = [:] }
    }
    /// `messages(for:)` is read many times per chat render (list, header, typing, search);
    /// sorting the thread each time was measurable on long chats. Cleared on any thread write.
    @ObservationIgnored private var chronologicalCache: [ConversationID: [Message]] = [:]
    private(set) var threadCursors: [ConversationID: String?] = [:]
    private(set) var threadHasMore: [ConversationID: Bool] = [:]
    private(set) var threadState: [ConversationID: MessagingLoadState] = [:]
    /// Unsent text per chat. Persisted on this device so a half-written reply survives leaving the chat or
    /// relaunching (loss aversion: losing typed words feels worse than the effort of writing them).
    var drafts: [ConversationID: String] = MessagingDraftStore.load() {
        didSet { MessagingDraftStore.scheduleSave(drafts) }
    }
    /// Bumped by every account reset. A view that holds the previous
    /// account's words in its own state (the composer dock's field and
    /// sticker strip, a nickname editor) captures this when it loads, and
    /// its parting or debounced writes are refused once it no longer
    /// matches: clearing the store alone cannot stop a still-mounted view
    /// flushing the old account's draft back after the reset and the
    /// defaults purge, because the reset is exactly what makes its
    /// stored-versus-field comparison differ (PR 569 review blocker).
    private(set) var accountGeneration = 0

    /// The one draft write for view-owned composer state. Fail closed:
    /// a write begun under a previous account generation never lands,
    /// so it can neither restore that account's words or sticker tokens
    /// for the next account nor schedule them back into
    /// messages.drafts.v1. Returns whether the write landed.
    @discardableResult
    func writeDraft(_ value: String, for id: ConversationID, generation: Int) -> Bool {
        guard generation == accountGeneration else { return false }
        if drafts[id] ?? "" != value { drafts[id] = value }
        return true
    }

    /// Whether work begun under `generation` may still land. The reset
    /// clears the store, but it cannot cancel a request already in
    /// flight, so every landing after an await re-asks this (PR 636
    /// review blocker).
    func isCurrentAccountGeneration(_ generation: Int) -> Bool {
        generation == accountGeneration
    }

    /// The one privacy-response write for a patch begun under
    /// `generation` (its success, or the fresh copy a 409 fetches).
    /// Refused once the account has changed: landing it would mark the
    /// previous account's receipt/typing settings loaded on the next
    /// account, which `loadPrivacyIfNeeded` then trusts all session.
    @discardableResult
    func landPrivacyResponse(_ response: MessagingPrivacy, markLoaded: Bool, generation: Int) -> Bool {
        guard isCurrentAccountGeneration(generation) else { return false }
        privacy = response
        if markLoaded { privacyState = .loaded }
        return true
    }

    /// A privacy patch's error banner, refused on the same terms: the
    /// next account is not shown the previous account's failure.
    @discardableResult
    func landPrivacyError(_ message: String, generation: Int) -> Bool {
        guard isCurrentAccountGeneration(generation) else { return false }
        actionError = message
        return true
    }

    /// The one write of a merged encrypted batch begun under
    /// `generation`: the applied-control record and the thread itself,
    /// together or not at all. Refused once the account has changed, so
    /// a batch received (or voice-fetched) across a switch cannot
    /// resurrect the previous account's thread after the reset cleared
    /// it, nor persist its control envelopes.
    @discardableResult
    func landEncryptedMerge(_ result: E2EEEnvelopeMerger.Result, into id: ConversationID, generation: Int) -> Bool {
        guard isCurrentAccountGeneration(generation) else { return false }
        if !result.newlyAppliedControlEnvelopeIDs.isEmpty {
            E2EEAppliedControlStore.recordApplied(result.newlyAppliedControlEnvelopeIDs, conversationID: id)
        }
        if result.changed { threads[id] = MessagingOrdering.messagesChronological(result.items) }
        return true
    }

    /// Chats pinned to the top of the inbox. Device-only: Greenfield has no conversation pin route.
    private(set) var pinnedIDs: [ConversationID] = MessagingPinStore.load()
    /// Device-only archive list. The mute/archive route already exists; the client previously dropped
    /// archived chats from memory, so they could not be opened again. IDs and a light snapshot stay local.
    private var archivedIDs: Set<ConversationID> = MessagingIDSetStore.load("messages.archived.v1")
    private var archivedSnapshots: [ConversationID: MessagingArchivedSnapshot] = MessagingArchiveSnapshotStore.load()
    /// Device-only hidden chats, revealed after Face ID / device passcode in the current session.
    private var hiddenIDs: Set<ConversationID> = MessagingIDSetStore.load("messages.hidden.v1")
    private(set) var hiddenUnlockedThisSession = false
    /// Find 455: the notification level each hidden chat had before it
    /// was locked, so unlocking restores it instead of guessing.
    private var hiddenPriorLevels: [ConversationID: String] = MessagingLocalStore.dictionary("messages.hiddenPriorLevels.v1")
    /// Hide/unhide in flight: the optimistic level of an unconfirmed
    /// change must never let a second tap hide on its word.
    private var hiddenTransitions: Set<ConversationID> = []
    /// Device-only folder name per conversation (never synced).
    private var folderAssignments: [ConversationID: String] = MessagingLocalStore.dictionary("messages.folders.v1")
    /// Local unmute deadlines for timed mute. The server mute flag is still boolean.
    private var muteUntil: [ConversationID: Date] = MessagingDateStore.load("messages.muteUntil.v1")
    private(set) var sendingIDs: Set<MessageID> = []
    /// Find 492: opt-in undo-send grace. Held text lives only in the
    /// Keychain outbox on this iPhone until dispatch; an entry found
    /// dispatching after a relaunch is uncertain, never auto-resent.
    private(set) var graceOutbox: [ChatGraceOutboxEntry] = ChatGraceOutboxEntry.recovered(ChatGraceOutboxStore.load())
    @ObservationIgnored private var graceTasks: [String: Task<Void, Never>] = [:]
    /// Attachments waiting in each composer (2026-12-14). In memory
    /// plus account-scoped files, never in the draft store: a draft's
    /// words survive relaunch, a staged photo honestly does not, and
    /// the strip says so while it is staged.
    private(set) var stagedChatAttachments: [ConversationID: [ChatStagedAttachment]] = [:]
    /// Upload fraction per sending media bubble, bytes-weighted across
    /// its files. Absent once the send settles.
    private(set) var chatMediaProgress: [MessageID: Double] = [:]
    /// The attempts behind sending and failed media bubbles, so cancel
    /// reaches the upload and retry is the same logical send.
    @ObservationIgnored private var chatMediaAttempts: [MessageID: ChatMediaAttempt] = [:]
    @ObservationIgnored private var chatMediaTasks: [MessageID: Task<MessageID?, Never>] = [:]
    /// Attachment downloads and decrypts in flight, so an account
    /// change cancels them as well as refusing their landings: a tile
    /// fetch is the previous account plaintext on its way to disk.
    @ObservationIgnored private var chatAttachmentFetchTasks: [UUID: Task<URL, Error>] = [:]
    /// People blocked in this session. The server is authoritative and
    /// its 403s are mapped honestly; this only stops the composer
    /// offering doors it already knows are shut. In memory only, so it
    /// can never outlive the account that blocked them.
    private(set) var blockedParticipantIDs: Set<String> = []
    /// Audit I02: the words of an edit the server did not accept, keyed by
    /// conversation and message. Held here, never written back into the
    /// live draft, so a late failure cannot replace the next message being
    /// typed; choosing Edit on that message again loads them. In memory
    /// only, like a failed bubble, and dropped on success, on cancelling
    /// the edit, and on an account change.
    private var failedEditTexts: [String: String] = [:]

    private(set) var requests: [MessageRequest] = []
    private(set) var requestState: MessagingLoadState = .idle
    private(set) var requestBusyIDs: Set<String> = []

    /// Server-owned unread total. Never summed from loaded rows.
    private(set) var accountUnreadCount: Int?
    private(set) var actionError: String? {
        didSet {
            // Every direct assignment elsewhere in the store is an
            // unscoped error; only setActionError may keep a scope,
            // so a later load failure can never wear an old chat's id.
            if !isSettingScopedActionError { actionErrorConversationID = nil }
        }
    }
    @ObservationIgnored private var isSettingScopedActionError = false
    /// The chat a scoped actionError belongs to, when it has one.
    /// ConversationView renders the error in that thread (chat P0:
    /// send failures used to be set here and shown nowhere in the
    /// chat), and a scoped error never leaks into another thread.
    private(set) var actionErrorConversationID: ConversationID?
    /// Automatic E2EE enrolment failure, shown in messaging instead
    /// of swallowed. Cleared by the next successful repair.
    private(set) var e2eeEnrolmentError: String?
    /// Durable encrypted text waiting on this iPhone, current account
    /// only. The Keychain store is the truth; this is its loaded copy.
    private(set) var e2eeQueuedTexts: [E2EEQueuedText] = []
    @ObservationIgnored private var e2eeQueueAccountID: String?
    /// This account's real actor ids once known, so views can resolve
    /// the one non-self participant without guessing.
    private(set) var e2eeOwnActorIDs: Set<String> = []
    @ObservationIgnored private var e2eeLifecycleTask: Task<Void, Never>?
    /// Account whose enrolment and maintenance already succeeded this
    /// launch, so opening messaging again is a repair only after a
    /// failure, never a key-count request every time.
    @ObservationIgnored private var e2eeLifecycleAccountID: String?
    /// Durable switch history per chat, once read. A missing key is
    /// "not read yet, or the read failed"; an empty list is the
    /// server saying no switch was ever recorded. The history guard
    /// needs that distinction.
    private(set) var encryptionEvents: [ConversationID: [E2EEEncryptionEvent]] = [:]
    /// Chats whose mode is being switched right now. Sends refuse
    /// for the moment rather than race the flip, and a payload that
    /// lands during it cannot rewrite the mode.
    private(set) var encryptionSwitchBusyIDs: Set<ConversationID> = []
    /// Bumped when a switch starts, so a fetch that began before it
    /// can be recognised when its older answer lands after it.
    @ObservationIgnored private var encryptionSwitchRevisions: [ConversationID: Int] = [:]
    /// Local bubbles written while their chat was encrypted but not
    /// in the durable text queue (a voice note, a text whose remote
    /// could not be resolved). In memory, like the bubbles: a retry
    /// after a switch to standard refuses instead of sending them
    /// in the clear under a bare "Retry".
    @ObservationIgnored private var encryptedLocalMessageIDs: Set<MessageID> = []

    func setActionError(_ message: String, conversationID: ConversationID?) {
        isSettingScopedActionError = true
        actionError = message
        isSettingScopedActionError = false
        actionErrorConversationID = conversationID
    }

    private(set) var privacy = MessagingPrivacy()
    private(set) var privacyState: MessagingLoadState = .idle
    private(set) var presenceByActor: [String: PresenceItem] = [:]
    private(set) var groups: [ConversationID: GroupDetail] = [:]
    private(set) var historyHits: [HistorySearchHit] = []
    private(set) var historyHasMore = false
    private(set) var historyCursor: String?
    private(set) var historyState: MessagingLoadState = .idle
    private(set) var historyQuery = ""
    /// In-chat history search (one conversation): same endpoint as the inbox
    /// history search, scoped with conversationId. The conversationID is kept
    /// alongside the hits so a chat switch can't show another chat's results.
    private(set) var threadSearchHits: [HistorySearchHit] = []
    private(set) var threadSearchHasMore = false
    private(set) var threadSearchCursor: String?
    private(set) var threadSearchState: MessagingLoadState = .idle
    private(set) var threadSearchQuery = ""
    private(set) var threadSearchConversationID: ConversationID?
    private(set) var reactionDetails: [MessageID: [MessageReactionDetail]] = [:]
    private(set) var receiptsByMessage: [MessageID: MessageReceipts] = [:]
    private(set) var realtimeConnected = false
    /// Posts whose comments the socket confirmed live (`post.subscribed`). Comments sheets pause
    /// their REST poll only for these; everything else keeps polling.
    private(set) var livePostIDs: Set<String> = []
    /// Bumped on every `post.comment.*` event for a post (ids only; the sheet refetches).
    private(set) var postCommentPulse: [String: Int] = [:]
    /// Latest counts from `post.engagement` (only the fields the server sent).
    private(set) var postEngagement: [String: PostEngagementCounts] = [:]
    /// Bumped on `story.reaction` for my story items; the open viewers sheet refetches.
    private(set) var storyReactionPulse: [String: Int] = [:]
    private var realtime: MessagingRealtimeClient?
    private var presenceHeartbeatTask: Task<Void, Never>?
    /// Coalesces duplicate share requests for the same recipient and first
    /// message while GreenField atomically creates or reuses the direct thread.
    private var startingConversations: [String: Task<Conversation, Error>] = [:]

    init(client: GreenfieldClient, capabilities: MessagingBackendCapabilities = .production) {
        self.client = client
        self.repository = GreenfieldMessagingRepository(client: client, capabilities: capabilities)
        self.e2eeRouter = E2EEComposerRouter.live(client: client)
        var caps = capabilities
        caps.report = true
        caps.block = true
        self.capabilities = caps
    }

    func isPinned(_ id: ConversationID) -> Bool { pinnedIDs.contains(id) }

    func togglePin(_ id: ConversationID) {
        let pin = !pinnedIDs.contains(id)
        let before = pinnedIDs
        if let i = pinnedIDs.firstIndex(of: id) { pinnedIDs.remove(at: i) }
        else { pinnedIDs.insert(id, at: 0); if pinnedIDs.count > MessagingPinStore.limit { pinnedIDs.removeLast() } }
        MessagingPinStore.save(pinnedIDs)
        // Messaging features 4: chat pins sync per user when the server offers them.
        guard capabilities.features4.chatPins else { return }
        Task {
            do { _ = try await repository.setChatPinned(conversation: id, pinned: pin) }
            catch {
                pinnedIDs = before
                MessagingPinStore.save(before)
                actionError = "Couldn't \(pin ? "pin" : "unpin") this chat."
            }
        }
    }

    // MARK: Messaging features 4

    /// Message pins per chat (server list, newest first). Only filled when `pinnedMessages` is on.
    private(set) var pinnedMessages: [ConversationID: [PinnedMessagePreview]] = [:]
    /// Scheduled (sender-only), quick replies, folders, saved list, in-chat system notes.
    private(set) var scheduledByConversation: [ConversationID: [ScheduledMessage]] = [:]
    private(set) var quickReplies: [QuickReply] = []
    private(set) var serverFolders: [ChatFolder] = []
    private(set) var savedItems: [SavedMessageItem] = []
    private(set) var savedCursor: String?
    private(set) var savedLoading = false
    private(set) var systemNotes: [ConversationID: [MessagingSystemNote]] = [:]
    private static let folderMigrationKey = "messages.folders.migrated.v1"
    private static let chatPinMigrationKey = "messages.pins.migrated.v1"

    /// Server becomes the source of truth for chat pins; local pins are POSTed once first.
    private func adoptServerChatPins(_ items: [Conversation]) {
        guard capabilities.features4.chatPins else { return }
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.chatPinMigrationKey) {
            defaults.set(true, forKey: Self.chatPinMigrationKey)
            let local = pinnedIDs
            Task { for id in local.reversed() { _ = try? await repository.setChatPinned(conversation: id, pinned: true) } }
            return
        }
        let server = items.filter(\.serverPinned)
            .sorted { ($0.serverPinnedAt ?? .distantPast) > ($1.serverPinnedAt ?? .distantPast) }
            .map(\.id)
        let seen = Set(items.map(\.id))
        // Keep pins for chats not in this page (pagination), replace the rest with the server's view.
        let kept = pinnedIDs.filter { !seen.contains($0) }
        let merged = server + kept
        if merged != pinnedIDs { pinnedIDs = merged; MessagingPinStore.save(merged) }
    }

    func isMessagePinned(_ message: Message) -> Bool {
        pinnedMessages[message.conversationID]?.contains { $0.messageID == message.id } == true
    }

    func loadMessagePins(_ conversation: ConversationID) async {
        guard capabilities.features4.pinnedMessages else { return }
        if let pins = try? await repository.pinnedMessages(conversation: conversation) { pinnedMessages[conversation] = pins }
    }

    func toggleMessagePin(_ message: Message) async {
        guard capabilities.features4.pinnedMessages else { return }
        let pin = !isMessagePinned(message)
        let before = pinnedMessages[message.conversationID] ?? []
        let preview = PinnedMessagePreview(messageID: message.id, text: message.body.text, senderName: message.sender.displayName)
        pinnedMessages[message.conversationID] = pin ? [preview] + before : before.filter { $0.messageID != message.id }
        do { try await repository.setMessagePinned(conversation: message.conversationID, message: message.id, pinned: pin) }
        catch {
            pinnedMessages[message.conversationID] = before
            actionError = Self.f4Error(error, fallback: pin ? "Couldn't pin this message." : "Couldn't unpin this message.")
        }
    }

    /// Saved = the existing star, synced to the server when `savedMessages` is on.
    func toggleSaved(_ message: Message) {
        let save = !starredIDs.contains(message.id)
        toggleStar(message.id)
        guard capabilities.features4.savedMessages else { return }
        Task {
            do { try await repository.setMessageSaved(conversation: message.conversationID, message: message.id, saved: save) }
            catch { toggleStar(message.id); actionError = "Couldn't update Saved." }
        }
    }

    func editHistory(_ message: Message) async -> [MessageEditVersion]? {
        guard capabilities.features4.editHistory else { return nil }
        return try? await repository.editHistory(conversation: message.conversationID, message: message.id)
    }

    /// True only when the server confirmed exactly this level.
    /// Capabilities not loaded, a chat not in the list, a failed
    /// request or a different level echoed back are all false, so a
    /// caller that needs the change (hiding) can refuse without it.
    @discardableResult
    func setNotificationLevel(_ conversation: ConversationID, level: String) async -> Bool {
        guard capabilities.features4.notificationLevels.contains(level),
              let index = conversations.firstIndex(where: { $0.id == conversation }) else { return false }
        let before = conversations[index].notificationLevel
        conversations[index].notificationLevel = level
        do {
            let saved = try await repository.setNotificationLevel(conversation: conversation, level: level)
            if let i = conversations.firstIndex(where: { $0.id == conversation }) { conversations[i].notificationLevel = saved }
            guard saved == level else {
                actionError = "Couldn't change notifications."
                return false
            }
            return true
        } catch {
            if let i = conversations.firstIndex(where: { $0.id == conversation }) { conversations[i].notificationLevel = before }
            actionError = "Couldn't change notifications."
            return false
        }
    }

    func setDisappearing(_ conversation: ConversationID, ttlSeconds: Int?) async {
        guard capabilities.features4.disappearing else { return }
        do {
            let ttl = try await repository.setDisappearing(conversation: conversation, ttlSeconds: ttlSeconds)
            noteDisappearingChange(conversation, ttl: ttl)
        } catch {
            actionError = Self.f4Error(error, fallback: "Couldn't change disappearing messages.")
        }
    }

    /// In-chat system row when the shared timer changes (local action or `conversation.updated` reason disappearing).
    private func noteDisappearingChange(_ conversation: ConversationID, ttl: Int?) {
        guard let i = conversations.firstIndex(where: { $0.id == conversation }) else { return }
        guard conversations[i].disappearingTtlSeconds != ttl else { return }
        conversations[i].disappearingTtlSeconds = ttl
        systemNotes[conversation, default: []].append(MessagingSystemNote(text: DisappearingNote.text(ttlSeconds: ttl), at: Date()))
    }

    /// Branch on status + code, never on the message (contract conventions).
    nonisolated static func f4Error(_ error: Error, fallback: String) -> String {
        guard case APIError.rejected(let status, let code) = error else { return fallback }
        switch (status, code) {
        case (403, "CAPABILITY_DISABLED"): return "This isn't available right now."
        case (403, _): return "Only group admins can change this."
        case (409, _): return "You've reached the limit for this."
        case (404, _): return "This chat or message isn't available."
        default: return fallback
        }
    }

    // MARK: Scheduled messages

    /// Audit R1 (fix round, blocker B2): the honest refusal used by every
    /// scheduled-send entry point in a conversation treated as encrypted.
    /// Scheduling is impossible there by construction: a scheduled message
    /// has to be held until its send time, and for the server-scheduled
    /// path the holder is the server, which would have to hold the text
    /// unencrypted. The local on-device schedule path is refused with the
    /// same copy for consistency, and its dispatcher flags pre-existing
    /// items instead of sending them (see MessagingExtras.dispatchDue).
    static let schedulingUnavailableInEncryptedChat = "Scheduling isn't available in encrypted chats. A scheduled message would have to be kept unencrypted until it's sent, so messages in this chat can only be sent straight away."

    func scheduled(for conversation: ConversationID) -> [ScheduledMessage] {
        (scheduledByConversation[conversation] ?? []).filter(\.isOpen).sorted { $0.sendAt < $1.sendAt }
    }

    func loadScheduled(_ conversation: ConversationID) async {
        guard capabilities.features4.scheduled else { return }
        if let items = try? await repository.scheduledMessages(conversation: conversation) { scheduledByConversation[conversation] = items }
    }

    @discardableResult
    func schedule(_ text: String, in conversation: ConversationID, at date: Date) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard capabilities.features4.scheduled, !body.isEmpty else { return false }
        // Audit R1 (fix round, blocker B2): the schedule endpoint stores
        // the message text on the server until send time, so scheduling
        // in a conversation treated as encrypted would put plaintext on
        // the server. Refuse under the same routing rule as every send.
        guard !isTreatedAsEncrypted(conversation), !encryptionSwitchBusyIDs.contains(conversation) else {
            actionError = Self.schedulingUnavailableInEncryptedChat
            return false
        }
        do {
            if let item = try await repository.schedule(conversation: conversation, text: body, sendAt: date) {
                scheduledByConversation[conversation, default: []].append(item)
            } else { await loadScheduled(conversation) }
            HapticEngine.shared.play(.success)
            return true
        } catch {
            actionError = Self.f4Error(error, fallback: "Couldn't schedule this message.")
            return false
        }
    }

    func updateScheduled(_ item: ScheduledMessage, text: String?, sendAt: Date?) async {
        // Audit R1 (fix round, blocker B2): editing or retiming a server
        // scheduled message in a now-encrypted conversation would keep
        // (or newly put) plaintext on the server. Refuse; cancelling the
        // item stays allowed, since that removes the stored text.
        guard !isTreatedAsEncrypted(item.conversationID), !encryptionSwitchBusyIDs.contains(item.conversationID) else {
            actionError = Self.schedulingUnavailableInEncryptedChat
            return
        }
        do {
            let updated = try await repository.updateScheduled(conversation: item.conversationID, id: item.id, text: text, sendAt: sendAt)
            replaceScheduled(updated ?? item)
        } catch { actionError = Self.f4Error(error, fallback: "Couldn't update the scheduled message.") }
    }

    func cancelScheduled(_ item: ScheduledMessage) async {
        let before = scheduledByConversation[item.conversationID] ?? []
        scheduledByConversation[item.conversationID] = before.filter { $0.id != item.id }
        do { try await repository.cancelScheduled(conversation: item.conversationID, id: item.id) }
        catch {
            scheduledByConversation[item.conversationID] = before
            actionError = Self.f4Error(error, fallback: "Couldn't delete the scheduled message.")
        }
    }

    func sendScheduledNow(_ item: ScheduledMessage) async {
        // Audit R1 (fix round, blocker B2): an item scheduled before its
        // conversation became treated as encrypted must not now be
        // delivered as a plaintext server message. Refuse honestly; the
        // user can cancel it (which deletes the stored text) or send the
        // message again straight away through the encrypted path.
        guard !isTreatedAsEncrypted(item.conversationID), !encryptionSwitchBusyIDs.contains(item.conversationID) else {
            actionError = Self.schedulingUnavailableInEncryptedChat
            return
        }
        do {
            if let updated = try await repository.sendScheduledNow(conversation: item.conversationID, id: item.id) { replaceScheduled(updated) }
            await refreshThread(item.conversationID)
        } catch { actionError = Self.f4Error(error, fallback: "Couldn't send it now.") }
    }

    private func replaceScheduled(_ item: ScheduledMessage) {
        var list = scheduledByConversation[item.conversationID] ?? []
        if let i = list.firstIndex(where: { $0.id == item.id }) { list[i] = item } else { list.append(item) }
        scheduledByConversation[item.conversationID] = list
    }

    // MARK: Quick replies

    func loadQuickReplies() async {
        guard capabilities.features4.quickReplies else { return }
        if let items = try? await repository.quickReplies() { quickReplies = items }
    }

    @discardableResult
    func saveQuickReply(id: String?, shortcut: String, text: String) async -> Bool {
        guard capabilities.features4.quickReplies, QuickReplyMatcher.isValidShortcut(shortcut),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        do {
            if let saved = try await repository.saveQuickReply(id: id, shortcut: shortcut, text: text) {
                quickReplies.removeAll { $0.id == saved.id }
                quickReplies.append(saved)
                quickReplies.sort { $0.shortcut < $1.shortcut }
            }
            return true
        } catch {
            if case APIError.rejected(409, _) = error { actionError = "That shortcut is taken, or you've hit the limit." }
            else { actionError = Self.f4Error(error, fallback: "Couldn't save the quick reply.") }
            return false
        }
    }

    func deleteQuickReply(_ reply: QuickReply) async {
        let before = quickReplies
        quickReplies.removeAll { $0.id == reply.id }
        do { try await repository.deleteQuickReply(id: reply.id) }
        catch { quickReplies = before; actionError = Self.f4Error(error, fallback: "Couldn't delete the quick reply.") }
    }

    // MARK: Chat folders (server)

    func loadFolders() async {
        guard capabilities.features4.chatFolders else { return }
        guard let items = try? await repository.folders() else { return }
        serverFolders = MessagingFeatures4Decoder.sorted(items)
        await migrateLocalFoldersOnce()
    }

    /// Contract: POST each device-local folder once, then the server is the source of truth.
    private func migrateLocalFoldersOnce() async {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.folderMigrationKey) else { return }
        defaults.set(true, forKey: Self.folderMigrationKey)
        var grouped: [String: [ConversationID]] = [:]
        for (id, name) in folderAssignments where !name.isEmpty { grouped[name, default: []].append(id) }
        let existing = Set(serverFolders.map { $0.name.lowercased() })
        var order = (serverFolders.map(\.sortOrder).max() ?? -1) + 1
        for name in grouped.keys.sorted() where !existing.contains(name.lowercased()) {
            let ids = Array((grouped[name] ?? []).prefix(200))
            if let folder = try? await repository.createFolder(name: String(name.prefix(32)), emoji: nil,
                                                              conversationIDs: ids, sortOrder: min(order, 1000)) {
                serverFolders.append(folder)
                order += 1
            }
        }
        serverFolders = MessagingFeatures4Decoder.sorted(serverFolders)
    }

    @discardableResult
    func createFolder(name: String, emoji: String?, conversationIDs: [ConversationID] = []) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard capabilities.features4.chatFolders, (1...32).contains(trimmed.count) else { return false }
        do {
            let order = min((serverFolders.map(\.sortOrder).max() ?? -1) + 1, 1000)
            if let folder = try await repository.createFolder(name: trimmed, emoji: emoji, conversationIDs: conversationIDs, sortOrder: order) {
                serverFolders = MessagingFeatures4Decoder.sorted(serverFolders + [folder])
            }
            return true
        } catch { actionError = Self.f4Error(error, fallback: "Couldn't create the folder."); return false }
    }

    func renameFolder(_ folder: ChatFolder, to name: String, emoji: String?) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...32).contains(trimmed.count) else { return }
        let cleanEmoji: String? = (emoji?.isEmpty ?? true) ? nil : emoji
        do {
            let updated = try await repository.updateFolder(id: folder.id, name: trimmed, emoji: .some(cleanEmoji))
            adoptFolder(updated)
        } catch { actionError = Self.f4Error(error, fallback: "Couldn't rename the folder.") }
    }

    /// Generation is passed by callers whose edit was assembled under one
    /// account (the folder picker parting edit, an inbox menu tap): the
    /// check lives here, not only at the call site, so a reset landing
    /// between the caller guard and this Task running still stops the
    /// request, and a reset during the request stops its result or its
    /// error landing on the next account.
    func setFolderChats(_ folder: ChatFolder, _ ids: [ConversationID], generation: Int? = nil) async {
        guard generation == nil || generation == accountGeneration else { return }
        do {
            let updated = try await repository.updateFolder(id: folder.id, conversationIDs: Array(ids.prefix(200)))
            guard generation == nil || generation == accountGeneration else { return }
            adoptFolder(updated)
        } catch {
            guard generation == nil || generation == accountGeneration else { return }
            actionError = Self.f4Error(error, fallback: "Couldn't update the folder.")
        }
    }

    private func adoptFolder(_ folder: ChatFolder?) {
        guard let folder, let i = serverFolders.firstIndex(where: { $0.id == folder.id }) else { return }
        serverFolders[i] = folder
    }

    func deleteFolder(_ folder: ChatFolder) async {
        let before = serverFolders
        serverFolders.removeAll { $0.id == folder.id }
        do { try await repository.deleteFolder(id: folder.id) }
        catch { serverFolders = before; actionError = Self.f4Error(error, fallback: "Couldn't delete the folder.") }
    }

    /// Reorder = rewrite sortOrder 0…n, PATCHing only the folders whose order changed.
    func moveFolders(from source: IndexSet, to destination: Int) async {
        var list = serverFolders
        list.move(fromOffsets: source, toOffset: destination)
        let reordered = list.enumerated().map { pair -> ChatFolder in var f = pair.element; f.sortOrder = pair.offset; return f }
        let changed = reordered.filter { f in serverFolders.first { $0.id == f.id }?.sortOrder != f.sortOrder }
        serverFolders = reordered
        for folder in changed { _ = try? await repository.updateFolder(id: folder.id, sortOrder: folder.sortOrder) }
    }

    // MARK: Forward / theme / saved

    func forward(_ message: Message, to targets: [ConversationID]) async -> [ForwardResult] {
        let f4 = capabilities.features4
        guard f4.forwarding, !targets.isEmpty else { return [] }
        let capped = Array(targets.prefix(f4.forwardingMaxTargets))
        do { return try await repository.forward(conversation: message.conversationID, message: message.id, to: capped) }
        catch {
            let reason = Self.f4Error(error, fallback: "Couldn't forward.")
            return capped.map { ForwardResult(conversationID: $0, ok: false, reason: reason) }
        }
    }

    func theme(for conversation: ConversationID) -> String? {
        guard !capabilities.features4.chatThemes.isEmpty else { return nil }
        return self.conversation(id: conversation)?.theme
    }

    /// Returns an error line for the picker (403 = group admins only), or nil on success.
    func setTheme(_ theme: String, for conversation: ConversationID) async -> String? {
        guard capabilities.features4.chatThemes.contains(theme) else { return "That theme isn't available." }
        guard let i = conversations.firstIndex(where: { $0.id == conversation }) else { return nil }
        let before = conversations[i].theme
        conversations[i].theme = theme == "default" ? nil : theme
        do {
            let saved = try await repository.setTheme(conversation: conversation, theme: theme)
            if let j = conversations.firstIndex(where: { $0.id == conversation }) { conversations[j].theme = saved }
            return nil
        } catch {
            if let j = conversations.firstIndex(where: { $0.id == conversation }) { conversations[j].theme = before }
            return Self.f4Error(error, fallback: "Couldn't change the theme.")
        }
    }

    func loadSaved(reset: Bool) async {
        guard capabilities.features4.savedMessages, !savedLoading, reset || savedCursor != nil else { return }
        savedLoading = true
        defer { savedLoading = false }
        guard let page = try? await repository.savedMessages(cursor: reset ? nil : savedCursor) else { return }
        let known = Set(savedItems.map(\.id))
        savedItems = reset ? page.items : savedItems + page.items.filter { !known.contains($0.id) }
        savedCursor = page.next
    }

    func unsave(_ item: SavedMessageItem) async {
        let before = savedItems
        savedItems.removeAll { $0.id == item.id }
        if starredIDs.contains(item.messageID) { toggleStar(item.messageID) }
        do { try await repository.setMessageSaved(conversation: item.conversationID, message: item.messageID, saved: false) }
        catch { savedItems = before; actionError = Self.f4Error(error, fallback: "Couldn't remove from Saved.") }
    }


    func dropMessages(_ ids: [MessageID], in conversation: ConversationID) {
        let drop = Set(ids)
        guard !drop.isEmpty, let thread = threads[conversation] else { return }
        threads[conversation] = thread.filter { !drop.contains($0.id) }
        if var pins = pinnedMessages[conversation] { pins.removeAll { drop.contains($0.messageID) }; pinnedMessages[conversation] = pins }
    }

    func draftPreview(for id: ConversationID) -> String? {
        let text = (drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    var visibleConversations: [Conversation] {
        inboxConversations(includeArchived: false, includeHidden: false)
    }

    /// The Board's chats: the inbox as it is, never narrowed by whatever
    /// is typed in the inbox search field, and never archived or hidden.
    var boardConversations: [Conversation] {
        inboxConversations(includeArchived: false, includeHidden: false, applyingQuery: false)
    }

    /// Open inbox rows, with pinned chats first. Archived and hidden chats are listed in their own folders.
    func inboxConversations(includeArchived: Bool, includeHidden: Bool, applyingQuery: Bool = true) -> [Conversation] {
        let pool = conversations.filter { conversation in
            (includeArchived || !isArchived(conversation.id))
            && (includeHidden || !isHidden(conversation.id))
        }
        let sortedAll: [Conversation]
        if let cache = newestFirstCache, cache.revision == conversationsRevision {
            sortedAll = cache.sorted
        } else {
            sortedAll = MessagingOrdering.conversationsNewestFirst(conversations)
            newestFirstCache = (conversationsRevision, sortedAll)
        }
        let allowed = Set(pool.map(\.id))
        let newest = pool.count == conversations.count ? sortedAll : sortedAll.filter { allowed.contains($0.id) }
        // Speed: one pass with a lookup table instead of a linear search per pin (O(n·p) → O(n)).
        let ordered = MessagingOrdering.pinnedFirst(newest, pinnedIDs: pinnedIDs)
        let query = conversationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard applyingQuery, !query.isEmpty else { return ordered }
        return ordered.filter { matchesInboxQuery($0, query: query) }
    }

    /// Case- and accent-insensitive ("jose" finds "José"). Speed: `range(of:options:)` compares in place;
    /// the old version lower-cased a copy of every title and every loaded message on each keystroke.
    func matchesInboxQuery(_ conversation: Conversation, query: String) -> Bool {
        func has(_ text: String?) -> Bool { MessagingOrdering.contains(text, query) }
        return has(conversation.title)
            || has(nicknames[conversation.id])
            || has(conversation.handleLabel)
            || has(conversation.lastMessage?.body)
            // Content search, not just the last message: any message already loaded
            // for this conversation counts. (Full history goes through searchHistory.)
            || (threads[conversation.id] ?? []).contains { has($0.body.text) }
    }

    var searchIsLocalOnly: Bool { true }

    func loadInboxIfNeeded() async {
        // Messaging opening is an enrolment lifecycle point (chat
        // P0), even when the inbox itself is already loaded.
        ensureE2EEEnrolledInBackground()
        guard conversationState == .idle || conversations.isEmpty else { return }
        await refreshInbox()
    }

    func refreshInbox() async {
        // Backend not live yet: show a calm empty inbox instead of an error.
        guard capabilities.listConversations else { conversationState = .loaded; return }
        if conversations.isEmpty, let warm = await repository.warmConversations(), conversations.isEmpty {
            adoptInbox(adoptCachedEncryption(warm.items), replacing: false)
        }
        let hasContent = !conversations.isEmpty
        conversationState = hasContent ? .refreshing : .loading
        actionError = nil
        do {
            let startedAt = encryptionSwitchRevisions
            let page = try await repository.conversations(cursor: nil)
            adoptInbox(adoptFreshEncryption(page.items, startedAt: startedAt), replacing: true)
            conversationCursor = page.nextCursor
            conversationHasMore = page.hasMore
            conversationState = .loaded
            resumeGraceOutbox()
            await refreshUnreadSummary()
        } catch let api as APIError {
            if hasContent {
                conversationState = .loaded
                actionError = userMessage(api, fallback: "Couldn't load messages.")
            } else if let cached = await repository.cachedConversations(), !cached.items.isEmpty {
                // Through adoptInbox, never a bare assignment: the
                // offline cache was one of the paths that left the
                // persisted encryption record behind the live list.
                adoptInbox(adoptCachedEncryption(cached.items), replacing: false)
                conversationState = .loaded
                actionError = userMessage(api, fallback: "Couldn't load messages.")
            } else {
                conversationState = .failed(userMessage(api, fallback: "Couldn't load messages."))
            }
        } catch {
            conversationState = hasContent ? .loaded : .failed("Couldn't load messages.")
        }
    }

    private var loadingMoreConversations = false

    func loadMoreConversations() async {
        guard !loadingMoreConversations, conversationHasMore, let cursor = conversationCursor else { return }
        loadingMoreConversations = true
        defer { loadingMoreConversations = false }
        do {
            let startedAt = encryptionSwitchRevisions
            let page = try await repository.conversations(cursor: cursor)
            // Pagination was the other missing adoption path: a chat
            // beyond the first page could be live-e2ee while the
            // router's persisted record said nothing.
            let items = adoptFreshEncryption(page.items, startedAt: startedAt)
            let seen = Set(conversations.map(\.id))
            conversations.append(contentsOf: items.filter { !seen.contains($0.id) })
            conversationCursor = page.nextCursor
            conversationHasMore = page.hasMore
        } catch {
            actionError = "Couldn't load messages."
        }
    }

    private(set) var olderLoadingIDs: Set<ConversationID> = []

    /// The routing rule for this store: a recognised live server
    /// value is authoritative over the on-device records in both
    /// directions, and only an absent one leaves the records to
    /// answer, fail closed. Cached payloads never reach the list
    /// unadjusted (adoptCachedEncryption), so the live value is a
    /// fresh DTO, a switch response, the latest switch event, or
    /// the records themselves — never a stale cache.
    func isTreatedAsEncrypted(_ id: ConversationID) -> Bool {
        E2EERoutingRule.isTreatedAsEncrypted(
            liveServerEncryption: conversation(id: id)?.encryption,
            persistedServerEncryption: E2EEServerEncryptionStore.encryption(for: id),
            localEnabled: E2EEEnabledStore.isEnabled(conversationID: id)
        )
    }

    func chatMode(_ id: ConversationID) -> E2EEChatMode {
        isTreatedAsEncrypted(id) ? .encrypted : .standard
    }

    /// Fresh server DTOs, adopted as the authority they are: a
    /// recognised encryption value overwrites the persisted record
    /// AND the local enablement record, standard included, so a chat
    /// switched back by either participant is standard here and no
    /// sticky record can trap it again. Two payloads are not fresh
    /// evidence and are adjusted from the records instead: a chat
    /// being switched right now, and a chat whose switch started
    /// after this fetch began (`startedAt`), whose answer may
    /// predate the flip. An omitted field also falls back to the
    /// records, so the live list never carries less than this phone
    /// already knows.
    func adoptFreshEncryption(_ items: [Conversation],
                              startedAt: [ConversationID: Int]) -> [Conversation] {
        var records: [String: String?] = [:]
        var local: [String: Bool] = [:]
        var adjusted: [Conversation] = []
        adjusted.reserveCapacity(items.count)
        for item in items {
            let switchIntervened = encryptionSwitchBusyIDs.contains(item.id)
                || (encryptionSwitchRevisions[item.id] ?? 0) != (startedAt[item.id] ?? 0)
            if !switchIntervened, let mode = E2EEChatMode(serverValue: item.encryption) {
                records[item.id] = mode.rawValue
                local[item.id] = mode == .encrypted
                adjusted.append(item)
            } else {
                adjusted.append(encryptionFromRecords(item))
            }
        }
        E2EEServerEncryptionStore.recordAll(records)
        E2EEEnabledStore.apply(local)
        return adjusted
    }

    /// A warm cache, an offline cache or an archived snapshot: real
    /// chats, but their encryption field is however old the payload
    /// is. The records answer instead, so a cache written before a
    /// switch on this iPhone can neither reopen the plaintext route
    /// into a chat now encrypted nor re-trap one now standard.
    func adoptCachedEncryption(_ items: [Conversation]) -> [Conversation] {
        items.map(encryptionFromRecords)
    }

    private func encryptionFromRecords(_ item: Conversation) -> Conversation {
        var copy = item
        if E2EEEnabledStore.isEnabled(conversationID: item.id) {
            // An enable whose refresh never landed still counts: the
            // persisted record may be the older of the two. A fresh
            // DTO or a switch clears this record, so it cannot
            // outlive a known switch to standard.
            copy.encryption = E2EEChatMode.encrypted.rawValue
        } else if let record = E2EEServerEncryptionStore.encryption(for: item.id) {
            copy.encryption = record
        }
        return copy
    }

    /// The one write of a mode the server just confirmed — a switch
    /// response or the latest durable event — into the records and
    /// the live list together.
    private func applyConfirmedEncryption(_ mode: E2EEChatMode, to id: ConversationID) {
        E2EEServerEncryptionStore.record(conversationID: id, encryption: mode.rawValue)
        E2EEEnabledStore.setEnabled(mode == .encrypted, conversationID: id)
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations[index].encryption = mode.rawValue
        }
    }

    /// The durable switch history for one direct chat. The latest
    /// event is also a confirmed mode — every real switch writes
    /// one — so a chat beyond the loaded inbox pages still follows
    /// the other participant's switch. A read that began before a
    /// switch on this iPhone is discarded whole when it lands, and a
    /// failed read keeps whatever history was already known.
    @discardableResult
    func loadEncryptionEvents(_ id: ConversationID, ifNeeded: Bool = false, threadTicket: ThreadLoadTicket? = nil, freshRequest: Bool = false) async -> [E2EEEncryptionEvent]? {
        if ifNeeded, let known = encryptionEvents[id] { return known }
        guard capabilities.e2eeModeSwitch,
              conversation(id: id)?.kind == .direct,
              !id.hasPrefix("pending-direct:") else { return encryptionEvents[id] }
        let generation = accountGeneration
        let revision = encryptionSwitchRevisions[id] ?? 0
        guard let events = try? await E2EEService(client: client).encryptionEvents(conversationID: id, coalesceGET: !freshRequest),
              isCurrentAccountGeneration(generation),
              mayLandThreadLoad(threadTicket, for: id),
              (encryptionSwitchRevisions[id] ?? 0) == revision
        else { return encryptionEvents[id] }
        encryptionEvents[id] = events
        if let latest = events.last, !encryptionSwitchBusyIDs.contains(id) {
            applyConfirmedEncryption(latest.mode, to: id)
        }
        return events
    }

    /// Switch one direct chat, explicitly, and say what happened.
    /// Nil is success; anything else is the words to show, and the
    /// chat is exactly as it was. Encrypted enrols this device
    /// first and proves the other person has verifiable keys before
    /// the server is asked, so a person who has not opened modula
    /// yet is a waiting explanation and the chat stays standard and
    /// usable — the server's own 409s say the same if the keys move
    /// in between. Standard asks for no keys and resolves no
    /// participant, because freeing a trapped chat must not depend
    /// on the very things that trapped it. Queued encrypted words
    /// are left queued either way; nothing here sends them.
    func switchChatEncryption(_ id: ConversationID, to mode: E2EEChatMode) async -> String? {
        guard capabilities.e2eeModeSwitch else { return E2EEChatModeSwitchCopy.unavailable }
        guard let chat = conversation(id: id), chat.kind == .direct else {
            return "Only one-to-one chats can be switched between encrypted and standard."
        }
        if mode == .encrypted, !capabilities.e2eeEnabled {
            return E2EEChatModeSwitchCopy.encryptedUnavailable
        }
        guard !encryptionSwitchBusyIDs.contains(id) else { return E2EEChatModeSwitchCopy.switching }
        encryptionSwitchBusyIDs.insert(id)
        encryptionSwitchRevisions[id, default: 0] += 1
        defer { encryptionSwitchBusyIDs.remove(id) }
        let generation = accountGeneration
        let service = E2EEService(client: client)
        var remoteName = cachedE2EERemote(for: id)?.displayName
        do {
            if mode == .encrypted {
                let remote = try await e2eeRemote(for: id)
                remoteName = remote.displayName
                try await service.preflightRecipient(remoteActorID: remote.id)
                guard isCurrentAccountGeneration(generation) else { return nil }
                e2eeEnrolmentError = nil
            }
            let result = try await service.switchEncryption(conversationID: id, to: mode)
            guard isCurrentAccountGeneration(generation) else { return nil }
            applyConfirmedEncryption(result.mode, to: id)
            if mode == .encrypted { await service.performKeyMaintenance() }
            guard isCurrentAccountGeneration(generation) else { return nil }
            // The durable row for this switch, then the thread under
            // its new mode: old envelopes stay readable in a standard
            // chat, and standard history stays readable in an
            // encrypted one.
            await loadEncryptionEvents(id)
            if threads[id] != nil { await refreshThread(id) }
            return nil
        } catch {
            guard isCurrentAccountGeneration(generation) else { return nil }
            let unchanged = mode == .encrypted
                ? "The chat was not switched, so it is still standard. "
                : "The chat was not switched, so it is still encrypted. "
            return unchanged + E2EEFailure.message(
                for: error, recipientName: remoteName, queued: false, sendContext: false)
        }
    }

    // MARK: E2EE lifecycle, participant and durable text queue (chat P0)

    /// Automatic enrolment at a lifecycle point, coalesced. Sign-in
    /// and launch reach this through probeCapabilities; messaging
    /// opening calls it again, which is a no-op after a success and
    /// a real repair after a failure.
    func ensureE2EEEnrolledInBackground() {
        guard e2eeLifecycleTask == nil else { return }
        e2eeLifecycleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await ensureE2EEEnrolled()
            e2eeLifecycleTask = nil
        }
    }

    func ensureE2EEEnrolled() async {
        let generation = accountGeneration
        guard let binding = await client.currentAccountBinding(),
              isCurrentAccountGeneration(generation) else { return }
        loadE2EEQueue(accountID: binding.accountID)
        if let cached = E2EEOwnActorStore.load(accountID: binding.accountID) {
            e2eeOwnActorIDs = Set(cached.actorIDs)
        }
        if e2eeLifecycleAccountID == binding.accountID, e2eeEnrolmentError == nil {
            for id in Array(threads.keys) { injectE2EEQueuedTexts(into: id) }
            return
        }
        let service = E2EEService(client: client)
        do {
            try await service.ensureEnrolled()
            guard isCurrentAccountGeneration(generation) else { return }
            e2eeEnrolmentError = nil
        } catch {
            guard isCurrentAccountGeneration(generation) else { return }
            // Visible, content-free, and retried at the next lifecycle
            // point or encrypted send. Never a silent try?.
            e2eeEnrolmentError = "Encrypted messaging could not be set up on this iPhone yet. "
                + E2EEFailure.message(for: error, recipientName: nil, queued: false, sendContext: false)
            return
        }
        // Actor ids and key maintenance ride along, but neither can
        // undo a successful enrolment: participant resolution retries
        // the identities read when a chat actually needs it.
        if let actors = try? await service.ownActors(),
           isCurrentAccountGeneration(generation) {
            e2eeOwnActorIDs = Set(actors.actorIDs)
        }
        await service.performKeyMaintenance()
        guard isCurrentAccountGeneration(generation) else { return }
        e2eeLifecycleAccountID = binding.accountID
        for id in Array(threads.keys) { injectE2EEQueuedTexts(into: id) }
    }

    private func loadE2EEQueue(accountID: String) {
        guard e2eeQueueAccountID != accountID else { return }
        e2eeQueueAccountID = accountID
        e2eeQueuedTexts = E2EEQueuedTextStore.load(accountID: accountID)
    }

    @discardableResult
    private func persistE2EEQueue(_ entries: [E2EEQueuedText]) -> Bool {
        guard E2EEQueuedTextStore.save(entries) else { return false }
        e2eeQueuedTexts = entries
        return true
    }

    func e2eeQueuedTexts(for id: ConversationID) -> [E2EEQueuedText] {
        e2eeQueuedTexts.filter { $0.conversationID == id }
    }

    /// Whether a no-device explanation in this chat may point at the
    /// explicit switch to standard: only a direct chat treated as
    /// encrypted right now, on a server that has the mode switch,
    /// really offers that control (thread menu and Encryption).
    func e2eeStandardRecoveryAvailable(_ id: ConversationID) -> Bool {
        capabilities.e2eeModeSwitch && isTreatedAsEncrypted(id)
            && conversation(id: id)?.kind == .direct
    }

    /// The one non-self actor from what is already known, for views.
    /// Nil until the account's actor ids are known — a view shows no
    /// one-to-one encryption actions rather than guessing.
    func cachedE2EERemote(for id: ConversationID) -> ConversationParticipant? {
        guard let conversation = conversation(id: id) else { return nil }
        return E2EEParticipantResolver.remote(
            kind: conversation.kind,
            participants: conversation.participants,
            ownActorIDs: e2eeOwnActorIDs
        )
    }

    /// The one non-self actor, fetching the account's actor ids when
    /// they are not known yet. Throws invalidParticipantSet for a
    /// group, a missing chat, or anything but exactly one other
    /// actor; network and server failures throw as themselves so the
    /// thread can say offline or the server code.
    func e2eeRemote(for id: ConversationID) async throws -> ConversationParticipant {
        let generation = accountGeneration
        guard let conversation = conversation(id: id), conversation.kind == .direct else {
            throw E2EECryptoError.invalidParticipantSet
        }
        if e2eeOwnActorIDs.isEmpty {
            let actors = try await E2EEService(client: client).ownActors()
            guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
            e2eeOwnActorIDs = Set(actors.actorIDs)
        }
        guard let remote = E2EEParticipantResolver.remote(
            kind: conversation.kind,
            participants: conversation.participants,
            ownActorIDs: e2eeOwnActorIDs
        ) else { throw E2EECryptoError.invalidParticipantSet }
        return remote
    }

    /// Persist first, send second. A retry of the same logical send
    /// (the share sheet's clientMessageId, a grace entry's attempt)
    /// finds its existing entry instead of queueing the words twice.
    private func enqueueE2EEText(
        text: String, conversation id: ConversationID,
        remote: ConversationParticipant, replyTo: MessageReplyPreview?,
        clientMessageId: String?, viewer: ConversationParticipant
    ) async throws -> E2EEQueuedText {
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        loadE2EEQueue(accountID: binding.accountID)
        if let clientMessageId, !clientMessageId.isEmpty,
           let existing = e2eeQueuedTexts.first(where: {
               $0.conversationID == id && $0.clientMessageId == clientMessageId
           }) {
            guard existing.remoteActorID == remote.id else {
                throw E2EECryptoError.invalidParticipantSet
            }
            return existing
        }
        let entry = E2EEQueuedText(
            id: UUID().uuidString,
            accountID: binding.accountID,
            conversationID: id,
            remoteActorID: remote.id,
            remoteName: remote.displayName,
            text: text,
            replyID: replyTo?.id,
            replySenderName: replyTo?.senderName,
            replyBody: replyTo?.body,
            replyDeleted: replyTo?.deleted ?? false,
            clientMessageId: clientMessageId,
            disappearingSeconds: conversation(id: id)?.disappearingTtlSeconds,
            createdAt: Date(),
            viewerID: viewer.id,
            viewerHandle: viewer.handle,
            viewerName: viewer.displayName,
            state: .queuedBeforeEncryption,
            preparedEnvelope: nil,
            lastFailure: nil
        )
        guard persistE2EEQueue(e2eeQueuedTexts + [entry]) else {
            throw APIError.secureStorage
        }
        return entry
    }

    /// One dispatch of one queued entry. Before encryption, retry
    /// re-resolves the participant (and refuses if the chat now names
    /// someone else), re-enrols this device and re-reads the
    /// recipient's keys inside prepareText. The exact prepared body
    /// is persisted BEFORE the first POST; after that, retry only
    /// re-posts that body. Success deletes the entry; every failure
    /// keeps it with content-free copy for the thread.
    private func dispatchE2EEQueuedText(_ entryID: String, generation: Int) async throws -> String? {
        guard var entry = e2eeQueuedTexts.first(where: { $0.id == entryID }) else {
            throw E2EECryptoError.encryptedRouteUnavailable
        }
        let service = E2EEService(client: client)
        do {
            // Written encrypted, dispatched only encrypted. A chat
            // switched to standard keeps the entry queued until the
            // person chooses for it; this path never makes that
            // choice, and never encrypts into a chat that would
            // refuse the envelope either.
            guard isTreatedAsEncrypted(entry.conversationID),
                  !encryptionSwitchBusyIDs.contains(entry.conversationID)
            else { throw E2EECryptoError.chatModeChanged }
            try await service.ensureEnrolled()
            guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
            e2eeEnrolmentError = nil
            if entry.preparedEnvelope == nil {
                let remote = try await e2eeRemote(for: entry.conversationID)
                guard remote.id == entry.remoteActorID else {
                    throw E2EECryptoError.invalidParticipantSet
                }
                entry.remoteName = remote.displayName
                let prepared = try await service.prepareText(
                    entry.text,
                    conversationID: entry.conversationID,
                    remoteActorID: entry.remoteActorID,
                    disappearingSeconds: entry.disappearingSeconds,
                    clientEnvelopeId: capabilities.e2eeMedia ? entry.id : nil
                )
                guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
                entry.preparedEnvelope = prepared
                entry.state = .preparedEnvelope
                entry.lastFailure = nil
                // The ratchet has advanced. If the exact body cannot
                // be persisted it is NOT posted: the entry stays
                // queued-before-encryption and a later retry encrypts
                // a fresh counter the recipient can still open, rather
                // than risking an unrecorded envelope.
                guard persistE2EEQueue(e2eeQueuedTexts.map { $0.id == entry.id ? entry : $0 }) else {
                    throw APIError.secureStorage
                }
            }
            guard let prepared = entry.preparedEnvelope else { throw E2EECryptoError.noSession }
            guard isTreatedAsEncrypted(entry.conversationID),
                  !encryptionSwitchBusyIDs.contains(entry.conversationID)
            else { throw E2EECryptoError.chatModeChanged }
            let envelopeID = try await service.postEnvelope(
                conversationID: entry.conversationID, body: prepared
            )
            guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
            // Acknowledged: the entry goes. If that write fails the
            // in-memory copy still goes, so this session cannot send
            // it twice; a relaunch copy can only be re-posted by an
            // explicit retry of the exact same envelope.
            let remaining = e2eeQueuedTexts.filter { $0.id != entry.id }
            if !persistE2EEQueue(remaining) { e2eeQueuedTexts = remaining }
            return envelopeID
        } catch {
            if isCurrentAccountGeneration(generation),
               var kept = e2eeQueuedTexts.first(where: { $0.id == entryID }) {
                kept.lastFailure = E2EEFailure.message(
                    for: error, recipientName: kept.remoteName, queued: true,
                    standardRecoveryAvailable: e2eeStandardRecoveryAvailable(kept.conversationID)
                )
                persistE2EEQueue(e2eeQueuedTexts.map { $0.id == kept.id ? kept : $0 })
            }
            throw error
        }
    }

    /// Queued words back in the thread after a relaunch or refresh,
    /// as their own failed bubbles. Local ids carry the queue id, so
    /// the bubble's Retry is the entry's retry.
    func injectE2EEQueuedTexts(into id: ConversationID) {
        let entries = e2eeQueuedTexts(for: id)
        guard !entries.isEmpty, threads[id] != nil else { return }
        var items = threads[id] ?? []
        for entry in entries where !items.contains(where: { $0.id == entry.localMessageID }) {
            items.append(entry.message())
        }
        threads[id] = MessagingOrdering.messagesChronological(items)
    }

    /// Explicit retry of one queued entry, from its bubble or the
    /// queue bar. Recipient keys are re-checked on the
    /// before-encryption path; a prepared envelope is re-posted exact.
    @discardableResult
    func retryE2EEQueuedText(_ entryID: String) async -> Bool {
        let generation = accountGeneration
        if e2eeQueueAccountID == nil, let binding = await client.currentAccountBinding() {
            loadE2EEQueue(accountID: binding.accountID)
        }
        guard let entry = e2eeQueuedTexts.first(where: { $0.id == entryID }) else { return false }
        guard isTreatedAsEncrypted(entry.conversationID) else {
            // A bare Retry is not consent to send encrypted words as
            // standard. The queue bar carries the explicit choices.
            setActionError(
                E2EEChatModeSwitchCopy.queuedChoice(preparedEnvelope: entry.state == .preparedEnvelope),
                conversationID: entry.conversationID)
            return false
        }
        // One dispatch per entry at a time: a double tap must never
        // encrypt the same words twice or post two envelopes.
        guard !sendingIDs.contains(entry.localMessageID) else { return false }
        let id = entry.conversationID
        if threads[id] == nil { threads[id] = [] }
        injectE2EEQueuedTexts(into: id)
        markSending(localID: entry.localMessageID, in: id)
        sendingIDs.insert(entry.localMessageID)
        do {
            let envelopeID = try await dispatchE2EEQueuedText(entryID, generation: generation)
            sendingIDs.remove(entry.localMessageID)
            guard isCurrentAccountGeneration(generation) else { return false }
            updateMessage(entry.localMessageID, in: id) { $0.delivery = .sent; $0.localDraft = nil }
            if let envelopeID {
                renameLocalMessage(entry.localMessageID, in: id, toEnvelopeID: envelopeID)
            }
            if actionErrorConversationID == id { clearActionError() }
            HapticEngine.shared.play(.success)
            return true
        } catch {
            sendingIDs.remove(entry.localMessageID)
            guard isCurrentAccountGeneration(generation) else { return false }
            markFailed(localID: entry.localMessageID, in: id)
            setActionError(
                E2EEFailure.message(for: error, recipientName: entry.remoteName, queued: true,
                                    standardRecoveryAvailable: e2eeStandardRecoveryAvailable(id)),
                conversationID: id
            )
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// The explicit standard choice for one queued encrypted text,
    /// and the only path that ever sends it in the clear. The mode
    /// is re-asked at send time, the entry's own attempt identity
    /// rides as the plain idempotency key when the server knows one,
    /// and the entry is deleted only after acknowledgement. A
    /// prepared envelope may already have reached the server if its
    /// reply was lost; the confirmation says so before this is
    /// called, because that duplicate is the person's to choose.
    @discardableResult
    func sendE2EEQueuedTextAsStandard(_ entryID: String) async -> Bool {
        let generation = accountGeneration
        guard let entry = e2eeQueuedTexts.first(where: { $0.id == entryID }),
              !sendingIDs.contains(entry.localMessageID) else { return false }
        let id = entry.conversationID
        guard capabilities.send, !isTreatedAsEncrypted(id),
              !encryptionSwitchBusyIDs.contains(id) else {
            setActionError(E2EEChatModeSwitchCopy.switching, conversationID: id)
            return false
        }
        if threads[id] == nil { threads[id] = [] }
        injectE2EEQueuedTexts(into: id)
        markSending(localID: entry.localMessageID, in: id)
        sendingIDs.insert(entry.localMessageID)
        do {
            let clientMessageId = capabilities.idempotentSend
                ? (entry.clientMessageId ?? entry.id) : nil
            let attempt = ChatSendAttempt(text: entry.text, replyTo: entry.replyTo,
                                          clientMessageId: clientMessageId)
            guard !isTreatedAsEncrypted(id), !encryptionSwitchBusyIDs.contains(id) else {
                throw E2EECryptoError.chatModeChanged
            }
            let confirmed = try await repository.send(
                conversation: id,
                message: attempt.wireDraft(conversation: id, replyAllowed: capabilities.reply))
            sendingIDs.remove(entry.localMessageID)
            guard isCurrentAccountGeneration(generation) else { return false }
            let remaining = e2eeQueuedTexts.filter { $0.id != entry.id }
            if !persistE2EEQueue(remaining) { e2eeQueuedTexts = remaining }
            let settled = confirmedWithDelivery(confirmed, fallbackReply: entry.replyTo)
            replace(localID: entry.localMessageID, in: id, with: settled)
            noteLocalSend(settled, preview: entry.text)
            if actionErrorConversationID == id { clearActionError() }
            HapticEngine.shared.play(.success)
            return true
        } catch {
            sendingIDs.remove(entry.localMessageID)
            guard isCurrentAccountGeneration(generation) else { return false }
            markFailed(localID: entry.localMessageID, in: id)
            setActionError(
                "The message was not sent as standard, and is still kept on this iPhone. Check your connection and try again.",
                conversationID: id)
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    /// Delete one queued encrypted text, explicitly. The Keychain
    /// entry and its bubble go together, or neither does.
    @discardableResult
    func deleteE2EEQueuedText(_ entryID: String) -> Bool {
        guard let entry = e2eeQueuedTexts.first(where: { $0.id == entryID }),
              !sendingIDs.contains(entry.localMessageID),
              persistE2EEQueue(e2eeQueuedTexts.filter { $0.id != entryID })
        else { return false }
        remove(messageID: entry.localMessageID, in: entry.conversationID)
        return true
    }

    /// Receive side: a plain (non-envelope) message that arrived
    /// while the chat was encrypted is a mixed-mode violation. It
    /// renders as an explicit notice — never as a normal bubble
    /// carrying the sender's words, because those words were not
    /// protected, and showing them normally would pretend they
    /// were. With the durable switch history in hand the judgement
    /// is per message, at its own time: standard history stays
    /// readable in a chat now encrypted, and only plain rows inside
    /// an encrypted period (or before a history the server's
    /// latest-100 bound may have cut) are held back. With no history
    /// read, or none recorded, the current mode judges, exactly as
    /// before switches existed. Pure transform so the rule is
    /// unit-testable.
    static func applyingEncryptionGuard(to messages: [Message], treatedAsEncrypted: Bool,
                                        events: [E2EEEncryptionEvent]? = nil) -> [Message] {
        messages.map { message in
            let heldBack: Bool
            if let events, !events.isEmpty {
                heldBack = E2EEEncryptionTimeline.mode(at: message.sentAt, events: events) != .standard
            } else {
                heldBack = treatedAsEncrypted
            }
            guard heldBack else { return message }
            return Message(
                id: message.id, conversationID: message.conversationID, sender: message.sender,
                body: .text("This message was not encrypted, so it isn't shown. It arrived as a plain message while this chat was encrypted."),
                sentAt: message.sentAt, delivery: message.delivery, isOwn: message.isOwn
            )
        }
    }

    /// Find 181a: the search side of the same guard. The typed query in
    /// an encrypted chat is itself the plaintext the chat exists to
    /// protect, so it is never sent to server search — checked in
    /// searchThread itself, not only in the view, so no future caller
    /// reopens it. The companion server change excludes encrypted
    /// conversations outright, but a chat this iPhone treats as encrypted on its local
    /// record alone may not be marked e2ee server-side yet, so global
    /// hits are filtered here too. Pure, so the rule is unit-testable.
    static let encryptedSearchCaption = "Encrypted chat \u{2014} search covers the messages on this iPhone."

    static func serverSearchAllowed(treatedAsEncrypted: Bool) -> Bool { !treatedAsEncrypted }

    static func searchHitsExcludingEncrypted(
        _ hits: [HistorySearchHit],
        treatedAsEncrypted: (ConversationID) -> Bool
    ) -> [HistorySearchHit] {
        hits.filter { !treatedAsEncrypted($0.conversationID) }
    }

    /// Merges the newest server page with what is on screen. Older pages already loaded and local
    /// (sending / failed) bubbles are kept, so a refresh or poll never makes messages vanish or jump.
    /// Returns the server messages that were not on screen before.
    @discardableResult
    private func mergeLatest(_ page: MessagePage, into id: ConversationID) -> [Message] {
        let existing = threads[id] ?? []
        let fresh = MessagingOrdering.messagesChronological(Self.applyingEncryptionGuard(to: page.items, treatedAsEncrypted: isTreatedAsEncrypted(id), events: encryptionEvents[id]))
        let serverIDs = Set(fresh.map(\.id))
        let knownIDs = Set(existing.map(\.id))
        let oldestFresh = fresh.first?.sentAt
        let olderKept = existing.filter { m in
            !m.id.hasPrefix("local-") && !m.id.hasPrefix("e2ee-") && !serverIDs.contains(m.id) && (oldestFresh.map { m.sentAt < $0 } ?? false)
        }
        // Local optimistic bubbles and merged E2EE envelopes (prefix
        // "e2ee-") are both kept across plaintext refreshes: the server
        // page can never contain either, so without this they would
        // vanish on the next poll.
        let confirmedClientIDs = Set(fresh.compactMap(\.clientMessageId))
        let locals = existing.filter { message in
            guard message.id.hasPrefix("local-") || message.id.hasPrefix("e2ee-") else { return false }
            // The server page already carries this send (its response is
            // still on its way back, or was lost): the confirmed copy
            // wins and the optimistic bubble retires.
            if let clientID = message.clientMessageId, confirmedClientIDs.contains(clientID) { return false }
            return true
        }
        threads[id] = olderKept + fresh + locals
        if olderKept.isEmpty {
            threadCursors[id] = page.nextCursor
            threadHasMore[id] = page.hasMore
        }
        return fresh.filter { !knownIDs.contains($0.id) }
    }

    /// P14 receive wiring: for a direct chat treated as encrypted
    /// (audit R1 rule — server state OR local record), fetch and
    /// decrypt envelopes on thread refresh/poll and merge them as
    /// messages (ids prefixed "e2ee-" so mergeLatest preserves them
    /// across plaintext refreshes; the prefix IS the local-id to
    /// server-envelope-id mapping — strip it to recover the envelope
    /// id, which the disclosure report path relies on, audit R8).
    /// Envelopes withheld by the key-change gate render as an honest
    /// held-back notice — never as garbled text and never silently
    /// dropped — and screenshot alerts render as the design's in-chat
    /// event (section 9). The merge itself (E2EEEnvelopeMerger)
    /// applies the full envelope vocabulary: message, voice,
    /// screenshot-alert, edit, delete, reaction, and the server
    /// tombstones (audit R5). Returns how many messages were newly
    /// added.
    @discardableResult
    private func mergeEncryptedEnvelopes(into id: ConversationID, threadTicket: ThreadLoadTicket? = nil, freshRequest: Bool = false) async -> Int {
        // Captured at entry (PR 636 review blocker): receive, the voice
        // fetches and the privacy resolve below are all awaits an account
        // switch can land inside, and nothing begun for the previous
        // account may write a thread or send a read call for the next.
        let generation = accountGeneration
        // Current mode is not the condition: a chat switched to
        // standard keeps its encrypted history, and any recorded
        // switch means envelopes may exist. A direct chat with no
        // switch and no encryption is the only one skipped.
        guard isTreatedAsEncrypted(id) || !(encryptionEvents[id] ?? []).isEmpty,
              let conversation = conversation(id: id), conversation.kind == .direct,
              let remote = try? await e2eeRemote(for: id) else { return 0 }
        guard isCurrentAccountGeneration(generation), mayLandThreadLoad(threadTicket, for: id) else { return 0 }
        let service = E2EEService(client: client)
        guard let batch = try? await service.receive(conversationID: id, remoteActorID: remote.id, coalesceGET: !freshRequest) else { return 0 }
        guard isCurrentAccountGeneration(generation), mayLandThreadLoad(threadTicket, for: id) else { return 0 }
        var inputs: [E2EEEnvelopeMerger.Input] = []
        for envelope in batch.envelopes {
            var input = E2EEEnvelopeMerger.Input(
                envelopeID: envelope.envelopeID,
                contentType: envelope.contentType,
                text: envelope.text,
                targetEnvelopeID: envelope.targetEnvelopeID,
                identityKeyChanged: envelope.identityKeyChanged,
                createdAt: MessagingPayloadDecoder.decodeDate(envelope.createdAt) ?? Date()
            )
            // Encrypted voice note (audit R2): the decrypted text is a
            // voice payload carrying the blob reference and file key.
            // Fetch the sealed blob, decrypt it on this device, and
            // hand the player a local file URL — the existing player
            // already plays file URLs without any network fetch.
            // Encrypted media (2026-12-14), checked BEFORE voice: its
            // descriptor deliberately wears the voice marker so an old
            // client skips the envelope instead of rendering file keys
            // as text (see E2EEMediaPayload). Deliberately NOT fetched
            // here either. Receive re-delivers every envelope on every
            // pass, and a 50 MiB sealed video must not download because
            // a thread was polled. The bubble carries the sealed
            // reference and decrypts when the person taps it.
            if envelope.contentType == "message" {
                input.mediaPayload = E2EEMediaPayload.decode(from: envelope.text)
            }
            if input.mediaPayload == nil, envelope.contentType == "message",
               let payload = E2EEVoicePayload.decode(from: envelope.text) {
                input.voiceAttachment = await decryptedVoiceAttachment(payload: payload, envelopeID: envelope.envelopeID, generation: generation)
                if input.voiceAttachment == nil { continue }
            }
            inputs.append(input)
        }
        // The voice fetches above await too: re-check before the batch is
        // merged against, or written into, whatever account is current now.
        // A thread load that already timed out lands nothing here either.
        guard isCurrentAccountGeneration(generation), mayLandThreadLoad(threadTicket, for: id) else { return 0 }
        let result = E2EEEnvelopeMerger.apply(
            envelopes: inputs,
            tombstonedEnvelopeIDs: batch.tombstonedEnvelopeIDs,
            to: threads[id] ?? [],
            conversationID: id,
            remote: remote,
            alreadyAppliedControlEnvelopeIDs: E2EEAppliedControlStore.appliedEnvelopeIDs(conversationID: id)
        )
        guard landEncryptedMerge(result, into: id, generation: generation) else { return 0 }
        // Find 168: no read call at all for an ordinary envelope
        // unless receipts are known to be on (see
        // MessagingSignalPolicy, including the disappearing
        // exception). Resolve the settings first when we can, so a
        // chat opened before the probe finished is not needlessly
        // receipt-less; still unknown fails closed.
        if !result.readableEnvelopeIDs.isEmpty { await loadPrivacyIfNeeded() }
        // A switch during that resolve must not let the read loop decide
        // the previous account's envelopes under the next account's
        // settings and credentials.
        guard isCurrentAccountGeneration(generation), mayLandThreadLoad(threadTicket, for: id) else { return 0 }
        let disappearingByEnvelope = Dictionary(
            batch.envelopes.map { ($0.envelopeID, $0.disappearingSeconds) },
            uniquingKeysWith: { first, _ in first }
        )
        for envelopeID in result.readableEnvelopeIDs where MessagingSignalPolicy.maySendE2EERead(
            privacyControls: capabilities.privacyControls,
            privacyLoaded: privacyState == .loaded,
            privacy: privacy,
            disappearingSeconds: disappearingByEnvelope[envelopeID] ?? nil
        ) {
            // Each read call awaits, so a switch mid-loop stops the rest
            // rather than sending them under the next account.
            guard isCurrentAccountGeneration(generation), mayLandThreadLoad(threadTicket, for: id) else { return 0 }
            await service.markRead(envelopeID: envelopeID)
        }
        return result.added
    }

    /// Fetch and decrypt an encrypted voice blob to a local file in
    /// the caches directory (audit R2 receive side). Returns the
    /// attachment for the merged voice message, or nil when the blob
    /// cannot be fetched or decrypted — the message is then skipped
    /// rather than shown as something it is not. Idempotent: a blob
    /// already decrypted for this envelope is reused.
    private func decryptedVoiceAttachment(payload: E2EEVoicePayload, envelopeID: String, generation: Int) async -> MessageAttachment? {
        guard isCurrentAccountGeneration(generation),
              let fileKey = Data(base64Encoded: payload.fileKey),
              let binding = await client.currentAccountBinding(),
              await isCurrentChatMedia(generation: generation, binding: binding) else { return nil }
        // Account-scoped and protected (2026-12-14): decrypted audio
        // used to sit unscoped in Caches under its envelope id, where
        // the next account on this phone could have found it.
        let fileURL = ChatAttachmentFiles.decryptedURL(
            blobID: "voice-\(envelopeID)", filename: "voice.m4a",
            mimeType: "audio/mp4", accountID: binding.accountID
        )
        if FileManager.default.fileExists(atPath: fileURL.path) {
            return MessageAttachment(
                id: "e2ee-voice-\(envelopeID)", kind: .audio, mimeType: "audio/mp4",
                byteSize: 0, durationMs: payload.durationMs,
                waveform: payload.waveform.map { min(1, max(0, Double($0) / 100)) },
                width: nil, height: nil, url: fileURL
            )
        }
        // Id-only, configured origin, exactly as sealed media: the
        // url inside the sender ciphertext is never fetched.
        guard let url = await client.attachmentURL(id: payload.attachmentID, variant: "content"),
              await isCurrentChatMedia(generation: generation, binding: binding),
              let sealed = try? await client.mediaData(from: url, maximumBytes: 20_000_000),
              await isCurrentChatMedia(generation: generation, binding: binding),
              let audio = try? E2EEFileCrypto.decrypt(sealed, fileKey: fileKey),
              (try? landChatAttachmentData(audio, to: fileURL, generation: generation)) == true
        else { return nil }
        return MessageAttachment(
            id: "e2ee-voice-\(envelopeID)", kind: .audio, mimeType: "audio/mp4",
            byteSize: audio.count, durationMs: payload.durationMs,
            waveform: payload.waveform.map { min(1, max(0, Double($0) / 100)) },
            width: nil, height: nil, url: fileURL
        )
    }

    /// Older history, one server page at a time (`GET /v1/conversations/:id/messages?cursor=`).
    func loadOlderMessages(_ id: ConversationID) async -> Bool {
        guard threadHasMore[id] == true, let cursor = threadCursors[id] ?? nil, !olderLoadingIDs.contains(id) else { return false }
        olderLoadingIDs.insert(id)
        defer { olderLoadingIDs.remove(id) }
        do {
            await loadEncryptionEvents(id, ifNeeded: true)
            let page = try await repository.conversation(id, cursor: cursor)
            let existing = threads[id] ?? []
            let seen = Set(existing.map(\.id))
            let older = Self.applyingEncryptionGuard(
                to: page.items.filter { !seen.contains($0.id) },
                treatedAsEncrypted: isTreatedAsEncrypted(id), events: encryptionEvents[id])
            threads[id] = MessagingOrdering.messagesChronological(older) + existing
            threadCursors[id] = page.nextCursor
            threadHasMore[id] = page.hasMore
            return true
        } catch {
            actionError = "Couldn't load earlier messages."
            return false
        }
    }

    /// Quiet near-real-time refresh while a chat is open. While the messaging socket is
    /// live, `handleRealtime` calls this on message/typing/read events; the 4 s `pollLoop`
    /// is only the no-socket fallback (30 s safety net while connected). Returns how many
    /// new incoming messages arrived.
    func pollThread(_ id: ConversationID) async -> Int {
        // A send in flight no longer pauses the thread: a 100 MiB video
        // upload used to freeze refresh, typing and incoming messages
        // for its whole duration. mergeLatest keeps local bubbles and
        // retires one the server page already carries under its
        // clientMessageId, so polling through a send shows no duplicate.
        guard capabilities.listMessages, threadState[id] == .loaded,
              !id.hasPrefix("pending-direct:") else { return 0 }
        // The open chat follows the other participant's switch even
        // with the socket down: the durable history carries the mode
        // and the row, and the page below is judged under it.
        async let fetched = repository.conversation(id, cursor: nil)
        await loadEncryptionEvents(id)
        guard let page = try? await fetched else { return 0 }
        if capabilities.typing {
            typingPeople[id] = (try? await repository.typing(conversation: id)) ?? []
        }
        let added = mergeLatest(page, into: id).filter { !$0.isOwn }
        let encryptedAdded = await mergeEncryptedEnvelopes(into: id)
        injectE2EEQueuedTexts(into: id)
        if !added.isEmpty || encryptedAdded > 0 { typingPeople[id] = [] }
        if !added.isEmpty, capabilities.markRead, (try? await repository.markRead(conversation: id)) != nil {
            clearUnreadLocally(id)
        }
        return added.count + encryptedAdded
    }

    /// Quiet inbox refresh for polling: never shows a spinner or an error banner.
    func pollInbox() async {
        guard capabilities.listConversations, conversationState == .loaded else { return }
        let startedAt = encryptionSwitchRevisions
        guard let page = try? await repository.conversations(cursor: nil) else { return }
        let fresh = Set(page.items.map(\.id))
        // Only the page is fresh evidence; chats retained from the
        // list keep the mode they already carry.
        adoptInbox(adoptFreshEncryption(page.items, startedAt: startedAt)
                   + conversations.filter { !fresh.contains($0.id) }, replacing: true)
        await refreshUnreadSummary()
        if capabilities.messageRequests, let items = try? await repository.messageRequests() { requests = items }
    }

    // MARK: Messaging v2 (lights up once the API is deployed)

    /// One successful probe per launch. `messages.v2.disabled` (debug default) keeps v2 hidden even when deployed.
    /// Concurrent callers share the flight; a probe that fails (neither
    /// v3 nor v2 answered) is not remembered, so the next chat or inbox
    /// open probes again rather than the whole session running without
    /// capabilities because one launch-time request failed.
    func probeCapabilities() async {
        if probedV2 { return }
        if let probeTask { await probeTask.value; return }
        let task = Task { @MainActor in await self.performProbeCapabilities() }
        probeTask = task
        await task.value
    }

    private func performProbeCapabilities() async {
        defer { probeTask = nil }
        let generation = accountGeneration
        if UserDefaults.standard.bool(forKey: "messages.v2.disabled") { probedV2 = true; return }
        #if DEBUG
        if MessagingDebugFixture.isEnabled { probedV2 = true; return }
        #endif
        // E2EE lifecycle point (chat P0, audit R3/R4): app launch
        // and sign-in both reach this probe. Automatic own-device
        // enrolment or repair first — visible on failure, never
        // swallowed — then actor ids and key maintenance. It never
        // blocks probing.
        ensureE2EEEnrolledInBackground()
        if let v3 = await repository.probeV3() {
            guard isCurrentAccountGeneration(generation) else { return }
            var merged = v3
            merged.report = true
            merged.block = true
            capabilities = merged
            MessagingV3FlagStore.save(merged)
            CallManager.shared.updateCapabilities(merged.calls)
            probedV2 = true
            await loadPrivacyIfNeeded()
            guard isCurrentAccountGeneration(generation) else { return }
            startRealtimeIfNeeded()
            return
        }
        guard isCurrentAccountGeneration(generation), await repository.probeV2(),
              isCurrentAccountGeneration(generation) else { return }
        capabilities.reactions = true
        capabilities.reply = true
        capabilities.edit = true
        capabilities.deleteOwn = true
        capabilities.typing = true
        capabilities.mute = true
        capabilities.archive = true
        probedV2 = true
    }

    private func updateMessage(_ id: MessageID, in conversation: ConversationID, _ change: (inout Message) -> Void) {
        guard var items = threads[conversation], let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        threads[conversation] = items
    }

    /// Toggle a reaction: instant locally, reconciled with the server's counts, rolled back on failure.
    func toggleReaction(_ emoji: String, on message: Message) async {
        guard capabilities.reactions, !message.id.hasPrefix("local-") else { return }
        let before = message.reactions
        let adding = !(before.first { $0.emoji == emoji }?.mine ?? false)
        updateMessage(message.id, in: message.conversationID) { m in
            if let i = m.reactions.firstIndex(where: { $0.emoji == emoji }) {
                m.reactions[i].count += adding ? 1 : -1
                m.reactions[i].mine = adding
                if m.reactions[i].count <= 0 { m.reactions.remove(at: i) }
            } else if adding {
                m.reactions.append(MessageReaction(emoji: emoji, count: 1, mine: true))
            }
        }
        HapticEngine.shared.play(adding ? .lightImpact : .selection)
        // Audit R5, send side: a reaction on an encrypted message goes
        // as a reaction envelope, not to the plaintext reactions route
        // (which cannot resolve an e2ee- id). The optimistic local
        // update above stands on success.
        if E2EEEnvelopeMerger.envelopeID(forLocalID: message.id) != nil {
            let sent = await sendControlEnvelope(kind: "reaction", text: adding ? emoji : "remove:\(emoji)", target: message)
            if !sent {
                updateMessage(message.id, in: message.conversationID) { $0.reactions = before }
                actionError = "Couldn't react."
            }
            return
        }
        do {
            let server = try await repository.react(conversation: message.conversationID, message: message.id, emoji: emoji, on: adding)
            updateMessage(message.id, in: message.conversationID) { $0.reactions = server }
        } catch {
            updateMessage(message.id, in: message.conversationID) { $0.reactions = before }
            actionError = "Couldn't react."
        }
    }

    /// Re-key a local optimistic bubble to its server envelope id
    /// (audit R5/R8 mapping): after an encrypted send confirms, the
    /// bubble's id becomes "e2ee-" + envelope id, exactly like a
    /// received envelope's local id, so edit / delete-for-everyone /
    /// report on my own messages resolve the real envelope id.
    private func renameLocalMessage(_ localID: MessageID, in id: ConversationID, toEnvelopeID envelopeID: String) {
        renameMessage(localID, in: id, to: E2EEEnvelopeMerger.localID(forEnvelopeID: envelopeID))
    }

    /// Re-key one bubble without dropping a field: envelope ids on
    /// success, and the durable queue id the moment an encrypted
    /// text is persisted (chat P0).
    private func renameMessage(_ localID: MessageID, in id: ConversationID, to newID: MessageID) {
        guard var items = threads[id], let index = items.firstIndex(where: { $0.id == localID }) else { return }
        let old = items[index]
        items[index] = Message(
            id: newID, conversationID: old.conversationID, sender: old.sender,
            body: old.body, sentAt: old.sentAt, delivery: old.delivery, isOwn: old.isOwn, localDraft: old.localDraft,
            reactions: old.reactions, replyTo: old.replyTo, editedAt: old.editedAt, isDeleted: old.isDeleted,
            kind: old.kind, attachments: old.attachments, mentions: old.mentions, clientMessageId: old.clientMessageId,
            isForwarded: old.isForwarded, forwardedName: old.forwardedName, expiresAt: old.expiresAt
        )
        threads[id] = items
    }

    /// Send an edit / delete / reaction envelope for one of my own
    /// encrypted messages (audit R5, send side): the kind is visible
    /// to the relay, the content rides inside the ratchet ciphertext,
    /// and the target is the REAL server envelope id recovered from
    /// the local e2ee- id. Returns false on any failure — including
    /// the key-change gate — and never falls back to the plaintext
    /// routes, which cannot resolve e2ee- ids.
    private func sendControlEnvelope(kind: String, text: String, target message: Message) async -> Bool {
        guard let targetEnvelopeID = E2EEEnvelopeMerger.envelopeID(forLocalID: message.id) else { return false }
        // Envelopes only travel while the chat is encrypted; the
        // server refuses them in a standard chat, so an edit,
        // reaction or delete of old encrypted history waits for the
        // chat to be encrypted again rather than going plain.
        guard isTreatedAsEncrypted(message.conversationID),
              !encryptionSwitchBusyIDs.contains(message.conversationID) else { return false }
        do {
            let remote = try await e2eeRemote(for: message.conversationID)
            try await E2EEService(client: client).sendText(
                text, conversationID: message.conversationID, remoteActorID: remote.id,
                contentType: kind, targetEnvelopeID: targetEnvelopeID
            )
            return true
        } catch {
            return false
        }
    }

    func failedEditText(for message: Message) -> String? {
        failedEditTexts[Self.failedEditKey(message)]
    }

    func discardFailedEdit(for message: Message) {
        failedEditTexts[Self.failedEditKey(message)] = nil
    }

    private static func failedEditKey(_ message: Message) -> String {
        message.conversationID + "\u{001F}" + message.id
    }

    private func rememberFailedEdit(_ text: String, for message: Message) {
        failedEditTexts[Self.failedEditKey(message)] = text
    }

    func edit(_ message: Message, text: String) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        guard capabilities.edit else {
            rememberFailedEdit(clean, for: message)
            actionError = "Couldn't edit message."
            return false
        }
        // Audit R5, send side: editing an encrypted message sends an
        // edit envelope (design section 8) and updates the local copy.
        if E2EEEnvelopeMerger.envelopeID(forLocalID: message.id) != nil {
            guard await sendControlEnvelope(kind: "edit", text: clean, target: message) else {
                rememberFailedEdit(clean, for: message)
                actionError = "Couldn't edit message."
                HapticEngine.shared.play(.failure)
                return false
            }
            updateMessage(message.id, in: message.conversationID) { m in
                m = Message(id: m.id, conversationID: m.conversationID, sender: m.sender, body: .text(clean), sentAt: m.sentAt,
                            delivery: m.delivery, isOwn: m.isOwn, localDraft: nil, reactions: m.reactions,
                            replyTo: m.replyTo, editedAt: Date(), isDeleted: false,
                            kind: m.kind, attachments: m.attachments, mentions: m.mentions, clientMessageId: m.clientMessageId)
            }
            discardFailedEdit(for: message)
            HapticEngine.shared.play(.success)
            return true
        }
        // A standard message in a chat now encrypted is not edited
        // in the clear: the new words would be plain content in an
        // encrypted chat.
        guard !isTreatedAsEncrypted(message.conversationID),
              !encryptionSwitchBusyIDs.contains(message.conversationID) else {
            rememberFailedEdit(clean, for: message)
            setActionError(
                "This standard message can't be edited while the chat is encrypted. Your edit is kept on this iPhone.",
                conversationID: message.conversationID)
            HapticEngine.shared.play(.failure)
            return false
        }
        do {
            let updated = try await repository.edit(conversation: message.conversationID, message: message.id, text: clean)
            updateMessage(message.id, in: message.conversationID) { m in
                m = Message(id: m.id, conversationID: m.conversationID, sender: m.sender, body: .text(clean), sentAt: m.sentAt,
                            delivery: m.delivery, isOwn: true, localDraft: nil, reactions: updated.reactions,
                            replyTo: m.replyTo, editedAt: updated.editedAt ?? Date(), isDeleted: false,
                            kind: m.kind, attachments: m.attachments, mentions: m.mentions, clientMessageId: m.clientMessageId)
            }
            discardFailedEdit(for: message)
            HapticEngine.shared.play(.success)
            return true
        } catch {
            rememberFailedEdit(clean, for: message)
            actionError = "Couldn't edit message. You can edit for 15 minutes after sending."
            HapticEngine.shared.play(.failure)
            return false
        }
    }

    func unsend(_ message: Message) async {
        guard capabilities.deleteOwn else { return }
        let before = message
        updateMessage(message.id, in: message.conversationID) { m in
            m = Message(id: m.id, conversationID: m.conversationID, sender: m.sender, body: .text(""), sentAt: m.sentAt,
                        delivery: m.delivery, isOwn: true, localDraft: nil, isDeleted: true, kind: m.kind)
        }
        do {
            // Audit R5, send side: unsending an encrypted message sends
            // a delete envelope; the server deletes the ciphertext and
            // writes the tombstone honest clients apply on receipt.
            if E2EEEnvelopeMerger.envelopeID(forLocalID: message.id) != nil {
                guard await sendControlEnvelope(kind: "delete", text: "", target: message) else {
                    throw APIError.unavailable("Couldn't unsend message.")
                }
            } else {
                try await repository.unsend(conversation: message.conversationID, message: message.id)
            }
            HapticEngine.shared.play(.success)
        } catch {
            updateMessage(message.id, in: message.conversationID) { $0 = before }
            actionError = "Couldn't unsend message."
        }
    }

    /// Throttled "I'm typing" ping (at most every 3 s while the composer changes).
    func noteTyping(_ id: ConversationID) {
        guard capabilities.typing, !id.hasPrefix("pending-direct:") else { return }
        // Find 168: off — or not yet loaded — means the ping is
        // never sent, on either transport below.
        guard MessagingSignalPolicy.maySendTyping(
            privacyControls: capabilities.privacyControls,
            privacyLoaded: privacyState == .loaded,
            privacy: privacy
        ) else { return }
        let now = Date()
        if let last = lastTypingPing[id], now.timeIntervalSince(last) < 3 { return }
        lastTypingPing[id] = now
        if let realtime, realtime.isConnected {
            realtime.sendTyping(conversationID: id)
        } else {
            Task { try? await repository.pingTyping(conversation: id) }
        }
    }

    func toggleMute(_ id: ConversationID) async {
        guard capabilities.mute, let current = conversation(id: id) else { return }
        if current.isMuted {
            await unmuteNow(id)
        } else {
            await mute(id: id, for: .forever)
        }
    }

    func archive(_ id: ConversationID) async {
        guard capabilities.archive, let current = conversation(id: id) else { return }
        rememberArchived(current)
        HapticEngine.shared.play(.confirmation)
        do { try await repository.setArchived(conversation: id, archived: true) } catch {
            forgetArchived(id)
            actionError = "Couldn't archive this chat."
        }
    }

    func unarchive(_ id: ConversationID) async {
        guard capabilities.archive else { return }
        let wasArchived = isArchived(id)
        forgetArchived(id)
        HapticEngine.shared.play(.selection)
        do { try await repository.setArchived(conversation: id, archived: false) } catch {
            if wasArchived, let snapshot = archivedSnapshots[id] {
                rememberArchived(snapshot.conversation)
            }
            actionError = "Couldn't unarchive this chat."
        }
    }

    /// Block (live route). Also declines a pending request from them.
    func block(_ person: ConversationParticipant) async -> Bool {
        guard capabilities.block else { return false }
        do {
            try await repository.block(profile: person.handle.isEmpty ? person.id : person.handle)
            blockedParticipantIDs.insert(person.id)
            if let request = requests.first(where: { $0.sender.id == person.id }) { await declineRequest(request) }
            HapticEngine.shared.play(.success)
            return true
        } catch {
            actionError = "Couldn't block this account."
            return false
        }
    }

    func report(message: Message) async -> Bool {
        // Audit R8: inside a conversation treated as encrypted, the
        // report goes through the consented-disclosure flow (design
        // section 10.2) with the REAL conversation id and the REAL
        // server envelope id — recovered from the local id, which is
        // the envelope id prefixed with "e2ee-" by construction of the
        // merge layer. The generic plaintext report cannot resolve an
        // e2ee- id, which is why reports from encrypted chats used to
        // go nowhere. The user confirms the disclosure in the thread
        // view before this is called (the reported message's decrypted
        // text is exactly what is disclosed — nothing else).
        // Per message, not per current mode: an old encrypted
        // envelope in a chat now standard is still disclosed only
        // through this consented flow.
        if let envelopeID = E2EEEnvelopeMerger.envelopeID(forLocalID: message.id) {
            do {
                try await E2EEService(client: client).reportWithDisclosure(
                    conversationID: message.conversationID,
                    reportedActorID: message.sender.id,
                    messages: [(envelopeID: envelopeID, text: message.body.text)]
                )
                HapticEngine.shared.play(.success)
                return true
            } catch {
                actionError = "Couldn't send the report."
                return false
            }
        }
        do {
            try await repository.report(targetType: "message", targetID: message.id, category: "other")
            HapticEngine.shared.play(.success)
            return true
        } catch {
            actionError = "Couldn't send the report."
            return false
        }
    }

    // MARK: Device-only personal touches

    func title(for conversation: Conversation) -> String {
        let nick = (nicknames[conversation.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return nick.isEmpty ? conversation.title : nick
    }

    // MARK: Device-only reading position (roadmap #03)

    /// Newest message this device saw while the reader was at the end of a chat. Local only:
    /// it is not a server read receipt and doesn't sync between devices.
    private(set) var lastReadIDs: [ConversationID: MessageID] = MessagingLocalStore.dictionary("messages.lastRead.v1")

    /// Generation is required from thread-view callers: the scroll view
    /// closures close over the items snapshot of the body evaluation that
    /// rendered them, so after an account reset the parting onDisappear
    /// still holds the previous account newest message even though the
    /// loaded thread was cleared, and the cleared anchor guarantees the
    /// inequality below (PR 569 review 6287492160). A stale generation
    /// is refused before anything is written or saved. Nil is only the
    /// DEBUG launch-argument seam, which owns no snapshot.
    func markReadLocally(_ messageID: MessageID, in id: ConversationID, generation: Int? = nil) {
        if let generation, generation != accountGeneration { return }
        guard !messageID.hasPrefix("local-"), lastReadIDs[id] != messageID else { return }
        lastReadIDs[id] = messageID
        MessagingLocalStore.save(lastReadIDs, "messages.lastRead.v1")
    }

    /// First incoming message after this device's saved position, if that position is in the
    /// loaded page. Nil when there is no saved position or it isn't loaded (nothing is guessed).
    func firstUnreadLocally(in id: ConversationID) -> MessageID? {
        let items = messages(for: id)
        guard let anchor = lastReadIDs[id], let index = items.firstIndex(where: { $0.id == anchor }) else { return nil }
        return items[(index + 1)...].first(where: { !$0.isOwn && !$0.isDeleted })?.id
    }

    /// Generation is required from parting (onDisappear) callers, whose
    /// field still holds the previous account's nickname after a reset;
    /// a live user action under the current account passes nil.
    func setNickname(_ name: String, for id: ConversationID, generation: Int? = nil) {
        if let generation, generation != accountGeneration { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        nicknames[id] = clean.isEmpty ? nil : clean
        MessagingLocalStore.save(nicknames, "messages.nicknames.v1")
    }

    // MARK: Per-chat bubble colour and quick reactions (device-only; no server contract)

    private(set) var outgoingColorRaw: [ConversationID: String] = MessagingLocalStore.dictionary("messages.outgoingColor.v1")
    private(set) var quickReactionRaw: [ConversationID: String] = MessagingLocalStore.dictionary("messages.quickReactions.perChat.v1")

    func outgoingColor(for id: ConversationID) -> ChatOutgoingColor {
        ChatOutgoingColor(stored: outgoingColorRaw[id])
    }

    func setOutgoingColor(_ color: ChatOutgoingColor, for id: ConversationID) {
        outgoingColorRaw[id] = color == .default ? nil : color.storage
        MessagingLocalStore.save(outgoingColorRaw, "messages.outgoingColor.v1")
        wallpaperRevision += 1
    }

    /// Colour for sent bubbles: the per-chat customisation, else a shared server theme accent, else default black/white.
    func bubbleAccent(for id: ConversationID) -> Color? {
        if let custom = outgoingColor(for: id).fill { return custom }
        return ChatThemePalette.accent(theme(for: id))
    }

    func quickReactions(for id: ConversationID) -> [String] {
        let raw = (quickReactionRaw[id] ?? "").split(separator: ",").map(String.init)
        return raw.count == 6 ? raw : QuickReactionPrefs.current
    }

    func setQuickReactions(_ emoji: [String], for id: ConversationID) {
        let clean = Array(emoji.prefix(6))
        quickReactionRaw[id] = clean.count == 6 ? clean.joined(separator: ",") : nil
        MessagingLocalStore.save(quickReactionRaw, "messages.quickReactions.perChat.v1")
    }

    // MARK: Wallpapers (device-only: no server wallpaper capability exists, so nothing syncs)

    /// Global default (Settings › Appearance › Chat wallpaper). Neutral (none) unless chosen.
    private(set) var defaultWallpaperRaw: String? = UserDefaults.standard.string(forKey: "messages.wallpaper.default.v2")
    /// Dim/blur for photo wallpapers, keyed like the photo files ("<chat id>" or the default key).
    private(set) var wallpaperStyles: [String: String] = MessagingLocalStore.dictionary("messages.wallpaper.styles.v2")
    /// Bumped when a photo file changes so views reload it.
    private(set) var wallpaperRevision = 0

    var defaultWallpaper: MessagesWallpaperTheme { MessagesWallpaperTheme(stored: defaultWallpaperRaw) ?? .none }

    /// This chat's own choice, or nil when it follows the default.
    func wallpaperOverride(for id: ConversationID) -> MessagesWallpaperTheme? {
        MessagesWallpaperTheme(stored: wallpapers[id])
    }

    func wallpaper(for id: ConversationID) -> MessagesWallpaperTheme {
        wallpaperOverride(for: id) ?? defaultWallpaper
    }

    /// Key for this chat's photo file and dim/blur: its own when overridden, else the default's.
    func wallpaperKey(for id: ConversationID?) -> String {
        guard let id, wallpaperOverride(for: id) != nil else { return MessagesWallpaperTheme.defaultKey }
        return id
    }

    /// `id == nil` sets the global default; `theme == nil` makes the chat follow the default.
    func setWallpaper(_ theme: MessagesWallpaperTheme?, for id: ConversationID?) {
        if let id {
            wallpapers[id] = theme?.rawValue
            MessagingLocalStore.save(wallpapers, "messages.wallpapers.v1")
            if theme != .photo { ChatWallpaperPhotoStore.remove(key: id) }
        } else {
            defaultWallpaperRaw = theme == nil || theme == MessagesWallpaperTheme.none ? nil : theme?.rawValue
            UserDefaults.standard.set(defaultWallpaperRaw, forKey: "messages.wallpaper.default.v2")
            if theme != .photo { ChatWallpaperPhotoStore.remove(key: MessagesWallpaperTheme.defaultKey) }
        }
        wallpaperRevision += 1
    }

    func wallpaperStyle(key: String) -> (dim: Double, blur: Double) {
        let parts = (wallpaperStyles[key] ?? "").split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : (0.25, 0)
    }

    func setWallpaperStyle(key: String, dim: Double, blur: Double) {
        wallpaperStyles[key] = String(format: "%.3f,%.1f", dim, blur)
        MessagingLocalStore.save(wallpaperStyles, "messages.wallpaper.styles.v2")
    }

    func noteWallpaperPhotoChanged() { wallpaperRevision += 1 }

    func isStarred(_ id: MessageID) -> Bool { starredIDs.contains(id) }

    func toggleStar(_ id: MessageID) {
        if starredIDs.contains(id) { starredIDs.remove(id) } else { starredIDs.insert(id) }
        UserDefaults.standard.set(Array(starredIDs.prefix(500)), forKey: "messages.starred.v1")
        HapticEngine.shared.play(.selection)
    }

    func loadThreadIfNeeded(_ id: ConversationID) async {
        if threads[id] != nil { return }
        await refreshThread(id)
    }

    /// Fetches the latest page without marking the chat read. Used by the inbox long-press
    /// preview and by a quiet prefetch of visible rows, so a long-press can show recent
    /// messages even if the chat has not been opened this session.
    func loadThreadPreservingReadState(_ id: ConversationID) async {
        await refreshThread(id, markRead: false)
    }

    /// Warm the first visible inbox threads so a long-press preview is not stuck with the
    /// last-message snippet. Never marks chats read.
    func prefetchInboxThreads(_ ids: [ConversationID], limit: Int = 12) async {
        guard capabilities.listMessages else { return }
        var queued = 0
        for id in ids where queued < limit {
            if (threads[id] ?? []).count >= 2 { continue }
            queued += 1
            await loadThreadPreservingReadState(id)
        }
    }

    func refreshThread(_ id: ConversationID) async {
        await refreshThread(id, markRead: true)
    }

    /// The failed state's retry. It never rejoins the coalesced GETs
    /// that already hung or failed once: the page, the switch history
    /// and the envelopes all start fresh requests.
    func retryThread(_ id: ConversationID) async {
        threadLoadsNeedingFreshRequest.insert(id)
        await refreshThread(id, markRead: true)
    }

    /// One flight per conversation, bounded whole (ThreadLoadPolicy).
    /// A second caller while a load runs joins it instead of starting
    /// a rival load whose landings interleave; a caller that needs the
    /// chat marked read when the flight does not (a prefetch the
    /// person then opened) marks it read once the flight lands.
    private func refreshThread(_ id: ConversationID, markRead: Bool) async {
        if let flight = threadLoadFlights[id],
           flight.ticket.accountGeneration == accountGeneration {
            await flight.task.value
            if markRead, !flight.markRead, capabilities.markRead,
               threadState[id] == .loaded,
               flight.ticket.accountGeneration == accountGeneration,
               (try? await repository.markRead(conversation: id)) != nil,
               flight.ticket.accountGeneration == accountGeneration {
                clearUnreadLocally(id)
            }
            return
        }
        let sequence = (threadLoadSequences[id] ?? 0) + 1
        threadLoadSequences[id] = sequence
        let ticket = ThreadLoadTicket(sequence: sequence, accountGeneration: accountGeneration)
        let freshRequest = threadLoadsNeedingFreshRequest.remove(id) != nil
        let task = Task { @MainActor in
            await self.runThreadLoad(id, markRead: markRead, freshRequest: freshRequest, ticket: ticket)
        }
        threadLoadFlights[id] = ThreadLoadFlight(ticket: ticket, markRead: markRead, task: task)
        await task.value
    }

    private func runThreadLoad(_ id: ConversationID, markRead: Bool, freshRequest: Bool,
                               ticket: ThreadLoadTicket) async {
        if mayLandThreadLoad(ticket, for: id) {
            threadState[id] = (threads[id] ?? []).isEmpty ? .loading : .refreshing
        }
        _ = await ModulaMainActorDeadline.run(
            after: threadLoadDeadline,
            onDeadline: { [weak self] in self?.expireThreadLoad(id, markRead: markRead, ticket: ticket) },
            operation: { [weak self] in
                await self?.performThreadLoad(id, markRead: markRead, freshRequest: freshRequest, ticket: ticket)
            }
        )
        if threadLoadFlights[id]?.ticket == ticket { threadLoadFlights[id] = nil }
    }

    /// The deadline, landed synchronously before the hung work is
    /// cancelled: the ticket is invalidated first, so nothing that
    /// work does afterwards can write this chat. No content becomes
    /// the existing failed state with its retry; content already on
    /// screen stays, with a quiet error for a load the person asked
    /// for. Either way the next load starts fresh requests, and the
    /// open chat's poll (which only runs on a loaded thread) can
    /// rescue a slow envelope pass behind the page.
    private func expireThreadLoad(_ id: ConversationID, markRead: Bool, ticket: ThreadLoadTicket) {
        guard mayLandThreadLoad(ticket, for: id) else { return }
        threadLoadSequences[id] = ticket.sequence + 1
        threadLoadsNeedingFreshRequest.insert(id)
        if (threads[id] ?? []).isEmpty {
            threadState[id] = .failed(ThreadLoadPolicy.timeoutMessage)
        } else {
            threadState[id] = .loaded
            if markRead { actionError = ThreadLoadPolicy.timeoutMessage }
        }
    }

    private func performThreadLoad(_ id: ConversationID, markRead: Bool, freshRequest: Bool,
                                   ticket: ThreadLoadTicket) async {
        #if DEBUG
        if let threadLoadWorkOverride {
            await threadLoadWorkOverride(id, markRead, freshRequest, ticket)
            return
        }
        #endif
        // Chat P0: opening a chat repairs enrolment in the background
        // and loads this account's durable queue, so waiting words
        // are back in the thread instead of lost with the last launch.
        if e2eeQueueAccountID == nil, let binding = await client.currentAccountBinding() {
            guard mayLandThreadLoad(ticket, for: id) else { return }
            loadE2EEQueue(accountID: binding.accountID)
        }
        ensureE2EEEnrolledInBackground()
        // Item 13: seed from the on-disk warm cache so a cold open renders
        // instantly. The network refresh below then renders as `.refreshing`
        // on top of the cached content instead of the skeleton.
        if threads[id]?.isEmpty ?? true {
            let warm = await repository.warmMessages(for: id)
            guard mayLandThreadLoad(ticket, for: id) else { return }
            if let warm, !warm.items.isEmpty {
                threads[id] = MessagingOrdering.messagesChronological(Self.applyingEncryptionGuard(
                    to: warm.items, treatedAsEncrypted: isTreatedAsEncrypted(id), events: encryptionEvents[id]))
                threadState[id] = .loaded
            }
        }
        let hasContent = !(threads[id] ?? []).isEmpty
        threadState[id] = hasContent ? .refreshing : .loading
        do {
            // Switch history and the page together: the page is
            // judged per message under the history, and old envelopes
            // are merged even in a chat now standard.
            async let fetched = repository.conversation(id, cursor: nil, freshRequest: freshRequest,
                                                        loadSequence: ticket.sequence)
            await loadEncryptionEvents(id, threadTicket: ticket, freshRequest: freshRequest)
            let page = try await fetched
            guard mayLandThreadLoad(ticket, for: id) else { return }
            mergeLatest(page, into: id)
            await mergeEncryptedEnvelopes(into: id, threadTicket: ticket, freshRequest: freshRequest)
            guard mayLandThreadLoad(ticket, for: id) else { return }
            injectE2EEQueuedTexts(into: id)
            threadState[id] = .loaded
            if markRead, capabilities.markRead {
                if (try? await repository.markRead(conversation: id)) != nil,
                   mayLandThreadLoad(ticket, for: id) {
                    clearUnreadLocally(id)
                }
            }
        } catch let api as APIError {
            guard mayLandThreadLoad(ticket, for: id) else { return }
            if hasContent {
                threadState[id] = .loaded
                actionError = userMessage(api, fallback: "Couldn't load messages.")
            } else if let cached = await repository.cachedMessages(for: id), !cached.items.isEmpty {
                guard mayLandThreadLoad(ticket, for: id) else { return }
                threads[id] = MessagingOrdering.messagesChronological(Self.applyingEncryptionGuard(
                    to: cached.items, treatedAsEncrypted: isTreatedAsEncrypted(id), events: encryptionEvents[id]))
                injectE2EEQueuedTexts(into: id)
                threadState[id] = .loaded
            } else {
                guard mayLandThreadLoad(ticket, for: id) else { return }
                threadState[id] = .failed(userMessage(api, fallback: "Couldn't load messages."))
            }
        } catch {
            guard mayLandThreadLoad(ticket, for: id) else { return }
            threadState[id] = hasContent ? .loaded : .failed("Couldn't load messages.")
        }
    }

    /// Posts `text` to an existing conversation (`POST /v1/conversations/:id/messages`, body `{text}`).
    /// Does not touch the open composer's draft.
    ///
    /// `clientMessageId` is the caller's attempt identity (audit 15, the
    /// share sheet's ShareAttemptLedger): a caller that can retry the same
    /// logical send passes the same id every time, and the server answers
    /// a retry with the original message instead of a duplicate. Callers
    /// with no retry of their own leave it nil and get a fresh id, exactly
    /// as before. Either way the id only goes on the wire when the server
    /// has confirmed idempotent send. The encrypted route keeps the
    /// caller's id on its durable queue entry instead: a retry finds
    /// the same entry, re-checks the recipient before encryption, or
    /// re-posts the exact prepared envelope after it (chat P0).
    func sendPrepared(text: String, conversation id: ConversationID, clientMessageId: String? = nil) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard capabilities.send else {
            actionError = "Couldn't send message."
            return false
        }
        guard !encryptionSwitchBusyIDs.contains(id) else {
            setActionError(E2EEChatModeSwitchCopy.switching, conversationID: id)
            return false
        }
        let callerClientMessageId = clientMessageId
        let clientMessageId = capabilities.idempotentSend ? (clientMessageId ?? freshClientMessageId()) : nil
        let generation = accountGeneration
        var queuedEntry: E2EEQueuedText?
        var remoteName: String?
        do {
            if isTreatedAsEncrypted(id) {
                // Chat P0: exactly one non-self actor, words persisted
                // in the Keychain queue before anything is encrypted,
                // own enrolment repaired, recipient keys re-read. A
                // recipient who has not enrolled is a waiting state
                // in the thread, never a plaintext fallback.
                let remote = try await e2eeRemote(for: id)
                remoteName = remote.displayName
                let viewer: ConversationParticipant
                if let own = (threads[id] ?? []).last(where: { $0.isOwn }) {
                    viewer = own.sender
                } else {
                    viewer = ConversationParticipant(
                        id: await client.currentAccountID() ?? "me",
                        handle: "", displayName: "You", avatarURL: nil
                    )
                }
                let entry = try await enqueueE2EEText(
                    text: text, conversation: id, remote: remote, replyTo: nil,
                    clientMessageId: callerClientMessageId ?? clientMessageId, viewer: viewer
                )
                queuedEntry = entry
                let sentEnvelopeID = try await dispatchE2EEQueuedText(entry.id, generation: generation)
                guard isCurrentAccountGeneration(generation) else { return false }
                if threads[id] != nil {
                    let stored = Message(
                        id: sentEnvelopeID.map { E2EEEnvelopeMerger.localID(forEnvelopeID: $0) } ?? "local-\(UUID().uuidString)",
                        conversationID: id,
                        sender: viewer,
                        body: .text(text),
                        sentAt: Date(),
                        delivery: .sent,
                        isOwn: true,
                        localDraft: nil
                    )
                    if !(threads[id] ?? []).contains(where: { $0.id == stored.id }) {
                        threads[id] = (threads[id] ?? []) + [stored]
                    }
                    noteLocalSend(stored, preview: text)
                }
                NotificationCenter.default.post(name: .modulaPushMoment, object: PushPrePromptMoment.messageSent.rawValue)
                return true
            }
            var confirmed: Message?
            // The router re-asks the full rule with no remote: a chat
            // that turned encrypted since the check above is blocked,
            // never sent plain, and the closure re-asks once more at
            // the wire.
            _ = try await e2eeRouter.performWithEnvelopeID(
                text: text,
                conversationID: id,
                remoteActorID: nil,
                disappearingSeconds: conversation(id: id)?.disappearingTtlSeconds,
                liveServerEncryption: conversation(id: id)?.encryption
            ) {
                guard !self.encryptionSwitchBusyIDs.contains(id), !self.isTreatedAsEncrypted(id) else {
                    throw E2EECryptoError.chatModeChanged
                }
                confirmed = try await repository.send(
                    conversation: id,
                    message: MessageDraft(conversationID: id, text: text, clientMessageId: clientMessageId)
                )
            }
            guard let confirmed else { return false }
            let stored = Message(
                id: confirmed.id,
                conversationID: confirmed.conversationID,
                sender: confirmed.sender,
                body: confirmed.body,
                sentAt: confirmed.sentAt,
                delivery: confirmed.delivery == .unknown ? .sent : confirmed.delivery,
                isOwn: true,
                localDraft: nil
            )
            // A deduped retry returns the original message, which a thread
            // refresh may already have loaded: never show it twice.
            if threads[id] != nil, !(threads[id] ?? []).contains(where: { $0.id == stored.id }) {
                var items = threads[id] ?? []
                items.append(stored)
                threads[id] = items
            }
            let preview = confirmed.body.text.isEmpty ? text : confirmed.body.text
            noteLocalSend(stored, preview: preview)
            NotificationCenter.default.post(name: .modulaPushMoment, object: PushPrePromptMoment.messageSent.rawValue)
            return true
        } catch {
            guard isCurrentAccountGeneration(generation) else { return false }
            if isTreatedAsEncrypted(id) || error is E2EECryptoError {
                if queuedEntry != nil { injectE2EEQueuedTexts(into: id) }
                setActionError(
                    E2EEFailure.message(for: error, recipientName: remoteName, queued: queuedEntry != nil,
                                        standardRecoveryAvailable: e2eeStandardRecoveryAvailable(id)),
                    conversationID: id
                )
            } else {
                actionError = "Couldn't send message."
            }
            return false
        }
    }

    /// Audit I02: hand the composer draft to one send attempt, here and
    /// now. Synchronous on purpose: the caller takes the draft before it
    /// starts any Task, so words typed after the tap belong to the next
    /// message from the first keystroke and no scheduled work can still
    /// be reading the old draft. Nil, with the draft left exactly as it
    /// was, when there is nothing to send or sending is unavailable.
    func takeDraftForSend(conversation id: ConversationID, replyTo: Message? = nil,
                          clientMessageId: String? = nil) -> ChatSendAttempt? {
        let text = (drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard capabilities.send else {
            actionError = "Couldn't send message."
            return nil
        }
        drafts[id] = ""
        // Idempotency: the key is minted once per message and stored on the
        // optimistic bubble, so retry reuses the original key — a send that
        // committed server-side but lost its response is recognised by the
        // server instead of being duplicated by its own retry.
        return ChatSendAttempt(
            text: text,
            replyTo: replyTo.map { MessageReplyPreview(id: $0.id, senderName: $0.sender.displayName, body: $0.body.text, deleted: $0.isDeleted) },
            clientMessageId: clientMessageId ?? freshClientMessageId())
    }

    @discardableResult
    func send(conversation id: ConversationID, viewer: ConversationParticipant, replyTo: Message? = nil, clientMessageId: String? = nil) async -> Message? {
        guard let attempt = takeDraftForSend(conversation: id, replyTo: replyTo, clientMessageId: clientMessageId) else { return nil }
        return await send(attempt, conversation: id, viewer: viewer)
    }

    /// Deliver one attempt that already owns its words. This path never
    /// reads or writes the draft store: on failure the bubble itself keeps
    /// the text, reply preview and idempotency key for its retry, and the
    /// composer keeps whatever has been typed since. Returns the settled
    /// message only after the server (or the E2EE relay) has acknowledged
    /// it, which is what lets callers hold every success signal until then.
    /// `replacing` is a failed bubble this attempt was rebuilt from; it is
    /// removed only once the send is known to be starting, so an attempt
    /// refused up front leaves the failed bubble where it was.
    @discardableResult
    func send(_ attempt: ChatSendAttempt, conversation id: ConversationID,
              viewer: ConversationParticipant, replacing failedMessageID: MessageID? = nil) async -> Message? {
        let text = attempt.text
        guard !text.isEmpty else { return nil }
        guard capabilities.send else {
            actionError = "Couldn't send message."
            return nil
        }
        HapticEngine.shared.play(.lightImpact)
        if let failedMessageID { remove(messageID: failedMessageID, in: id) }
        let localID = "local-\(UUID().uuidString)"
        let optimistic = attempt.optimisticMessage(id: localID, conversation: id, sender: viewer)
        var items = threads[id] ?? []
        items.append(optimistic)
        threads[id] = items
        sendingIDs.insert(localID)
        let generation = accountGeneration
        var activeLocalID = localID
        var queuedEntry: E2EEQueuedText?
        var remoteName: String?
        do {
            if isTreatedAsEncrypted(id) { encryptedLocalMessageIDs.insert(localID) }
            guard !encryptionSwitchBusyIDs.contains(id) else {
                throw E2EECryptoError.chatModeChanged
            }
            if isTreatedAsEncrypted(id) {
                // Chat P0, the whole fix in one path: resolve exactly
                // one non-self actor, persist the words in the
                // Keychain queue before encryption, re-key the bubble
                // to the queue entry, then dispatch — own enrolment
                // repaired, recipient keys read, trust gate honoured,
                // exact envelope persisted before the POST. A
                // recipient who has not enrolled leaves a waiting
                // bubble and banner, never plaintext.
                let remote = try await e2eeRemote(for: id)
                remoteName = remote.displayName
                let entry = try await enqueueE2EEText(
                    text: text, conversation: id, remote: remote,
                    replyTo: attempt.replyTo, clientMessageId: attempt.clientMessageId,
                    viewer: viewer
                )
                queuedEntry = entry
                guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
                if entry.localMessageID != activeLocalID {
                    if (threads[id] ?? []).contains(where: { $0.id == entry.localMessageID }) {
                        remove(messageID: activeLocalID, in: id)
                    } else {
                        renameMessage(activeLocalID, in: id, to: entry.localMessageID)
                    }
                    sendingIDs.remove(activeLocalID)
                    activeLocalID = entry.localMessageID
                    sendingIDs.insert(activeLocalID)
                    markSending(localID: activeLocalID, in: id)
                }
                let sentEnvelopeID = try await dispatchE2EEQueuedText(entry.id, generation: generation)
                guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
                // The relay returns no Message to confirm with: the
                // bubble itself becomes the sent copy, re-keyed to the
                // real envelope id when the relay reported one, so
                // delete-for-everyone, edit and report work on it
                // (audit R5/R8). The reply preview stays local; the
                // envelope contract has no reply-to field.
                updateMessage(activeLocalID, in: id) { $0.delivery = .sent; $0.localDraft = nil }
                if let sentEnvelopeID {
                    renameLocalMessage(activeLocalID, in: id, toEnvelopeID: sentEnvelopeID)
                }
                sendingIDs.remove(activeLocalID)
                let settledID = sentEnvelopeID.map { E2EEEnvelopeMerger.localID(forEnvelopeID: $0) } ?? activeLocalID
                let sent = threads[id]?.first(where: { $0.id == settledID })
                if let sent { noteLocalSend(sent, preview: text) }
                if actionErrorConversationID == id { clearActionError() }
                NotificationCenter.default.post(name: .modulaPushMoment, object: PushPrePromptMoment.messageSent.rawValue)
                HapticEngine.shared.play(.success)
                return sent
            }
            var confirmed: Message?
            // The router re-asks the full rule with no remote: a chat
            // that turned encrypted since the check above is blocked,
            // never sent plain, and the closure re-asks once more at
            // the wire.
            _ = try await e2eeRouter.performWithEnvelopeID(
                text: text,
                conversationID: id,
                remoteActorID: nil,
                disappearingSeconds: conversation(id: id)?.disappearingTtlSeconds,
                liveServerEncryption: conversation(id: id)?.encryption
            ) {
                guard !self.encryptionSwitchBusyIDs.contains(id), !self.isTreatedAsEncrypted(id) else {
                    throw E2EECryptoError.chatModeChanged
                }
                confirmed = try await repository.send(
                    conversation: id,
                    message: attempt.wireDraft(conversation: id, replyAllowed: capabilities.reply)
                )
            }
            guard let confirmed else {
                markFailed(localID: activeLocalID, in: id)
                sendingIDs.remove(activeLocalID)
                actionError = "Couldn't send message."
                HapticEngine.shared.play(.failure)
                return nil
            }
            replace(localID: activeLocalID, in: id, with: confirmedWithDelivery(confirmed, fallbackReply: optimistic.replyTo))
            sendingIDs.remove(activeLocalID)
            HapticEngine.shared.play(.success)
            return threads[id]?.first(where: { $0.id == confirmed.id })
        } catch {
            sendingIDs.remove(activeLocalID)
            guard isCurrentAccountGeneration(generation) else { return nil }
            markFailed(localID: activeLocalID, in: id)
            if isTreatedAsEncrypted(id) || error is E2EECryptoError {
                // Distinct, in-thread and content-free: waiting for
                // the recipient, a trust change, offline, the server
                // code, acting identity or a participant set that is
                // not exactly one other person. Queued words stay in
                // the Keychain; nothing was sent in plaintext.
                setActionError(
                    E2EEFailure.message(for: error, recipientName: remoteName, queued: queuedEntry != nil,
                                        standardRecoveryAvailable: e2eeStandardRecoveryAvailable(id)),
                    conversationID: id
                )
            } else {
                actionError = "Couldn't send message."
            }
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    /// Local key for a chat that doesn't exist on the server yet (drafts + optimistic bubbles).
    static func pendingDirectKey(_ handle: String) -> ConversationID {
        "pending-direct:" + handle.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@"))
    }

    /// Creates or reuses a direct conversation through `POST /v1/conversations`,
    /// always with NO text (chat P0). The conversation may already exist
    /// and be encrypted beyond the loaded inbox pages, so words are
    /// never handed to the creation route: its encryption state is
    /// recorded from the server's answer first, and only then does any
    /// first message go through the normal send path, which queues it
    /// encrypted or sends it plain only for a chat known to be plain.
    /// Callers that need their own attempt id (the share sheet, audit
    /// 15) still start with no text and call sendPrepared themselves.
    func startConversation(handle: String, text: String?) async -> Conversation? {
        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let cleanText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstMessage = cleanText?.isEmpty == false ? cleanText : nil
        guard !cleanHandle.isEmpty, capabilities.startConversation else {
            actionError = "Couldn't start this chat."
            return nil
        }
        let requestKey = cleanHandle.lowercased() + "\u{001F}" + (firstMessage ?? "")
        let startedAt = encryptionSwitchRevisions
        if let pending = startingConversations[requestKey] {
            do {
                let conversation = rememberStartedConversation(try await pending.value, startedAt: startedAt)
                return conversation
            } catch {
                actionError = directStartError(error)
                return nil
            }
        }
        let repository = self.repository
        let task = Task { try await repository.startConversation(handle: cleanHandle, text: nil) }
        startingConversations[requestKey] = task
        defer { startingConversations[requestKey] = nil }
        do {
            let conversation = rememberStartedConversation(try await task.value, startedAt: startedAt)
            actionError = nil
            if let firstMessage {
                // The real conversation is returned even when this is
                // queued or failed, so the waiting bubble and banner
                // are where the person lands.
                _ = await sendPrepared(text: firstMessage, conversation: conversation.id)
            }
            return conversation
        } catch {
            actionError = directStartError(error)
            return nil
        }
    }

    // MARK: Tempo Chat (spec v1)

    /// Tempo Chat creation: the normal start path with a lifetime.
    /// The server's record is the only source of a tempo chat — if
    /// the server doesn't carry Tempo yet, the person is told plainly
    /// and no local pretend chat is created.
    func startTempoConversation(handle: String, duration: TempoDuration) async -> Conversation? {
        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !cleanHandle.isEmpty, capabilities.startConversation else {
            actionError = "Couldn't start this Tempo Chat."
            return nil
        }
        let startedAt = encryptionSwitchRevisions
        do {
            let fetched = try await repository.startTempoConversation(handle: cleanHandle, ttlSeconds: duration.seconds)
            let conversation = rememberStartedConversation(fetched, startedAt: startedAt)
            actionError = nil
            return conversation
        } catch {
            actionError = tempoStartError(error)
            return nil
        }
    }

    /// Ask to keep a tempo chat (spec decision 3). Optimistic: the
    /// record shows my request at once; a refusal puts it back.
    /// Returns an error line for the caller to show, or nil.
    func requestTempoKeep(conversation id: ConversationID, viewerID: String) async -> String? {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return nil }
        let before = conversations[i].tempoKeepRequestedBy
        conversations[i].tempoKeepRequestedBy = viewerID
        do {
            let saved = try await repository.tempoKeep(conversation: id, action: "request")
            applyTempoRecord(saved)
            return nil
        } catch {
            if let j = conversations.firstIndex(where: { $0.id == id }) { conversations[j].tempoKeepRequestedBy = before }
            return tempoKeepError(error)
        }
    }

    /// Answer a keep request. Confirm converts the chat — the
    /// server's returned record replaces this one wholesale, kind,
    /// expiry and all. Decline clears the request locally at once;
    /// the timer keeps running either way until the server answers.
    func respondTempoKeep(conversation id: ConversationID, accept: Bool) async -> String? {
        guard conversations.contains(where: { $0.id == id }) else { return nil }
        let before = conversations.first(where: { $0.id == id })?.tempoKeepRequestedBy
        if !accept, let j = conversations.firstIndex(where: { $0.id == id }) {
            conversations[j].tempoKeepRequestedBy = nil
        }
        do {
            let saved = try await repository.tempoKeep(conversation: id, action: accept ? "confirm" : "decline")
            applyTempoRecord(saved)
            return nil
        } catch {
            if !accept, let j = conversations.firstIndex(where: { $0.id == id }) {
                conversations[j].tempoKeepRequestedBy = before
            }
            return tempoKeepError(error)
        }
    }

    private func applyTempoRecord(_ saved: Conversation) {
        if let j = conversations.firstIndex(where: { $0.id == saved.id }) { conversations[j] = saved }
    }

    private func tempoStartError(_ error: Error) -> String {
        if let api = error as? APIError {
            if Self.isTempoUnavailable(api) {
                return "Tempo Chat isn't available yet — it needs server support that isn't live."
            }
            return userMessage(api, fallback: "Couldn't start this Tempo Chat.")
        }
        return "Couldn't start this Tempo Chat."
    }

    private func tempoKeepError(_ error: Error) -> String {
        if let api = error as? APIError {
            if Self.isTempoUnavailable(api) {
                return "Keeping a chat isn't available yet — it needs server support that isn't live."
            }
            return userMessage(api, fallback: "Couldn't update this chat.")
        }
        return "Couldn't update this chat."
    }

    /// The server has no Tempo routes yet: its own spellings of
    /// "not here" — an unregistered route, or the UNAVAILABLE /
    /// not-found refusals.
    private static func isTempoUnavailable(_ api: APIError) -> Bool {
        switch api {
        case .routeNotFound:
            return true
        case .rejected(let status, _):
            return status == 404 || status == 501
        default:
            return false
        }
    }

    private func rememberStartedConversation(_ fetched: Conversation,
                                             startedAt: [ConversationID: Int]) -> Conversation {
        // The server's answer is fresh evidence: a chat reached
        // through start may already exist and be encrypted (beyond
        // the loaded inbox pages, say), or standard again after a
        // switch. Without adopting it here the send that follows
        // could take the plaintext route into an encrypted chat —
        // the server would refuse it, but the words would already
        // have left the device unencrypted.
        let conversation = adoptFreshEncryption([fetched], startedAt: startedAt).first ?? fetched
        conversations.removeAll { $0.id == conversation.id }
        conversations.insert(conversation, at: 0)
        conversationState = .loaded
        return conversation
    }

    private func directStartError(_ error: Error) -> String {
        if let api = error as? APIError { return userMessage(api, fallback: "Couldn't start this chat.") }
        return "Couldn't start this chat."
    }

    /// Audit I02, first message: take the new-chat draft synchronously,
    /// like takeDraftForSend, so the words typed after the tap are the
    /// next message and a late failure has no draft of its own to restore
    /// over them. Nil, draft untouched, when empty, already in flight, or
    /// starting a chat is unavailable.
    func takePendingDirectDraft(handle: String) -> String? {
        let key = Self.pendingDirectKey(handle)
        let text = (drafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let inFlight = (threads[key] ?? []).contains { sendingIDs.contains($0.id) }
        guard !text.isEmpty, !inFlight else { return nil }
        guard capabilities.startConversation, capabilities.send else {
            actionError = "Couldn't start this chat."
            return nil
        }
        drafts[key] = ""
        return text
    }

    func startDirect(handle: String, viewer: ConversationParticipant) async -> Conversation? {
        guard let text = takePendingDirectDraft(handle: handle) else { return nil }
        return await startDirect(handle: handle, viewer: viewer, text: text)
    }

    /// First send to someone with no chat yet: shows an optimistic
    /// bubble, creates or reuses the conversation with NO text,
    /// records its encryption state from the server's answer, and
    /// only then routes the words through the normal send path —
    /// exactly as first-message media already did. A chat that turns
    /// out to exist and be encrypted can therefore never receive the
    /// first message plain (chat P0). The real conversation is
    /// returned even when the send itself is queued or failed, so the
    /// waiting bubble and its banner are where the person lands; a
    /// failed start keeps the pending bubble for retry. `replacing`
    /// follows the chat send rule.
    func startDirect(handle: String, viewer: ConversationParticipant, text rawText: String,
                     replacing failedMessageID: MessageID? = nil) async -> Conversation? {
        let key = Self.pendingDirectKey(handle)
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let inFlight = (threads[key] ?? []).contains { sendingIDs.contains($0.id) }
        guard !text.isEmpty, !inFlight else { return nil }
        guard capabilities.startConversation, capabilities.send else {
            actionError = "Couldn't start this chat."
            return nil
        }
        HapticEngine.shared.play(.lightImpact)
        if let failedMessageID { remove(messageID: failedMessageID, in: key) }
        let localID = "local-\(UUID().uuidString)"
        var items = threads[key] ?? []
        items.append(Message(id: localID, conversationID: key, sender: viewer, body: .text(text),
                             sentAt: Date(), delivery: .sending, isOwn: true, localDraft: text))
        threads[key] = items
        threadState[key] = .loaded
        sendingIDs.insert(localID)
        do {
            let clean = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            let startedAt = encryptionSwitchRevisions
            let fetched = try await repository.startConversation(handle: clean, text: nil)
            sendingIDs.remove(localID)
            let conversation = rememberStartedConversation(fetched, startedAt: startedAt)
            // Carry earlier pending bubbles over so the chat isn't
            // blank while it reloads and a bubble that failed earlier
            // keeps its failed state and its words. This attempt is
            // not carried: the normal send path below owns its bubble
            // in the real chat, queued or sent.
            let carried = (threads[key] ?? []).filter { $0.id != localID }.map { m -> Message in
                Message(id: m.id, conversationID: conversation.id, sender: m.sender, body: m.body,
                        sentAt: m.sentAt, delivery: m.delivery,
                        isOwn: m.isOwn, localDraft: m.localDraft,
                        reactions: m.reactions, replyTo: m.replyTo, editedAt: m.editedAt,
                        isDeleted: m.isDeleted, kind: m.kind, attachments: m.attachments,
                        mentions: m.mentions, clientMessageId: m.clientMessageId,
                        isForwarded: m.isForwarded, forwardedName: m.forwardedName,
                        expiresAt: m.expiresAt)
            }
            var merged = threads[conversation.id] ?? []
            for message in carried where !merged.contains(where: { $0.id == message.id }) {
                merged.append(message)
            }
            threads[conversation.id] = merged
            threadState[conversation.id] = .loaded
            // Words typed while the first send was away follow the person
            // into the real chat, unless that chat already has a draft of
            // its own, which is never overwritten to make room.
            let live = drafts[key] ?? ""
            if !live.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               (drafts[conversation.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                drafts[conversation.id] = live
                drafts[key] = ""
            }
            threads[key] = nil
            threadState[key] = nil
            _ = await send(
                ChatSendAttempt(text: text, replyTo: nil, clientMessageId: freshClientMessageId()),
                conversation: conversation.id, viewer: viewer
            )
            Task { await self.refreshThread(conversation.id) }
            return conversation
        } catch {
            sendingIDs.remove(localID)
            markFailed(localID: localID, in: key)
            if let api = error as? APIError {
                actionError = userMessage(api, fallback: "Couldn't send message.")
            } else {
                actionError = "Couldn't send message."
            }
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    /// Retry a failed first message to `handle`, from the bubble's own
    /// words. The live draft is not read and not written.
    func retryStartDirect(message: Message, handle: String, viewer: ConversationParticipant) async -> Conversation? {
        guard message.delivery == .failed, let draft = message.localDraft,
              !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return await startDirect(handle: handle, viewer: viewer, text: draft, replacing: message.id)
    }

    func retry(message: Message, viewer: ConversationParticipant) async {
        // Written encrypted, never downgraded by a bare Retry: a
        // local bubble from an encrypted period stays failed in a
        // standard chat, with the reason on screen. Durable queued
        // text has its own explicit choices in the queue bar.
        if encryptedLocalMessageIDs.contains(message.id),
           E2EEQueuedText.queueID(forLocalMessageID: message.id) == nil,
           !isTreatedAsEncrypted(message.conversationID) {
            setActionError(
                "This message was written while the chat was encrypted, and the chat is standard now, so Retry will not send it in the clear. Switch the chat back to encrypted to send it, or write it again as a standard message.",
                conversationID: message.conversationID)
            HapticEngine.shared.play(.failure)
            return
        }
        // Voice notes carry no text draft, so the text path below can never
        // fire for them — they retry from the locally stored recording.
        if message.kind == .voice {
            await retryVoice(message: message, viewer: viewer)
            return
        }
        if message.kind == .media || chatMediaAttempts[message.id] != nil {
            await retryChatMedia(message: message, viewer: viewer)
            return
        }
        // Chat P0: a queued encrypted bubble retries its durable
        // entry — recipient re-checked before encryption, exact
        // envelope re-posted after it — never a rebuilt attempt that
        // could re-encrypt under the same identity.
        if let queueID = E2EEQueuedText.queueID(forLocalMessageID: message.id) {
            await retryE2EEQueuedText(queueID)
            return
        }
        // Audit I02: the attempt is rebuilt from the failed bubble alone,
        // so the retry carries the original text, reply preview and
        // idempotency key (minting a fresh key would duplicate a send that
        // actually committed server-side) and the live draft, whatever is
        // being typed now, is neither read nor overwritten.
        guard let attempt = ChatSendAttempt(failed: message) else { return }
        await send(attempt, conversation: message.conversationID, viewer: viewer, replacing: message.id)
    }

    /// Retry a failed voice note. The optimistic bubble stored everything
    /// the retry needs at send time: the recording's local file URL on its
    /// audio attachment, its duration and waveform, and the original
    /// `clientMessageId`. The stored idempotency key is reused exactly as
    /// text retry does — minting a fresh one would duplicate a send that
    /// actually committed server-side (the PR #482 bug). If the recording
    /// is gone (temporary files are not guaranteed to survive), the bubble
    /// stays failed and the failure is surfaced instead of silently
    /// dropping the note or sending an empty one.
    func retryVoice(message: Message, viewer: ConversationParticipant) async {
        guard message.delivery == .failed else { return }
        guard let note = Self.voiceNote(forRetryOf: message),
              let clientMessageId = message.clientMessageId, !clientMessageId.isEmpty else {
            actionError = "Couldn't retry this voice note."
            HapticEngine.shared.play(.failure)
            return
        }
        guard FileManager.default.fileExists(atPath: note.fileURL.path) else {
            actionError = "Couldn't retry this voice note — the recording is no longer on this device."
            HapticEngine.shared.play(.failure)
            return
        }
        await sendVoice(note, conversation: message.conversationID, viewer: viewer,
                        clientMessageId: clientMessageId, retryMessageID: message.id)
    }

    /// Rebuild the recorded note from a failed voice message's stored
    /// attachment, or nil when the bubble doesn't carry a local recording.
    static func voiceNote(forRetryOf message: Message) -> ModulaVoiceNote? {
        guard message.kind == .voice, let attachment = message.voiceAttachment,
              let url = attachment.url, let durationMs = attachment.durationMs, durationMs > 0 else { return nil }
        return ModulaVoiceNote(fileURL: url, durationMs: durationMs, waveform: attachment.waveformPercents)
    }

    func loadRequestsIfNeeded() async {
        guard requestState == .idle || requests.isEmpty else { return }
        await refreshRequests()
    }

    func refreshRequests() async {
        guard capabilities.messageRequests else { requestState = .loaded; return }
        requestState = requests.isEmpty ? .loading : .refreshing
        do {
            requests = try await repository.messageRequests()
            requestState = .loaded
        } catch let api as APIError {
            requestState = requests.isEmpty
                ? .failed(userMessage(api, fallback: "Couldn't load messages."))
                : .loaded
        } catch {
            requestState = requests.isEmpty ? .failed("Couldn't load messages.") : .loaded
        }
    }

    func acceptRequest(_ request: MessageRequest) async -> Conversation? {
        guard capabilities.acceptRequest else { return nil }
        requestBusyIDs.insert(request.id)
        let startedAt = encryptionSwitchRevisions
        do {
            let fetched = try await repository.acceptRequest(id: request.id)
            let conversation = adoptFreshEncryption([fetched], startedAt: startedAt).first ?? fetched
            requests.removeAll { $0.id == request.id }
            if !conversations.contains(where: { $0.id == conversation.id }) {
                conversations.insert(conversation, at: 0)
            }
            requestBusyIDs.remove(request.id)
            HapticEngine.shared.play(.success)
            return conversation
        } catch {
            requestBusyIDs.remove(request.id)
            actionError = "Couldn't update this request."
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    func declineRequest(_ request: MessageRequest) async {
        guard capabilities.declineRequest else { return }
        requestBusyIDs.insert(request.id)
        do {
            try await repository.declineRequest(id: request.id)
            requests.removeAll { $0.id == request.id }
            requestBusyIDs.remove(request.id)
            HapticEngine.shared.play(.success)
        } catch {
            requestBusyIDs.remove(request.id)
            actionError = "Couldn't update this request."
            HapticEngine.shared.play(.failure)
        }
    }

    /// Swipe / context menu "Mark as Read" (`POST /v1/conversations/:id/read`).
    func markConversationRead(_ id: ConversationID) async {
        guard capabilities.markRead, let before = conversation(id: id), before.isUnread else { return }
        clearUnreadLocally(id)
        HapticEngine.shared.play(.confirmation)
        #if DEBUG
        if MessagingDebugFixture.isEnabled { return }
        #endif
        do {
            try await repository.markRead(conversation: id)
        } catch {
            if let index = conversations.firstIndex(where: { $0.id == id }) { conversations[index] = before }
            actionError = "Couldn't mark as read."
        }
    }

    private func clearUnreadLocally(_ id: ConversationID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let c = conversations[index]
        guard c.unreadCount != 0 || c.markedUnread else { return }
        // `POST /read` also clears a manual unread marker server-side.
        conversations[index] = Conversation(
            id: c.id, kind: c.kind, participants: c.participants, lastMessage: c.lastMessage,
            unreadCount: 0, updatedAt: c.updatedAt, titleOverride: c.titleOverride,
            isMuted: c.isMuted, isArchived: c.isArchived, group: c.group, markedUnread: false
        )
    }

    private func setMarkedUnreadLocally(_ id: ConversationID, _ marked: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }),
              conversations[index].markedUnread != marked else { return }
        conversations[index].markedUnread = marked
    }

    /// Swipe / context menu "Mark as Unread" (`POST /v1/conversations/:id/unread`). Only with
    /// the server's `markUnread` capability; never touches read receipts.
    func markConversationUnread(_ id: ConversationID) async {
        guard capabilities.markUnread, let before = conversation(id: id), !before.isUnread else { return }
        setMarkedUnreadLocally(id, true)
        HapticEngine.shared.play(.confirmation)
        #if DEBUG
        if MessagingDebugFixture.isEnabled { return }
        #endif
        do {
            let marked = try await repository.setMarkedUnread(conversation: id, unread: true)
            setMarkedUnreadLocally(id, marked)
            await refreshUnreadSummary()
        } catch {
            setMarkedUnreadLocally(id, false)
            actionError = "Couldn't mark as unread."
        }
    }

    // MARK: Live comments (messaging socket, `liveComments` capability)

    /// Comments sheet opened: follow the post over the socket if the server offers it.
    /// Returns false when live comments aren't available (the caller keeps polling).
    @discardableResult
    func followPostComments(_ postID: String) async -> Bool {
        await probeCapabilities()
        let live = capabilities.liveComments
        guard live.enabled, capabilities.realtime else { return false }
        startRealtimeIfNeeded()
        guard let realtime else { return false }
        realtime.subscribePost(postID, frame: live.subscribeFrame, unsubscribeFrame: live.unsubscribeFrame)
        return true
    }

    func unfollowPostComments(_ postID: String) {
        realtime?.unsubscribePost(postID)
        livePostIDs.remove(postID)
        postCommentPulse[postID] = nil
        postEngagement[postID] = nil
    }

    /// The 1:1 conversation with a person, matched on handle (case-insensitive, optional "@") or id.
    func directConversation(with person: String) -> Conversation? {
        let key = person.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard !key.isEmpty else { return nil }
        return conversations.first { c in
            c.kind != .group && c.participants.count <= 2 && c.participants.contains {
                $0.handle.lowercased() == key || $0.id.lowercased() == key
            }
        }
    }

    func conversation(id: ConversationID) -> Conversation? {
        conversations.first { $0.id == id }
    }

    /// The person this conversation's header should show: the record's
    /// participant when the record has loaded, the thread's own newest
    /// incoming sender until then (B5).
    func headerPeer(for id: ConversationID) -> ConversationParticipant? {
        ConversationHeaderPeer.resolve(record: conversation(id: id), messages: messages(for: id))
    }

    func messages(for id: ConversationID) -> [Message] {
        let raw = threads[id] ?? []  // read through `threads` so observation still tracks it
        let sorted: [Message]
        if let cached = chronologicalCache[id] { sorted = cached }
        else { sorted = MessagingOrdering.messagesChronological(raw); chronologicalCache[id] = sorted }
        // Disappearing messages: hide anything past `expiresAt` even before `message.expired` lands.
        let visible: [Message]
        if capabilities.features4.disappearing, sorted.contains(where: { $0.expiresAt != nil }) {
            let now = Date()
            visible = sorted.filter { ($0.expiresAt ?? .distantFuture) > now }
        } else {
            visible = sorted
        }
        // Keep the long-press preview snapshot current whenever a thread is in memory.
        // Hand over the UNFILTERED thread: the cache drops deleted/expired lines
        // itself and records their ids, so an all-expired thread clears the preview
        // (and suppresses the stale inbox snippet) instead of leaving it standing.
        if !sorted.isEmpty { InboxChatPreviewCache.remember(conversationID: id, messages: sorted) }
        return visible
    }

    /// Sign-out / account switch: drop the previous account's in-memory data so the next
    /// account never sees it while its own first page loads (stores outlive the session).
    /// Also closes the realtime socket / presence heartbeat, which nothing stopped before
    /// (it kept reconnecting with the revoked session after sign-out).
    func resetForAccountChange() {
        // First, before anything is cleared: from here on, a still-mounted
        // view's parting or debounced write under the old generation is
        // refused, whatever order SwiftUI unmounts it in.
        accountGeneration += 1
        clearGraceOutboxForAccountChange()
        livePostIDs = []
        pinnedMessages = [:]
        scheduledByConversation = [:]
        quickReplies = []
        serverFolders = []
        savedItems = []
        savedCursor = nil
        systemNotes = [:]
        storyReactionPulse = [:]
        postCommentPulse = [:]
        postEngagement = [:]
        stopRealtime()
        // Next account re-probes (and restarts realtime) on its first Messages visit.
        probedV2 = false
        probeTask = nil
        // No load begun under the previous account can be joined or
        // land: the flights go, and the generation bump above already
        // refuses their tickets. Sequences stay monotonic on purpose
        // (see ThreadLoadTicket).
        threadLoadFlights = [:]
        threadLoadsNeedingFreshRequest = []
        conversations = []
        conversationCursor = nil
        conversationHasMore = false
        conversationState = .idle
        threads = [:]
        // Unsent words are the previous account's too, new-chat drafts
        // and their sticker tokens included. The defaults purge removes
        // messages.drafts.v1, but only clearing memory stops the next
        // account restoring them here or a later draft write saving
        // them back; the didSet also replaces any save already pending.
        drafts = [:]
        failedEditTexts = [:]
        // Chat media is the previous account's plaintext: cancel any
        // upload still running, drop every staged row and attempt, and
        // purge the account-scoped files (staged, decrypted and
        // downloaded) outright.
        for task in chatMediaTasks.values { task.cancel() }
        chatMediaTasks = [:]
        for task in chatAttachmentFetchTasks.values { task.cancel() }
        chatAttachmentFetchTasks = [:]
        chatMediaAttempts = [:]
        chatMediaProgress = [:]
        stagedChatAttachments = [:]
        blockedParticipantIDs = []
        sendingIDs = []
        ChatAttachmentFiles.purgeAll()
        threadCursors = [:]
        threadHasMore = [:]
        threadState = [:]
        InboxChatPreviewCache.clear()
        typingPeople = [:]
        requests = []
        requestState = .idle
        // Find 168: chat privacy was the previous account's too, and
        // `loadPrivacyIfNeeded` trusts a loaded state — left alone,
        // the next account inherited their receipt/typing settings
        // for the whole session and never loaded its own.
        privacy = MessagingPrivacy()
        privacyState = .idle
        accountUnreadCount = nil
        presenceByActor = [:]
        groups = [:]
        historyHits = []
        historyHasMore = false
        historyCursor = nil
        historyState = .idle
        reactionDetails = [:]
        receiptsByMessage = [:]
        hiddenUnlockedThisSession = false
        actionError = nil
        actionErrorConversationID = nil
        e2eeEnrolmentError = nil
        e2eeQueuedTexts = []
        e2eeQueueAccountID = nil
        e2eeOwnActorIDs = []
        e2eeLifecycleTask?.cancel()
        e2eeLifecycleTask = nil
        e2eeLifecycleAccountID = nil
        encryptionEvents = [:]
        encryptionSwitchBusyIDs = []
        encryptionSwitchRevisions = [:]
        encryptedLocalMessageIDs = []
        // Per-conversation local organisation is the previous account's data
        // too: folder assignments, per-chat nicknames, mute state and
        // per-chat wallpapers. Clear memory AND the persisted copies (the
        // save helpers remove the key when handed an empty value) —
        // otherwise the next mutation would re-save the old values.
        folderAssignments = [:]
        MessagingLocalStore.save([:], "messages.folders.v1")
        nicknames = [:]
        MessagingLocalStore.save([:], "messages.nicknames.v1")
        muteUntil = [:]
        MessagingDateStore.save([:], "messages.muteUntil.v1")
        wallpapers = [:]
        MessagingLocalStore.save([:], "messages.wallpapers.v1")
        // Settings audit S01: hidden/archived chats, read anchors and per-chat colours were
        // the previous account's too, in memory as well as in defaults — without this the
        // next mutation would re-save them over the central purge.
        archivedIDs = []
        archivedSnapshots = [:]
        hiddenIDs = []
        hiddenPriorLevels = [:]
        lastReadIDs = [:]
        outgoingColorRaw = [:]
        MessagingIDSetStore.save([], "messages.archived.v1")
        MessagingArchiveSnapshotStore.save([:])
        MessagingIDSetStore.save([], "messages.hidden.v1")
        MessagingLocalStore.save([:], "messages.hiddenPriorLevels.v1")
        MessagingLocalStore.save([:], "messages.lastRead.v1")
        MessagingLocalStore.save([:], "messages.outgoingColor.v1")
    }

    func clearActionError() {
        actionError = nil
        actionErrorConversationID = nil
    }

    #if DEBUG
    func installDebugInbox(_ items: [Conversation]) {
        conversations = items
        accountUnreadCount = items.reduce(0) { $0 + $1.unreadCount }
        conversationState = .loaded
    }

    func installDebugThread(_ id: ConversationID, messages: [Message]) {
        threads[id] = messages
        threadState[id] = .loaded
    }

    #if DEBUG
    /// Item 13 test seam (DEBUG only): append one message to an installed
    /// debug thread, so UI tests can exercise the off-screen incoming flow.
    func appendDebugMessage(_ message: Message, to id: ConversationID) {
        guard threads[id] != nil else { return }
        threads[id]?.append(message)
    }

    /// Item 13 test seam: seed the saved read position from a
    /// `--debug-mark-read=<conversationID>:<messageID>` launch argument, so a
    /// UI test can reproduce a first open with unread messages without a
    /// server session.
    func applyDebugMarkReadArgument() {
        let prefix = "--debug-mark-read="
        let args = ProcessInfo.processInfo.arguments.filter { $0.hasPrefix(prefix) }
        guard let raw = args.last else { return }
        let value = raw.replacingOccurrences(of: prefix, with: "")
        let parts = value.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return }
        let targetConversation = String(parts[0])
        let targetMessage = String(parts[1])
        markReadLocally(targetMessage, in: targetConversation)
    }

    /// Item 13 test seam: append one incoming fixture message after the
    /// `--debug-incoming-after-ms=<ms>` launch-argument delay, so a UI test
    /// can exercise the "N new messages" pill while scrolled up.
    func scheduleDebugIncomingMessage(to id: ConversationID) {
        let prefix = "--debug-incoming-after-ms="
        let args = ProcessInfo.processInfo.arguments.filter { $0.hasPrefix(prefix) }
        guard let raw = args.last else { return }
        let text = raw.replacingOccurrences(of: prefix, with: "")
        guard let ms = Int(text) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(ms))
            appendDebugMessage(
                Message(
                    id: "debug-incoming-\(UUID().uuidString)",
                    conversationID: id,
                    sender: MessagingDebugFixture.sophia,
                    body: .text("Debug incoming"),
                    sentAt: Date(),
                    delivery: .read,
                    isOwn: false,
                    localDraft: nil
                ),
                to: id
            )
        }
    }
    #endif

    func installDebugRequests(_ items: [MessageRequest]) {
        requests = items
        requestState = .loaded
    }
    #endif

    private func refreshUnreadSummary() async {
        accountUnreadCount = try? await repository.unreadSummary()
    }

    private func noteLocalSend(_ message: Message, preview: String) {
        guard let index = conversations.firstIndex(where: { $0.id == message.conversationID }) else { return }
        // Mutated, never rebuilt: rebuilding dropped the encryption
        // state, the group summary, the theme and every other field
        // the initializer call did not name.
        var current = conversations[index]
        current.lastMessage = MessagePreview(
            id: message.id, body: preview, sentAt: message.sentAt,
            senderID: message.sender.id, kind: message.kind,
            attachmentSummary: message.attachments.isEmpty ? nil : ChatMediaPreview.label(attachments: message.attachments)
        )
        current.updatedAt = message.sentAt
        conversations[index] = current
    }

    private func replace(localID: MessageID, in conversation: ConversationID, with message: Message) {
        var items = threads[conversation] ?? []
        if items.contains(where: { $0.id == message.id }) {
            items.removeAll { $0.id == localID }
        } else if let index = items.firstIndex(where: { $0.id == localID }) {
            items[index] = message
        } else {
            items.append(message)
        }
        threads[conversation] = items
    }

    private func markSending(localID: MessageID, in conversation: ConversationID) {
        var items = threads[conversation] ?? []
        if let index = items.firstIndex(where: { $0.id == localID }) {
            var sending = items[index]
            sending.delivery = .sending
            items[index] = sending
            threads[conversation] = items
        }
    }

    private func markFailed(localID: MessageID, in conversation: ConversationID) {
        var items = threads[conversation] ?? []
        if let index = items.firstIndex(where: { $0.id == localID }) {
            var failed = items[index]
            failed.delivery = .failed
            items[index] = failed
            threads[conversation] = items
        }
    }

    private func remove(messageID: MessageID, in conversation: ConversationID) {
        threads[conversation]?.removeAll { $0.id == messageID }
    }

    private func userMessage(_ api: APIError, fallback: String) -> String {
        switch api {
        case .unauthenticated: api.userFacingMessage
        case .unconfigured: api.userFacingMessage
        default: fallback
        }
    }

    // MARK: - Device-only inbox organisation (archive, hide, folders, timed mute)

    func isArchived(_ id: ConversationID) -> Bool { archivedIDs.contains(id) }
    func isHidden(_ id: ConversationID) -> Bool { hiddenIDs.contains(id) }

    var archivedConversations: [Conversation] {
        let live = conversations.filter { isArchived($0.id) }
        let missing = archivedIDs.subtracting(live.map(\.id)).compactMap { archivedSnapshots[$0]?.conversation }
        return MessagingOrdering.conversationsNewestFirst(live + missing)
    }

    var hiddenConversations: [Conversation] {
        MessagingOrdering.conversationsNewestFirst(conversations.filter { isHidden($0.id) })
    }

    var folderNames: [String] {
        Array(Set(folderAssignments.values.filter { !$0.isEmpty })).sorted()
    }

    func folder(for id: ConversationID) -> String? {
        folderAssignments[id].flatMap { $0.isEmpty ? nil : $0 }
    }

    func conversations(inFolder name: String) -> [Conversation] {
        inboxConversations(includeArchived: false, includeHidden: false).filter { folder(for: $0.id) == name }
    }

    func setFolder(_ name: String?, for id: ConversationID) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { folderAssignments[id] = nil } else { folderAssignments[id] = trimmed }
        MessagingLocalStore.save(folderAssignments, "messages.folders.v1")
    }

    /// Find 455, fail closed: a chat is hidden only once its
    /// notifications are confirmed unnamed or silent, never widened
    /// (see LockedChatPolicy). Capabilities not loaded, a chat not
    /// in the list or a refused level change leave it visible with
    /// the reason in actionError, because a hidden chat whose pushes
    /// still name the sender is a claim this screen must not make.
    /// A chat already silent or generic needs no request: the loaded
    /// level is the protection.
    @discardableResult
    func hide(_ id: ConversationID) async -> Bool {
        guard !hiddenIDs.contains(id) else { return true }
        guard hiddenTransitions.insert(id).inserted else { return false }
        defer { hiddenTransitions.remove(id) }
        guard let conversation = conversations.first(where: { $0.id == id }) else {
            actionError = "This chat was not hidden: it is not loaded, so its notifications could not be made private. Refresh and try again."
            return false
        }
        let prior = conversation.notificationLevel ?? "all"
        guard let target = LockedChatPolicy.levelOnLock(
            prior: prior, offered: capabilities.features4.notificationLevels) else {
            actionError = "This chat was not hidden: its notifications cannot be made private right now, so hiding it would still let pushes name the sender."
            return false
        }
        if prior != target {
            let previousPrior = hiddenPriorLevels[id]
            hiddenPriorLevels[id] = prior
            MessagingLocalStore.save(hiddenPriorLevels, "messages.hiddenPriorLevels.v1")
            guard await setNotificationLevel(id, level: target) else {
                hiddenPriorLevels[id] = previousPrior
                MessagingLocalStore.save(hiddenPriorLevels, "messages.hiddenPriorLevels.v1")
                actionError = "This chat was not hidden: its notifications could not be made private. Try again."
                return false
            }
        }
        hiddenIDs.insert(id)
        MessagingIDSetStore.save(hiddenIDs, "messages.hidden.v1")
        // Hits already loaded for this chat leave search with it.
        historyHits.removeAll { $0.conversationID == id }
        HapticEngine.shared.play(.confirmation)
        return true
    }

    /// The saved prior level is restored and confirmed BEFORE the
    /// chat leaves the folder, and erased only then. A failure keeps
    /// the chat hidden and the prior level kept, so a retry can still
    /// put notifications back exactly as they were.
    @discardableResult
    func unhide(_ id: ConversationID) async -> Bool {
        guard hiddenIDs.contains(id) else { return true }
        guard hiddenTransitions.insert(id).inserted else { return false }
        defer { hiddenTransitions.remove(id) }
        if let prior = hiddenPriorLevels[id] {
            guard let conversation = conversations.first(where: { $0.id == id }) else {
                actionError = "This chat is still hidden: it is not loaded, so its earlier notification setting could not be restored. Refresh and try again."
                return false
            }
            if (conversation.notificationLevel ?? "all") != prior {
                guard let restore = LockedChatPolicy.levelOnUnlock(
                    prior: prior, offered: capabilities.features4.notificationLevels),
                      await setNotificationLevel(id, level: restore) else {
                    actionError = "This chat is still hidden: its earlier notification setting could not be restored. Try again."
                    return false
                }
            }
        }
        hiddenIDs.remove(id)
        MessagingIDSetStore.save(hiddenIDs, "messages.hidden.v1")
        hiddenPriorLevels[id] = nil
        MessagingLocalStore.save(hiddenPriorLevels, "messages.hiddenPriorLevels.v1")
        HapticEngine.shared.play(.selection)
        return true
    }

    func unlockHiddenFolder() { hiddenUnlockedThisSession = true }

    func lockHiddenFolder() { hiddenUnlockedThisSession = false }

    func muteUntilDate(for id: ConversationID) -> Date? { muteUntil[id] }

    func mute(id: ConversationID, for duration: MessageMuteDuration) async {
        guard capabilities.mute else { return }
        await applyMute(id, muted: true)
        if duration == .forever {
            muteUntil[id] = nil
        } else {
            muteUntil[id] = Date().addingTimeInterval(duration.seconds)
        }
        MessagingDateStore.save(muteUntil, "messages.muteUntil.v1")
    }

    func unmuteNow(_ id: ConversationID) async {
        muteUntil[id] = nil
        MessagingDateStore.save(muteUntil, "messages.muteUntil.v1")
        await applyMute(id, muted: false)
    }

    /// Applies expired timed mutes. Safe to call when the inbox or a chat appears.
    func expireTimedMutesIfNeeded() async {
        let now = Date()
        let expired = muteUntil.filter { $0.value <= now }.map(\.key)
        guard !expired.isEmpty else { return }
        for id in expired {
            muteUntil[id] = nil
            await applyMute(id, muted: false)
        }
        MessagingDateStore.save(muteUntil, "messages.muteUntil.v1")
    }

    private func applyMute(_ id: ConversationID, muted: Bool) async {
        guard capabilities.mute else { return }
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations[index].isMuted = muted
        }
        do { try await repository.setMuted(conversation: id, muted: muted) } catch {
            if let i = conversations.firstIndex(where: { $0.id == id }) { conversations[i].isMuted = !muted }
            actionError = "Couldn't update mute."
        }
    }

    func markAllVisibleRead() async {
        let unread = visibleConversations.filter(\.isUnread)
        for conversation in unread {
            await markConversationRead(conversation.id)
        }
    }

    #if DEBUG
    func resetInboxOrganisationForTesting() {
        archivedIDs = []
        archivedSnapshots = [:]
        hiddenIDs = []
        hiddenPriorLevels = [:]
        hiddenUnlockedThisSession = false
        folderAssignments = [:]
        muteUntil = [:]
        MessagingIDSetStore.save([], "messages.archived.v1")
        MessagingArchiveSnapshotStore.save([:])
        MessagingIDSetStore.save([], "messages.hidden.v1")
        MessagingLocalStore.save([:], "messages.folders.v1")
        MessagingDateStore.save([:], "messages.muteUntil.v1")
    }

    func archiveLocallyForTesting(_ id: ConversationID) {
        if let current = conversation(id: id) { rememberArchived(current) }
    }

    func setMuteUntilForTesting(_ id: ConversationID, date: Date?) {
        muteUntil[id] = date
        MessagingDateStore.save(muteUntil, "messages.muteUntil.v1")
    }

    func installDebugThread(_ items: [Message], conversationID: ConversationID) {
        threads[conversationID] = items
    }
    #endif

    private func rememberArchived(_ conversation: Conversation) {
        // A snapshot is not fresh evidence; the records keep its mode.
        var stored = adoptCachedEncryption([conversation]).first ?? conversation
        stored.isArchived = true
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index].isArchived = true
        } else {
            conversations.append(stored)
        }
        archivedIDs.insert(conversation.id)
        archivedSnapshots[conversation.id] = MessagingArchivedSnapshot(conversation: stored)
        MessagingIDSetStore.save(archivedIDs, "messages.archived.v1")
        MessagingArchiveSnapshotStore.save(archivedSnapshots)
    }

    private func forgetArchived(_ id: ConversationID) {
        archivedIDs.remove(id)
        archivedSnapshots[id] = nil
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations[index].isArchived = false
        }
        MessagingIDSetStore.save(archivedIDs, "messages.archived.v1")
        MessagingArchiveSnapshotStore.save(archivedSnapshots)
    }

    /// Reconciles a server inbox page with local archive/hide flags without inventing chats the API never returned,
    /// while keeping archived snapshots so the Archived folder still has something to show.
    private func adoptInbox(_ items: [Conversation], replacing: Bool) {
        // Encryption was settled by the caller, who knows whether
        // the payload is a fresh server answer or a cache.
        adoptServerChatPins(items)
        var incoming = items
        for index in incoming.indices {
            if archivedIDs.contains(incoming[index].id) {
                incoming[index].isArchived = true
                archivedSnapshots[incoming[index].id] = MessagingArchivedSnapshot(conversation: incoming[index])
            }
        }
        if replacing {
            let incomingIDs = Set(incoming.map(\.id))
            let retained = conversations.filter { !incomingIDs.contains($0.id) && isArchived($0.id) }
            conversations = incoming + retained
            MessagingArchiveSnapshotStore.save(archivedSnapshots)
        } else {
            conversations = incoming
        }
    }
}

enum MessagingDraftStore {
    static let key = "messages.drafts.v1"
    static let maxChats = 50
    static let maxLength = 4000

    static func load(_ defaults: UserDefaults = .standard) -> [ConversationID: String] {
        (defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
    }

    @MainActor private static var pending: Task<Void, Never>?

    @MainActor static func scheduleSave(_ drafts: [ConversationID: String], _ defaults: UserDefaults = .standard) {
        pending?.cancel()
        let snapshot = drafts
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            save(snapshot, defaults)
        }
    }

    static func save(_ drafts: [ConversationID: String], _ defaults: UserDefaults = .standard) {
        let kept = drafts
            .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .prefix(maxChats)
            .reduce(into: [String: String]()) { $0[$1.key] = String($1.value.prefix(maxLength)) }
        if kept.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(kept, forKey: key) }
    }
}

/// Device-local pinned chats (max 9, like system Messages). Greenfield has no pin route.
enum MessagingPinStore {
    static let key = "messages.pinned.v1"
    static let limit = 9
    static func load(_ defaults: UserDefaults = .standard) -> [ConversationID] {
        Array((defaults.stringArray(forKey: key) ?? []).prefix(limit))
    }
    static func save(_ ids: [ConversationID], _ defaults: UserDefaults = .standard) {
        defaults.set(Array(ids.prefix(limit)), forKey: key)
    }
}


enum MessagingLocalStore {
    static func dictionary(_ key: String) -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
    }
    static func save(_ value: [String: String], _ key: String) {
        if value.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(value, forKey: key) }
    }
}


enum MessageMuteDuration: String, CaseIterable, Identifiable, Sendable {
    case hour, eightHours, week, forever
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hour: "1 hour"
        case .eightHours: "8 hours"
        case .week: "1 week"
        case .forever: "Until I unmute"
        }
    }
    var seconds: TimeInterval {
        switch self {
        case .hour: 60 * 60
        case .eightHours: 8 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        case .forever: 0
        }
    }
}

struct MessagingArchivedSnapshot: Hashable, Sendable {
    var conversation: Conversation
}

enum MessagingIDSetStore {
    static func load(_ key: String, _ defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }
    static func save(_ ids: Set<String>, _ key: String, _ defaults: UserDefaults = .standard) {
        if ids.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(Array(ids), forKey: key) }
    }
}

enum MessagingDateStore {
    static func load(_ key: String, _ defaults: UserDefaults = .standard) -> [String: Date] {
        let raw = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }
    static func save(_ value: [String: Date], _ key: String, _ defaults: UserDefaults = .standard) {
        if value.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(value.mapValues(\.timeIntervalSince1970), forKey: key)
        }
    }
}

enum MessagingArchiveSnapshotStore {
    private static let key = "messages.archivedSnapshots.v1"

    static func load(_ defaults: UserDefaults = .standard) -> [ConversationID: MessagingArchivedSnapshot] {
        guard let data = defaults.data(forKey: key),
              let raw = try? JSONDecoder().decode([String: SnapshotDTO].self, from: data) else { return [:] }
        return raw.mapValues { MessagingArchivedSnapshot(conversation: $0.conversation) }
    }

    static func save(_ value: [ConversationID: MessagingArchivedSnapshot], _ defaults: UserDefaults = .standard) {
        if value.isEmpty {
            defaults.removeObject(forKey: key)
            return
        }
        let raw = Dictionary(uniqueKeysWithValues: value.map { ($0.key, SnapshotDTO($0.value.conversation)) })
        defaults.set(try? JSONEncoder().encode(raw), forKey: key)
    }

    private struct SnapshotDTO: Codable {
        var id: String
        var kind: String
        var title: String
        var handle: String?
        var updatedAt: Date
        var unreadCount: Int
        var preview: String
        var participantNames: [String]
        var participantIDs: [String]
        var participantHandles: [String]

        init(_ conversation: Conversation) {
            id = conversation.id
            kind = conversation.kind.rawValue
            title = conversation.title
            handle = conversation.handleLabel
            updatedAt = conversation.updatedAt
            unreadCount = conversation.unreadCount
            preview = conversation.lastMessage?.body ?? ""
            participantNames = conversation.participants.map(\.displayName)
            participantIDs = conversation.participants.map(\.id)
            participantHandles = conversation.participants.map(\.handle)
        }

        var conversation: Conversation {
            let people: [ConversationParticipant] = zip(participantIDs, zip(participantHandles, participantNames)).map { id, pair in
                ConversationParticipant(id: id, handle: pair.0, displayName: pair.1, avatarURL: nil)
            }
            let previewMessage: MessagePreview? = preview.isEmpty ? nil : MessagePreview(id: "archived-\(id)", body: preview, sentAt: updatedAt, senderID: people.first?.id)
            var conversation = Conversation(
                id: id,
                kind: ConversationKind(parsing: kind),
                participants: people,
                lastMessage: previewMessage,
                unreadCount: unreadCount,
                updatedAt: updatedAt,
                titleOverride: title
            )
            conversation.isArchived = true
            return conversation
        }
    }
}

enum MessageThreadSearchScope: String, CaseIterable, Identifiable, Sendable {
    case all, from, links, images, voice, starred
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .from: "From"
        case .links: "Links"
        case .images: "Photos"
        case .voice: "Voice"
        case .starred: "Starred"
        }
    }

    func matches(_ message: Message, query: String, starredIDs: Set<MessageID>, senderNeedle: String?) -> Bool {
        // Speed: compare in place (no lower-cased copies of every body and name per keystroke).
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let stickerHit = !q.isEmpty && ModulaLocalSticker.extract(message.body.text).stickers.contains {
            MessagingOrdering.contains($0.label, q)
        }
        let hasText = q.isEmpty
            || MessagingOrdering.contains(message.body.text, q)
            || stickerHit
            || MessagingOrdering.contains(message.sender.displayName, q)
            || MessagingOrdering.contains(message.sender.handle, q)
        let url = MessageInlineContent.firstURL(in: message.body.text)
        switch self {
        case .all: return hasText
        case .from:
            let needle = (senderNeedle ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty else { return false }
            return MessagingOrdering.contains(message.sender.displayName, needle)
                || MessagingOrdering.contains(message.sender.handle, needle)
        case .links:
            return url != nil && (q.isEmpty || hasText || MessagingOrdering.contains(url?.absoluteString, q))
        case .images:
            guard let url, case .image = MessageInlineContent.classify(url) else { return false }
            return q.isEmpty || hasText
        case .voice:
            return message.kind == .voice && !message.isDeleted && (q.isEmpty || hasText)
        case .starred:
            return starredIDs.contains(message.id) && (q.isEmpty || hasText)
        }
    }
}

enum MessageRecentTokenStore {
    static let key = "messages.recentTokens.v1"
    static let limit = 12

    static func load(_ defaults: UserDefaults = .standard) -> [String] {
        Array((defaults.stringArray(forKey: key) ?? []).prefix(limit))
    }

    static let reactionKey = "messages.lastReaction.v1"

    static func remember(_ token: String, _ defaults: UserDefaults = .standard) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var items = load(defaults).filter { $0 != trimmed }
        items.insert(trimmed, at: 0)
        defaults.set(Array(items.prefix(limit)), forKey: key)
    }

    static func lastReaction(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: reactionKey)
    }

    static func rememberReaction(_ emoji: String, _ defaults: UserDefaults = .standard) {
        let trimmed = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        defaults.set(trimmed, forKey: reactionKey)
        remember(trimmed, defaults)
    }
}

extension MessagingStore {
    func freshClientMessageId() -> String? {
        guard capabilities.idempotentSend else { return nil }
        return UUID().uuidString
    }

    func confirmedWithDelivery(_ confirmed: Message, fallbackReply: MessageReplyPreview?) -> Message {
        var message = confirmed
        if message.delivery == .unknown { message.delivery = .sent }
        if message.replyTo == nil { message.replyTo = fallbackReply }
        return message
    }

    // MARK: Privacy

    func loadPrivacyIfNeeded() async {
        guard capabilities.privacyControls else { return }
        if privacyState == .loaded || privacyState == .loading { return }
        privacyState = .loading
        let generation = accountGeneration
        do {
            let loaded = try await repository.privacy()
            // A load that started under the previous account must not
            // land on the next one (find 168).
            guard generation == accountGeneration else { return }
            privacy = loaded
            privacyState = .loaded
        } catch {
            guard generation == accountGeneration else { return }
            privacyState = .failed("Couldn't load chat privacy.")
        }
    }

    func setReadReceipts(_ on: Bool) async { await patchPrivacy(["readReceipts": .bool(on)]) }
    func setTypingIndicators(_ on: Bool) async { await patchPrivacy(["typingIndicators": .bool(on)]) }
    func setPresenceVisibility(_ value: PresenceVisibility) async {
        await patchPrivacy(["presenceVisibility": .string(value.rawValue)])
    }
    func setNotificationPreview(_ value: NotificationPreviewSetting) async {
        await patchPrivacy(["notificationPreview": .string(value.rawValue)])
    }

    private func patchPrivacy(_ fields: [String: JSONValue]) async {
        guard capabilities.privacyControls else { return }
        // Captured before the patch (PR 636 review blocker): the reset
        // clears privacy to idle, but a patch already in flight under the
        // previous account could otherwise land its response afterwards
        // and mark those settings loaded on the next account. Success,
        // the 409 re-fetch and the error banner all land through the
        // guarded seams.
        let generation = accountGeneration
        var body = fields
        if privacy.version > 0 { body["version"] = .number(Double(privacy.version)) }
        do {
            let updated = try await repository.updatePrivacy(body)
            guard landPrivacyResponse(updated, markLoaded: true, generation: generation) else { return }
            HapticEngine.shared.play(.confirmation)
        } catch APIError.rejected(409, _) {
            // Already switched: do not even re-fetch, that would read the
            // next account's settings to settle the previous account's patch.
            guard isCurrentAccountGeneration(generation) else { return }
            if let fresh = try? await repository.privacy() {
                landPrivacyResponse(fresh, markLoaded: false, generation: generation)
            }
            landPrivacyError("Chat privacy was updated on another device. Try again.", generation: generation)
        } catch {
            landPrivacyError("Couldn't update chat privacy.", generation: generation)
        }
    }

    // MARK: Groups

    /// Bulk-first group creation (chat group P0, 2026-12-16).
    /// Discover offers people production cannot message — its
    /// suggested list checks the profile only, while the groups
    /// route needs an active account behind the exact lowercase
    /// handle — and one such handle used to fail the whole group
    /// behind a generic error. The typed outcome lets the picker
    /// ask before anyone is left out; see `GroupCreationFlow`.
    func createGroup(title: String, description: String?,
                     candidates: [GroupCreationCandidate], ownHandle: String?) async -> GroupCreationOutcome {
        await runGroupCreation(title: title, description: description,
                               candidates: candidates, ownHandle: ownHandle, sequential: false)
    }

    /// The consented recovery: create with everyone who can be
    /// added, name everyone who could not. Only the picker's
    /// explicit confirmation calls this.
    func createGroupWithAvailable(title: String, description: String?,
                                  candidates: [GroupCreationCandidate], ownHandle: String?) async -> GroupCreationOutcome {
        await runGroupCreation(title: title, description: description,
                               candidates: candidates, ownHandle: ownHandle, sequential: true)
    }

    private func runGroupCreation(title: String, description: String?,
                                  candidates raw: [GroupCreationCandidate],
                                  ownHandle: String?, sequential: Bool) async -> GroupCreationOutcome {
        guard capabilities.groups else {
            return .failed("Group chats aren't available on this server yet.")
        }
        let clean = GroupCreationRules.cleanTitle(title)
        guard !clean.isEmpty else { return .failed("Add a group name.") }
        let details = GroupCreationRules.cleanDescription(description)
        let candidates = GroupCreationRules.candidates(raw, ownHandle: ownHandle)
        guard !candidates.isEmpty else { return .failed("Choose at least one person.") }
        // Every leg belongs to the account that started it: a
        // switch partway stops the next request and keeps the
        // result, and its error, off the next account.
        let generation = accountGeneration
        let startedAt = encryptionSwitchRevisions
        let create: GroupCreationFlow.Create = { handles in
            guard self.isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
            return try await self.repository.createGroup(title: clean, description: details, handles: handles)
        }
        let add: GroupCreationFlow.Add = { id, handle in
            guard self.isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
            let result = try await self.repository.addGroupMembers(id, handles: [handle])
            guard self.isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
            self.groups[id] = result.group
        }
        let outcome = sequential
            ? await GroupCreationFlow.withAvailable(candidates: candidates, create: create, add: add)
            : await GroupCreationFlow.bulk(candidates: candidates, create: create)
        guard case .created(let fetched, let notAdded, let interrupted) = outcome else {
            if case .needsConfirmation = outcome {} else { HapticEngine.shared.play(.failure) }
            return outcome
        }
        guard isCurrentAccountGeneration(generation) else {
            return .failed("The account changed, so this group was not finished here.")
        }
        var conversation = adoptFreshEncryption([fetched], startedAt: startedAt).first ?? fetched
        conversations.removeAll { $0.id == conversation.id }
        conversations.insert(conversation, at: 0)
        conversationState = .loaded
        if sequential {
            // The seed response knows one member; the list and the
            // header should open with everyone who was added. A
            // refresh that fails or pages the group out never loses
            // the group the server just made.
            await refreshInbox()
            guard isCurrentAccountGeneration(generation) else {
                return .failed("The account changed, so this group was not finished here.")
            }
            if let fresh = conversations.first(where: { $0.id == conversation.id }) {
                conversation = fresh
            } else {
                conversations.insert(conversation, at: 0)
                conversationState = .loaded
            }
        }
        // A stale unscoped error must not greet the new group; who
        // was left out rides the existing scoped banner in the
        // thread itself, named, until dismissed.
        clearActionError()
        if !notAdded.isEmpty {
            setActionError(GroupCreationRules.notAddedMessage(notAdded, interrupted: interrupted),
                           conversationID: conversation.id)
        }
        HapticEngine.shared.play(.success)
        return .created(conversation: conversation, notAdded: notAdded, interrupted: interrupted)
    }

    /// How a group load ended, so a caller already holding a cached
    /// group can tell a fresh copy from a failed refresh. The store's
    /// actionError cannot say that: success leaves it alone, so a
    /// stale "Couldn't load group info." looks exactly like a new one.
    enum GroupLoadOutcome: Equatable { case loaded, failed, cancelled }

    @discardableResult
    func loadGroup(_ id: ConversationID) async -> GroupLoadOutcome {
        guard capabilities.groups else { return .failed }
        let generation = accountGeneration
        do {
            let fetched = try await repository.group(id)
            guard isCurrentAccountGeneration(generation) else { return .cancelled }
            groups[id] = fetched
            return .loaded
        } catch {
            guard isCurrentAccountGeneration(generation) else { return .cancelled }
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                return .cancelled
            }
            actionError = "Couldn't load group info."
            return .failed
        }
    }

    func renameGroup(_ id: ConversationID, title: String, description: String?) async -> Bool {
        guard capabilities.groups, groups[id]?.canAdmin == true else { return false }
        do {
            groups[id] = try await repository.updateGroup(id, title: title, description: description)
            if let index = conversations.firstIndex(where: { $0.id == id }), var summary = conversations[index].group {
                summary.title = title
                summary.description = description
                conversations[index].group = summary
            }
            HapticEngine.shared.play(.success)
            return true
        } catch {
            actionError = "Couldn't update this group."
            return false
        }
    }

    func addGroupMembers(_ id: ConversationID, handles: [String]) async -> Bool {
        guard capabilities.groups, groups[id]?.canAdmin == true else { return false }
        do {
            let result = try await repository.addGroupMembers(id, handles: handles)
            groups[id] = result.group
            HapticEngine.shared.play(.success)
            return true
        } catch {
            // Messaging words, never the global module FORBIDDEN
            // copy, and never which side of the refusal it was.
            actionError = GroupCreationRules.failureMessage(error, fallback: "Couldn't add people to this group.")
            return false
        }
    }

    func removeGroupMember(_ id: ConversationID, actor: String) async -> Bool {
        guard capabilities.groups, groups[id]?.canAdmin == true else { return false }
        do {
            try await repository.removeGroupMember(id, actor: actor)
            await loadGroup(id)
            HapticEngine.shared.play(.confirmation)
            return true
        } catch {
            actionError = "Couldn't remove this person."
            return false
        }
    }

    func setGroupRole(_ id: ConversationID, actor: String, role: GroupRole) async -> Bool {
        guard capabilities.groups, groups[id]?.isOwner == true else { return false }
        do {
            groups[id] = try await repository.setGroupRole(id, actor: actor, role: role)
            HapticEngine.shared.play(.success)
            return true
        } catch {
            actionError = "Couldn't change this role."
            return false
        }
    }

    func leaveGroup(_ id: ConversationID) async -> Bool {
        guard capabilities.groups else { return false }
        do {
            try await repository.leaveGroup(id)
            groups[id] = nil
            conversations.removeAll { $0.id == id }
            threads[id] = nil
            HapticEngine.shared.play(.confirmation)
            return true
        } catch {
            actionError = "Couldn't leave this group."
            return false
        }
    }

    func mentionCandidates(in id: ConversationID, query: String?) -> [ModulaComposerMention] {
        // No "@…" being typed → no suggestion card (it used to sit above the composer permanently).
        guard capabilities.mentions, query != nil else { return [] }
        let people: [ConversationParticipant]
        if let members = groups[id]?.members {
            people = members.filter { !$0.isMe && $0.state == "active" && !$0.blocked }.map(\.participant)
        } else if let conversation = conversation(id: id) {
            people = conversation.participants
        } else {
            return []
        }
        let needle = (query ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
        return people
            .filter { needle.isEmpty || $0.handle.lowercased().contains(needle) || $0.displayName.lowercased().contains(needle) }
            .prefix(8)
            .map { ModulaComposerMention(id: $0.id, handle: $0.handle, displayName: $0.displayName, avatarURL: $0.avatarURL) }
    }

    // MARK: Reactors and seen-by

    func loadReactionDetails(_ message: Message) async {
        guard capabilities.reactionDetails, !message.id.hasPrefix("local-") else { return }
        do {
            reactionDetails[message.id] = try await repository.reactionDetails(conversation: message.conversationID, message: message.id)
        } catch {
            actionError = "Couldn't load who reacted."
        }
    }

    /// `quiet`: background loads (the avatar stack under your last message) never raise an error toast.
    func loadReceipts(_ message: Message, quiet: Bool = false) async {
        guard capabilities.groupReadReceipts, message.isOwn, !message.id.hasPrefix("local-") else { return }
        do {
            receiptsByMessage[message.id] = try await repository.receipts(conversation: message.conversationID, message: message.id)
        } catch APIError.rejected(403, _) {
            receiptsByMessage[message.id] = MessageReceipts(readBy: [], notYet: [], hiddenCount: 0, receiptsDisabled: true)
        } catch {
            if !quiet { actionError = "Couldn't load who has read this." }
        }
    }

    // MARK: History search

    /// Find 181a B1: filtering chats treated as encrypted here can empty
    /// a whole global page while the server still has older plaintext
    /// hits. Global paging used to be triggered only by the last visible
    /// hit appearing, so an empty first page hid the block and stranded
    /// everything older. A batch now keeps fetching while a page adds no
    /// new allowed hits, but never without bound: at most this many
    /// pages (30 hits each) per search or explicit continuation. If the
    /// cap is reached with older pages left, the cursor and hasMore stay
    /// and the view says older messages have not been searched yet, with
    /// a control that runs one more bounded batch. Encrypted hits are
    /// dropped at response time and never stored. Pure decisions, so the
    /// empty-page, cap and bad-cursor cases are unit-testable.
    static let historySearchPagesPerBatch = 10

    static func historySearchHasContinuation(
        hasMore: Bool, nextCursor: String?, previousCursor: String?
    ) -> Bool {
        // A missing or unadvanced cursor cannot page anywhere new;
        // treating it as more would loop on the same page.
        hasMore && nextCursor != nil && nextCursor != previousCursor
    }

    static func historySearchShouldFetchNextPage(
        newAllowedHitCount: Int, pagesFetched: Int,
        hasMore: Bool, nextCursor: String?, previousCursor: String?
    ) -> Bool {
        newAllowedHitCount == 0
            && pagesFetched < historySearchPagesPerBatch
            && historySearchHasContinuation(
                hasMore: hasMore, nextCursor: nextCursor, previousCursor: previousCursor)
    }

    /// Whether the explicit older-messages control can run another batch.
    var historySearchCanSearchOlder: Bool {
        historyHasMore && historyCursor != nil && historyState != .loading
    }

    /// Drops already-loaded global hits whose chat is treated as
    /// encrypted now (it may have been encrypted since the page arrived).
    /// Treatment is read once per conversation, not once per hit, because
    /// the records live in the Keychain; called on return to the inbox and
    /// around every batch, never from view rendering.
    func pruneEncryptedHistoryHits() {
        // Find 455: a hidden chat is out of global search too, locked
        // or unlocked. Search inside the chat still works once it is
        // open; the inbox field must never surface its words.
        historyHits.removeAll { isHidden($0.conversationID) }
        guard !historyHits.isEmpty else { return }
        var treatedByConversation: [ConversationID: Bool] = [:]
        historyHits = Self.searchHitsExcludingEncrypted(historyHits) { id in
            if let treated = treatedByConversation[id] { return treated }
            let treated = isTreatedAsEncrypted(id)
            treatedByConversation[id] = treated
            return treated
        }
    }

    /// One bounded batch. Each page is re-checked against the account
    /// generation and the query it was fetched for, before the request
    /// and after it, so a superseded search or a previous account never
    /// lands hits or a cursor. Cancellation stops before the next page
    /// and keeps the last good cursor, so the continuation control can
    /// resume. Returns false only when this batch is no longer current.
    private func fetchHistorySearchBatch(
        query: String, startingCursor: String?, generation: Int
    ) async throws -> Bool {
        var cursor = startingCursor
        var pagesFetched = 0
        while true {
            guard generation == accountGeneration, historyQuery == query else { return false }
            if Task.isCancelled { return true }
            let page = try await repository.searchMessages(query: query, conversationID: nil, cursor: cursor)
            guard generation == accountGeneration, historyQuery == query else { return false }
            pagesFetched += 1
            // A chat encrypted while the request was in flight loses its
            // already-loaded hits too, and this page is filtered against
            // treatment at response time.
            pruneEncryptedHistoryHits()
            let seen = Set(historyHits.map(\.id))
            let newHits = Self.searchHitsExcludingEncrypted(page.items) { isTreatedAsEncrypted($0) }
                .filter { !seen.contains($0.id) && !isHidden($0.conversationID) }
            historyHits.append(contentsOf: newHits)
            historyCursor = page.nextCursor
            historyHasMore = Self.historySearchHasContinuation(
                hasMore: page.hasMore, nextCursor: page.nextCursor, previousCursor: cursor)
            guard Self.historySearchShouldFetchNextPage(
                newAllowedHitCount: newHits.count, pagesFetched: pagesFetched,
                hasMore: page.hasMore, nextCursor: page.nextCursor, previousCursor: cursor
            ) else { return true }
            cursor = page.nextCursor
        }
    }

    func searchHistory(_ query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        historyQuery = q
        guard capabilities.historySearch else {
            historyHits = []; historyHasMore = false; historyCursor = nil; historyState = .idle
            return
        }
        guard q.count >= 2 else {
            historyHits = []; historyHasMore = false; historyCursor = nil; historyState = .idle
            return
        }
        let generation = accountGeneration
        // A new query starts clean: the previous query's hits and cursor
        // must never be continued under this one.
        historyHits = []; historyHasMore = false; historyCursor = nil
        historyState = .loading
        do {
            guard try await fetchHistorySearchBatch(query: q, startingCursor: nil, generation: generation)
            else { return }
            historyState = .loaded
        } catch {
            guard generation == accountGeneration, historyQuery == q else { return }
            // A later page failing keeps the last good cursor, so the
            // older-messages control can retry from there.
            historyState = .failed("Couldn't search message history.")
        }
    }

    func loadMoreHistory() async {
        guard capabilities.historySearch, historyHasMore, let cursor = historyCursor, historyState != .loading else { return }
        pruneEncryptedHistoryHits()
        let generation = accountGeneration
        let query = historyQuery
        historyState = .loading
        do {
            guard try await fetchHistorySearchBatch(query: query, startingCursor: cursor, generation: generation)
            else { return }
            historyState = .loaded
        } catch {
            guard generation == accountGeneration, historyQuery == query else { return }
            historyState = .loaded
        }
    }

    // MARK: In-chat history search

    /// Server-side search scoped to one conversation, so "Search this chat" is not
    /// limited to the messages loaded on this device. Same endpoint as the inbox
    /// history search (`GET /v1/messages/search?conversationId=`); the server
    /// re-checks membership and only searches message bodies (no voice transcripts
    /// exist to search — see MessageThreadSearchScope.voice).
    ///
    /// Find 181a: a chat treated as encrypted never reaches the server
    /// at all — the query terms are the plaintext the chat exists to
    /// protect, and they used to travel in the query string. The guard
    /// lives here, not only in the view, the query is not even retained,
    /// and the result is re-checked after the request in case the chat
    /// became encrypted while it was in flight. Loaded-message search
    /// over the decrypted messages on this iPhone is untouched.
    func searchThread(_ query: String, conversationID: ConversationID) async {
        threadSearchConversationID = conversationID
        guard Self.serverSearchAllowed(treatedAsEncrypted: isTreatedAsEncrypted(conversationID)) else {
            threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil
            threadSearchState = .idle; threadSearchQuery = ""
            return
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        threadSearchQuery = q
        guard capabilities.historySearch else {
            threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil; threadSearchState = .idle
            return
        }
        guard q.count >= 2 else {
            threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil; threadSearchState = .idle
            return
        }
        threadSearchState = .loading
        do {
            let page = try await repository.searchMessages(query: q, conversationID: conversationID, cursor: nil)
            // The user may have switched chats while the request was in flight.
            guard threadSearchConversationID == conversationID else { return }
            // Or turned encryption on: the returned snippets are dropped,
            // not shown, and the query is not kept.
            guard Self.serverSearchAllowed(treatedAsEncrypted: isTreatedAsEncrypted(conversationID)) else {
                threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil
                threadSearchState = .idle; threadSearchQuery = ""
                return
            }
            threadSearchHits = page.items
            threadSearchCursor = page.nextCursor
            threadSearchHasMore = page.hasMore
            threadSearchState = .loaded
        } catch {
            threadSearchHits = []
            threadSearchState = .failed("Couldn't search this chat's history.")
        }
    }

    func loadMoreThreadSearch() async {
        guard capabilities.historySearch, threadSearchHasMore, let cursor = threadSearchCursor,
              let conversationID = threadSearchConversationID, threadSearchState != .loading else { return }
        // Find 181a: paging re-sends the query, so it takes the same
        // guard as the first page — a chat encrypted since the first
        // page loses its server hits instead of fetching more.
        guard Self.serverSearchAllowed(treatedAsEncrypted: isTreatedAsEncrypted(conversationID)) else {
            threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil
            threadSearchState = .idle; threadSearchQuery = ""
            return
        }
        threadSearchState = .loading
        do {
            let page = try await repository.searchMessages(query: threadSearchQuery, conversationID: conversationID, cursor: cursor)
            guard threadSearchConversationID == conversationID else { return }
            guard Self.serverSearchAllowed(treatedAsEncrypted: isTreatedAsEncrypted(conversationID)) else {
                threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil
                threadSearchState = .idle; threadSearchQuery = ""
                return
            }
            let seen = Set(threadSearchHits.map(\.id))
            threadSearchHits.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            threadSearchCursor = page.nextCursor
            threadSearchHasMore = page.hasMore
            threadSearchState = .loaded
        } catch {
            threadSearchState = .loaded
        }
    }

    func clearThreadSearch() {
        threadSearchHits = []; threadSearchHasMore = false; threadSearchCursor = nil
        threadSearchState = .idle; threadSearchQuery = ""; threadSearchConversationID = nil
    }

    // MARK: Chat photos, videos and files (2026-12-14)

    /// A chat still waiting on the person's decision. Its attachments
    /// are never auto-downloaded and its composer offers no media
    /// doors: the server answers 403 until the request is accepted,
    /// and the client does not spend the person's data proving it.
    func isPendingRequest(_ id: ConversationID) -> Bool {
        conversation(id: id)?.kind == .request
            || requests.contains { $0.conversationID == id }
    }

    /// A direct chat with someone blocked in this session.
    func isBlockedDirect(_ id: ConversationID) -> Bool {
        guard let chat = conversation(id: id), chat.kind == .direct else { return false }
        return chat.participants.contains { blockedParticipantIDs.contains($0.id) }
    }

    /// Which media doors this conversation may show, right now.
    func chatMediaAccess(for id: ConversationID) -> ChatMediaAccess {
        var access = ChatMediaAccess.resolve(
            capabilities: capabilities, encrypted: isTreatedAsEncrypted(id)
        )
        if isPendingRequest(id) || isBlockedDirect(id) {
            access.photoVideo = false
            access.files = false
            access.maxAttachments = 0
        }
        return access
    }

    func noteChatMediaRefusal(_ message: String) {
        actionError = message
        HapticEngine.shared.play(.warning)
    }

    func stagedAttachments(for id: ConversationID) -> [ChatStagedAttachment] {
        stagedChatAttachments[id] ?? []
    }

    /// Capacity is reserved synchronously, before any reading or
    /// preparing, exactly as comment media does: concurrent picks
    /// count the same rows and can never exceed the server's limit.
    @discardableResult
    func reserveChatAttachment(kind: MessageAttachmentKind, conversation id: ConversationID) -> String? {
        let access = chatMediaAccess(for: id)
        guard access.any else { return nil }
        guard stagedAttachments(for: id).count < access.maxAttachments else {
            actionError = "A message can have up to \(access.maxAttachments) attachments."
            return nil
        }
        let row = ChatStagedAttachment(id: UUID().uuidString, kind: kind)
        stagedChatAttachments[id, default: []].append(row)
        return row.id
    }

    func removeStagedAttachment(_ rowID: String, conversation id: ConversationID) {
        if let row = stagedAttachments(for: id).first(where: { $0.id == rowID }),
           let url = row.localURL {
            try? FileManager.default.removeItem(at: url)
        }
        stagedChatAttachments[id]?.removeAll { $0.id == rowID }
        if stagedChatAttachments[id]?.isEmpty == true { stagedChatAttachments[id] = nil }
    }

    /// The one landing for a prepared row: refused when the row was
    /// removed while it prepared, or the account changed under it, so
    /// a slow photo can never resurrect itself for the next account.
    private func landStaged(_ row: ChatStagedAttachment, conversation id: ConversationID, generation: Int) {
        guard isCurrentAccountGeneration(generation),
              var rows = stagedChatAttachments[id],
              let index = rows.firstIndex(where: { $0.id == row.id }) else {
            if let url = row.localURL { try? FileManager.default.removeItem(at: url) }
            return
        }
        rows[index] = row
        stagedChatAttachments[id] = rows
    }

    private func refuseStaged(_ rowID: String, conversation id: ConversationID, message: String, generation: Int) {
        guard isCurrentAccountGeneration(generation) else { return }
        removeStagedAttachment(rowID, conversation: id)
        actionError = message
        HapticEngine.shared.play(.warning)
    }

    /// A picked or captured photo. Always re-encoded metadata-free —
    /// no kept-original exception in chat, where the other person is
    /// the audience — and fail closed: a photo that cannot be prepared
    /// is not added, never uploaded with its location intact.
    func prepareChatPhoto(data: Data, reservedID: String, conversation id: ConversationID) async {
        let generation = accountGeneration
        let encrypted = isTreatedAsEncrypted(id)
        do {
            let prepared = try await MediaPreparation.jpegFitting(
                data,
                maxBytes: ModulaPreferences.highResolutionUploads ? 14_000_000 : 1_800_000,
                maxPixel: ModulaPreferences.highResolutionUploads ? 4_096 : 2_048,
                minPixel: ModulaPreferences.highResolutionUploads ? 2_048 : 1_440
            )
            if let refusal = ChatAttachmentPolicy.refusal(
                kind: .image, mimeType: "image/jpeg", byteCount: prepared.data.count,
                capabilities: capabilities, encrypted: encrypted
            ) {
                refuseStaged(reservedID, conversation: id, message: refusal.message, generation: generation)
                return
            }
            let url = try ChatAttachmentFiles.stagedURL(
                id: reservedID, filename: "Photo.jpg", accountID: await client.currentAccountID()
            )
            try ChatAttachmentFiles.writeProtected(prepared.data, to: url)
            var row = ChatStagedAttachment(id: reservedID, kind: .image, state: .ready)
            row.localURL = url
            row.mimeType = "image/jpeg"
            row.filename = "Photo.jpg"
            row.byteSize = prepared.data.count
            row.width = prepared.width
            row.height = prepared.height
            row.checksum = await ChatAttachmentFiles.sha256(of: url)
            landStaged(row, conversation: id, generation: generation)
        } catch {
            refuseStaged(reservedID, conversation: id,
                         message: "That photo couldn't be prepared, so it wasn't added.",
                         generation: generation)
        }
    }

    /// A library or camera video, copied file-backed as it is. Photos
    /// are re-encoded; a video is not transcoded here, so its container
    /// metadata travels with it — stated in the PR, not hidden.
    func prepareChatVideo(fileAt source: URL, reservedID: String, conversation id: ConversationID) async {
        let generation = accountGeneration
        defer { try? FileManager.default.removeItem(at: source) }
        let ext = source.pathExtension.lowercased()
        let mime = ext == "mov" ? "video/quicktime" : "video/mp4"
        let filename = "Video.\(ext.isEmpty ? "mov" : ext)"
        await prepareChatFile(
            copying: source, reservedID: reservedID, conversation: id,
            kind: .video, mimeType: mime, filename: filename, generation: generation
        )
    }

    /// Files from the system importer: every slot reserved first, in
    /// pick order, then each file copied under its own row.
    func stageChatFiles(_ urls: [URL], conversation id: ConversationID) async {
        var reserved: [(URL, String)] = []
        for url in urls {
            let type = UTType(filenameExtension: url.pathExtension) ?? .data
            let kind = ChatAttachmentPolicy.kind(mimeType: type.preferredMIMEType ?? "") ?? .document
            guard let rowID = reserveChatAttachment(kind: kind, conversation: id) else { break }
            reserved.append((url, rowID))
        }
        for (url, rowID) in reserved {
            let scoped = url.startAccessingSecurityScopedResource()
            let values = try? url.resourceValues(forKeys: [.contentTypeKey, .nameKey])
            let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
            let mime = type.preferredMIMEType ?? "application/octet-stream"
            if let kind = ChatAttachmentPolicy.kind(mimeType: mime) {
                await prepareChatFile(
                    copying: url, reservedID: rowID, conversation: id, kind: kind,
                    mimeType: mime, filename: values?.name ?? url.lastPathComponent,
                    generation: accountGeneration
                )
            } else {
                refuseStaged(rowID, conversation: id,
                             message: ChatAttachmentPolicy.Refusal.unsupportedType.message,
                             generation: accountGeneration)
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
    }

    private func prepareChatFile(
        copying source: URL, reservedID: String, conversation id: ConversationID,
        kind: MessageAttachmentKind, mimeType: String, filename: String, generation: Int
    ) async {
        let encrypted = isTreatedAsEncrypted(id)
        let byteCount = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let refusal = ChatAttachmentPolicy.refusal(
            kind: kind, mimeType: mimeType, byteCount: byteCount,
            capabilities: capabilities, encrypted: encrypted
        ) {
            refuseStaged(reservedID, conversation: id, message: refusal.message, generation: generation)
            return
        }
        do {
            let url = try ChatAttachmentFiles.stagedURL(
                id: reservedID, filename: filename, accountID: await client.currentAccountID()
            )
            try? FileManager.default.removeItem(at: url)
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.copyItem(at: source, to: url)
                try? FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: url.path
                )
            }.value
            var row = ChatStagedAttachment(id: reservedID, kind: kind, state: .ready)
            row.localURL = url
            row.mimeType = mimeType
            row.filename = filename
            row.byteSize = byteCount
            if kind == .video || kind == .audio {
                let asset = AVURLAsset(url: url)
                if let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 {
                    row.durationMs = Int((seconds * 1_000).rounded())
                }
                if kind == .video,
                   let size = try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize) {
                    row.width = Int(abs(size.width))
                    row.height = Int(abs(size.height))
                }
            }
            row.checksum = await ChatAttachmentFiles.sha256(of: url)
            landStaged(row, conversation: id, generation: generation)
        } catch {
            refuseStaged(reservedID, conversation: id,
                         message: "That file couldn't be added. Try again.",
                         generation: generation)
        }
    }

    /// Hand the composer's staged files to one send, here and now.
    /// Synchronous like takeDraftForSend: files picked after the tap
    /// belong to the next message. Nil, strip untouched, while anything
    /// is still preparing.
    func takeStagedAttachments(conversation id: ConversationID) -> [ChatStagedAttachment]? {
        let rows = stagedAttachments(for: id)
        guard !rows.isEmpty, rows.allSatisfy(\.isReady) else { return nil }
        stagedChatAttachments[id] = nil
        return rows
    }

    /// Send photos, videos or files, with an optional caption and
    /// reply. The bubble is on screen from the first moment, with the
    /// local files in it and the upload's real progress on it; cancel
    /// reaches the upload, and a failure keeps the whole attempt for
    /// its retry. Encrypted chats seal every file under a fresh key
    /// and send the keys inside the ratchet envelope — or refuse.
    @discardableResult
    func sendChatMedia(
        items: [ChatStagedAttachment], text rawText: String, conversation id: ConversationID,
        viewer: ConversationParticipant, replyTo: Message? = nil
    ) async -> Message? {
        let access = chatMediaAccess(for: id)
        guard capabilities.send, access.any, !items.isEmpty,
              items.count <= access.maxAttachments, items.allSatisfy(\.isReady) else {
            // Refused before anything started: the files go back to the
            // strip exactly as they were, never into the bin. This is
            // also the new-chat case where the created conversation
            // turns out to be encrypted and this server has no
            // encrypted media yet.
            stagedChatAttachments[id] = items + stagedAttachments(for: id)
            actionError = isPendingRequest(id)
                ? "Accept this request before sending attachments."
                : "Attachments can't be sent in this chat yet."
            return nil
        }
        if let refusal = items.lazy.compactMap({ item in
            ChatAttachmentPolicy.refusal(
                kind: item.kind, mimeType: item.mimeType, byteCount: item.byteSize,
                capabilities: self.capabilities, encrypted: access.encrypted
            )
        }).first {
            stagedChatAttachments[id] = items + stagedAttachments(for: id)
            actionError = refusal.message
            return nil
        }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let attempt = ChatMediaAttempt(
            conversationID: id, text: text,
            replyTo: replyTo.map {
                MessageReplyPreview(id: $0.id, senderName: $0.sender.displayName,
                                    body: $0.previewText, deleted: $0.isDeleted)
            },
            clientMessageId: freshClientMessageId(),
            clientEnvelopeId: UUID().uuidString,
            items: items,
            wasEncrypted: access.encrypted
        )
        let localID = "local-\(UUID().uuidString)"
        let optimistic = Message(
            id: localID, conversationID: id, sender: viewer, body: .text(text),
            sentAt: Date(), delivery: .sending, isOwn: true, localDraft: text,
            replyTo: attempt.replyTo, kind: .media,
            attachments: items.map(\.messageAttachment),
            clientMessageId: attempt.clientMessageId
        )
        threads[id] = (threads[id] ?? []) + [optimistic]
        chatMediaAttempts[localID] = attempt
        guard let settledID = await runChatMedia(localID: localID) else { return nil }
        return threads[id]?.first { $0.id == settledID }
    }

    /// First message to someone with no chat yet, carrying files. The
    /// conversation is created with NO text and no files, its
    /// encryption state is recorded from the server's answer, and only
    /// then does the media send route — so a chat that turns out to
    /// exist and be encrypted can never receive the files plain.
    func startDirectMedia(
        handle: String, items: [ChatStagedAttachment], text: String,
        viewer: ConversationParticipant
    ) async -> Conversation? {
        guard let conversation = await startConversation(handle: handle, text: nil) else {
            // The files go back to the new-chat strip, not into the bin.
            stagedChatAttachments[Self.pendingDirectKey(handle)] = items
            return nil
        }
        let key = Self.pendingDirectKey(handle)
        drafts[key] = ""
        threads[conversation.id] = threads[conversation.id] ?? []
        threadState[conversation.id] = .loaded
        _ = await sendChatMedia(items: items, text: text, conversation: conversation.id, viewer: viewer)
        Task { await self.refreshThread(conversation.id) }
        return conversation
    }

    func cancelChatMedia(_ messageID: MessageID) {
        chatMediaTasks[messageID]?.cancel()
    }

    func retryChatMedia(message: Message, viewer: ConversationParticipant) async {
        guard message.delivery == .failed, let attempt = chatMediaAttempts[message.id] else {
            actionError = "Couldn't retry this message — its files are no longer on this device."
            return
        }
        guard attempt.items.allSatisfy({ item in
            item.localURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }) else {
            actionError = "Couldn't retry this message — its files are no longer on this device."
            HapticEngine.shared.play(.failure)
            return
        }
        markSending(localID: message.id, in: attempt.conversationID)
        await runChatMedia(localID: message.id)
    }

    @discardableResult
    private func runChatMedia(localID: MessageID) async -> MessageID? {
        guard chatMediaTasks[localID] == nil else { return nil }
        sendingIDs.insert(localID)
        chatMediaProgress[localID] = 0
        let task = Task { await self.performChatMedia(localID: localID) }
        chatMediaTasks[localID] = task
        let settled = await task.value
        chatMediaTasks[localID] = nil
        sendingIDs.remove(localID)
        chatMediaProgress[localID] = nil
        return settled
    }

    private func performChatMedia(localID: MessageID) async -> MessageID? {
        guard var attempt = chatMediaAttempts[localID] else { return nil }
        let id = attempt.conversationID
        let generation = accountGeneration
        do {
            let binding = await client.currentAccountBinding()
            guard isCurrentAccountGeneration(generation) else { return nil }
            guard !encryptionSwitchBusyIDs.contains(id),
                  !attempt.wasEncrypted || isTreatedAsEncrypted(id)
            else { throw E2EECryptoError.chatModeChanged }
            let settled: MessageID
            if isTreatedAsEncrypted(id) {
                attempt.wasEncrypted = true
                settled = try await sendEncryptedChatMedia(&attempt, localID: localID, binding: binding, generation: generation)
            } else {
                settled = try await sendPlainChatMedia(&attempt, localID: localID, binding: binding, generation: generation)
            }
            guard isCurrentAccountGeneration(generation) else { return nil }
            chatMediaAttempts[localID] = nil
            HapticEngine.shared.play(.success)
            NotificationCenter.default.post(name: .modulaPushMoment, object: PushPrePromptMoment.messageSent.rawValue)
            return settled
        } catch {
            // The generation guard comes FIRST (PR 751 review
            // blocker): restoring the attempt before it re-inserted a
            // cancelled previous-account attempt, sealed file keys
            // included, into the next account store. Whatever landed
            // under this account stays on the attempt, so the retry
            // uploads only what is missing and reuses both keys.
            guard isCurrentAccountGeneration(generation) else { return nil }
            landChatMediaAttempt(attempt, localID: localID, generation: generation)
            markFailed(localID: localID, in: id)
            if Task.isCancelled || error is CancellationError {
                actionError = "Upload cancelled. Tap Retry to send it again."
            } else if error is E2EECryptoError {
                setActionError(
                    E2EEFailure.message(for: error, recipientName: cachedE2EERemote(for: id)?.displayName, queued: false,
                                        standardRecoveryAvailable: e2eeStandardRecoveryAvailable(id)),
                    conversationID: id
                )
            } else if case APIError.rejected(403, _) = error {
                actionError = isPendingRequest(id)
                    ? "Accept this request before sending attachments."
                    : "This chat can't receive attachments right now. You may be blocked, or no longer a member."
            } else if case APIError.rejected(409, _) = error {
                actionError = "This chat's encryption changed, so nothing was sent. Open the chat again and retry."
            } else if (error as? APIError) == .accountChanged {
                return nil
            } else {
                actionError = "Couldn't send the attachment. Tap Retry to try again."
            }
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    /// Bytes-weighted progress across the attempt's files.
    private func noteChatMediaProgress(localID: MessageID, attempt: ChatMediaAttempt, doneBytes: Int, current: ChatStagedAttachment, fraction: Double, generation: Int) {
        guard isCurrentAccountGeneration(generation) else { return }
        let sent = Double(doneBytes) + Double(current.byteSize) * min(1, max(0, fraction))
        chatMediaProgress[localID] = min(0.99, sent / Double(attempt.totalBytes))
    }

    private func sendPlainChatMedia(
        _ attempt: inout ChatMediaAttempt, localID: MessageID,
        binding: GreenfieldClient.AccountBinding?, generation: Int
    ) async throws -> MessageID {
        let id = attempt.conversationID
        // Chat P0: a chat that turned encrypted while files sat staged
        // must not receive them plain, at upload time or send time.
        guard !isTreatedAsEncrypted(id), !encryptionSwitchBusyIDs.contains(id) else { throw E2EECryptoError.chatModeChanged }
        var doneBytes = attempt.items.filter { attempt.uploaded[$0.id] != nil }.reduce(0) { $0 + $1.byteSize }
        for index in attempt.items.indices {
            let item = attempt.items[index]
            if attempt.uploaded[item.id] != nil { continue }
            try Task.checkCancellation()
            guard let url = item.localURL else { throw MediaUploadError.failed }
            // Re-asked at send time, not only at pick time: capabilities
            // may have been re-probed while the files sat staged.
            if ChatAttachmentPolicy.refusal(
                kind: item.kind, mimeType: item.mimeType, byteCount: item.byteSize,
                capabilities: capabilities, encrypted: false
            ) != nil { throw MediaUploadError.unavailable }
            let snapshot = attempt
            let done = doneBytes
            let prepared = PreparedMedia(
                id: item.id, kind: item.creationKind, fileURL: url, mimeType: item.mimeType,
                filename: item.filename, altText: "", byteCount: item.byteSize,
                checksum: item.checksum, width: item.width, height: item.height,
                duration: item.durationMs.map { Double($0) / 1_000 }, pageCount: nil,
                uploadSessionID: item.uploadSessionID, pendingAttachmentID: item.pendingAttachmentID
            )
            let session = ChatUploadSessionBox()
            let uploaded = try await GreenfieldMediaUploader(client: client, expectedAccount: binding).upload(
                prepared,
                progress: { value in
                    Task { @MainActor [weak self] in
                        self?.noteChatMediaProgress(localID: localID, attempt: snapshot, doneBytes: done, current: item, fraction: value, generation: generation)
                    }
                },
                sessionCreated: { uploadID, attachmentID in session.record(uploadID, attachmentID) }
            )
            if let recorded = session.value {
                attempt.items[index].uploadSessionID = recorded.0
                attempt.items[index].pendingAttachmentID = recorded.1
            }
            attempt.uploaded[item.id] = uploaded.remoteID
            guard landChatMediaAttempt(attempt, localID: localID, generation: generation) else { throw APIError.accountChanged }
            doneBytes += item.byteSize
            chatMediaProgress[localID] = min(0.99, Double(doneBytes) / Double(attempt.totalBytes))
        }
        try Task.checkCancellation()
        guard !isTreatedAsEncrypted(id), !encryptionSwitchBusyIDs.contains(id) else { throw E2EECryptoError.chatModeChanged }
        let confirmed = try await repository.send(
            conversation: id,
            message: MessageDraft(
                conversationID: id, text: attempt.text,
                replyToID: capabilities.reply ? ChatSendAttempt.plainReplyID(attempt.replyTo?.id) : nil,
                kind: .media, clientMessageId: attempt.clientMessageId,
                attachments: attempt.items.compactMap { item in
                    attempt.uploaded[item.id].map {
                        MessageDraftAttachment(
                            attachmentId: $0,
                            durationMs: (item.kind == .video || item.kind == .audio) ? item.durationMs : nil
                        )
                    }
                }
            )
        )
        guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
        let settled = confirmedWithDelivery(confirmed, fallbackReply: attempt.replyTo)
        replace(localID: localID, in: id, with: settled)
        noteLocalSend(settled, preview: attempt.text)
        for item in attempt.items {
            if let url = item.localURL { try? FileManager.default.removeItem(at: url) }
        }
        return settled.id
    }

    private func sendEncryptedChatMedia(
        _ attempt: inout ChatMediaAttempt, localID: MessageID,
        binding: GreenfieldClient.AccountBinding?, generation: Int
    ) async throws -> MessageID {
        let id = attempt.conversationID
        guard capabilities.e2eeMedia else { throw E2EECryptoError.encryptedRouteUnavailable }
        guard let chat = conversation(id: id), chat.kind == .direct else {
            throw E2EECryptoError.invalidParticipantSet
        }
        let remote = try await e2eeRemote(for: id)
        var doneBytes = attempt.items.filter { attempt.sealed[$0.id] != nil }.reduce(0) { $0 + $1.byteSize }
        for item in attempt.items {
            if attempt.sealed[item.id] != nil { continue }
            try Task.checkCancellation()
            guard let url = item.localURL else { throw MediaUploadError.failed }
            if ChatAttachmentPolicy.refusal(
                kind: item.kind, mimeType: item.mimeType, byteCount: item.byteSize,
                capabilities: capabilities, encrypted: true
            ) != nil { throw MediaUploadError.unavailable }
            // Whole-file seal, off the main actor. The plaintext is read
            // once, sealed under a fresh key, and only the sealed blob
            // leaves the device — under a generic name, as opaque
            // octet-stream, with no checksum of the plaintext.
            let (fileKey, sealed) = try await Task.detached(priority: .userInitiated) {
                try E2EEFileCrypto.encrypt(Data(contentsOf: url))
            }.value
            let snapshot = attempt
            let done = doneBytes
            let prepared = PreparedMedia(
                id: item.id, kind: .unknown, data: sealed,
                mimeType: "application/octet-stream", filename: "attachment.bin", altText: ""
            )
            let uploaded = try await GreenfieldMediaUploader(client: client, expectedAccount: binding).upload(
                prepared,
                progress: { value in
                    Task { @MainActor [weak self] in
                        self?.noteChatMediaProgress(localID: localID, attempt: snapshot, doneBytes: done, current: item, fraction: value, generation: generation)
                    }
                },
                sessionCreated: { _, _ in }
            )
            attempt.sealed[item.id] = E2EEMediaPayload.Item(
                attachmentID: uploaded.remoteID, url: nil,
                fileKey: fileKey.base64EncodedString(), kind: item.kind.rawValue,
                mimeType: item.mimeType, filename: item.filename, byteSize: item.byteSize,
                width: item.width, height: item.height, durationMs: item.durationMs
            )
            guard landChatMediaAttempt(attempt, localID: localID, generation: generation) else { throw APIError.accountChanged }
            doneBytes += item.byteSize
            chatMediaProgress[localID] = min(0.99, Double(doneBytes) / Double(attempt.totalBytes))
        }
        try Task.checkCancellation()
        let payload = E2EEMediaPayload(
            caption: attempt.text,
            items: attempt.items.compactMap { attempt.sealed[$0.id] },
            replyToID: attempt.replyTo?.id,
            replyToName: attempt.replyTo?.senderName,
            replyToBody: attempt.replyTo?.body
        )
        let service = E2EEService(client: client)
        if attempt.preparedEnvelope == nil {
            attempt.preparedEnvelope = try await service.prepareText(
                payload.encodedText(), conversationID: id, remoteActorID: remote.id,
                disappearingSeconds: chat.disappearingTtlSeconds,
                attachmentIDs: payload.items.map(\.attachmentID),
                clientEnvelopeId: attempt.clientEnvelopeId
            )
            guard landChatMediaAttempt(attempt, localID: localID, generation: generation) else { throw APIError.accountChanged }
        }
        guard let prepared = attempt.preparedEnvelope else { throw E2EECryptoError.noSession }
        guard isTreatedAsEncrypted(id), !encryptionSwitchBusyIDs.contains(id) else {
            throw E2EECryptoError.chatModeChanged
        }
        let envelopeID = try await service.postEnvelope(conversationID: id, body: prepared)
        guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
        updateMessage(localID, in: id) { $0.delivery = .sent; $0.localDraft = nil }
        if let envelopeID { renameLocalMessage(localID, in: id, toEnvelopeID: envelopeID) }
        let settledID = envelopeID.map { E2EEEnvelopeMerger.localID(forEnvelopeID: $0) } ?? localID
        if let sent = threads[id]?.first(where: { $0.id == settledID }) {
            noteLocalSend(sent, preview: attempt.text)
        }
        return settledID
    }

    /// The one attempt write for a media send begun under a
    /// generation, refused once the account has changed, so a
    /// cancelled previous-account attempt and its sealed file keys
    /// can never be re-inserted into the next account store.
    @discardableResult
    func landChatMediaAttempt(_ attempt: ChatMediaAttempt, localID: MessageID, generation: Int) -> Bool {
        guard isCurrentAccountGeneration(generation) else { return false }
        chatMediaAttempts[localID] = attempt
        return true
    }

    /// The one decrypted-plaintext write, on the same terms: the
    /// check and the write are one synchronous main-actor step, so a
    /// reset cannot slip between them and have its purge undone.
    func landChatAttachmentData(_ data: Data, to url: URL, generation: Int) throws -> Bool {
        guard isCurrentAccountGeneration(generation) else { return false }
        try ChatAttachmentFiles.writeProtected(data, to: url)
        return true
    }

    /// The downloaded-file landing. On a mismatch the temporary is
    /// deleted rather than moved: the previous account file does not
    /// survive anywhere on disk.
    func landDownloadedChatAttachment(from temporary: URL, to url: URL, generation: Int) throws -> Bool {
        guard isCurrentAccountGeneration(generation) else {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        try ChatAttachmentFiles.moveProtected(from: temporary, to: url)
        return true
    }

    /// Whether chat-media work begun under a generation and an account
    /// binding may still land. The generation is re-asked after the
    /// client await, so a switch during that hop is caught too.
    private func isCurrentChatMedia(generation: Int, binding: GreenfieldClient.AccountBinding) async -> Bool {
        guard isCurrentAccountGeneration(generation) else { return false }
        let current = await client.isCurrent(binding)
        return current && isCurrentAccountGeneration(generation)
    }

    private func requireCurrentChatMedia(generation: Int, binding: GreenfieldClient.AccountBinding) async throws {
        guard await isCurrentChatMedia(generation: generation, binding: binding) else {
            throw APIError.accountChanged
        }
    }

    /// The local file behind one chat attachment, fetching it if the
    /// person asked. Plain attachments download authenticated to an
    /// account-scoped file (production has no byte ranges, and a
    /// protected URL is never handed to AVPlayer); sealed ones fetch
    /// the blob and decrypt on this device. A pending request fetches
    /// nothing.
    func chatAttachmentFile(_ attachment: MessageAttachment, conversation id: ConversationID) async throws -> URL {
        // Captured at entry, before any await (PR 751 review blocker):
        // the fetch is registered so an account change cancels it, and
        // every landing inside re-checks this generation, so a switch
        // mid-download can neither recreate the previous account
        // plaintext after the purge nor hand it to the next account.
        let generation = accountGeneration
        let fetchID = UUID()
        let task = Task {
            try await self.performChatAttachmentFile(attachment, conversation: id, generation: generation)
        }
        chatAttachmentFetchTasks[fetchID] = task
        defer { chatAttachmentFetchTasks[fetchID] = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func performChatAttachmentFile(_ attachment: MessageAttachment, conversation id: ConversationID, generation: Int) async throws -> URL {
        guard isCurrentAccountGeneration(generation) else { throw APIError.accountChanged }
        if let url = attachment.url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        guard !isPendingRequest(id) else { throw APIError.rejected(403, "FORBIDDEN") }
        guard let binding = await client.currentAccountBinding() else { throw APIError.unauthenticated }
        try await requireCurrentChatMedia(generation: generation, binding: binding)
        if let sealed = attachment.encrypted {
            let destination = ChatAttachmentFiles.decryptedURL(
                blobID: sealed.blobID, filename: attachment.filename,
                mimeType: attachment.mimeType, accountID: binding.accountID
            )
            if FileManager.default.fileExists(atPath: destination.path) { return destination }
            // Id-only, configured origin, or refuse: the descriptor was
            // already held to a server UUID at decode, and no
            // sender-chosen URL exists to fall back to.
            guard UUID(uuidString: sealed.blobID) != nil,
                  let fileKey = Data(base64Encoded: sealed.fileKey),
                  let url = await client.attachmentURL(id: sealed.blobID, variant: "content")
            else { throw APIError.invalidResponse }
            try await requireCurrentChatMedia(generation: generation, binding: binding)
            let limit = (capabilities.e2eeMaxBlobBytes > 0 ? capabilities.e2eeMaxBlobBytes : 50 * 1_024 * 1_024)
                + ChatAttachmentPolicy.sealedOverheadBytes
            let blob = try await client.mediaData(from: url, maximumBytes: limit)
            try await requireCurrentChatMedia(generation: generation, binding: binding)
            let plain = try await Task.detached(priority: .userInitiated) {
                try E2EEFileCrypto.decrypt(blob, fileKey: fileKey)
            }.value
            try await requireCurrentChatMedia(generation: generation, binding: binding)
            // The descriptor declared this size inside the ciphertext;
            // plaintext of any other size is not what was described.
            guard plain.count == attachment.byteSize else { throw APIError.invalidResponse }
            guard try landChatAttachmentData(plain, to: destination, generation: generation) else {
                throw APIError.accountChanged
            }
            return destination
        }
        let destination = ChatAttachmentFiles.downloadedURL(
            attachmentID: attachment.id, filename: attachment.filename,
            mimeType: attachment.mimeType, accountID: binding.accountID
        )
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        guard let url = await client.attachmentURL(id: attachment.id, variant: "content") ?? attachment.url
        else { throw APIError.invalidResponse }
        try await requireCurrentChatMedia(generation: generation, binding: binding)
        let temporary = try await client.downloadMedia(from: url)
        do {
            try await requireCurrentChatMedia(generation: generation, binding: binding)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        guard try landDownloadedChatAttachment(from: temporary, to: destination, generation: generation) else {
            throw APIError.accountChanged
        }
        return destination
    }

    /// A poster for a plain chat attachment: the server thumbnail when
    /// there is one, fetched authenticated. Never for a sealed blob —
    /// the server has no thumbnail of ciphertext, and pretending
    /// otherwise would mean it had the plaintext.
    func chatAttachmentThumbnailURL(_ attachment: MessageAttachment) async -> URL? {
        guard attachment.encrypted == nil else { return nil }
        if let thumbnail = attachment.thumbnailURL ?? attachment.previewURL { return thumbnail }
        return await client.attachmentURL(id: attachment.id, variant: "thumbnail")
    }

    // MARK: Presence

    func presence(for actorID: String) -> PresenceItem? { presenceByActor[actorID] }

    /// Asks in the caller's order (the picker asks newest chat first,
    /// so the 50 cap keeps the people actually on screen, not a
    /// `Set`'s arbitrary fifty) and returns the actor ids the server
    /// actually answered for. A caller that draws presence should
    /// draw it only for those ids: the cache keeps older answers, and
    /// an unanswered or failed refresh must not dress one up as now.
    @discardableResult
    func refreshPresence(for actorIDs: [String]) async -> Set<String> {
        guard capabilities.presence, capabilities.privacyControls == false || privacy.presenceVisibility != .nobody else {
            return []
        }
        var seen: Set<String> = []
        let ids = actorIDs.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(50)
        guard !ids.isEmpty else { return [] }
        guard let items = try? await repository.presence(actorIDs: Array(ids)) else { return [] }
        for item in items { presenceByActor[item.actorId] = item }
        return Set(items.map(\.actorId))
    }

    // MARK: Voice notes

    /// Upload a recorded note through the existing attachment pipeline, then send `kind: "voice"`.
    /// Photo/video sending is never enabled here.
    func sendVoice(_ note: ModulaVoiceNote, conversation id: ConversationID, viewer: ConversationParticipant, clientMessageId: String? = nil, retryMessageID: MessageID? = nil) async -> Message? {
        guard capabilities.voiceNotes, capabilities.send else {
            actionError = "Voice notes aren't available on this server yet."
            return nil
        }
        let maxMs = capabilities.voiceNoteMaxMs > 0 ? capabilities.voiceNoteMaxMs : 900_000
        guard note.durationMs > 0, note.durationMs <= maxMs else {
            actionError = "That voice note is too long."
            return nil
        }
        let allowed = capabilities.voiceNoteMimeTypes
        let mime = "audio/mp4"
        if !allowed.isEmpty, !allowed.contains(mime) {
            actionError = "This voice note format isn't supported."
            return nil
        }
        // Same idempotency rule as text sends: mint the key once and store
        // it on the optimistic bubble instead of generating it at post time.
        // A retry passes the failed attempt's stored key back in (never a
        // fresh one) and flips its existing bubble back to sending instead
        // of appending a duplicate bubble.
        let clientMessageId = clientMessageId ?? freshClientMessageId()
        let waveform = note.waveform.map { min(1, max(0, Double($0) / 100)) }
        let localID: MessageID
        if let retryMessageID, (threads[id] ?? []).contains(where: { $0.id == retryMessageID }) {
            localID = retryMessageID
            markSending(localID: localID, in: id)
        } else {
            localID = "local-\(UUID().uuidString)"
            let optimistic = Message(
                id: localID, conversationID: id, sender: viewer, body: .text(""),
                sentAt: Date(), delivery: .sending, isOwn: true, localDraft: nil,
                kind: .voice,
                attachments: [MessageAttachment(id: localID, kind: .audio, mimeType: mime, byteSize: 0, durationMs: note.durationMs, waveform: waveform, width: nil, height: nil, url: note.fileURL)],
                clientMessageId: clientMessageId
            )
            var items = threads[id] ?? []
            items.append(optimistic)
            threads[id] = items
        }
        sendingIDs.insert(localID)
        do {
            if isTreatedAsEncrypted(id) { encryptedLocalMessageIDs.insert(localID) }
            guard !encryptionSwitchBusyIDs.contains(id),
                  !encryptedLocalMessageIDs.contains(localID) || isTreatedAsEncrypted(id)
            else { throw E2EECryptoError.chatModeChanged }
            // Audit R2: in a conversation treated as encrypted (the R1
            // rule), a voice note goes through the encrypted path —
            // the audio is sealed under a per-file key and uploaded as
            // an opaque blob, and the key travels inside a
            // ratchet-encrypted message (E2EEService.sendVoiceNote).
            // It must never reach the server as plaintext audio, so
            // there is no fallback to the pipeline below when this
            // branch is taken: a failure (including the key-change
            // gate) fails the send honestly.
            if isTreatedAsEncrypted(id) {
                // Fail closed (2026-12-14 audit): this used to be one
                // combined condition, so an encrypted chat with no
                // participant loaded, or a group carrying an encryption
                // record, fell through to the plaintext pipeline below
                // with the recording in the clear.
                guard let encryptedConversation = conversation(id: id),
                      encryptedConversation.kind == .direct else {
                    throw E2EECryptoError.invalidParticipantSet
                }
                let remote = try await e2eeRemote(for: id)
                let data = try Data(contentsOf: note.fileURL)
                let voiceEnvelopeID = try await E2EEService(client: client).sendVoiceNote(
                    audio: data, durationMs: note.durationMs, waveform: note.waveform,
                    conversationID: id, remoteActorID: remote.id
                )
                updateMessage(localID, in: id) { $0.delivery = .sent }
                if let voiceEnvelopeID {
                    renameLocalMessage(localID, in: id, toEnvelopeID: voiceEnvelopeID)
                }
                sendingIDs.remove(localID)
                HapticEngine.shared.play(.success)
                NotificationCenter.default.post(name: .modulaPushMoment, object: PushPrePromptMoment.messageSent.rawValue)
                return threads[id]?.first(where: { $0.id == voiceEnvelopeID.map { E2EEEnvelopeMerger.localID(forEnvelopeID: $0) } ?? localID })
            }
            guard !isTreatedAsEncrypted(id), !encryptionSwitchBusyIDs.contains(id) else { throw E2EECryptoError.chatModeChanged }
            let data = try Data(contentsOf: note.fileURL)
            let prepared = PreparedMedia(id: localID, kind: .audio, data: data, mimeType: mime, filename: "voice.m4a", altText: "Voice note")
            let uploaded = try await GreenfieldMediaUploader(client: client).upload(prepared, progress: { _ in }, sessionCreated: { _, _ in })
            guard !isTreatedAsEncrypted(id), !encryptionSwitchBusyIDs.contains(id) else { throw E2EECryptoError.chatModeChanged }
            let confirmed = try await repository.send(
                conversation: id,
                message: MessageDraft(
                    conversationID: id,
                    text: "",
                    kind: .voice,
                    clientMessageId: clientMessageId,
                    attachments: [MessageDraftAttachment(attachmentId: uploaded.remoteID, durationMs: note.durationMs, waveform: waveform)]
                )
            )
            replace(localID: localID, in: id, with: confirmedWithDelivery(confirmed, fallbackReply: nil))
            sendingIDs.remove(localID)
            HapticEngine.shared.play(.success)
            NotificationCenter.default.post(name: .modulaPushMoment, object: PushPrePromptMoment.messageSent.rawValue)
            return threads[id]?.first(where: { $0.id == confirmed.id })
        } catch {
            markFailed(localID: localID, in: id)
            sendingIDs.remove(localID)
            if error is E2EECryptoError || isTreatedAsEncrypted(id) {
                setActionError(
                    E2EEFailure.message(for: error, recipientName: cachedE2EERemote(for: id)?.displayName, queued: false,
                                        standardRecoveryAvailable: e2eeStandardRecoveryAvailable(id)),
                    conversationID: id
                )
            } else {
                actionError = "Couldn't send voice note."
            }
            HapticEngine.shared.play(.failure)
            return nil
        }
    }

    // MARK: Realtime

    func startRealtimeIfNeeded() {
        guard capabilities.realtime, let path = capabilities.realtimeSocketPath, !path.isEmpty else {
            startPresenceHeartbeatFallback()
            return
        }
        if realtime != nil { return }
        let client = MessagingRealtimeClient(client: self.client, path: path, heartbeatMs: capabilities.realtimeHeartbeatMs)
        client.onEvent = { [weak self] event in
            Task { @MainActor in self?.handleRealtime(event) }
        }
        realtime = client
        client.start()
    }

    func stopRealtime() {
        realtime?.stop()
        realtime = nil
        realtimeConnected = false
        presenceHeartbeatTask?.cancel()
        presenceHeartbeatTask = nil
    }

    private func startPresenceHeartbeatFallback() {
        guard capabilities.presence else { return }
        presenceHeartbeatTask?.cancel()
        presenceHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                _ = try? await self?.repository.presenceHeartbeat()
                try? await Task.sleep(for: .seconds(25))
            }
        }
    }

    /// After the poll, never from the socket's ids alone: the loaded
    /// thread message when the thread is in memory, else the inbox
    /// preview the poll just carried under the same message id. Absent
    /// either way, nothing is shown. The per-category push switch is
    /// not mirrored on device (only the settings screen loads it), so
    /// it cannot gate this honestly; mute, level, preview, quiet hours
    /// and the device-local in-app banner switch do.
    private func noteIncomingMessage(conversation id: ConversationID,
                                     message messageID: MessageID, senderID: String) {
        guard let islandHostContext, let onIncomingMessageNotification,
              let conversation = conversation(id: id) else { return }
        let loaded = messages(for: id).first { $0.id == messageID }
        let sender: ConversationParticipant?
        let text: String
        let isOwn: Bool
        let ownIdentityKnown: Bool
        let mentionsMe: Bool
        if let loaded {
            sender = loaded.sender
            text = loaded.previewText
            isOwn = loaded.isOwn
            // The loaded message carries the server's own isOwn, so it
            // never depends on the asynchronous own-actor set.
            ownIdentityKnown = true
            mentionsMe = loaded.mentions.contains { e2eeOwnActorIDs.contains($0.actorId) }
        } else if let preview = conversation.lastMessage, preview.id == messageID,
                  let person = conversation.participants.first(where: { $0.id == (preview.senderID ?? senderID) }) {
            sender = person
            text = preview.attachmentSummary.map { preview.body.isEmpty ? $0 : "\($0) · \(preview.body)" } ?? preview.body
            isOwn = e2eeOwnActorIDs.contains(person.id)
            // No reliable synchronous own-actor source exists here (the
            // set is cache- or enrolment-filled), so an empty set
            // suppresses the preview path instead of risking a full
            // preview of the person's own message from another device.
            ownIdentityKnown = IncomingMessageNotificationPolicy
                .previewOwnIdentityKnown(ownActorIDs: e2eeOwnActorIDs)
            mentionsMe = false
        } else {
            return
        }
        let preview = MessageReminderPlanner.effectivePreview(
            controlsAvailable: capabilities.privacyControls,
            loaded: privacyState == .loaded, setting: privacy.notificationPreview)
        guard var note = IncomingMessageNotificationPolicy.compose(
            conversation: conversation, sender: sender, text: text,
            isDeleted: loaded?.isDeleted ?? false,
            context: .init(
                host: islandHostContext(id), isOwn: isOwn,
                ownIdentityKnown: ownIdentityKnown,
                isMuted: conversation.isMuted || (muteUntilDate(for: id) ?? .distantPast) > Date(),
                isHidden: isHidden(id) || ChatLockStore.shared.needsUnlock(id),
                isBlockedDirect: isBlockedDirect(id),
                isPendingRequest: isPendingRequest(id),
                mentionsMe: mentionsMe,
                encrypted: isTreatedAsEncrypted(id) || messageID.hasPrefix("e2ee-"),
                preview: preview))
        else { return }
        note.messageID = messageID
        onIncomingMessageNotification(note)
    }

    private func handleRealtime(_ event: MessagingRealtimeClient.Event) {
        switch event {
        case .hello:
            realtimeConnected = true
            // Topics re-subscribe on hello; they're live again once re-acked.
            if !livePostIDs.isEmpty { livePostIDs = [] }
            presenceHeartbeatTask?.cancel()
            presenceHeartbeatTask = nil
        case .disconnected:
            realtimeConnected = false
            if !livePostIDs.isEmpty { livePostIDs = [] }
            startPresenceHeartbeatFallback()
        case .messageCreated(let conversation, let message, let sender, _):
            Task {
                _ = await pollThread(conversation)
                await pollInbox()
                noteIncomingMessage(conversation: conversation, message: message, senderID: sender)
            }
        case .messageUpdated(let conversation, _), .messageDeleted(let conversation, _):
            Task { _ = await pollThread(conversation); await pollInbox() }
        case .reactionChanged(let conversation, let message):
            if let item = messages(for: conversation).first(where: { $0.id == message }) {
                Task { await loadReactionDetails(item); _ = await pollThread(conversation) }
            } else {
                Task { _ = await pollThread(conversation) }
            }
        case .typing(let conversation, let actor, let expiresAt):
            if let expiry = expiresAt, expiry < Date() { return }
            let person = self.conversation(id: conversation)?.participants.first(where: { $0.id == actor })
                ?? groups[conversation]?.members.first(where: { $0.participant.id == actor })?.participant
            if let person {
                var people = typingPeople[conversation] ?? []
                if !people.contains(where: { $0.id == person.id }) { people.append(person) }
                typingPeople[conversation] = people
            }
        case .read(let conversation, _, _):
            Task { _ = await pollThread(conversation) }
        case .conversationUpdated(let conversation, let reason):
            let ttlBefore = self.conversation(id: conversation)?.disappearingTtlSeconds
            Task {
                await pollInbox()
                if capabilities.groups { await loadGroup(conversation) }
                if reason == "disappearing", let now = self.conversation(id: conversation), now.disappearingTtlSeconds != ttlBefore {
                    systemNotes[conversation, default: []].append(
                        MessagingSystemNote(text: DisappearingNote.text(ttlSeconds: now.disappearingTtlSeconds), at: Date()))
                }
                if reason == "encryption" {
                    // The other participant switched the chat. The
                    // inbox poll above carried the fresh DTO; the
                    // durable history carries who and when, and an
                    // open thread re-reads under the new mode so old
                    // envelopes and standard history both stay.
                    await loadEncryptionEvents(conversation)
                    if threads[conversation] != nil { await refreshThread(conversation) }
                }
            }
        case .scheduledUpdated(let conversation):
            Task {
                await loadScheduled(conversation)
                await refreshThread(conversation)
            }
        case .foldersUpdated:
            Task { await loadFolders() }
        case .quickRepliesUpdated:
            Task { await loadQuickReplies() }
        case .presence(let item):
            presenceByActor[item.actorId] = item
        case .callUpdated(let update):
            CallManager.shared.handleRealtime(update)
        case .conversationUnread(let conversation, let marked):
            guard capabilities.markUnread else { return }
            if marked { setMarkedUnreadLocally(conversation, true) } else { setMarkedUnreadLocally(conversation, false) }
            Task { await refreshUnreadSummary() }
        case .storyReaction(let item):
            storyReactionPulse[item, default: 0] &+= 1
        case .messagePinned(let conversation):
            Task { await loadMessagePins(conversation) }
        case .messageSaved(let message, let saved):
            if saved != starredIDs.contains(message) { toggleStar(message) }
        case .messagesExpired(let conversation, let ids):
            dropMessages(ids, in: conversation)
        case .postSubscribed(let post):
            livePostIDs.insert(post)
        case .postComments(let post):
            postCommentPulse[post, default: 0] &+= 1
        case .postEngagement(let post, let likes, let reactions, let replies):
            var counts = postEngagement[post] ?? PostEngagementCounts()
            if let likes { counts.likeCount = likes }
            if let reactions { counts.reactionCount = reactions }
            if let replies { counts.replyCount = replies }
            postEngagement[post] = counts
        case .error:
            break
        }
    }
}

/// Counts pushed by `post.engagement` (each optional: only what the server sent).
struct PostEngagementCounts: Hashable, Sendable {
    var likeCount: Int?
    var reactionCount: Int?
    var replyCount: Int?
}

/// The pure merge of decrypted envelopes into a thread (audit R5).
/// Kept separate from MessagingStore so the behaviour is unit-testable
/// without a server or a store: tombstones remove the local copy,
/// delete envelopes remove their target, edit envelopes replace the
/// target's text and mark it edited, reaction envelopes attach to
/// their target, and message / voice / screenshot-alert envelopes
/// append. Local message ids are the server envelope ids prefixed
/// with "e2ee-" — that prefix is the local-id to envelope-id mapping
/// every other path (report/disclosure included) relies on.
enum E2EEEnvelopeMerger {
    struct Input: Sendable {
        var envelopeID: String
        var contentType: String
        var text: String?
        var targetEnvelopeID: String?
        var identityKeyChanged: Bool
        var createdAt: Date
        /// Prepared by the caller for voice payloads (the blob fetch +
        /// decrypt is async and lives in the store); nil for every
        /// other kind.
        var voiceAttachment: MessageAttachment? = nil
        /// A decoded sealed-media payload. The blobs are not fetched
        /// by the merge; the bubble decrypts lazily.
        var mediaPayload: E2EEMediaPayload? = nil
    }

    struct Result: Sendable {
        var items: [Message]
        var added: Int
        var changed: Bool
        /// Envelopes whose content rendered and should be marked read.
        var readableEnvelopeIDs: [String]
        /// Control envelopes (edit/delete/reaction) applied by this
        /// pass. The caller persists these (E2EEAppliedControlStore)
        /// and passes them back as alreadyAppliedControlEnvelopeIDs on
        /// the next pass: receive re-delivers every envelope on every
        /// pass, and a reaction in particular is not idempotent — a
        /// second application would count it twice.
        var newlyAppliedControlEnvelopeIDs: [String] = []
    }

    static func localID(forEnvelopeID envelopeID: String) -> MessageID { "e2ee-\(envelopeID)" }

    static func envelopeID(forLocalID localID: MessageID) -> String? {
        localID.hasPrefix("e2ee-") ? String(localID.dropFirst(5)) : nil
    }

    static func apply(envelopes: [Input], tombstonedEnvelopeIDs: [String], to existing: [Message], conversationID: ConversationID, remote: ConversationParticipant, alreadyAppliedControlEnvelopeIDs: Set<String> = []) -> Result {
        var items = existing
        var changed = false
        var added = 0
        var readable: [String] = []
        var newlyAppliedControl: [String] = []

        // Tombstones first (audit R5): delete-for-everyone removes the
        // recipient's local copy, which is the design section 8
        // promise. A tombstone for a message we never rendered is a
        // no-op.
        if !tombstonedEnvelopeIDs.isEmpty {
            let tombstoned = Set(tombstonedEnvelopeIDs.map(localID(forEnvelopeID:)))
            let before = items.count
            items.removeAll { tombstoned.contains($0.id) }
            if items.count != before { changed = true }
        }

        for envelope in envelopes {
            let messageID = localID(forEnvelopeID: envelope.envelopeID)
            let known = items.contains { $0.id == messageID }
            if envelope.identityKeyChanged {
                guard !known else { continue }
                items.append(Message(
                    id: messageID, conversationID: conversationID, sender: remote,
                    body: .text("This message is being held back because \(remote.displayName)'s security code changed. It has not been decrypted. Open the encryption info for this chat to review the new code."),
                    sentAt: envelope.createdAt, delivery: .delivered, isOwn: false
                ))
                added += 1
                changed = true
                continue
            }
            switch envelope.contentType {
            case "screenshot-alert":
                guard !known else { continue }
                items.append(Message(
                    id: messageID, conversationID: conversationID, sender: remote,
                    body: .text("\(remote.displayName) took a screenshot."),
                    sentAt: envelope.createdAt, delivery: .delivered, isOwn: false
                ))
                added += 1
                changed = true
            case "message":
                guard !known else { continue }
                if let payload = envelope.mediaPayload {
                    items.append(Message(
                        id: messageID, conversationID: conversationID, sender: remote,
                        body: .text(payload.caption), sentAt: envelope.createdAt,
                        delivery: .delivered, isOwn: false,
                        replyTo: payload.replyToID.map {
                            MessageReplyPreview(id: $0, senderName: payload.replyToName ?? "",
                                                body: payload.replyToBody ?? "", deleted: false)
                        },
                        kind: .media,
                        attachments: payload.messageAttachments(envelopeID: envelope.envelopeID)
                    ))
                    added += 1
                    changed = true
                    readable.append(envelope.envelopeID)
                } else if let attachment = envelope.voiceAttachment {
                    items.append(Message(
                        id: messageID, conversationID: conversationID, sender: remote,
                        body: .text(""), sentAt: envelope.createdAt, delivery: .delivered, isOwn: false,
                        kind: .voice, attachments: [attachment]
                    ))
                    added += 1
                    changed = true
                    readable.append(envelope.envelopeID)
                } else if let text = envelope.text, E2EEVoicePayload.decode(from: text) == nil,
                          !text.hasPrefix(E2EEMediaPayload.marker) {
                    items.append(Message(
                        id: messageID, conversationID: conversationID, sender: remote,
                        body: .text(text), sentAt: envelope.createdAt, delivery: .delivered, isOwn: false
                    ))
                    added += 1
                    changed = true
                    readable.append(envelope.envelopeID)
                }
            case "edit":
                // Replace the target's text and show the edited state;
                // no edit history is retained for E2EE messages
                // (design section 8).
                guard !alreadyAppliedControlEnvelopeIDs.contains(envelope.envelopeID),
                      let target = envelope.targetEnvelopeID, let newText = envelope.text,
                      let index = items.firstIndex(where: { $0.id == localID(forEnvelopeID: target) }) else { continue }
                newlyAppliedControl.append(envelope.envelopeID)
                let old = items[index]
                items[index] = Message(
                    id: old.id, conversationID: old.conversationID, sender: old.sender,
                    body: .text(newText), sentAt: old.sentAt, delivery: old.delivery, isOwn: old.isOwn,
                    reactions: old.reactions, replyTo: old.replyTo, editedAt: envelope.createdAt,
                    kind: old.kind, attachments: old.attachments
                )
                changed = true
            case "delete":
                guard !alreadyAppliedControlEnvelopeIDs.contains(envelope.envelopeID),
                      let target = envelope.targetEnvelopeID else { continue }
                newlyAppliedControl.append(envelope.envelopeID)
                let before = items.count
                items.removeAll { $0.id == localID(forEnvelopeID: target) }
                if items.count != before { changed = true }
            case "reaction":
                // The emoji itself is inside the ciphertext (design
                // section 6.4): the decrypted text IS the reaction —
                // the bare emoji to add it, or "remove:" + emoji to
                // take it back (the toggle-off half of the send side).
                guard !alreadyAppliedControlEnvelopeIDs.contains(envelope.envelopeID),
                      let target = envelope.targetEnvelopeID, let raw = envelope.text, !raw.isEmpty,
                      let index = items.firstIndex(where: { $0.id == localID(forEnvelopeID: target) }) else { continue }
                newlyAppliedControl.append(envelope.envelopeID)
                if raw.hasPrefix("remove:") {
                    let emoji = String(raw.dropFirst("remove:".count))
                    if let reactionIndex = items[index].reactions.firstIndex(where: { $0.emoji == emoji && !$0.mine }) {
                        items[index].reactions[reactionIndex].count -= 1
                        if items[index].reactions[reactionIndex].count <= 0 {
                            items[index].reactions.remove(at: reactionIndex)
                        }
                    }
                } else if let reactionIndex = items[index].reactions.firstIndex(where: { $0.emoji == raw && !$0.mine }) {
                    items[index].reactions[reactionIndex].count += 1
                } else {
                    items[index].reactions.append(MessageReaction(emoji: raw, count: 1, mine: false))
                }
                changed = true
            default:
                continue
            }
        }
        return Result(items: items, added: added, changed: changed, readableEnvelopeIDs: readable, newlyAppliedControlEnvelopeIDs: newlyAppliedControl)
    }
}


// MARK: - Find 492: opt-in undo-send grace (real local outbox)

/// Off by default. Text chats only: staged media files are in memory
/// plus account-scoped files with their own attempt pipeline, voice has
/// no durable local attempt, and In-Mail send is a server call with no
/// authenticated server-held cancellation, so none of those is held
/// here and the picker copy says so. No recall is ever pretended: once
/// dispatch starts the entry can no longer be undone.
enum UndoSendGrace {
    static let key = "messages.undoSendGrace.seconds.v1"
    static let choices = [0, 5, 10, 30]

    static func seconds(_ defaults: UserDefaults = .standard) -> Int {
        let raw = defaults.integer(forKey: key)
        return choices.contains(raw) ? raw : 0
    }

    static func title(_ seconds: Int) -> String {
        seconds == 0 ? "Off" : "\(seconds) seconds"
    }
}

struct ChatGraceOutboxEntry: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case held, dispatching, uncertain }

    let id: String
    let conversationID: ConversationID
    let text: String
    let replyID: String?
    let replySenderName: String?
    let replyBody: String?
    let replyDeleted: Bool
    /// The attempt identity minted when the draft changed hands. The
    /// plain route sends it as clientMessageId, so an explicit resend
    /// of an uncertain plain entry is the same logical message. The
    /// encrypted text route is deliberately NOT given a reused
    /// clientEnvelopeId: re-encrypting advances the ratchet and makes
    /// a different payload, which the relay rightly rejects under the
    /// same id (see E2EEService.prepareText). Uncertain entries are
    /// therefore never auto-resent on either route.
    let clientMessageId: String?
    let dispatchAt: Date
    let viewerID: String
    let viewerHandle: String
    let viewerName: String
    var state: State
    /// Retry bookkeeping for a due entry that could not dispatch yet
    /// (review 6343194927 blocker 1). Optional so entries persisted
    /// before these fields existed still decode. A due held entry is
    /// never left without a timer: it either dispatches, or it is
    /// rescheduled here with the reason the bar shows.
    var dispatchAttempts: Int? = nil
    var nextAttemptAt: Date? = nil
    var waitReason: String? = nil
    /// The mode the words were written in. Optional so entries
    /// persisted before per-chat switching still decode; an unknown
    /// stamp in a chat with recorded switches is treated as
    /// encrypted, because guessing standard could send encrypted
    /// words in the clear.
    var wasEncrypted: Bool? = nil

    func needsEncryptionChoice(currentEncrypted: Bool, everEncrypted: Bool) -> Bool {
        !currentEncrypted && (wasEncrypted ?? everEncrypted)
    }

    var attempt: ChatSendAttempt {
        ChatSendAttempt(
            text: text,
            replyTo: replyID.map {
                MessageReplyPreview(id: $0, senderName: replySenderName ?? "",
                                    body: replyBody ?? "", deleted: replyDeleted)
            },
            clientMessageId: clientMessageId)
    }

    var viewer: ConversationParticipant {
        ConversationParticipant(id: viewerID, handle: viewerHandle,
                                displayName: viewerName, avatarURL: nil)
    }

    /// Never "Sent": a held message has not left this iPhone. A due
    /// entry that is waiting on something says what, and that it is
    /// still here, instead of claiming "Sending now" with no timer
    /// behind it (review 6343194927 blocker 1).
    func label(now: Date) -> String {
        switch state {
        case .held:
            if let waitReason {
                return "Kept on this iPhone, waiting to send: \(waitReason)"
            }
            let remaining = Int(dispatchAt.timeIntervalSince(now).rounded(.up))
            return remaining > 0 ? "Sending in \(remaining)s" : "Sending now"
        case .dispatching:
            return "Sending"
        case .uncertain:
            let base = "A send did not finish, so it is kept on this iPhone. Check this chat before sending it again."
            return waitReason.map { base + " Last try: \($0)." } ?? base
        }
    }

    /// Capped exponential backoff: 5s, 10s, 20s ... never past five
    /// minutes, so a chat that loads late is picked up promptly and a
    /// chat that never loads is not polled hard for ever.
    static func retryDelay(attempts: Int) -> TimeInterval {
        min(300, 5 * pow(2, Double(max(0, attempts - 1))))
    }

    /// A due entry that could not dispatch: still held, reason
    /// recorded for the bar, next attempt in the future. The caller
    /// persists this and arms the timer, so no due entry is stranded.
    func rescheduled(reason: String, now: Date) -> ChatGraceOutboxEntry {
        var copy = self
        copy.state = .held
        copy.dispatchAttempts = (dispatchAttempts ?? 0) + 1
        copy.nextAttemptAt = now.addingTimeInterval(Self.retryDelay(attempts: copy.dispatchAttempts ?? 1))
        copy.waitReason = reason
        return copy
    }

    /// When the timer should next fire: the grace deadline, or the
    /// retry deadline when one is later.
    var fireAt: Date { max(dispatchAt, nextAttemptAt ?? dispatchAt) }

    /// Review 6343194927 blocker 2: the persisted entry is deleted
    /// only when the send was acknowledged. Any other outcome (failed,
    /// offline, response lost, key-change pause) keeps the words in
    /// the Keychain as uncertain: the outcome is not known to be a
    /// clean failure, so it is never auto-resent and only an explicit
    /// Send again or Discard settles it.
    func afterDispatch(acknowledged: Bool) -> ChatGraceOutboxEntry? {
        if acknowledged { return nil }
        var copy = self
        copy.state = .uncertain
        copy.nextAttemptAt = nil
        copy.waitReason = nil
        return copy
    }

    /// A dispatch interrupted by termination has an unknown outcome.
    static func recovered(_ entries: [ChatGraceOutboxEntry]) -> [ChatGraceOutboxEntry] {
        entries.map { entry in
            guard entry.state == .dispatching else { return entry }
            var copy = entry
            copy.state = .uncertain
            return copy
        }
    }

    /// Undo restores the words without clobbering anything typed since.
    static func restoredDraft(held: String, current: String) -> String {
        let current = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return current.isEmpty ? held : held + "\n" + current
    }
}

/// Keychain, when-unlocked-this-device-only (KeychainStore), not
/// UserDefaults: a held encrypted-chat message is plaintext until
/// dispatch, when the existing router encrypts it or fails closed.
enum ChatGraceOutboxStore {
    private static let namespace = "messages.graceOutbox.v1"

    static func load() -> [ChatGraceOutboxEntry] {
        guard let data = try? KeychainStore(namespace: namespace).load(),
              let decoded = try? JSONDecoder().decode([ChatGraceOutboxEntry].self, from: data)
        else { return [] }
        return decoded
    }

    @discardableResult
    static func save(_ entries: [ChatGraceOutboxEntry]) -> Bool {
        if entries.isEmpty { return (try? KeychainStore(namespace: namespace).clear()) != nil }
        guard let data = try? JSONEncoder().encode(entries) else { return false }
        return (try? KeychainStore(namespace: namespace).save(data)) != nil
    }
}

extension MessagingStore {
    func graceEntries(for id: ConversationID) -> [ChatGraceOutboxEntry] {
        graceOutbox.filter { $0.conversationID == id }
    }

    /// Persist first, show second: if the Keychain write fails nothing
    /// is held and the caller puts the words back in the composer.
    @discardableResult
    func enqueueGrace(_ attempt: ChatSendAttempt, conversation id: ConversationID,
                      viewer: ConversationParticipant, seconds: Int,
                      now: Date = Date()) -> Bool {
        guard seconds > 0, UndoSendGrace.choices.contains(seconds), !attempt.text.isEmpty else { return false }
        let entry = ChatGraceOutboxEntry(
            id: UUID().uuidString, conversationID: id, text: attempt.text,
            replyID: attempt.replyTo?.id, replySenderName: attempt.replyTo?.senderName,
            replyBody: attempt.replyTo?.body, replyDeleted: attempt.replyTo?.deleted ?? false,
            clientMessageId: attempt.clientMessageId,
            dispatchAt: now.addingTimeInterval(TimeInterval(seconds)),
            viewerID: viewer.id, viewerHandle: viewer.handle, viewerName: viewer.displayName,
            state: .held, wasEncrypted: isTreatedAsEncrypted(id))
        let next = graceOutbox + [entry]
        guard ChatGraceOutboxStore.save(next) else {
            actionError = "Could not hold that message on this iPhone, so it was not sent."
            return false
        }
        graceOutbox = next
        scheduleGrace(entry)
        return true
    }

    /// After relaunch or an inbox load: held entries get their timers
    /// back. A due entry whose chat is not loaded fetches it by paging
    /// or reschedules with a reason; none is left timer-less.
    func resumeGraceOutbox() {
        ChatGraceOutboxStore.save(graceOutbox)
        for entry in graceOutbox where entry.state == .held { scheduleGrace(entry) }
    }

    private func scheduleGrace(_ entry: ChatGraceOutboxEntry) {
        graceTasks[entry.id]?.cancel()
        let delay = max(0, entry.fireAt.timeIntervalSinceNow)
        graceTasks[entry.id] = Task { @MainActor [weak self] in
            // Task.sleep does not run while the app is suspended: a
            // countdown that ends in the background fires on the next
            // foreground (or, after termination, on relaunch, when
            // the persisted deadline is already due). The picker copy
            // says exactly that; no background send is promised.
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            // Clear this timer's own slot first, so dispatchGrace
            // cancelling a still-pending timer can never cancel the
            // dispatch that is already running.
            self?.graceTasks[entry.id] = nil
            await self?.dispatchGrace(entry.id)
        }
    }

    /// Persist a reschedule and arm its timer. If the Keychain write
    /// fails the in-memory entry and timer still stand for this
    /// session, and the older persisted entry is due again on
    /// relaunch, so the words are not lost either way.
    private func rescheduleGrace(_ id: String, reason: String) {
        guard let index = graceOutbox.firstIndex(where: { $0.id == id }) else { return }
        // An uncertain entry whose explicit Send again could not even
        // start stays uncertain with the reason shown: rescheduling it
        // as held would auto-resend a message that may have arrived.
        guard graceOutbox[index].state == .held else {
            graceOutbox[index].waitReason = reason
            ChatGraceOutboxStore.save(graceOutbox)
            return
        }
        let entry = graceOutbox[index].rescheduled(reason: reason, now: Date())
        graceOutbox[index] = entry
        ChatGraceOutboxStore.save(graceOutbox)
        scheduleGrace(entry)
    }

    /// There is no single-conversation route, so a chat outside the
    /// loaded inbox pages (held, app killed, relaunch, first page
    /// only) is found by paging the conversation list, bounded, and
    /// only the found chat is adopted: the inbox pagination cursor is
    /// not disturbed. The conversation must be real and loaded before
    /// dispatch because the send router reads its remote and
    /// encryption state from it; sending blind could strip an
    /// encrypted chat of its remote. Returns whether it is loaded now.
    private func fetchConversationForGrace(_ id: ConversationID) async -> Bool {
        if conversation(id: id) != nil { return true }
        guard capabilities.listConversations else { return false }
        let generation = accountGeneration
        let startedAt = encryptionSwitchRevisions
        var cursor: String?
        for _ in 0..<40 {
            guard let page = try? await repository.conversations(cursor: cursor) else { return false }
            guard isCurrentAccountGeneration(generation) else { return false }
            if let fetched = page.items.first(where: { $0.id == id }) {
                let found = adoptFreshEncryption([fetched], startedAt: startedAt).first ?? fetched
                if conversation(id: id) == nil { conversations.append(found) }
                return true
            }
            guard page.hasMore, let next = page.nextCursor, next != cursor else { return false }
            cursor = next
        }
        return false
    }

    /// Only a held entry can be undone. Dispatching is already leaving
    /// the phone and uncertain may already have arrived; neither gets
    /// a pretend recall.
    @discardableResult
    func undoGrace(_ id: String) -> Bool {
        guard let entry = graceOutbox.first(where: { $0.id == id }), entry.state == .held else { return false }
        let next = graceOutbox.filter { $0.id != id }
        guard ChatGraceOutboxStore.save(next) else { return false }
        graceTasks[id]?.cancel()
        graceTasks[id] = nil
        graceOutbox = next
        drafts[entry.conversationID] = ChatGraceOutboxEntry.restoredDraft(
            held: entry.text, current: drafts[entry.conversationID] ?? "")
        return true
    }

    func discardGrace(_ id: String) {
        guard let entry = graceOutbox.first(where: { $0.id == id }), entry.state == .uncertain else { return }
        let next = graceOutbox.filter { $0.id != id }
        guard ChatGraceOutboxStore.save(next) else { return }
        graceOutbox = next
    }

    /// Encrypted words still on this iPhone for one chat, for the
    /// switch confirmation: the durable queue plus held grace words
    /// written encrypted (an unstamped held entry in an encrypted
    /// chat counts, rather than being promised away).
    func queuedEncryptedCount(_ id: ConversationID) -> Int {
        e2eeQueuedTexts(for: id).count
            + graceEntries(for: id).filter { $0.state != .dispatching && ($0.wasEncrypted ?? true) }.count
    }

    func graceNeedsEncryptionChoice(_ entry: ChatGraceOutboxEntry) -> Bool {
        entry.needsEncryptionChoice(
            currentEncrypted: isTreatedAsEncrypted(entry.conversationID),
            everEncrypted: !(encryptionEvents[entry.conversationID] ?? []).isEmpty)
    }

    func dispatchGrace(_ id: String, explicit: Bool = false, sendAsStandard: Bool = false) async {
        guard let entry = graceOutbox.first(where: { $0.id == id }) else { return }
        guard entry.state == .held || (explicit && entry.state == .uncertain) else { return }
        // Review 6343194927 blocker 1: never a silent return. Sending
        // unavailable, or the chat not in the loaded list, reschedules
        // with backoff and an honest reason on the bar; an unloaded
        // chat is fetched by paging first, so an old chat outside the
        // first inbox page dispatches instead of stranding, and Send
        // now does the same work rather than nothing.
        guard capabilities.send else {
            rescheduleGrace(id, reason: "sending is not available yet")
            return
        }
        if conversation(id: entry.conversationID) == nil {
            let generation = accountGeneration
            let loaded = await fetchConversationForGrace(entry.conversationID)
            guard isCurrentAccountGeneration(generation) else { return }
            guard loaded else {
                rescheduleGrace(id, reason: "this chat could not be loaded yet")
                return
            }
            // The fetch awaited: the entry may have been undone or
            // settled meanwhile, so re-check before dispatching it.
            guard let current = graceOutbox.first(where: { $0.id == id }),
                  current.state == .held || (explicit && current.state == .uncertain) else { return }
        }
        // An unstamped entry from before switching needs the chat's
        // history to be judged at all.
        if entry.wasEncrypted == nil { await loadEncryptionEvents(entry.conversationID, ifNeeded: true) }
        guard let current = graceOutbox.first(where: { $0.id == id }),
              current.state == .held || (explicit && current.state == .uncertain) else { return }
        if encryptionSwitchBusyIDs.contains(entry.conversationID) {
            rescheduleGrace(id, reason: "this chat's encryption is changing")
            return
        }
        if graceNeedsEncryptionChoice(current), !sendAsStandard {
            // Held words never follow the chat into standard on
            // their own, and a bare Send now is not that consent.
            // The timer keeps checking, so switching the chat back
            // to encrypted lets them go as written; the bar carries
            // the explicit standard choice.
            rescheduleGrace(id, reason: "the chat is standard now, so this encrypted message needs your choice")
            return
        }
        guard let index = graceOutbox.firstIndex(where: { $0.id == id }) else { return }
        var next = graceOutbox
        next[index].state = .dispatching
        next[index].nextAttemptAt = nil
        next[index].waitReason = nil
        guard ChatGraceOutboxStore.save(next) else {
            rescheduleGrace(id, reason: "this iPhone could not update the outbox")
            return
        }
        graceOutbox = next
        graceTasks[id]?.cancel()
        graceTasks[id] = nil
        let generation = accountGeneration
        // The existing send path, unchanged: plain idempotency key,
        // encrypted chats encrypt here and only here, fail closed.
        // It returns the settled message only after acknowledgement.
        let acknowledged = await send(entry.attempt, conversation: entry.conversationID, viewer: entry.viewer) != nil
        guard isCurrentAccountGeneration(generation) else { return }
        // Review 6343194927 blocker 2: delete the Keychain entry only
        // on acknowledgement. A failed or offline send also leaves an
        // in-memory failed bubble, but the persisted words stay here
        // as uncertain, so relaunch cannot lose them; only an explicit
        // Send again or Discard settles the entry, and if the bubble
        // retry is what succeeds, Discard clears this copy.
        if let current = graceOutbox.first(where: { $0.id == id }),
           let kept = current.afterDispatch(acknowledged: acknowledged) {
            graceOutbox = graceOutbox.map { $0.id == id ? kept : $0 }
        } else {
            graceOutbox = graceOutbox.filter { $0.id != id }
        }
        ChatGraceOutboxStore.save(graceOutbox)
    }

    func clearGraceOutboxForAccountChange() {
        for task in graceTasks.values { task.cancel() }
        graceTasks = [:]
        graceOutbox = []
        ChatGraceOutboxStore.save([])
    }
}

struct ChatGraceOutboxBar: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @State private var now = Date()
    @State private var standardChoice: ChatGraceOutboxEntry?

    private var entries: [ChatGraceOutboxEntry] { app.messaging.graceEntries(for: conversationID) }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(entries) { entry in
                if app.messaging.graceNeedsEncryptionChoice(entry), entry.state != .dispatching {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Encrypted message kept on this iPhone", systemImage: "lock.fill")
                            .font(.footnote.weight(.semibold))
                        Text("It was written while the chat was encrypted, and the chat is standard now, so it has not been sent. Keep it queued until the chat is encrypted again, or choose to send it as a standard message.")
                            .font(.footnote)
                        HStack(spacing: 16) {
                            Button("Send as standard") { standardChoice = entry }
                            if entry.state == .held {
                                Button("Undo") { app.messaging.undoGrace(entry.id) }
                            } else {
                                Button("Discard", role: .destructive) { app.messaging.discardGrace(entry.id) }
                            }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("messages.grace.encryptionChoice")
                } else {
                    HStack(spacing: 12) {
                        Text(entry.label(now: now)).font(.footnote)
                        Spacer(minLength: 8)
                        if entry.state == .held {
                            Button("Undo") { app.messaging.undoGrace(entry.id) }
                            Button("Send now") { Task { await app.messaging.dispatchGrace(entry.id, explicit: true) } }
                        } else if entry.state == .uncertain {
                            Button("Discard", role: .destructive) { app.messaging.discardGrace(entry.id) }
                            Button("Send again") { Task { await app.messaging.dispatchGrace(entry.id, explicit: true) } }
                        }
                    }
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
        }
        .confirmationDialog(
            "Send as a standard message?",
            isPresented: Binding(get: { standardChoice != nil },
                                 set: { if !$0 { standardChoice = nil } }),
            titleVisibility: .visible, presenting: standardChoice
        ) { entry in
            Button("Send as standard") {
                Task { await app.messaging.dispatchGrace(entry.id, explicit: true, sendAsStandard: true) }
                standardChoice = nil
            }
            Button("Keep queued", role: .cancel) { standardChoice = nil }
        } message: { entry in
            Text(entry.state == .uncertain
                ? "This message was written while the chat was encrypted, and its first send did not finish, so it may already have arrived. Sending it as standard puts it in readable form on modula's servers and could deliver it twice."
                : "This message was written while the chat was encrypted. Sending it as standard puts it in readable form on modula's servers, not end-to-end encrypted.")
        }
        .task(id: entries.map(\.id).joined(separator: ",")) {
            app.messaging.resumeGraceOutbox()
            guard !entries.isEmpty else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                now = Date()
            }
        }
    }
}

struct UndoSendGracePicker: View {
    @AppStorage(UndoSendGrace.key) private var seconds = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Undo send (all chats)", selection: $seconds) {
                ForEach(UndoSendGrace.choices, id: \.self) { choice in
                    Text(UndoSendGrace.title(choice)).tag(choice)
                }
            }
            Text("One setting for every chat, not just this one. Holds text messages in chats on this iPhone for that long, labelled with the countdown, so you can undo before anything is sent. Encrypted chats stay on this iPhone until the countdown ends. If you leave Modula, the countdown does not run in the background: a held message sends when you next open the app. Photos, files, voice notes and In-Mail are not held. Once sending starts there is no recall.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("messages.undoSendGrace")
    }
}


/// Chat P0: the store's actionError, finally rendered in the
/// conversation it belongs to. Send failures used to be set on the
/// store and shown nowhere in the thread, so a recipient who had
/// never enrolled looked like a message that simply vanished.
/// Automatic-enrolment failure rides here too, visible until a
/// repair succeeds. A scoped error never shows in another chat.
struct ConversationActionErrorBanner: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app

    private var scopedError: String? {
        guard let message = app.messaging.actionError else { return nil }
        let scope = app.messaging.actionErrorConversationID
        return scope == nil || scope == conversationID ? message : nil
    }

    var body: some View {
        VStack(spacing: 6) {
            if let enrolment = app.messaging.e2eeEnrolmentError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(enrolment).font(.footnote)
                    Spacer(minLength: 8)
                    Button("Retry") { app.messaging.ensureE2EEEnrolledInBackground() }
                        .font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .accessibilityIdentifier("messages.e2ee.enrolmentError")
            }
            if let message = scopedError {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                    Text(message).font(.footnote)
                    Spacer(minLength: 8)
                    Button("Dismiss") { app.messaging.clearActionError() }
                        .font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .accessibilityIdentifier("messages.conversation.actionError")
            }
        }
    }
}

/// Durable encrypted text waiting in this chat (chat P0): why it is
/// waiting, in the words recorded at the last failure, and an
/// explicit Retry that re-checks the recipient's keys before
/// encryption or re-posts the exact prepared envelope after it. The
/// words themselves are the failed bubble in the thread; this bar
/// never repeats them. In a chat switched to standard there is no
/// Retry at all: the entry stays queued until the person chooses
/// for it — keep it, send it as standard after a confirmation that
/// says what that means, or delete it.
struct ChatE2EEQueueBar: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @State private var standardChoice: E2EEQueuedText?

    private var entries: [E2EEQueuedText] { app.messaging.e2eeQueuedTexts(for: conversationID) }
    private var encrypted: Bool { app.messaging.isTreatedAsEncrypted(conversationID) }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(entries) { entry in
                if encrypted {
                    HStack(spacing: 10) {
                        Image(systemName: entry.state == .preparedEnvelope ? "lock.fill" : "clock")
                        Text(entry.lastFailure ?? "Encrypted message kept on this iPhone.")
                            .font(.footnote)
                        Spacer(minLength: 8)
                        Button("Retry") {
                            Task { await app.messaging.retryE2EEQueuedText(entry.id) }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("messages.e2ee.queued")
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Encrypted message kept on this iPhone", systemImage: "lock.fill")
                            .font(.footnote.weight(.semibold))
                        Text(E2EEChatModeSwitchCopy.queuedChoice(
                            preparedEnvelope: entry.state == .preparedEnvelope))
                            .font(.footnote)
                        HStack(spacing: 16) {
                            Button("Send as standard") { standardChoice = entry }
                            Button("Delete", role: .destructive) {
                                app.messaging.deleteE2EEQueuedText(entry.id)
                            }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("messages.e2ee.queued.choice")
                }
            }
        }
        .confirmationDialog(
            "Send as a standard message?",
            isPresented: Binding(get: { standardChoice != nil },
                                 set: { if !$0 { standardChoice = nil } }),
            titleVisibility: .visible, presenting: standardChoice
        ) { entry in
            Button("Send as standard") {
                Task { await app.messaging.sendE2EEQueuedTextAsStandard(entry.id) }
                standardChoice = nil
            }
            Button("Keep queued", role: .cancel) { standardChoice = nil }
        } message: { entry in
            Text(E2EEChatModeSwitchCopy.queuedChoice(
                preparedEnvelope: entry.state == .preparedEnvelope)
                + " A standard message is handled in readable form on modula's servers, not end-to-end encrypted.")
        }
    }
}
