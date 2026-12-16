import SwiftUI

/// Round 15: how complete your profile is, and the one next thing to add.
/// Own profile only, on this iPhone; hides itself at 100 % or when dismissed.
struct ProfileStrength: Equatable, Sendable {
    enum Step: String, CaseIterable, Sendable {
        case photo, cover, bio, headline, link, firstPost

        var title: String {
            switch self {
            case .photo: "Add an identity photo"
            case .cover: "Add a cover"
            case .bio: "Write a short bio"
            case .headline: "Add a headline"
            case .link: "Add a link"
            case .firstPost: "Share your first post"
            }
        }

        var symbol: String {
            switch self {
            case .photo: "person.crop.circle.badge.plus"
            case .cover: "photo.on.rectangle"
            case .bio: "text.quote"
            case .headline: "textformat"
            case .link: "link"
            case .firstPost: "square.and.pencil"
            }
        }
    }

    let done: Set<Step>

    var missing: [Step] { Step.allCases.filter { !done.contains($0) } }
    var fraction: Double { Double(done.count) / Double(Step.allCases.count) }
    var percent: Int { Int((fraction * 100).rounded()) }
    var isComplete: Bool { missing.isEmpty }
    var next: Step? { missing.first }

    static func evaluate(hasAvatar: Bool, hasCover: Bool, bio: String, headline: String?,
                         hasLink: Bool, postCount: Int) -> ProfileStrength {
        var done = Set<Step>()
        if hasAvatar { done.insert(.photo) }
        if hasCover { done.insert(.cover) }
        if !bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { done.insert(.bio) }
        if let headline, !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { done.insert(.headline) }
        if hasLink { done.insert(.link) }
        if postCount > 0 { done.insert(.firstPost) }
        return ProfileStrength(done: done)
    }

    static func evaluate(_ profile: ModulaProfile) -> ProfileStrength {
        evaluate(hasAvatar: profile.avatarURL != nil,
                 hasCover: profile.coverURL != nil,
                 bio: profile.bio,
                 headline: profile.headline,
                 hasLink: profile.website != nil || !profile.links.isEmpty,
                 postCount: profile.postCount)
    }
}

struct ProfileStrengthCard: View {
    let strength: ProfileStrength
    var onAction: (ProfileStrength.Step) -> Void
    var onDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownFraction: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .center, spacing: ModulaSpacing.sm) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.12), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: shownFraction)
                        .stroke(Color.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(verbatim: "\(strength.percent)%")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .contentTransition(.numericText())
                }
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(verbatim: "Identity \(strength.percent)% complete")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(strength.missing.count) to go — identities with a photo and bio get more follows.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide identity checklist")
                .accessibilityIdentifier("profile.strength.dismiss")
            }

            // The remaining steps as chips; the first one is the call to action.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: ModulaSpacing.xs) { chips }
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) { chips }
            }
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Identity \(strength.percent) percent complete")
        .accessibilityIdentifier("profile.strength")
        .onAppear { animate(to: strength.fraction, delay: 0.2) }
        .onChange(of: strength.fraction) { _, value in animate(to: value, delay: 0) }
    }

    @ViewBuilder private var chips: some View {
        ForEach(Array(strength.missing.prefix(3).enumerated()), id: \.element) { index, step in
            if index == 0 {
                Button { onAction(step) } label: {
                    Label(step.title, systemImage: step.symbol)
                        .font(.footnote.weight(.semibold))
                        .fixedSize()
                        .padding(.horizontal, ModulaSpacing.sm)
                        .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .accessibilityIdentifier("profile.strength.next.\(step.rawValue)")
            } else {
                Button { onAction(step) } label: {
                    Label(step.title, systemImage: step.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, ModulaSpacing.sm)
                        .frame(minHeight: 36)
                        .modulaGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.strength.step.\(step.rawValue)")
            }
        }
    }

    private func animate(to value: Double, delay: Double) {
        if ModulaEffectGate.reduceMotion(reduceMotion) {
            shownFraction = value
        } else {
            withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(delay)) { shownFraction = value }
        }
    }
}

/// Round 15 speed: remembers the last "followed by" result so body passes don't recompute it.
/// A plain reference box (not observed), so reading/writing it never invalidates the view.
@MainActor
final class ProfileMutualsMemo {
    struct Key: Equatable {
        let mine: Int
        let mineLast: ProfileID?
        let theirs: Int
        let theirsFirst: ProfileID?
        let theirsLast: ProfileID?
        let viewer: String
    }

    private var key: Key?
    private var cached: [ModulaProfile] = []
    private(set) var computeCount = 0

    func value(for key: Key, compute: () -> [ModulaProfile]) -> [ModulaProfile] {
        if key == self.key { return cached }
        computeCount += 1
        cached = compute()
        self.key = key
        return cached
    }
}
