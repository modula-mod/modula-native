import SwiftUI

// MARK: - Find 28 — Moliboo in the chat composer (real slice)
//
// What is real today: Modula search (`GET /v1/search`, through the same
// `GreenfieldDiscoverRepository` the Search panel uses) returns real
// identities, posts and modules the signed-in account may see. Those are
// the only cards here, each carrying where it came from, and Insert puts
// a plain name-and-link into the draft at the caret. Nothing is sent:
// the draft still belongs to the user, and only their own Send tap sends.
//
// What is deliberately NOT here, because no contract can honour it yet:
// generated answers, web results, ratings, prices, photos or order
// buttons. The server assistant is post-scoped (`/v1/ai/in-feed/...`)
// with no sourced general-ask contract, and web search is a
// developer-keyed DEBUG provider that Release builds do not carry.
// Presenting either as a Moliboo answer in a chat would be theatre, so
// the sheet says plainly that it finds things in Modula, and stops there.
//
// Privacy is structural, not a promise in copy alone: this view is never
// handed the conversation, its messages or the draft — only whether the
// chat is treated as encrypted, and a closure that inserts text. The
// only words that leave the phone are the ones typed into this sheet,
// only when Search is tapped (never per keystroke), and in an encrypted
// chat only after an explicit, per-opening consent, because that query
// goes to Modula search and is not end-to-end encrypted. The search is
// scoped to the linkable kinds and sent `ephemeral=true` (server #447), asking the
// server to record no recent search — a fresh repository alone never
// stopped the SERVER recording one. The response must acknowledge it;
// a server too old to know the field ignores it and records as usual,
// so the disclosure says that up front and the sheet says it again,
// plainly, when the acknowledgement does not come back.

/// One card Moliboo may offer: a real search hit, narrowed to the kinds
/// that have a real destination link, with everything the card and the
/// inserted text may say decided here, once, from the hit alone.
struct MolibooComposerCard: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case identity, post, module
        var label: String {
            switch self {
            case .identity: "Identity"
            case .post: "Post"
            case .module: "Module"
            }
        }
        var systemImage: String {
            switch self {
            case .identity: "person.crop.circle"
            case .post: "text.bubble"
            case .module: "square.grid.2x2"
            }
        }
    }

    let id: String
    let kind: Kind
    let title: String
    /// Shown on the card, for the person choosing. Never inserted: a post
    /// excerpt was visible to the searcher, which does not make it the
    /// recipient's to read — the link lets Modula apply the post's own
    /// audience when it is opened.
    let excerpt: String?
    let handle: String?
    let link: URL
    /// Post cards only: re-checked against the server before inserting.
    var postID: String? = nil

    /// Provenance, in the words the contract can prove. Search carries no
    /// sponsored or promoted field and no rating or price, so no card
    /// claims any of those; if the server ever adds paid placement it
    /// must add the field first, and this chip must learn to say so.
    var provenance: String { "Modula search · \(kind.label)" }

    /// The exact text Insert puts in the draft: a name the recipient can
    /// read and the real Modula link. No excerpt, no score, no invented
    /// detail.
    var insertedText: String {
        switch kind {
        case .identity:
            if let handle, !handle.isEmpty { return "\(title) (@\(handle)) — \(link.absoluteString)" }
            return "\(title) — \(link.absoluteString)"
        case .post:
            if let handle, !handle.isEmpty { return "Post by @\(handle) — \(link.absoluteString)" }
            return "Modula post — \(link.absoluteString)"
        case .module:
            return "\(title) — \(link.absoluteString)"
        }
    }
}

enum MolibooComposerCards {
    /// Exactly what this sheet asks the server for, in one scoped call:
    /// the kinds that have a real destination. Never the unscoped index,
    /// where notes, vault folders and module records would crowd the
    /// page, take audit paths, and then be dropped here anyway.
    static let linkableEntityTypes = ["profile", "post", "module", "module-release"]

    /// Hits become cards only where a real link exists. Other indexed
    /// kinds (events, module records, topics and anything the index adds
    /// later) are dropped rather than given a guessed destination, and
    /// duplicates keep their first, best-ranked appearance.
    static func cards(from hits: [SearchHit]) -> [MolibooComposerCard] {
        var seen = Set<String>()
        var cards: [MolibooComposerCard] = []
        for hit in hits {
            let card: MolibooComposerCard?
            switch hit.entityType {
            case "profile":
                let routeID = hit.person?.routeID ?? hit.handle ?? hit.id
                card = MolibooComposerCard(
                    id: "identity:\(hit.id)", kind: .identity, title: hit.title,
                    excerpt: hit.excerpt == hit.handle ? nil : hit.excerpt,
                    handle: hit.handle, link: ModulaShareLink.profile(routeID))
            case "post":
                card = MolibooComposerCard(
                    id: "post:\(hit.id)", kind: .post,
                    title: hit.handle.map { "Post by @\($0)" } ?? "Modula post",
                    excerpt: hit.excerpt, handle: hit.handle,
                    link: ModulaShareLink.post(hit.id), postID: hit.id)
            case "module", "module-release":
                // Fail closed: a release hit's own id is the release id,
                // so without the decoder's real moduleID there is no
                // honest destination, and no card.
                card = hit.moduleID.map { moduleID in
                    MolibooComposerCard(
                        id: "module:\(moduleID)", kind: .module, title: hit.title,
                        excerpt: hit.excerpt, handle: nil,
                        link: ModulaShareLink.module(moduleID))
                }
            default:
                card = nil
            }
            if let card, seen.insert(card.id).inserted { cards.append(card) }
        }
        return cards
    }

    /// Whether Search may run. An encrypted chat adds one gate the others
    /// do not need: the person has said, this time, that the words they
    /// typed here may go to Modula search without end-to-end encryption.
    static func canSearch(query: String, isEncrypted: Bool, encryptedConsent: Bool) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!isEncrypted || encryptedConsent)
    }
}

struct MolibooComposerSheet: View {
    /// The whole of what this sheet knows about the chat it was summoned
    /// from. No conversation, no messages, no draft — see the file note.
    let isEncrypted: Bool
    var onInsert: (String) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var cards: [MolibooComposerCard] = []
    @State private var dismissedIDs: Set<String> = []
    @State private var searchedQuery: String?
    @State private var searching = false
    @State private var failure: String?
    /// Per opening, never remembered: consent given last week in another
    /// chat is not consent for this query in this one.
    @State private var encryptedConsent = false
    /// Set when a search came back without the server's ephemeral
    /// acknowledgement: those words may be in the account's history,
    /// and the sheet must not let the disclosure's hope stand as fact.
    @State private var historyUnconfirmed = false
    @State private var molibooName: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool
    @State private var shareItem: ShareSheetItem?

    private var visibleCards: [MolibooComposerCard] {
        cards.filter { !dismissedIDs.contains($0.id) }
    }
    private var canSearch: Bool {
        MolibooComposerCards.canSearch(query: query, isEncrypted: isEncrypted,
                                       encryptedConsent: encryptedConsent) && !searching
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                header
                disclosure
                queryField
                if isEncrypted { consentRow }
                if historyUnconfirmed { historyWarning }
                results
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
        .modulaShareSheet(item: $shareItem)
        .accessibilityIdentifier("messages.composer.moliboo.sheet")
        .task {
            fieldFocused = true
            // The real name, when the server knows one. A failure or a
            // Moliboo not yet born simply leaves the plain word — search
            // itself does not depend on the assistant gateway.
            if let capability = try? await InFeedAssistantAPI(client: app.client).capability(),
               capability.state != .notBorn {
                molibooName = capability.molibooName
            }
        }
        .onDisappear { searchTask?.cancel() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Label(molibooName.map { "Ask \($0) to find" } ?? "Ask Moliboo to find",
                  systemImage: "sparkles")
                .font(.title3.weight(.semibold))
            Text("Identities, posts and modules in Modula, as real cards you can put in your draft. Moliboo does not write answers or search the web here yet, so nothing below is guessed.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var disclosure: some View {
        Label {
            Text(isEncrypted
                 ? "Encryption is turned on for this chat. Nothing from it — no messages, no draft — is sent anywhere. Only the words you type below would go to Modula search, and that search is not end-to-end encrypted. Modula is asked not to save them in your search history; a server not yet updated may still save them, and this sheet will say so if that happens."
                 : "Only the words you type below are sent to Modula search, when you tap Search. This chat, its messages and your draft are not sent. Modula is asked not to save those words in your search history; a server not yet updated may still save them, and this sheet will say so if that happens.")
                .font(.footnote)
        } icon: {
            Image(systemName: isEncrypted ? "lock.fill" : "hand.raised.fill")
        }
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("messages.composer.moliboo.disclosure")
    }

    private var queryField: some View {
        HStack(spacing: ModulaSpacing.sm) {
            TextField("Find in Modula", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($fieldFocused)
                .onSubmit { if canSearch { search() } }
                .padding(.horizontal, ModulaLayout.fieldHorizontalPadding)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .modulaGlass(in: Capsule(), interactive: true)
                .accessibilityIdentifier("messages.composer.moliboo.query")
            Button("Search") { search() }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
                .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
                .modulaGlass(in: Capsule(), interactive: true)
                .disabled(!canSearch)
                .accessibilityIdentifier("messages.composer.moliboo.search")
        }
    }

    private var consentRow: some View {
        Toggle(isOn: $encryptedConsent) {
            Text("Send only the words above to Modula search")
                .font(.subheadline)
        }
        .accessibilityHint("Needed before searching from an encrypted chat. Asked again every time.")
        .accessibilityIdentifier("messages.composer.moliboo.consent")
    }

    private var historyWarning: some View {
        Label {
            Text("This server did not confirm the no-history request, so the words you searched may have been saved in your Modula search history.")
                .font(.footnote)
        } icon: {
            Image(systemName: "clock.arrow.circlepath")
        }
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("messages.composer.moliboo.history-warning")
    }

    @ViewBuilder
    private var results: some View {
        if searching {
            HStack(spacing: ModulaSpacing.sm) {
                ProgressView()
                Text("Searching Modula…").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let failure {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text(failure).font(.subheadline).foregroundStyle(.secondary)
                Button("Try again") { search() }
                    .font(.subheadline.weight(.semibold))
                    .disabled(!canSearch)
            }
        } else if let searchedQuery, visibleCards.isEmpty {
            Text(cards.isEmpty
                 ? "Nothing in Modula matched \u{201C}\(searchedQuery)\u{201D} that can be linked into a chat."
                 : "Every card dismissed. Search again to bring them back.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            ForEach(visibleCards) { card in
                cardView(card)
            }
            if !visibleCards.isEmpty {
                Text("Insert puts the name and link in your draft. Nothing is sent until you tap Send.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func cardView(_ card: MolibooComposerCard) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.xs) {
                Image(systemName: card.kind.systemImage)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(card.title).font(.headline)
                Spacer(minLength: ModulaSpacing.sm)
                Button {
                    dismissedIDs.insert(card.id)
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss \(card.title)")
            }
            if let excerpt = card.excerpt, !excerpt.isEmpty {
                Text(excerpt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: ModulaSpacing.sm) {
                Text(card.provenance)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .accessibilityLabel("Source: \(card.provenance)")
                Spacer(minLength: ModulaSpacing.sm)
                Button("Insert") {
                    // A post link only enters a draft once the server copy
                    // is established public; search visibility is not an
                    // audience.
                    if let postID = card.postID {
                        PostSharing.ifPublic(postID: postID, app: app, otherwise: { _ in
                            shareItem = ShareSheetItem(.post(id: postID, authorName: nil, excerpt: nil, hasMedia: false))
                        }) { _ in
                            onInsert(card.insertedText)
                            HapticEngine.shared.play(.confirmation)
                            dismiss()
                        }
                    } else {
                        onInsert(card.insertedText)
                        HapticEngine.shared.play(.confirmation)
                        dismiss()
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
                .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                .modulaGlass(in: Capsule(), interactive: true)
                .accessibilityLabel("Insert \(card.title) into your draft")
                .accessibilityHint("Puts the name and link in the message box. Does not send anything.")
            }
        }
        .padding(ModulaSpacing.md)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                     interactive: false)
        .accessibilityIdentifier("messages.composer.moliboo.card.\(card.id)")
    }

    private func search() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MolibooComposerCards.canSearch(query: trimmed, isEncrypted: isEncrypted,
                                             encryptedConsent: encryptedConsent) else { return }
        searchTask?.cancel()
        searching = true
        failure = nil
        let client = app.client
        searchTask = Task { @MainActor in
            do {
                // A fresh repository, not the Search panel's store, so a
                // query typed in a chat never becomes the panel's state —
                // and scoped + ephemeral on the wire, because only the
                // server can keep it out of the account's search history.
                let page = try await GreenfieldDiscoverRepository(client: client)
                    .searchEphemeral(query: trimmed,
                                     entityTypes: MolibooComposerCards.linkableEntityTypes)
                guard !Task.isCancelled else { return }
                historyUnconfirmed = page.ephemeral != true
                cards = MolibooComposerCards.cards(from: page.results)
                dismissedIDs = []
                searchedQuery = trimmed
            } catch is CancellationError {
                return
            } catch let api as APIError {
                guard !Task.isCancelled else { return }
                cards = []
                searchedQuery = nil
                failure = api.userFacingMessage
            } catch {
                guard !Task.isCancelled else { return }
                cards = []
                searchedQuery = nil
                failure = "Couldn't search Modula just now."
            }
            searching = false
        }
    }
}
