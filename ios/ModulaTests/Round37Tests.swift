import XCTest
@testable import Modula

@MainActor
final class Round37Tests: XCTestCase {
    func testSoundTitles() {
        // No server audio means no pill at all, never "Original audio".
        XCTAssertNil(ReelSoundPillText.title(audio: nil))
        XCTAssertEqual(ReelSoundPillText.title(audio: ReelAudio(title: "Song", artist: "Band")), "Band · Song")
        XCTAssertEqual(ReelSoundPillText.title(audio: ReelAudio(title: "Song", artist: nil)), "Song")
    }

    func testChipOverflow() {
        let few = ReelSoundPillText.chips(["#a", "#b"])
        XCTAssertEqual(few.shown, ["#a", "#b"])
        XCTAssertEqual(few.more, 0)
        let many = ReelSoundPillText.chips(["#a", "#b", "#c", "#d", "#e", "#f"])
        XCTAssertEqual(many.shown.count, 4)
        XCTAssertEqual(many.more, 2)
    }
}

// MARK: - Reels overhaul (2026-12-14)

@MainActor
final class ReelsOverhaulTests: XCTestCase {
    private func postReel(status: String?, url: String? = "https://api.modula.digital/v1/attachments/a1/content",
                          isFollowing: Bool? = true, audio: JSONValue? = nil,
                          thumbnail: String? = "/v1/attachments/a1/thumbnail",
                          preview: String? = nil) -> JSONValue {
        var attachment: [String: JSONValue] = [
            "id": .string("a1"), "kind": .string("video"), "mimeType": .string("video/mp4"),
            "duration": .number(14), "width": .number(1080), "height": .number(1920),
        ]
        if let status { attachment["status"] = .string(status) }
        if let url { attachment["originalURL"] = .string(url) }
        if let thumbnail { attachment["thumbnailUrl"] = .string(thumbnail) }
        if let preview { attachment["previewUrl"] = .string(preview) }
        var author: [String: JSONValue] = [
            "id": .string("profile-1"), "actorId": .string("actor-1"),
            "handle": .string("ana"), "displayName": .string("Ana"),
        ]
        if let isFollowing { author["isFollowing"] = .bool(isFollowing) }
        var value: [String: JSONValue] = ["post": .object([
            "id": .string("post-1"), "createdAt": .string("2026-12-14T09:00:00Z"),
            "author": .object(author), "kind": .string("media"), "text": .string("Hello"),
            "content": .array([.object([
                "id": .string("block"), "type": .string("video"), "order": .number(0),
                "attachment": .object(attachment),
            ])]),
        ])]
        if let audio { value["audio"] = audio }
        return .object(value)
    }

    func testDecoderKeepsActorFollowingStatusDurationAndNoFakeAudio() throws {
        let reel = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(status: "ready")))
        XCTAssertEqual(reel.creatorActorID, "actor-1")
        XCTAssertEqual(reel.creatorIsFollowing, true)
        XCTAssertEqual(reel.videoStatus, .ready)
        XCTAssertEqual(reel.availability, .playable)
        XCTAssertEqual(reel.media?.duration, 14)
        XCTAssertEqual(reel.attachment?.duration, 14)
        XCTAssertNil(reel.audio)

        let attributed = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(
            status: "ready", audio: .object(["title": .string("Song"), "artist": .string("Band")]))))
        XCTAssertEqual(ReelSoundPillText.title(audio: attributed.audio), "Band · Song")
        let blank = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(
            status: "ready", audio: .object(["title": .string("  ")]))))
        XCTAssertNil(blank.audio)
    }

    func testProcessingAndFailedReelsAreKeptAndNeverPlayable() throws {
        let processing = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(status: "processing", url: nil)))
        XCTAssertEqual(processing.availability, .processing)
        let failed = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(status: "failed")))
        XCTAssertEqual(failed.availability, .unavailable)
        let unknown = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(status: "transcoding-v9")))
        XCTAssertEqual(unknown.availability, .unavailable, "An unrecognised status is never ready")
        XCTAssertEqual(ReelVideoAvailability.resolve(status: nil, hasURL: true), .playable)
        XCTAssertEqual(ReelVideoAvailability.resolve(status: .ready, hasURL: false), .unavailable)
    }

    func testRelationshipNeverOffersFollowToSelfActingFollowingOrUnknown() {
        func resolve(creatorID: String = "profile-1", actor: String? = "actor-1", handle: String = "ana",
                     following: Bool? = false, signedIn: Bool = true,
                     ownID: String? = "profile-me", ownActor: String? = "actor-me", ownHandle: String? = "me",
                     acting: String? = nil, actingHandle: String? = nil) -> ReelViewerRelationship {
            ReelViewerRelationship.resolve(
                creatorID: creatorID, creatorActorID: actor, creatorHandle: handle,
                serverIsFollowing: following, isSignedIn: signedIn,
                ownID: ownID, ownActorID: ownActor, ownHandle: ownHandle,
                actingActorID: acting, actingHandle: actingHandle)
        }
        XCTAssertEqual(resolve(), .notFollowing)
        XCTAssertTrue(resolve().showsFollowBadge)
        XCTAssertEqual(resolve(following: true), .following)
        XCTAssertEqual(resolve(following: nil), .unknown)
        XCTAssertEqual(resolve(signedIn: false), .unknown)
        XCTAssertEqual(resolve(creatorID: "profile-me"), .own)
        XCTAssertEqual(resolve(actor: "actor-me"), .own)
        XCTAssertEqual(resolve(handle: "ME"), .own)
        XCTAssertEqual(resolve(acting: "actor-1"), .actingIdentity)
        XCTAssertEqual(resolve(acting: "actor-page", actingHandle: "ana"), .actingIdentity)
        XCTAssertEqual(resolve(acting: "actor-page", actingHandle: "page"), .unknown,
                       "A follow write is a primary-actor action, so none is offered while acting")
        for relationship in [ReelViewerRelationship.own, .actingIdentity, .following, .unknown] {
            XCTAssertFalse(relationship.showsFollowBadge)
        }
    }

    func testMediaURLResolution() {
        let base = URL(string: "https://api.modula.digital")!
        XCTAssertEqual(
            GreenfieldMediaURLResolver.resolve(URL(string: "/v1/attachments/a1/content"), baseURL: base)?.absoluteString,
            "https://api.modula.digital/v1/attachments/a1/content")
        XCTAssertEqual(
            GreenfieldMediaURLResolver.resolve(URL(string: "https://cdn.example.com/v.mp4"), baseURL: base)?.absoluteString,
            "https://cdn.example.com/v.mp4")
        for refused in ["http://api.modula.digital/v1/a", "//evil.example.com/v1/a", "/etc/passwd",
                        "/v1/../secret", "v1/attachments/a1", "https://user:pass@api.modula.digital/v1/a",
                        "file:///etc/passwd", "file://localhost/tmp/video.mp4"] {
            XCTAssertNil(GreenfieldMediaURLResolver.resolve(URL(string: refused), baseURL: base), refused)
        }
        // A payload file URL is never a local download: downloads enter
        // through localFileURL and the download state, not this resolver.
        XCTAssertNil(GreenfieldMediaURLResolver.resolve(URL(fileURLWithPath: "/tmp/video.mp4"), baseURL: base))
        XCTAssertNil(GreenfieldMediaURLResolver.resolve(URL(string: "/v1/a"), baseURL: URL(string: "http://api.modula.digital")))
    }

    func testResolvedReelURLsReachTheAttachment() throws {
        let reel = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(status: "ready", url: "/v1/attachments/a1/content")))
        let base = URL(string: "https://api.modula.digital")!
        let resolved = reel.resolvingURLs { GreenfieldMediaURLResolver.resolve($0, baseURL: base) }
        XCTAssertEqual(resolved.attachment?.remoteURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a1/content")
        XCTAssertEqual(resolved.attachment?.bestPreviewURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a1/thumbnail")
    }

    func testRefusedVideoURLIsUnavailableAndCarriesNoCanonicalURLs() throws {
        let base = URL(string: "https://api.modula.digital")!
        for refused in ["http://api.modula.digital/v1/attachments/a1/content",
                        "file:///etc/passwd", "//evil.example.com/v1/attachments/a1/content"] {
            let reel = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(
                status: "ready", url: refused,
                thumbnail: "http://api.modula.digital/v1/attachments/a1/thumbnail",
                preview: "/v1/attachments/a1/preview")))
            let resolved = reel.resolvingURLs { GreenfieldMediaURLResolver.resolve($0, baseURL: base) }
            XCTAssertEqual(resolved.availability, .unavailable,
                           "A refused URL is never playable, whatever the canonical post still spells: \(refused)")
            let attachment = try XCTUnwrap(resolved.attachment)
            XCTAssertNil(attachment.remoteURL, refused)
            XCTAssertNil(attachment.playableURL, refused)
            XCTAssertNil(attachment.localFileURL, refused)
            XCTAssertNil(attachment.previewURL,
                         "No canonical preview fallback reaches the image loader")
            XCTAssertNil(attachment.thumbnailURL, refused)
            XCTAssertNil(attachment.bestPreviewURL, refused)
            XCTAssertNil(ReelLinkCandidate(reel: resolved).thumbnailURL, refused)
        }
    }

    func testRelativePreviewResolvesAsThePoster() throws {
        let base = URL(string: "https://api.modula.digital")!
        let reel = try XCTUnwrap(ReelPayloadDecoder.reel(postReel(
            status: "ready", url: "/v1/attachments/a1/content",
            thumbnail: nil, preview: "/v1/attachments/a1/preview")))
        let resolved = reel.resolvingURLs { GreenfieldMediaURLResolver.resolve($0, baseURL: base) }
        XCTAssertEqual(resolved.availability, .playable)
        let attachment = try XCTUnwrap(resolved.attachment)
        XCTAssertEqual(attachment.remoteURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a1/content")
        XCTAssertEqual(attachment.bestPreviewURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a1/preview",
                       "The relative preview is resolved against the origin, never handed over unresolved")
        XCTAssertNil(attachment.previewURL)
    }

    func testMultipleVideosUseTheSelectedReadyOneEverywhere() throws {
        func block(_ order: Int, id: String, status: String, url: String, thumbnail: String,
                   duration: Double, byteSize: Double, width: Double, height: Double) -> JSONValue {
            .object([
                "id": .string("block-\(id)"), "type": .string("video"), "order": .number(Double(order)),
                "attachment": .object([
                    "id": .string(id), "kind": .string("video"), "mimeType": .string("video/mp4"),
                    "status": .string(status), "originalURL": .string(url),
                    "thumbnailUrl": .string(thumbnail),
                    "previewUrl": .string("http://evil.example.com/\(id)/preview"),
                    "filename": .string("\(id).mp4"), "byteSize": .number(byteSize),
                    "duration": .number(duration), "width": .number(width), "height": .number(height),
                ]),
            ])
        }
        let payload: JSONValue = .object(["post": .object([
            "id": .string("post-2"), "createdAt": .string("2026-12-14T09:00:00Z"),
            "author": .object([
                "id": .string("profile-1"), "actorId": .string("actor-1"),
                "handle": .string("ana"), "displayName": .string("Ana"),
            ]),
            "kind": .string("media"), "text": .string("Two videos"),
            "content": .array([
                block(0, id: "a-processing", status: "processing",
                      url: "https://api.modula.digital/v1/attachments/a-processing/content",
                      thumbnail: "/v1/attachments/a-processing/thumbnail",
                      duration: 5, byteSize: 111, width: 1080, height: 1920),
                block(1, id: "a-ready", status: "ready",
                      url: "/v1/attachments/a-ready/content",
                      thumbnail: "/v1/attachments/a-ready/thumbnail",
                      duration: 22, byteSize: 222, width: 720, height: 1280),
            ]),
        ])])
        let base = URL(string: "https://api.modula.digital")!
        let reel = try XCTUnwrap(ReelPayloadDecoder.reel(payload))
        let resolved = reel.resolvingURLs { GreenfieldMediaURLResolver.resolve($0, baseURL: base) }
        XCTAssertEqual(resolved.media?.id, "a-ready", "The decoder picks the ready video")
        XCTAssertEqual(resolved.availability, .playable)
        let attachment = try XCTUnwrap(resolved.attachment)
        XCTAssertEqual(attachment.id, "a-ready",
                       "Never the canonical first video when the selected one differs")
        XCTAssertEqual(attachment.remoteURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a-ready/content")
        XCTAssertEqual(attachment.thumbnailURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a-ready/thumbnail")
        XCTAssertNil(attachment.previewURL)
        XCTAssertEqual(attachment.duration, 22)
        XCTAssertEqual(attachment.byteSize, 222)
        XCTAssertEqual(attachment.filename, "a-ready.mp4")
        XCTAssertEqual(attachment.dimensions?.width, 720)
        XCTAssertEqual(attachment.dimensions?.height, 1280)
        let candidate = ReelLinkCandidate(reel: resolved)
        XCTAssertEqual(candidate.thumbnailURL?.absoluteString,
                       "https://api.modula.digital/v1/attachments/a-ready/thumbnail")
        XCTAssertEqual(candidate.duration, 22)
    }

    func testPlaybackStateMachine() {
        func state(hasPlayer: Bool = true, failed: Bool = false, ready: Bool = false,
                   wants: Bool = false, suspended: Bool = false, intent: Bool = false,
                   playing: Bool = false, waiting: Bool = false) -> MediaPlaybackState {
            MediaPlaybackState.resolve(
                hasPlayer: hasPlayer, failed: failed, itemReady: ready, wantsPlayback: wants,
                isSuspended: suspended, hasPlaybackIntent: intent,
                timeControlPlaying: playing, waitingForData: waiting)
        }
        XCTAssertEqual(state(hasPlayer: false), .idle)
        XCTAssertEqual(state(), .preparing)
        XCTAssertEqual(state(ready: true), .ready)
        XCTAssertEqual(state(wants: true, intent: true), .preparing,
                       "Asking to play is not playing before a frame moves")
        XCTAssertEqual(state(ready: true, wants: true, intent: true, waiting: true), .stalled)
        XCTAssertEqual(state(ready: true, wants: true, intent: true, playing: true), .playing)
        XCTAssertEqual(state(ready: true, intent: true), .paused)
        XCTAssertEqual(state(ready: true, wants: true, suspended: true, intent: true), .paused)
        XCTAssertEqual(state(failed: true, ready: true, wants: true, intent: true, playing: true), .failed)
    }

    func testFailureIsSanitised() {
        let error = NSError(domain: NSURLErrorDomain, code: -1009, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://api.modula.digital/v1/a?token=secret",
        ])
        let failure = ModulaVideoFailure(error)
        XCTAssertEqual(failure.kind, .network)
        XCTAssertEqual(failure.diagnostic, "\(NSURLErrorDomain)/-1009")
        XCTAssertFalse(failure.diagnostic.contains("secret"))
        XCTAssertFalse(failure.userMessage.contains("api.modula"))
        XCTAssertEqual(ModulaVideoFailure(nil).kind, .unknown)
    }

    func testVideoLayoutFillsPortraitAndFitsExtremeRatios() {
        // Page-shaped video fills; 9:16 no longer loses a fifth of its
        // width to the crop (2026-12-17).
        XCTAssertEqual(ReelVideoLayout.resolve(width: 1179, height: 2556), .fill)
        XCTAssertEqual(ReelVideoLayout.resolve(width: 1080, height: 1920), .fitWithBackdrop)
        XCTAssertEqual(ReelVideoLayout.resolve(width: 1080, height: 1350), .fitWithBackdrop)
        XCTAssertEqual(ReelVideoLayout.resolve(width: 1920, height: 1080), .fitWithBackdrop)
        XCTAssertEqual(ReelVideoLayout.resolve(width: nil, height: nil), .fitWithBackdrop)
        XCTAssertEqual(ReelVideoLayout.resolve(width: 0, height: 1920), .fitWithBackdrop)
    }

    func testPlaybackPresentationNeverFallsThroughToBlankPage() {
        func resolve(_ state: MediaPlaybackState, active: Bool = true, allowed: Bool = true,
                     availability: ReelVideoAvailability = .playable, enabled: Bool = true,
                     hold: Bool = false) -> ReelPlaybackPresentation {
            ReelPlaybackPresentation.resolve(isActive: active, playbackAllowed: allowed,
                videoPlaybackEnabled: enabled, availability: availability, state: state, holdPaused: hold)
        }
        XCTAssertEqual(resolve(.idle), .loading)
        XCTAssertEqual(resolve(.preparing), .loading)
        XCTAssertEqual(resolve(.stalled), .buffering)
        XCTAssertEqual(resolve(.failed), .failed)
        XCTAssertEqual(resolve(.ready), .playGlyph)
        XCTAssertEqual(resolve(.paused), .none, "a tapped pause is transient feedback, not a permanent glyph")
        XCTAssertEqual(resolve(.playing), .none)
        XCTAssertEqual(resolve(.idle, availability: .unavailable), .unavailable)
        XCTAssertEqual(resolve(.idle, availability: .processing), .processing)
        XCTAssertEqual(resolve(.idle, enabled: false), .unavailable)
        XCTAssertEqual(resolve(.idle, active: false), .none)
        XCTAssertEqual(resolve(.idle, allowed: false), .none)
        XCTAssertEqual(resolve(.ready, hold: true), .none)
    }

    func testPagingDedupeCursorHideAndLoadMore() {
        func reel(_ id: String) -> Reel {
            Reel(id: id, postID: id,
                 creator: SocialAuthor(id: "a", handle: "a", displayName: "A", avatarURL: nil),
                 media: nil, caption: nil, audio: nil, posterColor: nil,
                 engagement: PostEngagement(liked: false, saved: false, reposted: false,
                                            viewerReaction: nil, likeCount: 0, replyCount: 0,
                                            repostCount: 0, quoteCount: 0, reactionCount: 0),
                 createdAt: Date())
        }
        XCTAssertEqual(ReelPaging.deduplicated([reel("a"), reel("b"), reel("a")]).map(\.id), ["a", "b"])
        XCTAssertEqual(ReelPaging.nextCursor(requested: nil, returned: "c1", pageIsEmpty: false), "c1")
        XCTAssertNil(ReelPaging.nextCursor(requested: "c1", returned: "c1", pageIsEmpty: false))
        XCTAssertNil(ReelPaging.nextCursor(requested: nil, returned: "c1", pageIsEmpty: true))
        XCTAssertNil(ReelPaging.nextCursor(requested: nil, returned: nil, pageIsEmpty: false))

        let all = ["a", "b", "c", "d"]
        XCTAssertEqual(ReelPaging.reconciledActiveID(current: "b", allIDs: all, visibleIDs: ["a", "c", "d"]), "c",
                       "Hiding the active reel lands on the next one")
        XCTAssertEqual(ReelPaging.reconciledActiveID(current: "d", allIDs: all, visibleIDs: ["a", "b"]), "b")
        XCTAssertEqual(ReelPaging.reconciledActiveID(current: "b", allIDs: all, visibleIDs: all), "b")
        XCTAssertNil(ReelPaging.reconciledActiveID(current: "b", allIDs: all, visibleIDs: []))

        XCTAssertTrue(ReelPaging.shouldLoadMore(activeID: "c", visibleIDs: all, hasCursor: true, isLoading: false))
        XCTAssertFalse(ReelPaging.shouldLoadMore(activeID: "a", visibleIDs: all + ["e", "f"], hasCursor: true, isLoading: false))
        XCTAssertFalse(ReelPaging.shouldLoadMore(activeID: "d", visibleIDs: all, hasCursor: false, isLoading: false))
        XCTAssertFalse(ReelPaging.shouldLoadMore(activeID: "d", visibleIDs: all, hasCursor: true, isLoading: true))
    }

    func testCursorPathIsOnlyEverAServerCursor() {
        XCTAssertEqual(ReelBackendCapabilities.Paths.feed(scope: .forYou), "/v1/reels?scope=forYou")
        XCTAssertEqual(ReelBackendCapabilities.Paths.feed(scope: .following, cursor: "2026-12-14T09:00:00Z|post-1"),
                       "/v1/reels?scope=following&cursor=2026-12-14T09%3A00%3A00Z%7Cpost-1")
    }

    func testControllerLoopIsOptInAndReleaseResetsIntent() {
        let controller = ModulaVideoPlaybackController()
        XCTAssertEqual(controller.endBehavior, .pause, "Feed and stories keep pausing at the end")
        XCTAssertEqual(controller.state, .idle)
        controller.endBehavior = .loop
        controller.release()
        XCTAssertEqual(controller.state, .idle)
        XCTAssertFalse(controller.wantsPlayback)
        XCTAssertFalse(controller.hasPlaybackIntent)
        XCTAssertNil(controller.failure)
        XCTAssertNil(controller.naturalSize)
    }
}

// MARK: - Store races and cursor paging over a stubbed transport

private final class DelayedReelsProtocol: URLProtocol, @unchecked Sendable {
    /// "host|scope|cursor" → (delay seconds, body)
    nonisolated(unsafe) static var responses: [String: (Double, String)] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let scope = items.first(where: { $0.name == "scope" })?.value ?? ""
        let cursor = items.first(where: { $0.name == "cursor" })?.value ?? "first"
        let (delay, body) = Self.responses["\(url.host ?? "")|\(scope)|\(cursor)"]
            ?? (0, #"{"ok":true,"data":{"items":[]}}"#)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

@MainActor
final class ReelStoreRaceTests: XCTestCase {
    private static func page(_ ids: [String], cursor: String? = nil) -> String {
        let reels = ids.map {
            #"{"id":"\#($0)","postId":"\#($0)","author":"ana","caption":"\#($0)","createdAt":"2026-12-14T09:00:00Z","media":{"id":"a-\#($0)","kind":"video","url":"/v1/attachments/a-\#($0)/content","status":"ready","duration":10}}"#
        }
        let next = cursor.map { #","nextCursor":"\#($0)""# } ?? ""
        return #"{"ok":true,"data":{"items":[\#(reels.joined(separator: ","))]\#(next)}}"#
    }

    private func store(host: String) -> ReelStore {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DelayedReelsProtocol.self]
        return ReelStore(client: GreenfieldClient(
            baseURL: URL(string: "https://\(host)")!, transport: URLSession(configuration: config)))
    }

    func testSlowScopeNeverOverwritesTheNewerOne() async throws {
        let host = "reels-race.modula.test"
        DelayedReelsProtocol.responses = [
            "\(host)|following|first": (0.6, Self.page(["following-1"])),
            "\(host)|forYou|first": (0, Self.page(["foryou-1"])),
        ]
        let store = store(host: host)
        let slow = Task { await store.refresh(scope: .following) }
        try await Task.sleep(for: .milliseconds(100))
        await store.refresh(scope: .forYou)
        await slow.value
        XCTAssertEqual(store.scope, .forYou)
        XCTAssertEqual(store.items.map(\.id), ["foryou-1"])
        XCTAssertEqual(store.items.first?.attachment?.remoteURL?.absoluteString,
                       "https://\(host)/v1/attachments/a-foryou-1/content",
                       "Relative API URLs are resolved before playback")
    }

    func testCursorPagingAppendsDedupesAndStops() async {
        let host = "reels-cursor.modula.test"
        DelayedReelsProtocol.responses = [
            "\(host)|forYou|first": (0, Self.page(["r1", "r2"], cursor: "c1")),
            "\(host)|forYou|c1": (0, Self.page(["r2", "r3"])),
        ]
        let store = store(host: host)
        await store.refresh(scope: .forYou)
        XCTAssertEqual(store.nextCursor, "c1")
        await store.loadMore()
        XCTAssertEqual(store.items.map(\.id), ["r1", "r2", "r3"])
        XCTAssertNil(store.nextCursor)
        await store.loadMore()
        XCTAssertEqual(store.items.map(\.id), ["r1", "r2", "r3"], "No cursor, no request, no change")
    }

    func testRefreshDuringLoadMoreKeepsTheRefreshedFeed() async throws {
        let host = "reels-loadmore-race.modula.test"
        DelayedReelsProtocol.responses = ["\(host)|forYou|first": (0, Self.page(["old-1"], cursor: "c1"))]
        let store = store(host: host)
        await store.refresh(scope: .forYou)
        DelayedReelsProtocol.responses = [
            "\(host)|forYou|c1": (0.6, Self.page(["old-2"], cursor: "c2")),
            "\(host)|forYou|first": (0, Self.page(["new-1"], cursor: "n1")),
        ]
        let more = Task { await store.loadMore() }
        try await Task.sleep(for: .milliseconds(100))
        await store.refresh(scope: .forYou)
        await more.value
        XCTAssertEqual(store.items.map(\.id), ["new-1"])
        XCTAssertEqual(store.nextCursor, "n1")
        XCTAssertFalse(store.isLoadingMore)
    }
}
