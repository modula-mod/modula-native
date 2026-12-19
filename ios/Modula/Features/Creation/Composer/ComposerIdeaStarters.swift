import SwiftUI

/// Round 17: "Need an idea?" starters under an empty post. Tap one to start the post with it,
/// shuffle for a new set (the die spins), or hide them for good. Local only, no server needed.
enum ComposerIdeaBank {
    static let hiddenKey = "compose.ideaStarters.hidden.v1"
    static let setSize = 3

    struct Idea: Hashable, Identifiable {
        let symbol: String
        let title: String
        /// Text the post starts with; ends with a space so you can keep typing.
        let starter: String
        var id: String { title }
    }

    static let all: [Idea] = [
        Idea(symbol: "lightbulb", title: "Today I learned", starter: "Today I learned "),
        Idea(symbol: "sparkles", title: "Small win", starter: "Small win today: "),
        Idea(symbol: "questionmark.bubble", title: "Ask your followers", starter: "Quick question: "),
        Idea(symbol: "book", title: "Reading now", starter: "Currently reading "),
        Idea(symbol: "music.note", title: "On repeat", starter: "On repeat this week: "),
        Idea(symbol: "fork.knife", title: "What I ate", starter: "Best thing I ate this week: "),
        Idea(symbol: "camera", title: "Photo story", starter: "The story behind this photo: "),
        Idea(symbol: "hand.thumbsup", title: "Recommend something", starter: "Honest recommendation: "),
        Idea(symbol: "calendar", title: "This weekend", starter: "This weekend I'm "),
        Idea(symbol: "heart", title: "Grateful for", starter: "Grateful for "),
        Idea(symbol: "hammer", title: "Building", starter: "Working on something new: "),
        Idea(symbol: "map", title: "Been somewhere", starter: "Just got back from ")
    ]

    /// A stable set for a given shuffle seed: `setSize` distinct ideas, rotating through the bank.
    static func set(seed: Int) -> [Idea] {
        let count = all.count
        guard count > 0 else { return [] }
        let start = ((seed % count) + count) % count * setSize % count
        return (0..<min(setSize, count)).map { all[(start + $0) % count] }
    }
}

struct ComposerIdeaStarters: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ComposerIdeaBank.hiddenKey) private var hidden = false
    @State private var seed = Calendar.current.component(.weekday, from: .now)
    @State private var spin = 0.0
    /// True when the view sits inside the composer's one bar (its
    /// ideas face): a single row of the same chips, shuffle and hide,
    /// without the block's own header and glass.
    var railStyle = false
    var onPick: (String) -> Void

    var body: some View {
        if !hidden {
            if railStyle {
                railBody
            } else {
                blockBody
            }
        }
    }

    private var blockBody: some View {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(spacing: ModulaSpacing.xs) {
                    Text("Need an idea?")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(action: shuffle) {
                        Image(systemName: "dice")
                            .font(.footnote.weight(.semibold))
                            .rotationEffect(.degrees(spin))
                            .frame(width: 32, height: 32)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show other ideas")
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { hidden = true }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide idea starters")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ModulaSpacing.xs) {
                        ForEach(Array(ComposerIdeaBank.set(seed: seed).enumerated()), id: \.element.id) { index, idea in
                            Button {
                                HapticEngine.shared.play(.selection)
                                onPick(idea.starter)
                            } label: {
                                Label(idea.title, systemImage: idea.symbol)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .fixedSize()
                                    .padding(.horizontal, ModulaSpacing.sm)
                                    .frame(minHeight: 36)
                                    .modulaGlass(in: Capsule(), interactive: true)
                            }
                            .buttonStyle(.plain)
                            .transition(chipTransition(index))
                            .accessibilityHint("Starts your post with “\(idea.starter.trimmingCharacters(in: .whitespaces))”")
                        }
                    }
                    .padding(.vertical, ModulaSpacing.hairline)
                }
                .scrollClipDisabled()
                .scrollDismissesKeyboard(.never)
            }
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("compose.ideaStarters")
    }

    /// One row for the composer's bar: the same chips, shuffle and
    /// hide as the block, without its header — the bar's lightbulb
    /// face already says what these are, and the bar itself is the
    /// one glass capsule.
    private var railBody: some View {
        HStack(spacing: ModulaSpacing.xs) {
            ForEach(Array(ComposerIdeaBank.set(seed: seed).enumerated()), id: \.element.id) { _, idea in
                Button {
                    HapticEngine.shared.play(.selection)
                    onPick(idea.starter)
                } label: {
                    Label(idea.title, systemImage: idea.symbol)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, ModulaSpacing.sm)
                        .frame(minHeight: 36)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Starts your post with “\(idea.starter.trimmingCharacters(in: .whitespaces))”")
            }
            Button(action: shuffle) {
                Image(systemName: "dice")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(spin))
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show other ideas")
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { hidden = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide idea starters")
        }
    }

    private func chipTransition(_ index: Int) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .scale(scale: 0.85).combined(with: .opacity).animation(.spring(response: 0.36, dampingFraction: 0.78).delay(Double(index) * 0.05)),
            removal: .opacity.animation(.easeOut(duration: 0.12))
        )
    }

    private func shuffle() {
        HapticEngine.shared.play(.lightImpact)
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.7)) {
            seed += 1
            spin += reduceMotion ? 0 : 360
        }
    }
}
