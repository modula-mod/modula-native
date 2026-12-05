import AVFoundation
import Foundation
import SwiftUI

// MARK: - P8 Stories+ : interactive stickers, close friends, story editing, music
//
// FEATURES.md §12 P8 ("Stories+" module). The editor already creates poll, quiz,
// question, Add Yours and music layers — until now they were baked into the image
// with a "coming soon" notice. This file makes them live:
//
//   * Stickers travel as data (`stickers` on POST /v1/stories) and render as
//     tappable overlays in the viewer, with server-counted live results.
//   * Close Friends is a real audience (green ring, viewer badge, list management).
//   * Your own story can be edited within 15 minutes of posting ("Edited" label).
//   * Music stickers carry track metadata and play when the server supplies audio.
//
// Server contract (sibling server agent, migration 146 — assumed, see PR body):
//   * GET /v1/stories/capabilities (v2+) gains stickers / closeFriends / edit /
//     music flags: {stickers:{enabled}, closeFriends:{enabled},
//     edit:{enabled, windowSeconds:900}, music:{enabled}}. `privacy: true` is
//     also accepted as the Close Friends flag.
//   * Story item payloads gain `audience` ("public"|"followers"|"close_friends"),
//     `stickers: [...]` and `editedAt` (ISO date, present after an edit).
//   * Sticker object: {id, kind, x, y, question?, options?, correctIndex?,
//     prompt?, trackId?, title?, artist?, audioUrl?, results?}; kind is one of
//     poll | quiz | question | add_yours | music; x/y are 0-1 canvas fractions.
//   * Results object: {counts:[Int], total:Int, viewerChoice?:Int,
//     correctIndex?:Int, answerCount?:Int, viewerAnswered?:Bool}. The quiz
//     correct answer is revealed only after the viewer votes (or to the author).
//   * POST /v1/stories accepts `stickers: [...]`.
//   * PATCH /v1/stories/items/:itemId accepts {caption?, stickers?}; the server
//     enforces the 15-minute window, the client hides the affordance after it.
//   * POST /v1/stories/items/:itemId/stickers/:stickerId/vote {optionIndex}
//     returns the results object; GET .../results returns it as well.
//   * POST /v1/stories/items/:itemId/stickers/:stickerId/answers {text}.
//   * GET /v1/me/close-friends returns {items:[{profileId, handle, displayName,
//     avatarUrl}]}; PUT /v1/me/close-friends accepts {memberIds:[String]}.
//
// Everything is capability-gated: while the server does not advertise a flag,
// the client keeps the previous behaviour (stickers bake into the image,
// Close Friends falls back to followers, no edit affordance, music is visual
// only), so this ships safely before or after the server side lands.

// MARK: - Audience

enum StoryAudience: String, Hashable, Sendable, CaseIterable {
    case everyone = "public"
    case followers = "followers"
    case closeFriends = "close_friends"

    init(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "close_friends", "closefriends", "close-friends": self = .closeFriends
        case "followers": self = .followers
        default: self = .everyone
        }
    }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "Followers"
        case .closeFriends: "Close Friends"
        }
    }

    var symbol: String {
        switch self {
        case .everyone: "globe"
        case .followers: "person.2"
        case .closeFriends: "star.circle.fill"
        }
    }
}

// MARK: - Music track

struct StoryMusicTrack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    /// Stream URL when the server supplies one (licensed catalogue). The in-app
    /// catalogue is Modula's own house tracks and has no audio — those stickers
    /// show the track without playback instead of faking it.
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
    case music

    init?(parsing raw: String?) {
        switch (raw ?? "").lowercased() {
        case "poll": self = .poll
        case "quiz": self = .quiz
        case "question": self = .question
        case "add_yours", "addyours", "add-yours": self = .addYours
        case "music": self = .music
        default: return nil
        }
    }

    var wireValue: String {
        switch self {
        case .poll: "poll"
        case .quiz: "quiz"
        case .question: "question"
        case .addYours: "add_yours"
        case .music: "music"
        }
    }
}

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
    var x: CGFloat
    var y: CGFloat
    /// Poll/quiz question, question-sticker prompt, Add Yours prompt.
    var question: String
    /// Poll (2) / quiz (2-4) options.
    var options: [String]
    /// Quiz only: index of the correct option (revealed to viewers only after they answer).
    var correctIndex: Int?
    /// Music only.
    var music: StoryMusicTrack?
    /// Live results (server truth; nil until fetched).
    var results: StoryStickerResults?

    var isVoteSticker: Bool { kind == .poll || kind == .quiz }
}

// MARK: - Sticker codec

enum StoryStickerCodec {
    static func decode(_ value: JSONValue) -> StorySticker? {
        guard let id = value["id"]?.string ?? value["stickerId"]?.string,
              let kind = StoryStickerKind(parsing: value["kind"]?.string ?? value["type"]?.string) else { return nil }
        let x = value["x"]?.number.map { CGFloat($0) } ?? 0.5
        let y = value["y"]?.number.map { CGFloat($0) } ?? 0.42
        let question = value["question"]?.string ?? value["prompt"]?.string ?? ""
        let options = value["options"]?.array?.compactMap(\.string) ?? []
        let correctIndex = value["correctIndex"]?.int
        var music: StoryMusicTrack?
        if kind == .music {
            let title = value["title"]?.string ?? ""
            let artist = value["artist"]?.string ?? ""
            let trackId = value["trackId"]?.string ?? StoryMusicTrack.catalogID(title: title, artist: artist)
            let audioURL = (value["audioUrl"]?.string ?? value["audioURL"]?.string).flatMap(URL.init(string:))
            music = StoryMusicTrack(id: trackId, title: title, artist: artist, audioURL: audioURL)
        }
        return StorySticker(
            id: id, kind: kind, x: x, y: y, question: question, options: options,
            correctIndex: correctIndex, music: music, results: results(from: value["results"])
        )
    }

    static func decodeMany(_ value: JSONValue?) -> [StorySticker] {
        (value?.array ?? []).compactMap(decode)
    }

    /// Tolerates both a bare results object and one nested under `results`.
    static func results(from value: JSONValue?) -> StoryStickerResults? {
        guard let value, value["counts"]?.array != nil || value["total"]?.int != nil else { return nil }
        return StoryStickerResults(
            counts: value["counts"]?.array?.compactMap(\.int) ?? [],
            total: value["total"]?.int ?? 0,
            viewerChoice: value["viewerChoice"]?.int,
            correctIndex: value["correctIndex"]?.int,
            answerCount: value["answerCount"]?.int,
            viewerAnswered: value["viewerAnswered"]?.bool ?? false
        )
    }

    static func encode(_ sticker: StorySticker) -> JSONValue {
        var body: [String: JSONValue] = [
            "id": .string(sticker.id),
            "kind": .string(sticker.kind.wireValue),
            "x": .number(Double(sticker.x)),
            "y": .number(Double(sticker.y)),
        ]
        switch sticker.kind {
        case .poll, .quiz:
            body["question"] = .string(sticker.question)
            body["options"] = .array(sticker.options.map(JSONValue.string))
            if let correct = sticker.correctIndex { body["correctIndex"] = .number(Double(correct)) }
        case .question, .addYours:
            body["prompt"] = .string(sticker.question)
        case .music:
            if let music = sticker.music {
                body["trackId"] = .string(music.id)
                body["title"] = .string(music.title)
                body["artist"] = .string(music.artist)
            }
        }
        return .object(body)
    }

    static func encodeMany(_ stickers: [StorySticker]) -> JSONValue {
        .array(stickers.map(encode))
    }

    /// Editor layers → wire stickers. Only the P8 live kinds travel as data;
    /// location/mention/link/countdown/slider/reply stay baked into the image.
    static func fromLayers(_ layers: [StoryLayer]) -> [StorySticker] {
        layers.compactMap { layer in
            guard layer.content.isLiveSticker else { return nil }
            switch layer.content {
            case .poll(let question, let a, let b):
                return StorySticker(id: layer.id, kind: .poll, x: layer.x, y: layer.y, question: question, options: [a, b], correctIndex: nil, music: nil, results: nil)
            case .quiz(let question, let options):
                // The editor labels option A as the correct answer.
                return StorySticker(id: layer.id, kind: .quiz, x: layer.x, y: layer.y, question: question, options: options, correctIndex: 0, music: nil, results: nil)
            case .question(let prompt):
                return StorySticker(id: layer.id, kind: .question, x: layer.x, y: layer.y, question: prompt, options: [], correctIndex: nil, music: nil, results: nil)
            case .addYours(let prompt):
                return StorySticker(id: layer.id, kind: .addYours, x: layer.x, y: layer.y, question: prompt, options: [], correctIndex: nil, music: nil, results: nil)
            case .music(let title, let artist):
                return StorySticker(id: layer.id, kind: .music, x: layer.x, y: layer.y, question: "", options: [], correctIndex: nil, music: .catalog(title: title, artist: artist), results: nil)
            default:
                return nil
            }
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
                        .position(x: sticker.x * proxy.size.width, y: sticker.y * proxy.size.height)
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
            StoryAddYoursStickerView(sticker: sticker, onTap: { onAddYours(sticker) })
        case .music:
            StoryMusicStickerView(sticker: sticker)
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
    private var results: StoryStickerResults? { sticker.results }
    private var hasVoted: Bool { results?.viewerChoice != nil }
    private var showResults: Bool { isAuthor || hasVoted }

    var body: some View {
        VStack(spacing: 10) {
            Text(sticker.question.isEmpty ? "Poll" : sticker.question)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
            VStack(spacing: 6) {
                ForEach(Array(sticker.options.enumerated()), id: \.offset) { index, option in
                    Button { vote(index) } label: {
                        StoryStickerResultRow(
                            title: option,
                            percentage: results?.percentage(for: index) ?? 0,
                            showsResults: showResults,
                            isMine: results?.viewerChoice == index,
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
            if showResults, let total = results?.total {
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
        guard !voting, !isAuthor else { return }
        voting = true
        HapticEngine.shared.play(.selection)
        Task {
            await app.stories.voteSticker(itemID: item.id, stickerID: sticker.id, optionIndex: index)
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
    private var results: StoryStickerResults? { sticker.results }
    private var hasVoted: Bool { results?.viewerChoice != nil }
    private var showResults: Bool { isAuthor || hasVoted }
    /// The server reveals the answer after the viewer votes; the author knows it already.
    private var correctIndex: Int? { results?.correctIndex ?? (isAuthor ? sticker.correctIndex : nil) }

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
                ForEach(Array(sticker.options.enumerated()), id: \.offset) { index, option in
                    Button { vote(index) } label: {
                        StoryStickerResultRow(
                            title: option,
                            percentage: results?.percentage(for: index) ?? 0,
                            showsResults: showResults,
                            isMine: results?.viewerChoice == index,
                            isCorrect: showResults && correctIndex == index,
                            isWrong: showResults && hasVoted && results?.viewerChoice == index && correctIndex != index
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(voting || isAuthor)
                }
                if showResults, let total = results?.total {
                    HStack {
                        Text(total == 1 ? "1 vote" : "\(total) votes")
                        Spacer(minLength: 0)
                        if hasVoted, let correct = correctIndex {
                            Text(results?.viewerChoice == correct ? "Correct!" : "The answer was \(sticker.options.indices.contains(correct) ? sticker.options[correct] : "")")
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
        guard !voting, !isAuthor else { return }
        voting = true
        HapticEngine.shared.play(.selection)
        Task {
            await app.stories.voteSticker(itemID: item.id, stickerID: sticker.id, optionIndex: index)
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

    private var isAuthor: Bool { item.isOwn }
    private var answered: Bool { sticker.results?.viewerAnswered == true }
    private var answerCount: Int? { sticker.results?.answerCount }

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
                Text(answerCountText)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Color(white: 0.94))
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
        .accessibilityIdentifier("story.sticker.question")
    }

    private var answerCountText: String {
        guard let count = answerCount else { return "Answers appear here" }
        return count == 1 ? "1 answer" : "\(count) answers"
    }

    private func send() {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        answerFocused = false
        HapticEngine.shared.play(.selection)
        Task {
            let ok = await app.stories.answerSticker(itemID: item.id, stickerID: sticker.id, text: text)
            sending = false
            if ok {
                answer = ""
                HapticEngine.shared.play(.success)
            }
        }
    }
}

struct StoryAddYoursStickerView: View {
    let sticker: StorySticker
    var onTap: () -> Void = {}

    var body: some View {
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
    }
}

struct StoryMusicStickerView: View {
    let sticker: StorySticker
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    private var track: StoryMusicTrack? { sticker.music }

    var body: some View {
        Group {
            if let track {
                Button { togglePlayback() } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LinearGradient(colors: [Color(hex: "#7656D6"), Color(hex: "#FF2D55")], startPoint: .topLeading, endPoint: .bottomTrailing))
                            Image(systemName: "music.note").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                        }
                        .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                            Text(track.artist).font(.system(size: 12, weight: .medium)).opacity(0.75).lineLimit(1)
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
                .buttonStyle(.plain)
                .disabled(track.audioURL == nil)
                .accessibilityIdentifier("story.sticker.music")
                .accessibilityLabel(track.audioURL == nil ? "\(track.title) by \(track.artist)" : "\(isPlaying ? "Pause" : "Play") \(track.title) by \(track.artist)")
            }
        }
        .onAppear {
            // Auto-play when the server supplies audio; house catalogue tracks
            // have no audio URL and stay a silent chip.
            guard let url = track?.audioURL, player == nil else { return }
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

/// Edit your own story's caption and stickers. The server enforces the
/// 15-minute window; the client only offers this while `canEditStory` holds.
/// After a save the viewer shows an "Edited" label.
struct StoryEditSheet: View {
    let item: StoryItem
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var caption: String
    @State private var stickers: [StorySticker]
    @State private var saving = false
    @State private var error: String?

    init(item: StoryItem) {
        self.item = item
        _caption = State(initialValue: item.text ?? "")
        _stickers = State(initialValue: item.stickers)
    }

    private var remaining: TimeInterval {
        max(0, TimeInterval(app.stories.capabilities.editWindowSeconds) - Date().timeIntervalSince(item.createdAt))
    }

    private var remainingText: String {
        let minutes = Int(ceil(remaining / 60))
        return minutes <= 1 ? "1 minute left to edit" : "\(minutes) minutes left to edit"
    }

    private var canSave: Bool {
        stickers.allSatisfy { sticker in
            switch sticker.kind {
            case .poll, .quiz:
                return !sticker.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && sticker.options.count >= 2
                    && sticker.options.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            case .question, .addYours:
                return !sticker.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .music:
                return sticker.music != nil
            }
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
            ForEach($stickers) { $sticker in
                stickerEditor(for: $sticker)
            }
            if stickers.isEmpty {
                Text("This story has no stickers to edit.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
            .disabled(saving || !canSave)
        }
        .padding(20)
        .accessibilityIdentifier("story.edit.sheet")
    }

    @ViewBuilder
    private func stickerEditor(for sticker: Binding<StorySticker>) -> some View {
        switch sticker.wrappedValue.kind {
        case .poll:
            editGroup(title: "Poll") {
                editField("Ask a question…", text: sticker.question)
                editField("Option 1", text: optionBinding(sticker, 0))
                editField("Option 2", text: optionBinding(sticker, 1))
                Text("Changing a poll clears its votes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .quiz:
            editGroup(title: "Quiz") {
                editField("Quiz question", text: sticker.question)
                editField("Answer A", text: optionBinding(sticker, 0))
                editField("Answer B", text: optionBinding(sticker, 1))
                Picker("Correct answer", selection: correctBinding(sticker)) {
                    Text("A").tag(0)
                    Text("B").tag(1)
                }
                .pickerStyle(.segmented)
            }
        case .question:
            editGroup(title: "Question") {
                editField("Ask me a question", text: sticker.question)
            }
        case .addYours:
            editGroup(title: "Add Yours") {
                editField("Prompt", text: sticker.question)
            }
        case .music:
            editGroup(title: "Music") {
                Picker("Track", selection: musicBinding(sticker)) {
                    ForEach(StoryMusicCatalog.tracks, id: \.title) { track in
                        Text("\(track.title) — \(track.artist)").tag(StoryMusicTrack.catalogID(title: track.title, artist: track.artist))
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private func editGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            content()
        }
    }

    private func editField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .modulaGlass(in: Capsule(), interactive: true)
    }

    private func optionBinding(_ sticker: Binding<StorySticker>, _ index: Int) -> Binding<String> {
        Binding(
            get: { sticker.wrappedValue.options.indices.contains(index) ? sticker.wrappedValue.options[index] : "" },
            set: { new in
                var options = sticker.wrappedValue.options
                while options.count <= index { options.append("") }
                options[index] = new
                sticker.wrappedValue.options = options
            }
        )
    }

    private func correctBinding(_ sticker: Binding<StorySticker>) -> Binding<Int> {
        Binding(
            get: { sticker.wrappedValue.correctIndex ?? 0 },
            set: { sticker.wrappedValue.correctIndex = $0 }
        )
    }

    private func musicBinding(_ sticker: Binding<StorySticker>) -> Binding<String> {
        Binding(
            get: { sticker.wrappedValue.music?.id ?? "" },
            set: { id in
                if let track = StoryMusicCatalog.tracks.first(where: { StoryMusicTrack.catalogID(title: $0.title, artist: $0.artist) == id }) {
                    sticker.wrappedValue.music = .catalog(title: track.title, artist: track.artist)
                }
            }
        )
    }

    private func save() {
        guard !saving else { return }
        saving = true
        error = nil
        Task {
            let ok = await app.stories.editStory(itemID: item.id, caption: caption, stickers: stickers)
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
/// (GET/PUT /v1/me/close-friends); this sheet searches people and edits it.
struct CloseFriendsSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var members: [ConversationParticipant] = []
    @State private var query = ""
    @State private var suggestions: [ConversationParticipant] = []
    @State private var loading = true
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
            } else if members.isEmpty {
                Text("No Close Friends yet — search above to add people.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(members) { person in
                        memberRow(person, action: "Remove", actionRole: .destructive) {
                            members.removeAll { $0.id == person.id }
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
            .disabled(saving || loading)
        }
        .padding(20)
        .task {
            members = await app.stories.closeFriends()
            loading = false
        }
        .onDisappear { searchTask?.cancel() }
        .accessibilityIdentifier("story.closefriends.sheet")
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
        Task {
            let ok = await app.stories.saveCloseFriends(memberIDs: members.map(\.id))
            saving = false
            if ok {
                HapticEngine.shared.play(.success)
                app.navigation.flash("Close Friends updated", symbol: "checkmark")
                dismiss()
            } else {
                error = app.stories.actionError ?? "Couldn’t save your Close Friends list."
            }
        }
    }
}
