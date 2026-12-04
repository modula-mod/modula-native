import Foundation
import SwiftUI
import UIKit

/// Client-side emission for the creator view-tracking ingestion contract
/// (`POST /v1/creator/impressions`, server `settings-v2/service.ts`, live in
/// production since the view-tracking foundation merged and deployed).
///
/// Contract, verbatim from the server:
/// - Body: `{ "events": [{ "kind": "post", "postId": "<post id>" },
///   { "kind": "profile", "profileId": "<profile id>" }] }`.
/// - Batching: up to 100 events per request; flush on app background, every
///   ~30 s while scrolling, or when the batch fills — never one request per
///   impression. At most 600 events per account per 5 minutes (server-enforced).
/// - When to emit: a feed post that actually became visible on screen (not
///   merely loaded off-screen), and a profile screen that actually opened.
///   At most once per (viewer, target) per session; the server dedups again.
/// - No client timestamp is accepted; `viewed_date` is the UTC date the
///   server received the event. Dedup is one view per viewer per post per
///   day, one per viewer per profile per day. Own views are skipped by the
///   server; the client skips them too so they never hit the wire.
/// - Response reports `{received, recorded, skipped, duplicates}`; the client
///   does not need it — emission is best-effort and never surfaces to UI.
///
/// Raw impressions (every serve / scroll-past, repeats included) are still
/// not recorded anywhere: `notTracked` on the insights endpoint stays
/// `["impressions"]`. Post views, profile views and reach ARE tracked now
/// (deduped, one viewer per post/profile per day).
@MainActor
final class CreatorImpressionTracker {
    static let shared = CreatorImpressionTracker()

    private struct PendingEvent: Hashable, Sendable {
        let kind: String // "post" | "profile"
        let targetID: String
    }

    private static let maxBatch = 100
    private static let maxPending = 600
    private static let flushInterval: TimeInterval = 30

    /// Session-local dedup: at most once per (viewer, target) per session.
    private var seenPostIDs = Set<String>()
    private var seenProfileIDs = Set<String>()
    private var pending: [PendingEvent] = []
    private var flushTimer: Timer?
    private var flushing = false
    private weak var environment: AppEnvironment?

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.flush() }
        }
    }

    /// A feed post became visible on screen. Call from the shared feed card's
    /// `onAppear` — visibility, not mere loading.
    func recordPost(_ postID: String, isOwn: Bool, app: AppEnvironment) {
        guard !isOwn, app.auth.isSignedIn else { return }
        environment = app
        guard seenPostIDs.insert(postID).inserted else { return }
        enqueue(PendingEvent(kind: "post", targetID: postID))
    }

    /// A profile screen actually opened. The caller passes the loaded
    /// profile's id (not the route handle) and skips its own profile and
    /// visitor-preview sessions.
    func recordProfile(_ profileID: String, isOwn: Bool, previewingAsVisitor: Bool, app: AppEnvironment) {
        guard !isOwn, !previewingAsVisitor, app.auth.isSignedIn else { return }
        environment = app
        guard seenProfileIDs.insert(profileID).inserted else { return }
        enqueue(PendingEvent(kind: "profile", targetID: profileID))
    }

    private func enqueue(_ event: PendingEvent) {
        pending.append(event)
        // The server caps at 600 events per account per 5 minutes; drop the
        // oldest rather than growing without bound when flushes keep failing.
        if pending.count > Self.maxPending {
            pending.removeFirst(pending.count - Self.maxPending)
        }
        if pending.count >= Self.maxBatch {
            Task { await flush() }
        } else {
            startTimerIfNeeded()
        }
    }

    /// Flushes the pending batch (up to 100 events per request). Never throws
    /// and never surfaces to UI: on failure the batch stays queued for the
    /// next flush — re-sending is safe, the server dedups.
    func flush() async {
        guard let app = environment, app.auth.isSignedIn, !flushing, !pending.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        while !pending.isEmpty {
            let batch = Array(pending.prefix(Self.maxBatch))
            let body = JSONValue.object(["events": .array(batch.map { event in
                if event.kind == "post" {
                    return JSONValue.object(["kind": .string("post"), "postId": .string(event.targetID)])
                }
                return JSONValue.object(["kind": .string("profile"), "profileId": .string(event.targetID)])
            })])
            do {
                _ = try await app.client.authenticatedJSON("POST", path: "/v1/creator/impressions", body: body)
                pending.removeFirst(min(batch.count, pending.count))
            } catch {
                return
            }
        }
        stopTimerIfIdle()
    }

    private func startTimerIfNeeded() {
        guard flushTimer == nil else { return }
        flushTimer = Timer.scheduledTimer(withTimeInterval: Self.flushInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.flush() }
        }
    }

    private func stopTimerIfIdle() {
        if pending.isEmpty {
            flushTimer?.invalidate()
            flushTimer = nil
        }
    }
}
