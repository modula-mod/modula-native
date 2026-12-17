import SwiftUI
import UIKit

/// One place that decides *how* a post is shared, following Settings → Sharing:
/// - "Copy link instead of opening sheet" copies the link and confirms with a banner.
/// - "Prefer system share sheet" opens the iOS share sheet.
/// - Otherwise Modula's own share sheet (send in Messages, copy, etc.) opens.
/// "Include @handle in share text" adds the author's handle to the shared text.
@MainActor
enum PostSharing {
    enum Method: Equatable { case copyLink, systemSheet, modulaSheet }

    static func method(
        copyAsLink: Bool = ModulaPreferences.shareCopiesLink,
        preferSystemSheet: Bool = ModulaPreferences.sharePrefersSystemSheet
    ) -> Method {
        if copyAsLink { return .copyLink }
        return preferSystemSheet ? .systemSheet : .modulaSheet
    }

    static func shareText(for post: SocialPost, includeHandle: Bool = ModulaPreferences.shareIncludesHandle) -> String {
        var lines: [String] = []
        if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            lines.append(text.count > 180 ? String(text.prefix(177)) + "…" : text)
        }
        if includeHandle, let author = post.author, !author.handle.isEmpty {
            lines.append("— @\(author.handle) on modula")
        }
        lines.append(post.shareURL.absoluteString)
        return lines.joined(separator: "\n")
    }

    /// The Send (paper-plane) button: always a real share sheet (Modula chats, Copy Link,
    /// System Share), never a silent copy. The "Link copied" toast belongs to Copy Link only.
    static func send(_ post: SocialPost, app: AppEnvironment) {
        share(post, app: app, method: method(copyAsLink: false))
    }

    static func share(_ post: SocialPost, app: AppEnvironment) {
        share(post, app: app, method: method())
    }

    // MARK: The one checked gate

    /// The audience decision for a SERVER copy, pure so tests pin it.
    /// Only an established public post is a link; followers and private
    /// are known restrictions, unknown and a failed read establish
    /// nothing at all.
    static func access(serverPost: SocialPost?) -> ShareAccess {
        switch serverPost?.visibility {
        case .public: .link
        case .followers:
            .restricted("This post is for followers only, so modula will not turn it into a link or a QR code.")
        case .private:
            .restricted("This post is private, so modula will not turn it into a link or a QR code.")
        case .unknown, nil:
            .unavailable("modula could not check who can see this post, so no link was made.")
        }
    }

    /// Re-reads the post from the server and decides on that raw copy
    /// alone. A locally cached visibility is never trusted for a copy,
    /// a message, the system sheet or an export — and neither is the
    /// merged store copy, which keeps a cached audience when the fresh
    /// payload omits one.
    static func checked(postID: String, app: AppEnvironment) async -> (post: SocialPost?, access: ShareAccess) {
        let post = try? await app.postActions.loadServerPost(id: postID)
        return (post, access(serverPost: post))
    }

    static func payload(for post: SocialPost) -> SharePayload {
        .post(id: post.id, authorName: post.author?.displayName,
              excerpt: post.text, hasMedia: !post.media.isEmpty)
    }

    static func presentSheet(postID: String, known: SocialPost? = nil, app: AppEnvironment) {
        app.navigation.presented = .universalShare(
            known.map(payload(for:)) ?? .post(id: postID, authorName: nil, excerpt: nil, hasMedia: false))
    }

    /// Runs `perform` with the SERVER post only when that copy is public.
    /// Anything else opens the shared sheet, which re-checks and explains
    /// in plain words; nothing is copied, sent or exported on the way.
    static func ifPublic(postID: String, known: SocialPost? = nil, app: AppEnvironment,
                         otherwise: (@MainActor (ShareAccess) -> Void)? = nil,
                         perform: @escaping @MainActor (SocialPost) -> Void) {
        Task { @MainActor in
            let (post, access) = await checked(postID: postID, app: app)
            guard access.allowsLink, let post else {
                // A caller already inside a sheet or cover explains
                // locally; the root presentation would be swallowed.
                if let otherwise { otherwise(access) }
                else { presentSheet(postID: postID, known: known, app: app) }
                return
            }
            perform(post)
        }
    }

    static func ifPublic(_ post: SocialPost, app: AppEnvironment,
                         otherwise: (@MainActor (ShareAccess) -> Void)? = nil,
                         perform: @escaping @MainActor (SocialPost) -> Void) {
        ifPublic(postID: post.id, known: post, app: app, otherwise: otherwise, perform: perform)
    }

    /// A viewer gate: established content runs, a post attachment is
    /// re-checked, blocked content was never offered an action.
    static func run(_ gate: ShareGate, app: AppEnvironment,
                    otherwise: (@MainActor (ShareAccess) -> Void)? = nil,
                    perform: @escaping @MainActor () -> Void) {
        switch gate {
        case .established, .ownFile: perform()
        case .post(let id): ifPublic(postID: id, app: app, otherwise: otherwise) { _ in perform() }
        case .blocked: break
        }
    }

    /// The shared-sheet payload that explains a refused gate locally.
    static func explanation(for gate: ShareGate) -> SharePayload? {
        if case .post(let id) = gate {
            return .post(id: id, authorName: nil, excerpt: nil, hasMedia: true)
        }
        return nil
    }

    /// Copy Link, everywhere: checked first, confirmed only when copied.
    static func copyLink(postID: String, known: SocialPost? = nil, app: AppEnvironment,
                         confirmation: String = "Link copied") {
        ifPublic(postID: postID, known: known, app: app) { post in
            UIPasteboard.general.string = post.shareURL.absoluteString
            HapticEngine.shared.play(.confirmation)
            app.navigation.flash(confirmation, symbol: "link")
        }
    }

    static func copyLink(_ post: SocialPost, app: AppEnvironment, confirmation: String = "Link copied") {
        copyLink(postID: post.id, known: post, app: app, confirmation: confirmation)
    }

    private static func share(_ post: SocialPost, app: AppEnvironment, method: Method) {
        // A preference never outranks an audience, and a cached public
        // visibility is not an audience: a silent copy or the system
        // sheet waits for the server copy, and the shared sheet checks
        // for itself.
        switch method {
        case .modulaSheet:
            ModulaHapticTexture.play(.share)
            presentSheet(postID: post.id, known: post, app: app)
            Task { await app.postActions.recordShare(post) }
        case .copyLink:
            ifPublic(post, app: app) { server in
                UIPasteboard.general.string = server.shareURL.absoluteString
                ModulaHapticTexture.play(.share)
                app.navigation.flash("Link copied", symbol: "link")
                Task { await app.postActions.recordShare(server) }
            }
        case .systemSheet:
            ifPublic(post, app: app) { server in
                presentSystemSheet(items: [shareText(for: server)])
                ModulaHapticTexture.play(.share)
                Task { await app.postActions.recordShare(server) }
            }
        }
    }

    /// Whether a system sheet could be presented right now. Callers whose
    /// sheet follows a server mutation (Finance share links rotate on the
    /// server first) check this before mutating anything.
    static var canPresentSystemSheet: Bool { topViewController() != nil }

    /// True only when a presenter existed and presentation was requested.
    /// Presentation is not sharing: the person may still cancel the sheet.
    /// onComplete runs when the sheet finishes (or immediately if it cannot be shown), so
    /// callers sharing a temporary file can delete it instead of leaving a copy behind.
    @discardableResult
    static func presentSystemSheet(items: [Any], onComplete: (() -> Void)? = nil) -> Bool {
        guard let presenter = topViewController() else { onComplete?(); return false }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete?() }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
        return true
    }

    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

extension AppEnvironment {
    /// The signed-in person as a share payload: the loaded identity when
    /// there is one, otherwise the account handle, otherwise nothing.
    var ownIdentitySharePayload: SharePayload {
        let profile = profile.ownProfile
        return .myIdentity(
            handle: profile?.handle.isEmpty == false ? profile?.handle : auth.account?.primaryHandle,
            displayName: profile?.displayName ?? auth.account?.displayName,
            avatarURL: profile?.avatarURL)
    }
}
