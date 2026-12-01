import SwiftUI

/// Drafts widget — count of unfinished drafts + the latest draft's preview
/// with a "Resume" affordance.
///
/// Data (on-device first, no new permissions/backend): `AppEnvironment.drafts`
/// (`DraftStore`, `@MainActor @Observable`). `allPreviews` is local-first
/// (PrivateFileStore + UserDefaults, server sync when enabled), sorted
/// latest-first. Each preview carries id, kind (post / inMail / story),
/// preview text and lastEdited.
///
/// Size: Medium only (needs room for a title line).
/// Tap resumes the latest draft in its composer (handled in
/// `BoardView.resumeLatestDraft`, which mirrors `DraftsView.continueDraft`).
/// Empty state: "No drafts — start something" (tap opens the drafts library).
struct BoardDraftsFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    /// Latest-first previews from the local draft store (nil app -> empty).
    private var previews: [(id: String, kind: DraftKind, preview: String, lastEdited: Date)] {
        app?.drafts.allPreviews ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            BoardFaceHeader(
                title: "Drafts",
                symbol: "doc.text.fill",
                trailing: previews.isEmpty ? nil : "\(previews.count)"
            )
            if let latest = previews.first {
                Text(latest.preview)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Text(kindLabel(latest.kind))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(latest.lastEdited, format: .relative(presentation: .named))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Label("Resume", systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.modulaPrimaryFill)
                }
                .accessibilityLabel("Resume latest draft, \(kindLabel(latest.kind))")
            } else {
                Text("No drafts — start something")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(BoardMetrics.padding)
    }

    private func kindLabel(_ kind: DraftKind) -> String {
        switch kind {
        case .post: "Post"
        case .inMail: "Mail"
        case .story: "Story"
        }
    }
}
