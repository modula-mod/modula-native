import AVFoundation
import Foundation
import SwiftUI

// MARK: - P8 Stories+ : interactive stickers, close friends, story editing, music
//
// FEATURES.md §12 P8 ("Stories+" module). The editor already creates poll, quiz,
// question and Add Yours layers — until now they were baked into the image
// with a "coming soon" notice. This file makes them live:
//
//   * Stickers travel as data (`stickers` on POST /v1/stories) and render as
//     tappable overlays in the viewer, with server-counted live results.
//   * Close Friends is a real audience (green ring, viewer badge, list management).
//   * Your own story can be edited within 15 minutes of posting ("Edited" label).
//   * Music is an item-level reference (provider + catalogue track), not a sticker.
//
// Server contract (modula-mod/modula-latest PR #358, head 739c8272 — canonical;
// see ~/workspace/social-features-build/contract-alignment/p8.md):
//   * GET /v1/stories/capabilities (v3) gains stickers / closeFriends / editing /
//     music flags: {stickers:{enabled, kinds:["poll","quiz","question","addYours"],
//     maxPerItem:4}, closeFriends:{enabled}, editing:{enabled, windowMinutes:15},
//     music:{enabled, licensing:"out-of-scope"}}.
//   * Story item payloads gain `stickers: [StoryStickerDto]` (nested, aggregates
//     inside each payload), `music: StoryMusic | null` and `editedAt`.
//   * Story groups carry `visibility: "public" | "followers" | "close"`; items
//     carry no audience of their own.
//   * Sticker DTO: {stickerId, itemId, kind, position:{x,y}, payload, createdAt,
//     updatedAt}; kind is one of poll | quiz | question | addYours. Poll/quiz
//     payloads carry options [{id, position, text, voteCount: Int | null}],
//     closesAt, closed, viewerOptionId, totalVotes (poll: + allowVoteChanges,
//     resultsVisibility; quiz: + correctOptionId, null until the viewer answered
//     or the quiz closed, always set for the owner). Question/Add Yours payloads
//     carry {prompt, responseCount} (question count is owner-only).
//   * POST /v1/stories accepts `stickers: [StoryStickerInput]` and item-level
//     `music` in the same request. Sticker input: {kind, position?:{x,y},
//     question?, options?: string[] (2-4), correctOptionIndex? (quiz, required),
//     closesAt? (poll/quiz, required, 5 min-7 days), allowVoteChanges?,
//     resultsVisibility?, prompt? (question/Add Yours, required)}. Unknown fields
//     are rejected — no `id`, no top-level x/y, no `correctIndex`, no `add_yours`,
//     no music kind.
//   * POST /v1/stories/items/:itemId/stickers (201) / DELETE .../stickers/:stickerId.
//   * POST .../stickers/:stickerId/respond is the single vote/answer endpoint:
//     {optionId} for poll/quiz (an id, never an index), {text} for
//     question/Add Yours. Response: the updated viewer-aware StoryStickerDto.
//     A second poll vote changes the vote when allowVoteChanges, else 409; a
//     second quiz answer always returns 409. There is no POST .../vote, no
//     POST .../answers, no GET .../results — aggregates refresh by re-fetching
//     the story item/group.
//   * GET .../stickers/:stickerId/responses (owner-only, question/Add Yours),
//     GET .../stickers/:stickerId/chain (public Add Yours chain),
//     DELETE .../responses/:responseId.
//   * PATCH /v1/stories/items/:itemId accepts {caption?, music?} only (15-min
//     window enforced server-side, stamps editedAt). Stickers are added/removed
//     through the sticker endpoints, never via PATCH.
//   * GET|POST|DELETE /v1/me/close-friends: POST {actorId} adds one member,
//     DELETE /:actorId removes one. There is no PUT and no memberIds replace —
//     the client diffs its list and issues one call per change.
//   * Music is an item-level reference only: {provider, trackId, title, artist,
//     startsAtMs?, durationMs?}. No audio is stored or served.
//
// Everything is capability-gated: while the server does not advertise a flag,
// the client keeps the previous behaviour (stickers bake into the image, no
// edit affordance, music visual only), so this ships safely before or after
// the server side lands. Close Friends is the exception (audit 2/14):
// without the capability a Close Friends story is blocked, never widened
// to Followers — see StoryPublishAudience.

// MARK: - Audience

enum StoryAudience: String, Hashable, Sendable, CaseIterable {
    case everyone = "public"
    case followers = "followers"
    case closeFriends = "close"
    /// Missing or unrecognised. Display stays neutral and sharing fails
    /// closed; this is never a wire value anyone may publish.
    case unknown = "unknown"

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "public": self = .everyone
        case "close", "close_friends", "closefriends", "close-friends": self = .closeFriends
        case "followers": self = .followers
        default: self = .unknown
        }
    }

    /// The one story sharing decision: only an established public story
    /// is a link, QR code, message or In-Mail.
    var shareAccess: ShareAccess {
        switch self {
        case .everyone: .link
        case .followers, .closeFriends:
            .restricted("This story was shared with a smaller audience, so Modula will not turn it into a link or a QR code.")
        case .unknown:
            .unavailable("Modula could not check who can see this story, so no link was made.")
        }
    }

    var wireValue: String { rawValue }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "Followers"
        case .closeFriends: "Close Friends"
        case .unknown: "Audience unknown"
        }
    }

    var symbol: String {
        switch self {
        case .everyone: "globe"
        case .followers: "person.2"
        case .closeFriends: "star.circle.fill"
        case .unknown: "questionmark.circle"
        }
    }
}

// MARK: - Music (item-level, not a sticker)

/// Item-level music reference, exactly as the server stores it: provider +
/// catalogue track id + display metadata. No audio is stored or served.
struct StoryMusic: Hashable, Sendable {
    /// Provider for the in-app house catalogue (title/artist only, no audio).
    static let houseProvider = "modula-house"

    let provider: String
    let trackId: String
    let title: String
    let artist: String
    var startsAtMs: Int?
    var durationMs: Int?

    static func houseTrack(title: String, artist: String) -> StoryMusic {
        StoryMusic(provider: houseProvider, trackId: StoryMusicTrack.catalogID(title: title, artist: artist), title: title, artist: artist)
    }

    static func decode(_ value: JSONValue?) -> StoryMusic? {
        guard let value,
              let provider = value["provider"]?.string,
              let trackId = value["trackId"]?.string,
              let title = value["title"]?.string,
              let artist = value["artist"]?.string else { return nil }
        return StoryMusic(provider: provider, trackId: trackId, title: title, artist: artist,
                          startsAtMs: value["startsAtMs"]?.int, durationMs: value["durationMs"]?.int)
    }

    var wireValue: JSONValue {
        var body: [String: JSONValue] = [
            "provider": .string(provider),
            "trackId": .string(trackId),
            "title": .string(title),
            "artist": .string(artist),
        ]
        if let startsAtMs { body["startsAtMs"] = .number(Double(startsAtMs)) }
        if let durationMs { body["durationMs"] = .number(Double(durationMs)) }
        return .object(body)
    }
}

struct StoryMusicTrack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    /// Stream URL when the client itself has audio for the track (the in-app
    /// house catalogue has no audio — those tracks show without playback
    /// instead of faking it; the server never supplies an audio URL).
    let audioURL: URL?

    /// Stable id for a catalogue track (the in-app catalogue is title/artist only).
    static func catalogID(title: String, artist: String) -> String {
        "catalog-" + slug(title + "-" + artist)
    }

    static func catalog(title: String, artist: String) -> StoryMusicTrack {
        StoryMusicTrack(id: catalogID(title: title, artist: artist), title: title, artist: artist, audioURL: nil)
    }

    private static func slug(_ raw: String) -> String {
        var out = ""
        var lastWasDash = true
        for ch in raw.lowercased() {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastWasDash = false
            } else if !lastWasDash {
                out.append("-")
                lastWasDash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "track" : out
    }
}

// MARK: - Sticker model

enum StoryStickerKind: String, Hashable, Sendable {
    case poll
    case quiz
    case question
    case addYours

    init?(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "poll": self = .poll
        case "quiz": self = .quiz
        case "question": self = .question
        case "addyours", "add-yours": self = .addYours
        default: return nil
        }
    }

    var wireValue: String {
        switch self {
        case .poll: "poll"
        case .quiz: "quiz"
        case .question: "question"
        case .addYours: "addYours"
        }
    }
}

/// One poll/quiz option. The server id is load-bearing (votes address it) and
/// `voteCount` is nullable by design (hidden until results are visible to the viewer).
struct StoryStickerOption: Identifiable, Hashable, Sendable {
    let id: String
    var position: Int
    var text: String
    var voteCount: Int?
}

/// Derived view-model of a sticker's live results, built from the DTO payload
/// only — never fetched separately (there is no GET .../results).
struct StoryStickerResults: Hashable, Sendable {
    var counts: [Int]
    var total: Int
    var viewerChoice: Int?
    var correctIndex: Int?
    var answerCount: Int?
    var viewerAnswered: Bool

    static let empty = StoryStickerResults(counts: [], total: 0, viewerChoice: nil, correctIndex: nil, answerCount: nil, viewerAnswered: false)

    func percentage(for index: Int) -> Double {
        guard total > 0, counts.indices.contains(index) else { return 0 }
        return Double(counts[index]) / Double(total)
    }

    func count(for index: Int) -> Int {
        counts.indices.contains(index) ? counts[index] : 0
    }
}

struct StorySticker: Identifiable, Hashable, Sendable {
    let id: String
    let kind: StoryStickerKind
    /// 0-1 canvas fractions (server `position: {x, y}`).
    var position: CGPoint
    /// Poll/quiz question, question-sticker prompt, Add Yours prompt.
    var question: String
    /// Poll (2) / quiz (2-4) options, carrying their server ids and nullable counts.
    var options: [StoryStickerOption]
    /// Quiz only, editor-known: index of the correct option (option A = 0).
    /// Server data derives this from `correctOptionId` instead (see `correctIndex`).
    var correctOptionIndex: Int?
    /// Quiz only, server truth: id of the correct option — null for a viewer who
    /// has not answered while the quiz is still open (always set for the owner).
    var correctOptionId: String?
    /// Null until results are visible to this viewer (owner always; poll `always`,
    /// or `afterVote` once voted, or `afterClose` once closed; quiz once answered
    /// or closed). The client renders null as hidden — it never guesses counts.
    var totalVotes: Int?
    var viewerOptionId: String?
    var closed: Bool
    /// Poll only; nil means the server default (true).
    var allowVoteChanges: Bool?
    /// Poll only; nil means the server default ("afterVote").
    var resultsVisibility: String?
    /// Question/Add Yours response count (question: owner-only, 0 for others).
    var responseCount: Int
    /// Local only: this viewer already answered a question/Add Yours sticker.
    /// (The server has no viewer-answered flag for text stickers.)
    var viewerAnswered: Bool
    /// Poll/quiz close time (required on the wire; the editor supplies it).
    var closesAt: Date?

    var isVoteSticker: Bool { kind == .poll || kind == .quiz }

    var x: CGFloat { position.x }
    var y: CGFloat { position.y }

    /// Editor convenience: plain option texts.
    var optionTexts: [String] { options.map(\.text) }

    /// The viewer's choice as an option index, via the server option ids.
    var viewerChoiceIndex: Int? {
        guard let viewerOptionId else { return nil }
        return options.firstIndex { $0.id == viewerOptionId }
    }

    /// The correct option as an index: server `correctOptionId` mapped through
    /// the option ids, falling back to the editor-known index for local stickers.
    var correctIndex: Int? {
        if let correctOptionId { return options.firstIndex { $0.id == correctOptionId } }
        return correctOptionIndex
    }

    /// Results are visible to this viewer when the server sent counts (it nulls
    /// them until the visibility rule is met; the owner always gets them).
    var showsResults: Bool { totalVotes != nil }

    /// Live results derived from the payload fields (never from a fetch).
    var results: StoryStickerResults {
        StoryStickerResults(
            counts: options.map { $0.voteCount ?? 0 },
            total: totalVotes ?? 0,
            viewerChoice: viewerChoiceIndex,
            correctIndex: correctIndex,
            answerCount: responseCount,
            viewerAnswered: viewerAnswered
        )
    }

    init(
        id: String,
        kind: StoryStickerKind,
        position: CGPoint,
        question: String = "",
        options: [StoryStickerOption] = [],
        correctOptionIndex: Int? = nil,
        correctOptionId: String? = nil,
        totalVotes: Int? = nil,
        viewerOptionId: String? = nil,
        closed: Bool = false,
        allowVoteChanges: Bool? = nil,
        resultsVisibility: String? = nil,
        responseCount: Int = 0,
        viewerAnswered: Bool = false,
        closesAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.position = position
        self.question = question
        self.options = options
        self.correctOptionIndex = correctOptionIndex
        self.correctOptionId = correctOptionId
        self.totalVotes = totalVotes
        self.viewerOptionId = viewerOptionId
        self.closed = closed
        self.allowVoteChanges = allowVoteChanges
        self.resultsVisibility = resultsVisibility
        self.responseCount = responseCount
        self.viewerAnswered = viewerAnswered
        self.closesAt = closesAt
    }
}

/// One response to a question/Add Yours sticker (owner list + public chain).
struct StoryStickerResponse: Identifiable, Hashable, Sendable {
    let id: String
    let actorId: String
    let handle: String
    let displayName: String
    let avatarURL: URL?
    let optionId: String?
    let text: String?
    let createdAt: Date?

    static func decode(_ value: JSONValue) -> StoryStickerResponse? {
        guard let id = value["responseId"]?.string ?? value["id"]?.string else { return nil }
        return StoryStickerResponse(
            id: id,
            actorId: value["actorId"]?.string ?? "",
            handle: value["handle"]?.string ?? "",
            displayName: value["displayName"]?.string ?? value["handle"]?.string ?? "Member",
            avatarURL: (value["avatarUrl"]?.string).flatMap(URL.init(string:)),
            optionId: value["optionId"]?.string,
            text: value["text"]?.string,
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string)
        )
    }
}

// MARK: - Sticker codec

enum StoryStickerCodec {
    nonisolated(unsafe) private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func isoString(_ date: Date) -> String { isoFormatter.string(from: date) }

    /// Decodes the nested server DTO. A sticker whose payload cannot be decoded
    /// is dropped, never rendered as an empty shell.
    /// The `id` and top-level x/y fallbacks are inert tolerance: decode only
    /// ever runs on server responses, and server data always carries
    /// `stickerId` and a nested `position`, so a malformed server sticker
    /// still fails the guard and is dropped.
    static func decode(_ value: JSONValue) -> StorySticker? {
        guard let id = value["stickerId"]?.string ?? value["id"]?.string,
              let kind = StoryStickerKind(parsing: value["kind"]?.string),
              let payload = value["payload"] else { return nil }
        let position = position(from: value)
        let question = payload["question"]?.string ?? payload["prompt"]?.string ?? ""
        switch kind {
        case .poll, .quiz:
            guard let options = options(from: payload), options.count >= 2 else { return nil }
            return StorySticker(
                id: id, kind: kind, position: position, question: question, options: options,
                correctOptionId: kind == .quiz ? payload["correctOptionId"]?.string : nil,
                totalVotes: payload["totalVotes"]?.int,
                viewerOptionId: payload["viewerOptionId"]?.string,
                closed: payload["closed"]?.bool ?? false,
                allowVoteChanges: kind == .poll ? payload["allowVoteChanges"]?.bool : nil,
                resultsVisibility: kind == .poll ? payload["resultsVisibility"]?.string : nil,
                closesAt: payload["closesAt"]?.string.flatMap { MessagingPayloadDecoder.decodeDate($0) }
            )
        case .question, .addYours:
            return StorySticker(
                id: id, kind: kind, position: position, question: question,
                responseCount: payload["responseCount"]?.int ?? 0
            )
        }
    }

    static func decodeMany(_ value: JSONValue?) -> [StorySticker] {
        (value?.array ?? []).compactMap(decode)
    }

    private static func position(from value: JSONValue) -> CGPoint {
        let nested = value["position"]
        let x = nested?["x"]?.number ?? value["x"]?.number ?? 0.5
        let y = nested?["y"]?.number ?? value["y"]?.number ?? 0.42
        return CGPoint(x: CGFloat(x), y: CGFloat(y))
    }

    private static func options(from payload: JSONValue) -> [StoryStickerOption]? {
        guard let raw = payload["options"]?.array else { return nil }
        let options: [StoryStickerOption] = raw.enumerated().compactMap { index, entry in
            guard let id = entry["id"]?.string, let text = entry["text"]?.string else { return nil }
            return StoryStickerOption(id: id, position: entry["position"]?.int ?? index, text: text, voteCount: entry["voteCount"]?.int)
        }
        return options.sorted { $0.position < $1.position }
    }

    /// Emits a `StoryStickerInput`. Never emits `id`, top-level `x`/`y`,
    /// `correctIndex`, or kind `add_yours` / `music` — the server rejects them.
    static func encode(_ sticker: StorySticker) -> JSONValue {
        var body: [String: JSONValue] = [
            "kind": .string(sticker.kind.wireValue),
            "position": .object(["x": .number(Double(sticker.position.x)), "y": .number(Double(sticker.position.y))]),
        ]
        switch sticker.kind {
        case .poll:
            if !sticker.question.isEmpty { body["question"] = .string(sticker.question) }
            body["options"] = .array(sticker.optionTexts.map(JSONValue.string))
            // closesAt is required for poll/quiz; the editor always supplies it —
            // 24h is only a safety net if a caller forgot.
            body["closesAt"] = .string(isoString(sticker.closesAt ?? Date().addingTimeInterval(86_400)))
            if let allowVoteChanges = sticker.allowVoteChanges { body["allowVoteChanges"] = .bool(allowVoteChanges) }
            if let resultsVisibility = sticker.resultsVisibility { body["resultsVisibility"] = .string(resultsVisibility) }
        case .quiz:
            if !sticker.question.isEmpty { body["question"] = .string(sticker.question) }
            body["options"] = .array(sticker.optionTexts.map(JSONValue.string))
            body["correctOptionIndex"] = .number(Double(sticker.correctOptionIndex ?? 0))
            body["closesAt"] = .string(isoString(sticker.closesAt ?? Date().addingTimeInterval(86_400)))
        case .question, .addYours:
            body["prompt"] = .string(sticker.question)
        }
        return .object(body)
    }

    static func encodeMany(_ stickers: [StorySticker]) -> JSONValue {
        .array(stickers.map(encode))
    }

    /// Editor layers → wire stickers. Only the P8 live kinds travel as data;
    /// location/mention/link/countdown/slider/reply stay baked into the image,
    /// and music layers stop producing stickers (music is item-level now).
    /// At most 4 stickers, at most one per kind (server rules, enforced here so
    /// the user gets a local result instead of a server 409).
    static func fromLayers(_ layers: [StoryLayer], closesAt: Date) -> [StorySticker] {
        var seenKinds: Set<StoryStickerKind> = []
        var out: [StorySticker] = []
        for layer in layers {
            guard layer.content.isLiveSticker, out.count < 4 else { continue }
            let sticker: StorySticker?
            switch layer.content {
            case .poll(let question, let a, let b):
                sticker = StorySticker(id: layer.id, kind: .poll, position: CGPoint(x: layer.x, y: layer.y),
                                       question: question, options: localOptions([a, b]), closesAt: closesAt)
            case .quiz(let question, let options):
                // The editor labels option A as the correct answer.
                sticker = StorySticker(id: layer.id, kind: .quiz, position: CGPoint(x: layer.x, y: layer.y),
                                       question: question, options: localOptions(options),
                                       correctOptionIndex: 0, closesAt: closesAt)
            case .question(let prompt):
                sticker = StorySticker(id: layer.id, kind: .question, position: CGPoint(x: layer.x, y: layer.y), question: prompt)
            case .addYours(let prompt):
                sticker = StorySticker(id: layer.id, kind: .addYours, position: CGPoint(x: layer.x, y: layer.y), question: prompt)
            default:
                sticker = nil
            }
            guard let sticker, !seenKinds.contains(sticker.kind) else { continue }
            seenKinds.insert(sticker.kind)
            out.append(sticker)
        }
        return out
    }

    /// Local (not-yet-posted) editor options carry placeholder ids; the server
    /// assigns real ids at create time and encode() only sends the texts.
    private static func localOptions(_ texts: [String]) -> [StoryStickerOption] {
        texts.enumerated().map { index, text in
            StoryStickerOption(id: "local-\(index)", position: index, text: text, voteCount: nil)
        }
    }
}

// MARK: - Viewer overlay

/// Live stickers over a story in the viewer. Positioned by their 0-1 canvas
/// fractions; the overlay itself never intercepts taps outside a sticker, so
/// the viewer's edge-tap navigation keeps working around them.
struct StoryStickerOverlay: View {
    let item: StoryItem
    var onPause: () -> Void = {}
    var onResume: () -> Void = {}
    var onAddYours: (StorySticker) -> Void = { _ in }
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(item.stickers) { sticker in
                    stickerView(sticker)
                        .position(x: sticker.position.x * proxy.size.width, y: sticker.position.y * proxy.size.height)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .task(id: item.id) {
            await app.stories.refreshStickerResults(for: item)
        }
    }

    @ViewBuilder
    private func stickerView(_ sticker: StorySticker) -> some View {
        switch sticker.kind {
        case .poll:
            StoryPollStickerView(item: item, sticker: sticker)
        case .quiz:
            StoryQuizStickerView(item: item, sticker: sticker)
        case .question:
            StoryQuestionStickerView(item: item, sticker: sticker, onPause: onPause, onResume: onResume)
        case .addYours:
            StoryAddYoursStickerView(item: item, sticker: sticker, onTap: { onAddYours(sticker) })
        }
    }
}

/// One option row in a poll/quiz: a plain label until results show, then a
/// percentage bar with the viewer's own choice marked.
struct StoryStickerResultRow: View {
    let title: String
    let percentage: Double
    let showsResults: Bool
    let isMine: Bool
    let isCorrect: Bool
    let isWrong: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(white: 0.94))
            if showsResults {
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(barColour)
                        .frame(width: max(proxy.size.width * percentage, percentage > 0 ? 20 : 0))
                }
            }
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if showsResults {
                    Text("\(Int((percentage * 100).rounded()))%")
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.black.opacity(0.7))
                }
                if isMine {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.black.opacity(0.7))
                        .accessibilityLabel("Your vote")
                }
                if isCorrect {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(hex: "#30D158"))
                        .accessibilityLabel("Correct answer")
                }
                if isWrong {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(hex: "#FF3B30"))
                        .accessibilityLabel("Not the correct answer")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .frame(maxWidth: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isMine ? Color.black.opacity(0.5) : .clear, lineWidth: 1.5)
        )
    }

    private var barColour: Color {
        if isCorrect { return Color(hex: "#30D158").opacity(0.55) }
        if isWrong { return Color(hex: "#FF3B30").opacity(0.35) }
        return Color(hex: "#7656D6").opacity(0.45)
    }
}

struct StoryPollStickerView: View {
    let item: StoryItem
    let sticker: StorySticker
    @Environment(AppEnvironment.self) private var app
    @State private var voting = false

    private var isAuthor: Bool { item.isOwn }
    private var results: StoryStickerResults { sticker.results }
    private var showResults: Bool { isAuthor || sticker.showsResults }

    var body: some View {
        VStack(spacing: 10) {
            Text(sticker.question.isEmpty ? "Poll" : sticker.question)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
            VStack(spacing: 6) {
                ForEach(Array(sticker.options.enumerated()), id: \.element.id) { index, option in
                    Button { vote(index) } label: {
                        StoryStickerResultRow(
                            title: option.text,
                            percentage: results.percentage(for: index),
                            showsResults: showResults,
                            isMine: results.viewerChoice == index,
                            isCorrect: false,
                            isWrong: false
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(voting || isAuthor)
                }
            }
            .padding(10)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if showResults, let total = sticker.totalVotes {
                Text(total == 1 ? "1 vote" : "\(total) votes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: 230)
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .accessibilityIdentifier("story.sticker.poll")
    }

    private func vote(_ index: Int) {
        guard !voting, !isAuthor, sticker.options.indices.contains(index) else { return }
        voting = true
        HapticEngine.shared.play(.selection)
        Task {
            await app.stories.respondSticker(itemID: item.id, stickerID: sticker.id, optionId: sticker.options[index].id)
            voting = false
        }
    }
}

struct StoryQuizStickerView: View {
    let item: StoryItem
    let sticker: StorySticker
    @Environment(AppEnvironment.self) private var app
    @State private var voting = false

    private var isAuthor: Bool { item.isOwn }
    private var results: StoryStickerResults { sticker.results }
    private var hasVoted: Bool { sticker.viewerOptionId != nil }
    private var showResults: Bool { isAuthor || sticker.showsResults }
    /// The server reveals the answer after the viewer votes; the author knows it already.
    private var correctIndex: Int? { results.correctIndex ?? (isAuthor ? sticker.correctOptionIndex : nil) }

    var body: some View {
        VStack(spacing: 0) {
            Text(sticker.question.isEmpty ? "Quiz" : sticker.question)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [Color(hex: "#0A84FF"), Color(hex: "#7656D6")], startPoint: .leading, endPoint: .trailing))
            VStack(spacing: 6) {
                ForEach(Array(sticker.options.enumerated()), id: \.element.id) { index, option in
                    Button { vote(index) } label: {
                        StoryStickerResultRow(
                            title: option.text,
                            percentage: results.percentage(for: index),
                            showsResults: showResults,
                            isMine: results.viewerChoice == index,
                            isCorrect: showResults && correctIndex == index,
                            isWrong: showResults && hasVoted && results.viewerChoice == index && correctIndex != index
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(voting || isAuthor)
                }
                if showResults, let total = sticker.totalVotes {
                    HStack {
                        Text(total == 1 ? "1 vote" : "\(total) votes")
                        Spacer(minLength: 0)
                        if hasVoted, let correct = correctIndex {
                            Text(results.viewerChoice == correct ? "Correct!" : "The answer was \(sticker.options.indices.contains(correct) ? sticker.options[correct].text : "")")
                                .fontWeight(.semibold)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                }
            }
            .padding(10)
        }
        .frame(width: 240)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .accessibilityIdentifier("story.sticker.quiz")
    }

    private func vote(_ index: Int) {
        guard !voting, !isAuthor, sticker.options.indices.contains(index) else { return }
        voting = true
        HapticEngine.shared.play(.selection)
        Task {
            await app.stories.respondSticker(itemID: item.id, stickerID: sticker.id, optionId: sticker.options[index].id)
            voting = false
        }
    }
}

struct StoryQuestionStickerView: View {
    let item: StoryItem
    let sticker: StorySticker
    var onPause: () -> Void = {}
    var onResume: () -> Void = {}
    @Environment(AppEnvironment.self) private var app
    @FocusState private var answerFocused: Bool
    @State private var answer = ""
    @State private var sending = false
    @State private var showsResponses = false

    private var isAuthor: Bool { item.isOwn }
    private var answered: Bool { sticker.viewerAnswered }
    private var answerCount: Int { sticker.responseCount }

    var body: some View {
        VStack(spacing: 0) {
            Text(sticker.question.isEmpty ? "Ask me a question" : sticker.question)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(LinearGradient(colors: [Color(hex: "#7656D6"), Color(hex: "#FF2D55")], startPoint: .leading, endPoint: .trailing))
            if isAuthor {
                Button { showsResponses = true } label: {
                    Text(answerCountText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(Color(white: 0.94))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View answers")
            } else if answered {
                Label("Answer sent", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: "#30D158"))
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Color(white: 0.94))
            } else {
                HStack(spacing: 8) {
                    TextField("Type something…", text: $answer)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium))
                        .focused($answerFocused)
                        .submitLabel(.send)
                        .onSubmit { send() }
                        .disabled(sending)
                    if !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { send() } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title3)
                                .foregroundStyle(Color(hex: "#7656D6"))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Send answer")
                        .disabled(sending)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(white: 0.94))
            }
        }
        .frame(width: 230)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .onChange(of: answerFocused) { _, focused in
            if focused { onPause() } else { onResume() }
        }
        .sheet(isPresented: $showsResponses) {
            ModulaSheet(sizing: .form) {
                StoryStickerResponsesSheet(item: item, sticker: sticker)
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("story.sticker.question")
    }

    private var answerCountText: String {
        answerCount == 1 ? "1 answer — tap to view" : "\(answerCount) answers — tap to view"
    }

    private func send() {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        answerFocused = false
        HapticEngine.shared.play(.selection)
        Task {
            let ok = await app.stories.respondSticker(itemID: item.id, stickerID: sticker.id, text: text)
            sending = false
            if ok {
                answer = ""
                HapticEngine.shared.play(.success)
            }
        }
    }
}

struct StoryAddYoursStickerView: View {
    let item: StoryItem
    let sticker: StorySticker
    var onTap: () -> Void = {}
    @Environment(AppEnvironment.self) private var app
    @State private var chain: [StoryStickerResponse] = []
    @State private var loadingChain = false

    private var isAuthor: Bool { item.isOwn }

    var body: some View {
        VStack(spacing: 8) {
            Button(action: onTap) {
                VStack(spacing: 6) {
                    Label("ADD YOURS", systemImage: "camera.fill")
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(hex: "#7656D6"))
                    Text(sticker.question.isEmpty ? "Show me yours" : sticker.question)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .multilineTextAlignment(.center)
                    Text("Tap to join in")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(minWidth: 210)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("story.sticker.addyours")
            .accessibilityLabel("Add Yours: \(sticker.question.isEmpty ? "Show me yours" : sticker.question)")
            if !chain.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(chain) { entry in
                        HStack(spacing: 8) {
                            ModulaAvatar(initials: String(entry.displayName.prefix(1)), url: entry.avatarURL, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.displayName).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                                if let text = entry.text, !text.isEmpty {
                                    Text(text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                                }
                            }
                            Spacer(minLength: 4)
                            if isAuthor {
                                Button(role: .destructive) { delete(entry) } label: {
                                    Image(systemName: "trash").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Delete response")
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .frame(width: 230)
            }
        }
        .task(id: sticker.id) {
            guard !loadingChain else { return }
            loadingChain = true
            chain = await app.stories.listStickerChain(itemID: item.id, stickerID: sticker.id)
            loadingChain = false
        }
        .accessibilityIdentifier("story.sticker.addyours.chain")
    }

    private func delete(_ entry: StoryStickerResponse) {
        Task {
            if await app.stories.deleteStickerResponse(itemID: item.id, stickerID: sticker.id, responseID: entry.id) {
                chain.removeAll { $0.id == entry.id }
            }
        }
    }
}

/// Owner-only list of answers to a question sticker, newest first (max 100,
/// no paging), with per-response delete.
struct StoryStickerResponsesSheet: View {
    let item: StoryItem
    let sticker: StorySticker
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var responses: [StoryStickerResponse] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Answers").font(.headline)
            Text(sticker.question.isEmpty ? "Ask me a question" : sticker.question)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if loading {
                ProgressView("Loading answers…").font(.subheadline).foregroundStyle(.secondary)
            } else if responses.isEmpty {
                Text("No answers yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(responses) { response in
                        HStack(alignment: .top, spacing: 10) {
                            ModulaAvatar(initials: String(response.displayName.prefix(1)), url: response.avatarURL, size: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(response.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                if !response.handle.isEmpty {
                                    Text("@\(response.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                if let text = response.text, !text.isEmpty {
                                    Text(text).font(.subheadline).padding(.top, 2)
                                }
                            }
                            Spacer(minLength: 8)
                            Button(role: .destructive) { delete(response) } label: {
                                Image(systemName: "trash").font(.system(size: 14, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete answer")
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Button("Done") { dismiss() }
                .font(.headline).frame(maxWidth: .infinity).frame(height: 48)
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
        }
        .padding(20)
        .task {
            responses = await app.stories.listStickerResponses(itemID: item.id, stickerID: sticker.id)
            loading = false
        }
        .accessibilityIdentifier("story.sticker.responses")
    }

    private func delete(_ response: StoryStickerResponse) {
        Task {
            if await app.stories.deleteStickerResponse(itemID: item.id, stickerID: sticker.id, responseID: response.id) {
                responses.removeAll { $0.id == response.id }
            } else {
                error = app.stories.actionError ?? "Couldn’t delete that answer."
            }
        }
    }
}

/// Item-level music chip (the viewer shows the track from `item.music`).
/// Plays only when the client itself has audio for that track id; otherwise
/// shows the track without playback (the server never supplies audio).
struct StoryMusicChipView: View {
    let music: StoryMusic
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    private var track: StoryMusicTrack { .catalog(title: music.title, artist: music.artist) }

    var body: some View {
        Group {
            if track.audioURL != nil {
                Button { togglePlayback() } label: { chipContent }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("story.music.chip")
                    .accessibilityLabel("\(isPlaying ? "Pause" : "Play") \(music.title) by \(music.artist)")
            } else {
                // The viewer rebuilds the track via `.catalog(title:artist:)`,
                // whose audioURL is always nil, so there is nothing to play:
                // render the chip as a non-interactive label with the same
                // visuals — no Button, no disabled state, no play/pause
                // affordance (same pattern as PR #478's ImmersivePostCard
                // audio chip).
                chipContent
                    .accessibilityIdentifier("story.music.chip")
                    .accessibilityLabel("\(music.title) by \(music.artist)")
            }
        }
        .onAppear {
            // Auto-play when the client has audio; house catalogue tracks
            // have no audio URL and stay a silent chip.
            guard let url = track.audioURL, player == nil else { return }
            let next = AVPlayer(url: url)
            player = next
            next.play()
            isPlaying = true
        }
        .onDisappear {
            player?.pause()
            player = nil
            isPlaying = false
        }
    }

    private var chipContent: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: "#7656D6"), Color(hex: "#FF2D55")], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "music.note").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(music.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text(music.artist).font(.system(size: 12, weight: .medium)).opacity(0.75).lineLimit(1)
            }
            if track.audioURL != nil {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
            } else {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach([10.0, 16, 8, 14], id: \.self) { h in
                        Capsule().frame(width: 3, height: h)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }
}

// MARK: - Edit story (within 15 minutes of posting)

/// Edit your own story's caption and music. The server enforces the
/// 15-minute window; the client only offers this while `canEditStory` holds.
/// Stickers are NOT edited via PATCH — they are added/removed through the
/// sticker endpoints below. After a save the viewer shows an "Edited" label.
struct StoryEditSheet: View {
    let item: StoryItem
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var caption: String
    @State private var music: StoryMusic?
    @State private var musicSelection: String
    @State private var stickers: [StorySticker]
    @State private var saving = false
    @State private var error: String?
    @State private var removingStickerIDs: Set<String> = []
    // Add-a-sticker form.
    @State private var newKind: StoryStickerKind = .poll
    @State private var newQuestion = ""
    @State private var newOptionA = ""
    @State private var newOptionB = ""
    @State private var newCorrect = 0
    @State private var newDurationHours = 24
    @State private var addingSticker = false

    init(item: StoryItem) {
        self.item = item
        _caption = State(initialValue: item.text ?? "")
        _music = State(initialValue: item.music)
        _musicSelection = State(initialValue: item.music.map { StoryMusicTrack.catalogID(title: $0.title, artist: $0.artist) } ?? "none")
        _stickers = State(initialValue: item.stickers)
    }

    private var remaining: TimeInterval {
        max(0, TimeInterval(app.stories.capabilities.editWindowSeconds) - Date().timeIntervalSince(item.createdAt))
    }

    private var remainingText: String {
        let minutes = Int(ceil(remaining / 60))
        return minutes <= 1 ? "1 minute left to edit" : "\(minutes) minutes left to edit"
    }

    private var durationOptions: [(hours: Int, title: String)] {
        [(1, "1h"), (6, "6h"), (24, "24h"), (72, "3 days"), (168, "7 days")]
    }

    private var canAddSticker: Bool {
        guard stickers.count < app.stories.capabilities.stickerMaxPerItem else { return false }
        guard !stickers.contains(where: { $0.kind == newKind }) else { return false }
        switch newKind {
        case .poll, .quiz:
            return !newOptionA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !newOptionB.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .question, .addYours:
            return !newQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit story").font(.headline)
            Text("You can edit a story for 15 minutes after posting. Edited stories show an Edited label. \(remainingText).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Caption").font(.subheadline.weight(.semibold))
                TextField("Caption", text: $caption, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .modulaGlass(in: Capsule(), interactive: true)
            }
            if app.stories.capabilities.music {
            VStack(alignment: .leading, spacing: 6) {
                Text("Music").font(.subheadline.weight(.semibold))
                Picker("Music", selection: $musicSelection) {
                    Text("No music").tag("none")
                    ForEach(StoryMusicCatalog.tracks, id: \.title) { track in
                        Text("\(track.title) — \(track.artist)").tag(StoryMusicTrack.catalogID(title: track.title, artist: track.artist))
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: musicSelection) { _, id in
                    if id == "none" {
                        music = nil
                    } else if let track = StoryMusicCatalog.tracks.first(where: { StoryMusicTrack.catalogID(title: $0.title, artist: $0.artist) == id }) {
                        music = .houseTrack(title: track.title, artist: track.artist)
                    }
                }
            }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Stickers").font(.subheadline.weight(.semibold))
                if stickers.isEmpty {
                    Text("This story has no stickers yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(stickers) { sticker in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stickerKindTitle(sticker.kind)).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(sticker.question.isEmpty ? "No prompt" : sticker.question)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if removingStickerIDs.contains(sticker.id) {
                                ProgressView().controlSize(.small)
                            } else if app.stories.capabilities.stickers {
                                Button("Remove", role: .destructive) { remove(sticker) }
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if app.stories.capabilities.stickers {
            VStack(alignment: .leading, spacing: 8) {
                Text("Add a sticker").font(.subheadline.weight(.semibold))
                ModulaSegmentedControl(
                    segments: [.init(id: StoryStickerKind.poll, title: "Poll"),
                               .init(id: StoryStickerKind.quiz, title: "Quiz"),
                               .init(id: StoryStickerKind.question, title: "Question"),
                               .init(id: StoryStickerKind.addYours, title: "Add Yours")],
                    selection: $newKind,
                    accessibilityLabel: "Sticker kind"
                )
                switch newKind {
                case .poll:
                    editField("Ask a question…", text: $newQuestion)
                    editField("Option 1", text: $newOptionA)
                    editField("Option 2", text: $newOptionB)
                    durationPicker
                case .quiz:
                    editField("Quiz question", text: $newQuestion)
                    editField("Answer A (correct)", text: $newOptionA)
                    editField("Answer B", text: $newOptionB)
                    Text("Correct answer").font(.subheadline.weight(.semibold))
                    ModulaSegmentedControl(
                        segments: [.init(id: 0, title: "A"), .init(id: 1, title: "B")],
                        selection: $newCorrect,
                        accessibilityLabel: "Correct answer"
                    )
                    durationPicker
                case .question:
                    editField("Ask me a question", text: $newQuestion)
                case .addYours:
                    editField("Prompt", text: $newQuestion)
                }
                Button {
                    addSticker()
                } label: {
                    Text(addingSticker ? "Adding…" : "Add sticker").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 44)
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .disabled(addingSticker || !canAddSticker)
                if stickers.contains(where: { $0.kind == newKind }) {
                    Text("This story already has a \(stickerKindTitle(newKind)) sticker — remove it first to add another.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Button {
                save()
            } label: {
                Text(saving ? "Saving…" : "Save changes").font(.headline).frame(maxWidth: .infinity).frame(height: 48)
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            .disabled(saving)
        }
        .padding(20)
        .accessibilityIdentifier("story.edit.sheet")
    }

    private var durationPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Closes in").font(.subheadline.weight(.semibold))
            ModulaSegmentedControl(
                segments: durationOptions.map { .init(id: $0.hours, title: $0.title) },
                selection: $newDurationHours,
                accessibilityLabel: "Closes in"
            )
        }
    }

    private func stickerKindTitle(_ kind: StoryStickerKind) -> String {
        switch kind {
        case .poll: "Poll"
        case .quiz: "Quiz"
        case .question: "Question"
        case .addYours: "Add Yours"
        }
    }

    private func editField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .modulaGlass(in: Capsule(), interactive: true)
    }

    private func newSticker() -> StorySticker {
        let position = CGPoint(x: 0.5, y: 0.42)
        let closesAt = Date().addingTimeInterval(TimeInterval(newDurationHours * 3600))
        switch newKind {
        case .poll:
            return StorySticker(id: UUID().uuidString, kind: .poll, position: position, question: newQuestion,
                                options: [
                                    StoryStickerOption(id: "local-0", position: 0, text: newOptionA, voteCount: nil),
                                    StoryStickerOption(id: "local-1", position: 1, text: newOptionB, voteCount: nil),
                                ], closesAt: closesAt)
        case .quiz:
            return StorySticker(id: UUID().uuidString, kind: .quiz, position: position, question: newQuestion,
                                options: [
                                    StoryStickerOption(id: "local-0", position: 0, text: newOptionA, voteCount: nil),
                                    StoryStickerOption(id: "local-1", position: 1, text: newOptionB, voteCount: nil),
                                ], correctOptionIndex: newCorrect, closesAt: closesAt)
        case .question:
            return StorySticker(id: UUID().uuidString, kind: .question, position: position, question: newQuestion)
        case .addYours:
            return StorySticker(id: UUID().uuidString, kind: .addYours, position: position, question: newQuestion)
        }
    }

    private func addSticker() {
        guard !addingSticker, canAddSticker else { return }
        addingSticker = true
        error = nil
        let input = newSticker()
        Task {
            if let created = await app.stories.addSticker(itemID: item.id, sticker: input) {
                stickers.append(created)
                newQuestion = ""
                newOptionA = ""
                newOptionB = ""
                newCorrect = 0
                HapticEngine.shared.play(.success)
            } else {
                error = app.stories.actionError ?? "Couldn’t add that sticker."
            }
            addingSticker = false
        }
    }

    private func remove(_ sticker: StorySticker) {
        guard !removingStickerIDs.contains(sticker.id) else { return }
        removingStickerIDs.insert(sticker.id)
        error = nil
        Task {
            if await app.stories.removeSticker(itemID: item.id, stickerID: sticker.id) {
                stickers.removeAll { $0.id == sticker.id }
                HapticEngine.shared.play(.success)
            } else {
                error = app.stories.actionError ?? "Couldn’t remove that sticker."
            }
            removingStickerIDs.remove(sticker.id)
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        error = nil
        Task {
            // With music off the picker is hidden and the track is left
            // untouched on the server, not resent or cleared by a caption edit.
            let sendsMusic = app.stories.capabilities.music
            let ok = await app.stories.editStory(itemID: item.id, caption: caption,
                                                 music: sendsMusic ? music : nil,
                                                 clearMusic: sendsMusic && music == nil && item.music != nil)
            saving = false
            if ok {
                HapticEngine.shared.play(.success)
                app.navigation.flash("Story updated", symbol: "checkmark")
                dismiss()
            } else {
                error = app.stories.actionError ?? "Couldn’t save your changes."
            }
        }
    }
}

// MARK: - Close Friends list

/// Who sees Close Friends stories. The list itself lives on the server
/// (GET/POST/DELETE /v1/me/close-friends); this sheet searches people and edits it.
/// Saving diffs the edited list against the last fetched server list and issues
/// one POST per add and one DELETE per removal.
struct CloseFriendsSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var members: [ConversationParticipant] = []
    @State private var serverMembers: [ConversationParticipant] = []
    @State private var memberErrors: [String: String] = [:]
    @State private var query = ""
    @State private var suggestions: [ConversationParticipant] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var saving = false
    @State private var searchTask: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Close Friends").font(.headline)
            Text("Only these people see stories you share to Close Friends.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("Search people…", text: $query)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .frame(height: 46)
                .modulaGlass(in: Capsule(), interactive: true)
                .onChange(of: query) { _, value in updateSearch(value) }
                .disabled(loading || loadFailed)
            if !suggestions.isEmpty {
                VStack(spacing: 4) {
                    ForEach(suggestions) { person in
                        Button { add(person) } label: {
                            memberRow(person, action: "Add")
                        }
                        .buttonStyle(.plain)
                        .disabled(members.contains(where: { $0.id == person.id }))
                        .opacity(members.contains(where: { $0.id == person.id }) ? 0.45 : 1)
                    }
                }
            }
            if loading {
                ProgressView("Loading Close Friends…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if loadFailed {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Couldn’t load Close Friends. Your list hasn’t been changed.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                        .font(.subheadline.weight(.semibold))
                }
            } else if members.isEmpty {
                Text("No Close Friends yet — search above to add people.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(members) { person in
                        VStack(alignment: .leading, spacing: 2) {
                            memberRow(person, action: "Remove", actionRole: .destructive) {
                                members.removeAll { $0.id == person.id }
                            }
                            if let memberError = memberErrors[person.id] {
                                Text(memberError)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Button {
                save()
            } label: {
                Text(saving ? "Saving…" : "Save").font(.headline).frame(maxWidth: .infinity).frame(height: 48)
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            .disabled(saving || loading || loadFailed)
        }
        .padding(20)
        .task { await load() }
        .onDisappear { searchTask?.cancel() }
        .accessibilityIdentifier("story.closefriends.sheet")
    }

    private func load() async {
        loading = true
        loadFailed = false
        if let fetched = await app.stories.closeFriends() {
            members = fetched
            serverMembers = fetched
        } else {
            loadFailed = true
        }
        loading = false
    }

    private func memberRow(_ person: ConversationParticipant, action: String, actionRole: ButtonRole? = nil, onAction: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                if !person.handle.isEmpty {
                    Text("@\(person.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let onAction {
                Button(action, role: actionRole, action: onAction)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(actionRole == .destructive ? Color.red : Color.accentColor)
            } else {
                Text(action).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func add(_ person: ConversationParticipant) {
        guard !members.contains(where: { $0.id == person.id }) else { return }
        members.append(person)
        memberErrors.removeValue(forKey: person.id)
        query = ""
        suggestions = []
        HapticEngine.shared.play(.selection)
    }

    private func updateSearch(_ value: String) {
        searchTask?.cancel()
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { suggestions = []; return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = await app.stories.searchProfiles(query: value)
            guard !Task.isCancelled else { return }
            suggestions = found
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        error = nil
        memberErrors = [:]
        let added = members.filter { member in !serverMembers.contains(where: { $0.id == member.id }) }
        let removed = serverMembers.filter { member in !members.contains(where: { $0.id == member.id }) }
        Task {
            let errors = await app.stories.saveCloseFriends(added: added, removed: removed)
            saving = false
            memberErrors = errors
            if errors.isEmpty {
                // Re-fetch so the local list is server truth (spec 1l), not
                // just the edited list. Best-effort: the sheet reloads from
                // the server on next open either way.
                if let fetched = await app.stories.closeFriends() {
                    members = fetched
                    serverMembers = fetched
                }
                HapticEngine.shared.play(.success)
                app.navigation.flash("Close Friends updated", symbol: "checkmark")
                dismiss()
            } else {
                error = "Some changes couldn’t be saved — see the notes next to each person."
            }
        }
    }
}
