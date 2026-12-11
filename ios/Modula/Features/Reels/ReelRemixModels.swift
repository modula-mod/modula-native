import Foundation
import Observation

// MARK: - P7 Reels completion: Duet / Stitch / Remix / Series / Templates / Trial / retention
//
// The viewer, editor and templates in this file work against the FEATURES.md §12
// P7 contract. Where the server side is still landing (sibling P7 server PR,
// migration 141 — by-id ungate, remix/series/template routes), every server call
// degrades to on-device storage: drafts, series and retention are kept locally
// and the UI says so, instead of failing or inventing data.

// MARK: - Remix kinds

enum ReelRemixKind: String, Codable, CaseIterable, Sendable {
    case duet
    case stitch
    case remix

    var title: String {
        switch self {
        case .duet: "Duet"
        case .stitch: "Stitch"
        case .remix: "Remix"
        }
    }

    var symbol: String {
        switch self {
        case .duet: "rectangle.split.2x1"
        case .stitch: "scissors"
        case .remix: "arrow.triangle.2.circlepath"
        }
    }

    /// What the viewer sees, in the TikTok / Instagram sense.
    var explainer: String {
        switch self {
        case .duet: "Your clip plays side by side with the original."
        case .stitch: "Up to 5 seconds of the original plays first, then your clip."
        case .remix: "Reuse this reel as the starting point for your own version."
        }
    }

    /// Attribution line prepended to the published caption, so the original
    /// creator is always credited.
    func attributionLine(creatorHandle: String) -> String {
        let handle = creatorHandle.isEmpty ? "the creator" : "@\(creatorHandle)"
        return switch self {
        case .duet: "Duet with \(handle)"
        case .stitch: "Stitch with \(handle)"
        case .remix: "Remix of \(handle)’s reel"
        }
    }
}

// MARK: - Templates

struct ReelTemplate: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let detail: String
    let kind: ReelRemixKind
    let slotCount: Int
    let suggestedDurationSeconds: Int
    let captionPrompt: String
    let musicHint: String

    var durationLabel: String {
        if suggestedDurationSeconds < 60 { return "\(suggestedDurationSeconds) sec" }
        return "\(suggestedDurationSeconds / 60) min"
    }

    /// Built-in catalogue, used until the server publishes templates
    /// (GET /v1/reels/templates — see GreenfieldReelRepository).
    static let builtIn: [ReelTemplate] = [
        ReelTemplate(
            id: "side-by-side",
            title: "Side by side",
            detail: "You and the original, on screen together.",
            kind: .duet, slotCount: 2, suggestedDurationSeconds: 30,
            captionPrompt: "React to this in real time",
            musicHint: "Use the original audio"
        ),
        ReelTemplate(
            id: "reaction",
            title: "Reaction",
            detail: "Your face, their reel. Short and immediate.",
            kind: .duet, slotCount: 2, suggestedDurationSeconds: 15,
            captionPrompt: "My honest reaction",
            musicHint: "Use the original audio"
        ),
        ReelTemplate(
            id: "stitch-opener",
            title: "Stitch opener",
            detail: "The original plays first, then your take.",
            kind: .stitch, slotCount: 2, suggestedDurationSeconds: 30,
            captionPrompt: "Here is what I think",
            musicHint: "Your own audio"
        ),
        ReelTemplate(
            id: "before-after",
            title: "Before / After",
            detail: "Show the change, then the result.",
            kind: .remix, slotCount: 2, suggestedDurationSeconds: 20,
            captionPrompt: "Before and after",
            musicHint: "Pick a track that fits the reveal"
        ),
        ReelTemplate(
            id: "countdown",
            title: "Countdown",
            detail: "Three beats, then the payoff.",
            kind: .remix, slotCount: 3, suggestedDurationSeconds: 15,
            captionPrompt: "Wait for it",
            musicHint: "A track with a clear drop"
        ),
        ReelTemplate(
            id: "lyric-line",
            title: "Lyric line",
            detail: "One line, one moment, your version.",
            kind: .remix, slotCount: 1, suggestedDurationSeconds: 30,
            captionPrompt: "This line lives in my head",
            musicHint: "Use the original audio"
        ),
    ]

    static func decode(from value: JSONValue) -> ReelTemplate? {
        guard let id = value["id"]?.string, let title = value["title"]?.string else { return nil }
        // Server ReelTemplateDto (sibling PR 366, migration 141) carries
        // clipCount / clipDurationsMs plus the native aliases slotCount and
        // suggestedDurationSeconds. It has no kind, caption prompt or music
        // hint — those stay client-side defaults until the server sends them.
        let clipDurationsMs = value["clipDurationsMs"]?.array?.compactMap { $0.int } ?? []
        let derivedDurationSeconds = clipDurationsMs.isEmpty ? nil : max(1, clipDurationsMs.reduce(0, +) / 1000)
        return ReelTemplate(
            id: id,
            title: title,
            detail: value["detail"]?.string ?? value["description"]?.string ?? "",
            kind: ReelRemixKind(rawValue: value["kind"]?.string ?? "") ?? .remix,
            slotCount: value["slotCount"]?.int ?? value["clipCount"]?.int ?? 2,
            suggestedDurationSeconds: value["suggestedDurationSeconds"]?.int ?? derivedDurationSeconds ?? 30,
            captionPrompt: value["captionPrompt"]?.string ?? "",
            musicHint: value["musicHint"]?.string ?? ""
        )
    }
}

// MARK: - Remix drafts (on-device until the server can link them)

enum ReelRemixDraftStatus: String, Codable, Sendable {
    case draft
    case published
    case serverPending

    var label: String {
        switch self {
        case .draft: "Draft"
        case .published: "Published"
        case .serverPending: "Published — link pending"
        }
    }
}

struct ReelRemixDraft: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let sourceReelID: String
    let sourceCaption: String?
    let sourceCreatorName: String
    let sourceCreatorHandle: String
    var kind: ReelRemixKind
    var templateID: String?
    /// Snapshot of the picked template, so a draft saved with a
    /// server-catalogue template reopens with it (built-ins alone cannot
    /// resolve server ids).
    var templateSnapshot: ReelTemplate?
    var caption: String
    /// Trial Reels (Instagram model): show to non-followers first and report
    /// back before sharing widely. Stored on the draft; the server applies it
    /// once the P7 server routes land.
    var trial: Bool
    let createdAt: Date
    var status: ReelRemixDraftStatus
    var publishedPostID: String?
    /// True once POST /v1/reels/:id/remixes has linked this draft to its source.
    var serverLinked: Bool

    var template: ReelTemplate? {
        if let templateSnapshot { return templateSnapshot }
        guard let templateID else { return nil }
        return ReelTemplate.builtIn.first { $0.id == templateID }
    }

    /// Caption as published: attribution first, then the creator's own words.
    var attributionCaption: String {
        let line = kind.attributionLine(creatorHandle: sourceCreatorHandle)
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return line }
        return "\(line)\n\(trimmed)"
    }

    static func fresh(source: Reel, kind: ReelRemixKind, template: ReelTemplate?) -> ReelRemixDraft {
        ReelRemixDraft(
            id: UUID().uuidString,
            sourceReelID: source.id,
            sourceCaption: source.caption,
            sourceCreatorName: source.creator.displayName,
            sourceCreatorHandle: source.creator.handle,
            kind: kind,
            templateID: template?.id,
            templateSnapshot: template,
            caption: template?.captionPrompt ?? "",
            trial: false,
            createdAt: Date(),
            status: .draft,
            publishedPostID: nil,
            serverLinked: false
        )
    }
}

@MainActor @Observable
final class ReelRemixDraftStore {
    static let shared = ReelRemixDraftStore()
    private let key = "reels.remix.drafts.v1"
    private(set) var drafts: [ReelRemixDraft] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ReelRemixDraft].self, from: data) {
            drafts = decoded.sorted { $0.createdAt > $1.createdAt }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(drafts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Settings audit S01: remix drafts are account content, memory and defaults alike.
    func resetForAccountChange() {
        drafts = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    func upsert(_ draft: ReelRemixDraft) {
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) {
            drafts[index] = draft
        } else {
            drafts.insert(draft, at: 0)
        }
        drafts.sort { $0.createdAt > $1.createdAt }
        save()
    }

    func remove(_ draft: ReelRemixDraft) {
        drafts.removeAll { $0.id == draft.id }
        save()
    }

    func draft(id: String) -> ReelRemixDraft? { drafts.first { $0.id == id } }

    func drafts(forSourceReelID id: String) -> [ReelRemixDraft] {
        drafts.filter { $0.sourceReelID == id }
    }
}

// MARK: - Series (grouped episodic reels — YouTube Shorts Series model)

struct ReelSeries: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var title: String
    var detail: String
    var creatorID: String
    var reelIDs: [String]
    let createdAt: Date
    var updatedAt: Date

    var episodeCount: Int { reelIDs.count }

    func episodeNumber(of reelID: String) -> Int? {
        reelIDs.firstIndex(of: reelID).map { $0 + 1 }
    }

    var label: String {
        episodeCount == 1 ? "Series · 1 episode" : "Series · \(episodeCount) episodes"
    }

    static func decode(from value: JSONValue) -> ReelSeries? {
        guard let id = value["id"]?.string, let title = value["title"]?.string else { return nil }
        return ReelSeries(
            id: id,
            title: title,
            detail: value["detail"]?.string ?? value["description"]?.string ?? "",
            creatorID: value["ownerActorId"]?.string ?? value["creatorId"]?.string ?? value["creator"]?.string ?? "",
            reelIDs: value["reelIds"]?.array?.compactMap { $0.string }
                ?? value["items"]?.array?.compactMap { $0["id"]?.string }
                ?? value["reels"]?.array?.compactMap { $0["id"]?.string } ?? [],
            createdAt: MessagingPayloadDecoder.decodeDate(value["createdAt"]?.string) ?? Date(),
            updatedAt: MessagingPayloadDecoder.decodeDate(value["updatedAt"]?.string) ?? Date()
        )
    }
}

@MainActor @Observable
final class ReelSeriesStore {
    static let shared = ReelSeriesStore()
    private let key = "reels.series.v1"
    private(set) var series: [ReelSeries] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ReelSeries].self, from: data) {
            series = decoded.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(series) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func resetForAccountChange() {
        series = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    @discardableResult
    func create(title: String, detail: String, creatorID: String, firstReelID: String?) -> ReelSeries {
        let item = ReelSeries(
            id: UUID().uuidString,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detail.trimmingCharacters(in: .whitespacesAndNewlines),
            creatorID: creatorID,
            reelIDs: firstReelID.map { [$0] } ?? [],
            createdAt: Date(),
            updatedAt: Date()
        )
        series.insert(item, at: 0)
        save()
        return item
    }

    func upsert(_ item: ReelSeries) {
        if let index = series.firstIndex(where: { $0.id == item.id }) {
            series[index] = item
        } else {
            series.insert(item, at: 0)
        }
        series.sort { $0.updatedAt > $1.updatedAt }
        save()
    }

    func remove(_ item: ReelSeries) {
        series.removeAll { $0.id == item.id }
        save()
    }

    func add(reelID: String, to item: ReelSeries) {
        guard var current = series.first(where: { $0.id == item.id }),
              !current.reelIDs.contains(reelID) else { return }
        current.reelIDs.append(reelID)
        current.updatedAt = Date()
        upsert(current)
    }

    func remove(reelID: String, from item: ReelSeries) {
        guard var current = series.first(where: { $0.id == item.id }) else { return }
        current.reelIDs.removeAll { $0 == reelID }
        current.updatedAt = Date()
        upsert(current)
    }

    func series(containing reelID: String) -> ReelSeries? {
        series.first { $0.reelIDs.contains(reelID) }
    }

    func series(id: String) -> ReelSeries? { series.first { $0.id == id } }
}

// MARK: - Retention metrics (client-side watch data, Instagram model)
//
// The server sibling owns aggregate retention; the app records what it can see
// directly — starts, watch time, completions and the quartile where viewers
// drop off — and shows it to the creator in Reel insights. No data leaves the
// device in this step.

struct ReelRetentionSnapshot: Codable, Hashable, Sendable {
    let reelID: String
    var views: Int
    var starts: Int
    var completions: Int
    var totalWatchSeconds: Double
    /// Viewers whose watch ended in each quartile of the reel.
    var dropOffQuarters: [Int]

    static let empty = ReelRetentionSnapshot(
        reelID: "", views: 0, starts: 0, completions: 0, totalWatchSeconds: 0, dropOffQuarters: [0, 0, 0, 0]
    )

    var completionRate: Double {
        guard starts > 0 else { return 0 }
        return Double(completions) / Double(starts)
    }

    var averageWatchSeconds: Double {
        guard views > 0 else { return 0 }
        return totalWatchSeconds / Double(views)
    }

    var completionPercentLabel: String {
        "\(Int((completionRate * 100).rounded()))%"
    }
}

@MainActor @Observable
final class ReelRetentionStore {
    static let shared = ReelRetentionStore()
    private let key = "reels.retention.v1"
    private(set) var snapshots: [String: ReelRetentionSnapshot] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: ReelRetentionSnapshot].self, from: data) {
            snapshots = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snapshots) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func resetForAccountChange() {
        snapshots = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }

    func snapshot(for reelID: String) -> ReelRetentionSnapshot {
        snapshots[reelID] ?? ReelRetentionSnapshot(
            reelID: reelID, views: 0, starts: 0, completions: 0,
            totalWatchSeconds: 0, dropOffQuarters: [0, 0, 0, 0]
        )
    }

    func recordStart(reelID: String) {
        var current = snapshot(for: reelID)
        current.views += 1
        current.starts += 1
        snapshots[reelID] = current
        save()
    }

    /// fractionWatched is 0...1 of the reel's duration at the moment viewing ended.
    func recordWatch(reelID: String, watchedSeconds: Double, fractionWatched: Double) {
        var current = snapshot(for: reelID)
        current.totalWatchSeconds += max(0, watchedSeconds)
        let clamped = min(max(fractionWatched, 0), 1)
        let bucket = min(3, Int(clamped * 4))
        if current.dropOffQuarters.count == 4 {
            current.dropOffQuarters[bucket] += 1
        }
        if clamped >= 0.9 { current.completions += 1 }
        snapshots[reelID] = current
        save()
    }

}
