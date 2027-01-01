import SwiftUI

struct ModulaReactionItem<ID: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    let id: ID
    var title: String
    var systemImage: String
    var count: Int?
    var isEnabled = true
}

struct ModulaReactionSelection<ID: Hashable & Sendable>: Equatable, Sendable {
    private(set) var selectedID: ID?

    init(_ selectedID: ID? = nil) { self.selectedID = selectedID }

    @discardableResult
    mutating func replace(with id: ID?) -> ID? {
        let previous = selectedID
        selectedID = id
        return previous
    }

    mutating func toggle(_ id: ID) { selectedID = selectedID == id ? nil : id }
}

enum ModulaReactionGesture {
    static func itemIndex(
        at x: CGFloat,
        itemCount: Int,
        itemWidth: CGFloat,
        spacing: CGFloat,
        leadingInset: CGFloat = 0
    ) -> Int? {
        guard itemCount > 0, itemWidth > 0 else { return nil }
        let local = x - leadingInset
        guard local >= 0 else { return nil }
        let stride = itemWidth + spacing
        let index = Int(local / stride)
        guard index >= 0, index < itemCount else { return nil }
        let withinItem = local - CGFloat(index) * stride
        return withinItem <= itemWidth ? index : nil
    }
}

struct ModulaReactionBar<ID: Hashable & Sendable>: View {
    let items: [ModulaReactionItem<ID>]
    var selectedID: ID?
    var compact = false
    var maximumVisibleItems = 6
    var onSelect: (ID?) -> Void
    var onOverflow: (() -> Void)?

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var highlightedID: ID?
    @State private var lastHapticID: ID?

    private var visibleItems: [ModulaReactionItem<ID>] { Array(items.prefix(maximumVisibleItems)) }
    private var itemWidth: CGFloat { compact ? 38 : 46 }
    private let itemSpacing: CGFloat = 4
    private let horizontalInset: CGFloat = 8

    var body: some View {
        HStack(spacing: itemSpacing) {
            ForEach(visibleItems) { item in reactionButton(item) }
            // No handler, no ellipsis: truncated items alone used to draw
            // a "More reactions" button that did nothing.
            if let onOverflow {
                Button(action: onOverflow) {
                    Image(systemName: "ellipsis")
                        .frame(width: itemWidth, height: ModulaLayout.minimumTouch)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More reactions")
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.vertical, compact ? 4 : 6)
        .modulaGlass(in: Capsule(), interactive: false, specular: true)
        .overlay { if reduceTransparency { Capsule().stroke(.primary.opacity(0.18)) } }
        .gesture(scrubGesture)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reactions")
        .accessibilityIdentifier("modula.reaction.bar")
        .onAppear {
            highlightedID = selectedID
            HapticEngine.shared.play(.contextOpened)
        }
        .onChange(of: selectedID) { _, value in highlightedID = value }
    }

    private func reactionButton(_ item: ModulaReactionItem<ID>) -> some View {
        let highlighted = highlightedID == item.id
        let selected = selectedID == item.id
        return Button {
            commit(item.id)
        } label: {
            VStack(spacing: 1) {
                Image(systemName: item.systemImage)
                    .font(.system(size: highlighted ? (compact ? 19 : 23) : (compact ? 17 : 20), weight: .semibold))
                    .symbolVariant(selected ? .fill : .none)
                if let count = item.count, count > 0, !compact {
                    Text(ModulaCountFormat.compact(count) ?? "")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(highlighted || selected ? app.appearance.liveAccent : .primary)
            .frame(width: itemWidth, height: compact ? 42 : 52)
            .background((highlighted ? app.appearance.liveAccent.opacity(0.14) : .clear), in: Capsule())
            .scaleEffect(highlighted && !reduceMotion ? 1.08 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.count.map { "\($0)" } ?? "")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard let index = ModulaReactionGesture.itemIndex(
                    at: value.location.x,
                    itemCount: visibleItems.count,
                    itemWidth: itemWidth,
                    spacing: itemSpacing,
                    leadingInset: horizontalInset
                ) else { return }
                let item = visibleItems[index]
                guard item.isEnabled, highlightedID != item.id else { return }
                highlightedID = item.id
                if lastHapticID != item.id {
                    lastHapticID = item.id
                    HapticEngine.shared.play(.reactionChanged)
                }
            }
            .onEnded { _ in
                if let highlightedID { commit(highlightedID) }
                lastHapticID = nil
            }
    }

    private func commit(_ id: ID) {
        let replacement: ID? = selectedID == id ? nil : id
        highlightedID = replacement
        HapticEngine.shared.play(.reactionCommitted)
        onSelect(replacement)
    }
}

// MARK: - Shared emoji reaction strip + summary

/// One emoji option in a reaction strip (`id` is what the caller applies; usually the emoji itself
/// or a server reaction type).
struct ModulaEmojiReactionOption: Identifiable, Hashable, Sendable {
    let id: String
    let emoji: String
    let title: String
}

/// Round 62: THE reaction picker. Post cards (long-press the heart), the comments sheet
/// (long-press a comment), Reels (long-press Like) and chat (hold a message) all use this one
/// component, with the same Apple emoji rendering (`MessageEmojiLabel`, proper size, soft shadow).
///
/// Motion: one entrance stagger, a press scale, and a small lift on the hovered emoji. Nothing
/// is tied to the finger's continuous position any more (the old dock magnification fed the
/// measured slot frames back into its own scale, so every emoji jittered while the bar was
/// held). Reduce Motion: no stagger, no lift; the hovered emoji only gets a fill.
struct ModulaReactionPicker: View {
    let options: [ModulaEmojiReactionOption]
    var selectedID: String? = nil
    var hoveredID: String? = nil
    var emojiSize: CGFloat = 28
    var slotWidth: CGFloat = 44
    /// Named coordinate space used for `onFrame` (scrub hit-testing); nil skips measuring.
    var coordinateSpace: String? = nil
    var onFrame: ((String, CGRect) -> Void)? = nil
    var onPick: (ModulaEmojiReactionOption) -> Void
    /// Shows the trailing "+" (full emoji grid). Nil hides it.
    var onMore: (() -> Void)? = nil
    /// The write behind a pick will pause (a primary-only reaction
    /// while a non-primary identity is acting). The pick is still
    /// delivered so the caller can explain it, but it gets no
    /// confirmation haptic for a reaction that will not happen.
    var paused = false

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var appeared = false

    static let moreID = "+"
    /// Height of the glass pill (slots + padding), for presenters that position it.
    static let height: CGFloat = 52

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                slot(id: option.id, index: index, title: option.title) {
                    Button {
                        if !paused { HapticEngine.shared.play(.reactionSelect) }
                        onPick(option)
                    } label: {
                        MessageEmojiLabel(emoji: option.emoji, fontSize: emojiSize)
                            .shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
                            .frame(width: slotWidth, height: 44)
                            .background {
                                if selectedID == option.id || (calm && hoveredID == option.id) {
                                    Circle().fill(Color.primary.opacity(0.14)).frame(width: 40, height: 40)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.86, haptic: nil))
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(selectedID == option.id ? .isSelected : [])
                }
            }
            if let onMore {
                slot(id: Self.moreID, index: options.count, title: "More") {
                    Button {
                        HapticEngine.shared.play(.contextOpen)
                        onMore()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(0.1), in: Circle())
                            .frame(width: slotWidth, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.86, haptic: nil))
                    .accessibilityLabel("More reactions")
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .modulaGlass(in: Capsule())
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        // The presenter plays the open haptic (once); picks play `.reactionSelect`.
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reactions")
    }

    @ViewBuilder
    private func slot<Content: View>(id: String, index: Int, title: String, @ViewBuilder content: () -> Content) -> some View {
        let hovered = hoveredID == id
        content()
            // Measured BEFORE any transform, so hit-testing never moves with the visuals.
            .background {
                if let coordinateSpace, let onFrame {
                    Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(coordinateSpace)) } action: { onFrame(id, $0) }
                }
            }
            .scaleEffect(hovered && !calm ? 1.22 : 1, anchor: .bottom)
            .offset(y: hovered && !calm ? -8 : 0)
            .animation(calm ? nil : .snappy(duration: 0.16), value: hovered)
            // One entrance stagger, then nothing moves on its own.
            .scaleEffect(appeared || calm ? 1 : 0.4)
            .opacity(appeared || calm ? 1 : 0)
            .animation(calm ? nil : .spring(response: 0.32, dampingFraction: 0.72).delay(Double(index) * 0.025), value: appeared)
            .overlay(alignment: .top) {
                if hovered {
                    Text(title)
                        .font(.caption2.weight(.semibold))
                        .fixedSize()
                        .padding(.horizontal, ModulaSpacing.xs)
                        .padding(.vertical, ModulaSpacing.xxs)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .offset(y: calm ? -30 : -46)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .zIndex(hovered ? 2 : 0)
    }
}

/// Shared reaction summary: up to three top emoji plus the total count.
/// On media it keeps its glass backing so it stays readable over a
/// picture; on the page it is plain -- Andrei, 2026-12-16: no
/// background, no border in post -- so no capsule and no circle behind
/// or around an emoji, and the emoji sit side by side instead of
/// stacked over each other.
struct ModulaReactionSummaryLabel: View {
    let emojis: [String]
    let count: Int
    var onMedia = false

    @ViewBuilder
    var body: some View {
        if onMedia {
            label.modulaGlass(in: Capsule(), interactive: true)
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 5) {
            HStack(spacing: onMedia ? -6 : 2) {
                ForEach(Array(emojis.prefix(3).enumerated()), id: \.element) { index, emoji in
                    Text(emoji)
                        .font(.system(size: 12))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(onMedia ? Color.black.opacity(0.4) : Color.clear))
                        .overlay(Circle().strokeBorder(onMedia ? Color.white.opacity(0.18) : Color.clear, lineWidth: 0.5))
                        .zIndex(Double(3 - index))
                }
            }
            if EngagementPreferences.shared.showCounts, let text = ModulaCountFormat.compact(count) {
                Text(text)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(onMedia ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .contentTransition(.numericText(value: Double(count)))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.leading, ModulaSpacing.xxs)
        .padding(.trailing, ModulaSpacing.xs)
        // Plain on the page, but still a real 44 pt target.
        .frame(minHeight: onMedia ? 28 : 44)
        .contentShape(Rectangle())
    }
}
