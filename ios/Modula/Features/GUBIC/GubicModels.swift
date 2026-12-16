import Foundation
import Observation

// MARK: - GUBIC (spec: docs/gubic/GUBIC-PLATFORM-SPEC.md)
//
// Everything reads real Greenfield routes. When a route is missing (backend not deployed, 404) or
// returns nothing, the UI shows an honest empty state. Nothing here invents games, players,
// achievements or prices.

enum GubicFeature {
    static let enabledKey = "dev.gubic.enabled"

    /// On by default in Debug so the surface can be reviewed, off in Release unless switched on.
    static func enabled(defaults: UserDefaults = .standard) -> Bool {
        if ProcessInfo.processInfo.arguments.contains("--gubic-disabled") { return false }
        #if DEBUG
        return defaults.object(forKey: enabledKey) as? Bool ?? true
        #else
        return defaults.bool(forKey: enabledKey)
        #endif
    }
}

enum GubicAPI {
    static let featured = "/v1/gubic/featured?limit=20"
    static let newReleases = "/v1/gubic/new-releases?limit=20"
    static let categories = "/v1/gubic/categories"
    static let games = "/v1/gubic/games?limit=100"
    static let library = "/v1/gubic/library"
    static let myGames = "/v1/gubic/my-games"
    static let capabilities = "/v1/gubic/capabilities"
    static let myAchievements = "/v1/gubic/me/achievements"
    static let home = "/v1/gubic/home"
    static let activitySharing = "/v1/gubic/me/activity-sharing"
    static let submissions = "/v1/developer/gubic/submissions"
    static let joinLobby = "/v1/gubic/lobbies/join"
    static let developerBoard = "/v1/developer/board"

    static func encode(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id }
    static func game(_ id: String) -> String { "/v1/gubic/games/\(encode(id))" }
    static func achievements(_ id: String) -> String { "\(game(id))/achievements" }
    static func lobbies(_ id: String) -> String { "\(game(id))/lobbies" }
    static func sessions(_ id: String) -> String { "\(game(id))/sessions" }
    static func libraryItem(_ id: String) -> String { "/v1/gubic/library/\(encode(id))" }
    static func lobby(_ id: String) -> String { "/v1/gubic/lobbies/\(encode(id))" }
    static func lobbySocket(_ id: String) -> String { "\(lobby(id))/socket" }
    static func session(_ id: String) -> String { "/v1/gubic/sessions/\(encode(id))" }
    static func unlock(session: String, key: String) -> String { "\(self.session(session))/achievements/\(encode(key))" }
    static func submissions(publisher: String) -> String { "\(submissions)?publisherId=\(encode(publisher))" }
}

/// Presentation rules for Gubic inside the Hub (overhaul B), pure and
/// tested: a game appears once per surface, sections earn their place,
/// and nothing raw (identifiers, runtime codes, zero statistics) is
/// dressed up as information.
enum GubicPresentation {
    /// Server-named Featured and New releases, then the rest — deduped in
    /// that order, empty shelves omitted. "All games" only when it really
    /// is all of them; otherwise the remainder says so.
    static func shelves(featured: [String], newReleases: [String], all: [String]) -> [(title: String, ids: [String])] {
        var seen = Set<String>()
        func take(_ ids: [String]) -> [String] { ids.filter { seen.insert($0).inserted } }
        let known = Set(all)
        var out: [(title: String, ids: [String])] = []
        let f = take(featured.filter { known.contains($0) })
        if !f.isEmpty { out.append(("Featured by Modula", f)) }
        let n = take(newReleases.filter { known.contains($0) })
        if !n.isEmpty { out.append(("New releases", n)) }
        let rest = take(all)
        if !rest.isEmpty { out.append((out.isEmpty ? "All games" : "More games", rest)) }
        return out
    }

    /// Only statistics the server actually recorded. "0 plays · 0 min" is
    /// noise, and a delisted game never falls back to its raw identifier.
    static func libraryLine(playCount: Int, totalPlaySeconds: Int, achievements: Int, listed: Bool) -> String {
        var parts: [String] = []
        if playCount > 0 { parts.append(playCount == 1 ? "1 play" : "\(playCount) plays") }
        if totalPlaySeconds >= 60 { parts.append("\(totalPlaySeconds / 60) min played") }
        if achievements > 0 { parts.append(achievements == 1 ? "1 achievement" : "\(achievements) achievements") }
        if !listed { parts.append("no longer listed") }
        return parts.isEmpty ? "In your library" : parts.joined(separator: " · ")
    }

    /// Gubic home sections (find 29) earn their place: no real play or
    /// no opted-in friend activity means no row at all, never an empty
    /// personalised shelf above an empty catalogue.
    static func homeSections(continueCount: Int, activityCount: Int) -> [String] {
        var out: [String] = []
        if continueCount > 0 { out.append("Continue playing") }
        if activityCount > 0 { out.append("Friends") }
        return out
    }

    /// Resume truth only: when it was last played and how often. There
    /// is no cloud save contract, so nothing claims a saved position.
    static func continueLine(sessionActive: Bool, lastPlayed: String?, playCount: Int) -> String {
        var parts: [String] = []
        if sessionActive { parts.append("Session in progress") }
        else if let lastPlayed { parts.append("Last played \(lastPlayed)") }
        if playCount > 0 { parts.append(playCount == 1 ? "1 play" : "\(playCount) plays") }
        return parts.isEmpty ? "In your library" : parts.joined(separator: " · ")
    }

    static func activityLine(kind: String, displayName: String, gameTitle: String,
                             achievementTitle: String?) -> String? {
        switch kind {
        case "recentlyPlayed": return "\(displayName) played \(gameTitle)"
        case "achievement":
            guard let achievementTitle, !achievementTitle.isEmpty else { return nil }
            return "\(displayName) earned \(achievementTitle) in \(gameTitle)"
        default: return nil
        }
    }

    /// Cached as in ActivityRelativeTime: relative(_:) is read per
    /// library and activity row. Read-only after configuration.
    nonisolated(unsafe) private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    static func relative(_ iso: String?, now: Date = Date()) -> String? {
        guard let iso, let date = ModulaISODate.parse(iso) else { return nil }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }

    static func runtimeTitle(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "": return nil
        case "html5-javascript", "html5", "browser-runtime": return "Web game"
        case "phaser": return "Phaser"
        case "playcanvas": return "PlayCanvas"
        case "retro-emulation": return "Retro emulation"
        case "streamed": return "Streamed"
        default: return nil
        }
    }
}

/// Sort for filtered GUBIC results only — a search or a category the
/// person picked. The server shelves (Featured, New releases, the rest)
/// are never reordered, and there is no popularity sort, because the
/// server did not rank these games that way. Only this raw value is
/// remembered, on the device: no game, query or category is stored, so
/// nothing account-shaped survives an identity change.
enum GubicResultsSort: String, CaseIterable, Identifiable, Sendable {
    case catalogue, title, genre
    var id: String { rawValue }
    static let storageKey = "gubic.results.sort"

    var label: String {
        switch self {
        case .catalogue: "Catalogue order"
        case .title: "Title"
        case .genre: "Genre"
        }
    }

    /// An unknown stored value (an older or newer build) falls back to
    /// the unchanged default rather than inventing an order.
    static func stored(_ raw: String) -> GubicResultsSort {
        GubicResultsSort(rawValue: raw) ?? .catalogue
    }

    /// Pure and stable: equal games keep the order the catalogue sent
    /// them in, so re-sorting never shuffles ties between renders.
    func apply(_ games: [GubicGame]) -> [GubicGame] {
        switch self {
        case .catalogue:
            return games
        case .title:
            return games.enumerated().sorted { a, b in
                let order = a.element.title.localizedStandardCompare(b.element.title)
                return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
            }.map(\.element)
        case .genre:
            return games.enumerated().sorted { a, b in
                // A game the server sent no genre for goes last, not
                // first under a blank heading nobody chose.
                let aGenre = a.element.genre.trimmingCharacters(in: .whitespacesAndNewlines)
                let bGenre = b.element.genre.trimmingCharacters(in: .whitespacesAndNewlines)
                if aGenre.isEmpty != bGenre.isEmpty { return bGenre.isEmpty }
                let genre = aGenre.localizedStandardCompare(bGenre)
                if genre != .orderedSame { return genre == .orderedAscending }
                let title = a.element.title.localizedStandardCompare(b.element.title)
                return title == .orderedSame ? a.offset < b.offset : title == .orderedAscending
            }.map(\.element)
        }
    }
}

/// Distinguishes "the server has no such route yet" from real failures so screens can say so.
enum GubicLoadState: Equatable {
    case idle, loading, loaded, notDeployed, signedOut, failed(String)

    static func from(_ error: Error) -> GubicLoadState {
        switch error {
        case APIError.unauthenticated, APIError.rejected(401, _): .signedOut
        case APIError.rejected(404, _), APIError.rejected(_, "NOT_FOUND"): .notDeployed
        case let api as APIError: .failed(api.userFacingMessage)
        default: .failed(error.localizedDescription)
        }
    }
}

struct GubicGame: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let publisher: String
    let publisherVerified: Bool
    let genre: String
    let categories: [String]
    let runtime: String
    let version: String
    let downloadBytes: Int?
    let ageRating: String?
    let availability: String
    let iconURL: URL?
    let coverURL: URL?
    /// Bridge v1 capabilities the server granted this game (from the latest
    /// APPROVED submission). Lifecycle-only when the server sends none:
    /// fail closed, never assume score/achievements are available.
    let bridgeCapabilities: Set<String>

    init?(json: JSONValue) {
        guard let id = json["gameId"]?.string, let title = json["title"]?.string else { return nil }
        self.id = id
        self.title = title
        bridgeCapabilities = json["bridge"]?["capabilities"]?.array
            .map { Set($0.compactMap(\.string)).intersection(WebGameHostBridge.knownCapabilities) } ?? ["lifecycle"]
        summary = json["description"]?.string ?? ""
        publisher = json["publisher"]?["displayName"]?.string ?? ""
        publisherVerified = json["publisher"]?["verified"]?.bool ?? false
        genre = json["genre"]?.string ?? ""
        categories = json["categories"]?.array?.compactMap(\.string) ?? []
        runtime = json["runtime"]?["engine"]?.string ?? json["runtime"]?["category"]?.string ?? ""
        version = json["release"]?["version"]?.string ?? ""
        downloadBytes = json["sizes"]?["downloadBytes"]?.int
        let age = json["ageClassification"]
        ageRating = age?["modula"]?.string ?? age?["rating"]?.string
        availability = json["availability"]?.string ?? "unavailable"
        let presentation = CataloguePresentation.from(json["presentation"])
        iconURL = presentation?.icon?.source
        coverURL = presentation?.cover?.source
    }
}

struct GubicLibraryItem: Identifiable, Hashable, Sendable {
    var id: String { gameId }
    let gameId: String
    let favourite: Bool
    let lastPlayedAt: String?
    let playCount: Int
    let totalPlaySeconds: Int
    let achievementsUnlocked: Int
    let game: GubicGame?

    init?(json: JSONValue) {
        guard let gameId = json["gameId"]?.string else { return nil }
        self.gameId = gameId
        favourite = json["favourite"]?.bool ?? false
        lastPlayedAt = json["lastPlayedAt"]?.string
        playCount = json["playCount"]?.int ?? 0
        totalPlaySeconds = json["totalPlaySeconds"]?.int ?? 0
        achievementsUnlocked = json["achievementsUnlocked"]?.int ?? 0
        game = json["game"].flatMap(GubicGame.init(json:))
    }
}

/// One Continue Playing row: real recorded play of a game the server
/// still publishes. Reopening the game is the resume; no save state
/// is claimed because no save contract exists yet.
struct GubicContinueItem: Identifiable, Hashable, Sendable {
    var id: String { gameId }
    let gameId: String
    let lastPlayedAt: String?
    let playCount: Int
    let totalPlaySeconds: Int
    let sessionActive: Bool
    let game: GubicGame

    init?(json: JSONValue) {
        guard let gameId = json["gameId"]?.string,
              let game = json["game"].flatMap(GubicGame.init(json:)) else { return nil }
        self.gameId = gameId
        lastPlayedAt = json["lastPlayedAt"]?.string
        playCount = json["playCount"]?.int ?? 0
        totalPlaySeconds = json["totalPlaySeconds"]?.int ?? 0
        sessionActive = json["sessionActive"]?.bool ?? false
        self.game = game
    }
}

/// One friend-activity row. The server only sends mutual follows who
/// opted in, are not blocked and are not Invisible; unknown kinds are
/// dropped here rather than rendered as invented news.
struct GubicFriendActivity: Identifiable, Hashable, Sendable {
    let kind: String
    let at: String
    let handle: String
    let displayName: String
    let game: GubicGame
    let achievementTitle: String?
    var id: String { "\(kind)-\(handle)-\(game.id)-\(at)-\(achievementTitle ?? "")" }

    init?(json: JSONValue) {
        guard let kind = json["kind"]?.string, let at = json["at"]?.string,
              let handle = json["identity"]?["handle"]?.string,
              let game = json["game"].flatMap(GubicGame.init(json:)) else { return nil }
        let displayName = json["identity"]?["displayName"]?.string ?? handle
        let achievementTitle = json["achievement"]?["title"]?.string
        guard GubicPresentation.activityLine(kind: kind, displayName: displayName,
                                             gameTitle: game.title,
                                             achievementTitle: achievementTitle) != nil else { return nil }
        self.kind = kind; self.at = at; self.handle = handle
        self.displayName = displayName; self.game = game; self.achievementTitle = achievementTitle
    }

    var line: String {
        GubicPresentation.activityLine(kind: kind, displayName: displayName,
                                       gameTitle: game.title, achievementTitle: achievementTitle) ?? ""
    }
}

/// The person's own sharing choice. Nil in the store until the server
/// answers, so an undeployed route shows no toggles at all.
struct GubicActivitySharing: Equatable, Sendable {
    var shareRecentlyPlayed: Bool
    var shareAchievements: Bool

    init(shareRecentlyPlayed: Bool, shareAchievements: Bool) {
        self.shareRecentlyPlayed = shareRecentlyPlayed
        self.shareAchievements = shareAchievements
    }

    init?(json: JSONValue?) {
        guard let recent = json?["shareRecentlyPlayed"]?.bool,
              let achievements = json?["shareAchievements"]?.bool else { return nil }
        shareRecentlyPlayed = recent
        shareAchievements = achievements
    }
}

struct GubicAchievement: Identifiable, Hashable, Sendable {
    var id: String { key }
    let key: String
    let title: String
    let description: String
    let points: Int
    let unlockedAt: String?

    init?(json: JSONValue) {
        guard let key = json["key"]?.string else { return nil }
        self.key = key
        title = json["title"]?.string ?? key
        description = json["description"]?.string ?? ""
        points = json["points"]?.int ?? 0
        unlockedAt = json["unlockedAt"]?.string
    }

    init(key: String, title: String, description: String, points: Int, unlockedAt: String?) {
        self.key = key; self.title = title; self.description = description; self.points = points; self.unlockedAt = unlockedAt
    }

    /// A 200 without an items array, or with a row that does not decode,
    /// is a failed read — never an empty list claiming the game has no
    /// achievements. Only a real empty items array means none.
    static func list(from json: JSONValue) throws -> [GubicAchievement] {
        guard let items = json["items"]?.array else { throw APIError.invalidResponse }
        let rows = items.compactMap(GubicAchievement.init(json:))
        guard rows.count == items.count else { throw APIError.invalidResponse }
        return rows
    }
}

struct GubicLobby: Identifiable, Hashable, Sendable {
    struct Member: Hashable, Sendable { let handle: String; let role: String; let ready: Bool; let isYou: Bool }
    let id: String
    let gameId: String
    let title: String
    let visibility: String
    let status: String
    let maxPlayers: Int
    let playerCount: Int
    let revision: Int
    let joinCode: String?
    let isHost: Bool
    let members: [Member]

    init?(json: JSONValue) {
        guard let id = json["lobbyId"]?.string else { return nil }
        self.id = id
        gameId = json["gameId"]?.string ?? ""
        title = json["title"]?.string ?? "Lobby"
        visibility = json["visibility"]?.string ?? "public"
        status = json["status"]?.string ?? "open"
        maxPlayers = json["maxPlayers"]?.int ?? 0
        playerCount = json["playerCount"]?.int ?? 0
        revision = json["revision"]?.int ?? 0
        joinCode = json["joinCode"]?.string
        isHost = json["isHost"]?.bool ?? false
        members = json["members"]?.array?.map {
            Member(handle: $0["handle"]?.string ?? "", role: $0["role"]?.string ?? "player",
                   ready: $0["ready"]?.bool ?? false, isYou: $0["isYou"]?.bool ?? false)
        } ?? []
    }
}

struct GubicSubmission: Identifiable, Hashable, Sendable {
    let id: String
    let gameId: String
    let title: String
    let version: String
    let status: String
    let monetisation: String
    let decisionReason: String?

    init?(json: JSONValue) {
        guard let id = json["submissionId"]?.string else { return nil }
        self.id = id
        gameId = json["gameId"]?.string ?? ""
        title = json["title"]?.string ?? gameId
        version = json["version"]?.string ?? ""
        status = json["status"]?.string ?? ""
        monetisation = json["monetisation"]?.string ?? "free"
        decisionReason = json["decisionReason"]?.string
    }
}

/// Server-evaluated GUBIC Premium capabilities (`GET /v1/gubic/capabilities`). Fails closed.
struct GubicCapabilities: Equatable, Sendable {
    var tier: String?
    var available: [String: Bool] = [:]
    var values: [String: Int] = [:]
    var loaded = false

    func allows(_ id: String) -> Bool { loaded && (available[id] ?? false) }
    var lobbySize: Int? { loaded ? values["gubic_lobby_size"] : nil }

    init() {}
    init(json: JSONValue) {
        tier = json["tier"]?.string
        for item in json["capabilities"]?.array ?? [] {
            guard let id = item["id"]?.string else { continue }
            available[id] = item["available"]?.bool ?? false
            if let value = item["value"]?.int { values[id] = value }
        }
        loaded = true
    }
}

@MainActor
@Observable
final class GubicStore {
    private let client: GreenfieldClient

    var discoverState: GubicLoadState = .idle
    var featured: [GubicGame] = []
    var newReleases: [GubicGame] = []
    var allGames: [GubicGame] = []
    var categories: [(name: String, count: Int)] = []

    var libraryState: GubicLoadState = .idle
    var library: [GubicLibraryItem] = []

    var homeState: GubicLoadState = .idle
    var continuePlaying: [GubicContinueItem] = []
    var friendActivity: [GubicFriendActivity] = []
    var activitySharing: GubicActivitySharing?

    var capabilities = GubicCapabilities()
    var capabilitiesState: GubicLoadState = .idle

    /// Bumped on every account/identity switch so a load started for
    /// the previous identity can never land its rows afterwards.
    private var accountGeneration = 0

    init(client: GreenfieldClient) { self.client = client }

    /// Navigation is reset on an account switch, but this store must not
    /// rely on being unmounted: friend-activity rows are the previous
    /// identity's, and an in-flight load would otherwise repopulate
    /// them. Discover is public catalogue and stays.
    func resetForIdentityChange() {
        accountGeneration += 1
        libraryState = .idle
        library = []
        homeState = .idle
        continuePlaying = []
        friendActivity = []
        activitySharing = nil
        capabilities = GubicCapabilities()
        capabilitiesState = .idle
    }

    func loadDiscover() async {
        discoverState = .loading
        do {
            async let featuredValue = client.json("GET", path: GubicAPI.featured)
            async let newValue = client.json("GET", path: GubicAPI.newReleases)
            async let allValue = client.json("GET", path: GubicAPI.games)
            async let categoryValue = client.json("GET", path: GubicAPI.categories)
            let (f, n, a, c) = try await (featuredValue, newValue, allValue, categoryValue)
            featured = f["items"]?.array?.compactMap(GubicGame.init(json:)) ?? []
            newReleases = n["items"]?.array?.compactMap(GubicGame.init(json:)) ?? []
            allGames = a["items"]?.array?.compactMap(GubicGame.init(json:)) ?? []
            categories = c["items"]?.array?.compactMap { item in
                item["category"]?.string.map { ($0, item["gameCount"]?.int ?? 0) }
            } ?? []
            discoverState = .loaded
        } catch {
            discoverState = .from(error)
        }
    }

    func loadLibrary() async {
        let generation = accountGeneration
        libraryState = .loading
        do {
            let value = try await client.authenticatedJSON("GET", path: GubicAPI.library)
            guard generation == accountGeneration else { return }
            library = value["items"]?.array?.compactMap(GubicLibraryItem.init(json:)) ?? []
            libraryState = .loaded
        } catch {
            guard generation == accountGeneration else { return }
            libraryState = .from(error)
        }
    }

    /// Continue Playing and Friends. Any failure — including a server
    /// without the route yet — hides both rows and the sharing toggles:
    /// Discover and Library carry on exactly as before.
    func loadHome() async {
        let generation = accountGeneration
        homeState = .loading
        do {
            let value = try await client.authenticatedJSON("GET", path: GubicAPI.home)
            guard generation == accountGeneration else { return }
            continuePlaying = value["continuePlaying"]?.array?.compactMap(GubicContinueItem.init(json:)) ?? []
            friendActivity = value["friendActivity"]?.array?.compactMap(GubicFriendActivity.init(json:)) ?? []
            activitySharing = GubicActivitySharing(json: value["activitySharing"])
            homeState = .loaded
        } catch {
            guard generation == accountGeneration else { return }
            continuePlaying = []
            friendActivity = []
            activitySharing = nil
            homeState = .from(error)
        }
    }

    func updateActivitySharing(_ sharing: GubicActivitySharing) async throws {
        let value = try await client.authenticatedJSON("PUT", path: GubicAPI.activitySharing, body: .object([
            "shareRecentlyPlayed": .bool(sharing.shareRecentlyPlayed),
            "shareAchievements": .bool(sharing.shareAchievements),
        ]))
        // Fail closed: a 200 whose body does not decode never shows the
        // requested state as if the server had confirmed it.
        guard let confirmed = GubicActivitySharing(json: value) else { throw APIError.invalidResponse }
        activitySharing = confirmed
    }

    func loadCapabilities() async {
        let generation = accountGeneration
        capabilitiesState = .loading
        do {
            let value = try await client.authenticatedJSON("GET", path: GubicAPI.capabilities)
            guard generation == accountGeneration else { return }
            capabilities = GubicCapabilities(json: value)
            capabilitiesState = .loaded
        } catch {
            guard generation == accountGeneration else { return }
            capabilities = GubicCapabilities()
            capabilitiesState = .from(error)
        }
    }

    func game(_ id: String) async throws -> GubicGame? {
        GubicGame(json: try await client.json("GET", path: GubicAPI.game(id)))
    }

    func achievements(for id: String) async throws -> [GubicAchievement] {
        let value = try await client.json("GET", path: GubicAPI.achievements(id))
        return try GubicAchievement.list(from: value)
    }

    func addToLibrary(_ id: String) async throws {
        _ = try await client.authenticatedJSON("PUT", path: GubicAPI.libraryItem(id), body: .object([:]))
        await loadLibrary()
    }

    func removeFromLibrary(_ id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: GubicAPI.libraryItem(id))
        await loadLibrary()
    }

    // Sessions
    func startSession(gameId: String, lobbyId: String? = nil) async throws -> String? {
        var body: [String: JSONValue] = ["clientPlatform": .string("ios")]
        if let lobbyId { body["lobbyId"] = .string(lobbyId) }
        return try await client.authenticatedJSON("POST", path: GubicAPI.sessions(gameId), body: .object(body))["sessionId"]?.string
    }

    func heartbeat(sessionId: String) async { _ = try? await client.authenticatedJSON("POST", path: GubicAPI.session(sessionId) + "/heartbeat", body: .object([:])) }
    func endSession(sessionId: String) async { _ = try? await client.authenticatedJSON("POST", path: GubicAPI.session(sessionId) + "/end", body: .object([:])) }

    func unlock(sessionId: String, key: String) async throws -> (title: String, points: Int, new: Bool) {
        let value = try await client.authenticatedJSON("POST", path: GubicAPI.unlock(session: sessionId, key: key), body: .object([:]))
        return (value["title"]?.string ?? key, value["points"]?.int ?? 0, value["newlyUnlocked"]?.bool ?? false)
    }

    // Lobbies
    func lobbies(gameId: String) async throws -> [GubicLobby] {
        try await client.authenticatedJSON("GET", path: GubicAPI.lobbies(gameId))["items"]?.array?.compactMap(GubicLobby.init(json:)) ?? []
    }
    func lobby(_ id: String) async throws -> GubicLobby? { GubicLobby(json: try await client.authenticatedJSON("GET", path: GubicAPI.lobby(id))) }
    func createLobby(gameId: String, title: String, invite: Bool, maxPlayers: Int) async throws -> GubicLobby? {
        GubicLobby(json: try await client.authenticatedJSON("POST", path: GubicAPI.lobbies(gameId), body: .object([
            "title": .string(title), "visibility": .string(invite ? "invite" : "public"), "maxPlayers": .number(Double(maxPlayers)),
        ])))
    }
    func joinLobby(code: String) async throws -> GubicLobby? {
        GubicLobby(json: try await client.authenticatedJSON("POST", path: GubicAPI.joinLobby, body: .object(["joinCode": .string(code)])))
    }
    func joinLobby(id: String) async throws -> GubicLobby? {
        GubicLobby(json: try await client.authenticatedJSON("POST", path: GubicAPI.lobby(id) + "/join", body: .object([:])))
    }
    func leaveLobby(_ id: String) async throws { _ = try await client.authenticatedJSON("POST", path: GubicAPI.lobby(id) + "/leave", body: .object([:])) }
    func setReady(_ id: String, ready: Bool) async throws -> GubicLobby? {
        GubicLobby(json: try await client.authenticatedJSON("POST", path: GubicAPI.lobby(id) + "/ready", body: .object(["ready": .bool(ready)])))
    }
    func startLobby(_ id: String) async throws -> GubicLobby? {
        GubicLobby(json: try await client.authenticatedJSON("POST", path: GubicAPI.lobby(id) + "/start", body: .object([:])))
    }
    func lobbySocketRequest(_ id: String) async throws -> URLRequest { try await client.webSocketRequest(path: GubicAPI.lobbySocket(id)) }

    // Creator
    func publisherIDs() async throws -> [String] {
        let board = try await client.authenticatedJSON("GET", path: GubicAPI.developerBoard)
        // The developer board lists products; each carries its publisher.
        let ids = board["products"]?.array?.compactMap { $0["publisherId"]?.string } ?? []
        return Array(Set(ids)).sorted()
    }
    func submissions(publisher: String) async throws -> [GubicSubmission] {
        try await client.authenticatedJSON("GET", path: GubicAPI.submissions(publisher: publisher))["items"]?.array?.compactMap(GubicSubmission.init(json:)) ?? []
    }
}
