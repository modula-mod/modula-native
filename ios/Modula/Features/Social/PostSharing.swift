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
            lines.append("— @\(author.handle) on Modula")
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

    private static func share(_ post: SocialPost, app: AppEnvironment, method: Method) {
        // A preference never outranks an audience: anything that is not
        // established public goes to the shared sheet, which re-checks
        // and explains, rather than a silent copy or the system sheet.
        guard post.visibility == .public else {
            app.navigation.presented = .universalShare(.post(
                id: post.id, authorName: post.author?.displayName,
                excerpt: post.text, hasMedia: !post.media.isEmpty))
            return
        }
        switch method {
        case .copyLink:
            UIPasteboard.general.string = post.shareURL.absoluteString
            ModulaHapticTexture.play(.share)
            app.navigation.flash("Link copied", symbol: "link")
        case .systemSheet:
            presentSystemSheet(items: [shareText(for: post)])
            ModulaHapticTexture.play(.share)
        case .modulaSheet:
            ModulaHapticTexture.play(.share)
            app.navigation.presented = .universalShare(.post(
                id: post.id,
                authorName: post.author?.displayName,
                excerpt: post.text,
                hasMedia: !post.media.isEmpty
            ))
        }
        Task { await app.postActions.recordShare(post) }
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
