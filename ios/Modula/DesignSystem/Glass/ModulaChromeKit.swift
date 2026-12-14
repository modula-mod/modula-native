import SwiftUI

// Round 22: one component per piece of chrome. Before this round every screen drew its own
// close "xmark", search-clear button and floating "jump" pill; they now all come from here,
// next to `ModulaSheetHandle` (the one grabber) in ModulaSheet.swift.

// MARK: - Close button

/// The close button's press and target rules, as pure values so the
/// 2026-12-14 phone fault stays pinned: interactive Liquid Glass on the
/// button's label ballooned the sidebar X to well over its resting size
/// and swallowed taps outright (the same failure ProfileComponents had
/// already recorded for its QR button), and a quarter-turn spin was
/// stacked on top of it. The glass stays; its own touch interaction
/// does not. One subtle shrink is the whole press feedback.
enum ModulaCloseButtonMetrics {
    /// Never `Glass.interactive()` on a close button: the system glass
    /// expansion is the balloon Andrei filmed, and it competes with the
    /// Button for the tap.
    static let glassIsInteractive = false
    static let minimumHitTarget: CGFloat = 44
    static let pressedScale: CGFloat = 0.94

    static func hitTarget(visualSize: CGFloat) -> CGFloat {
        max(visualSize, minimumHitTarget)
    }

    static func scale(isPressed: Bool, reduceMotion: Bool) -> CGFloat {
        isPressed && !reduceMotion ? pressedScale : 1
    }
}

/// THE close / dismiss button. `.glass` is the floating Liquid Glass circle (media viewers,
/// full-screen chrome), `.toolbar` is the bare glyph for a navigation bar (the system draws the
/// glass there), `.inline` is the small glyph in banners and cards (still a 44pt target).
/// With no `action` it calls the environment's `dismiss`.
struct ModulaCloseButton: View {
    enum Style: Sendable { case glass, toolbar, inline }

    var title = "Close"
    var size: CGFloat = 44
    var style: Style = .glass
    var tint: Color? = nil
    var foreground: Color? = nil
    var identifier: String? = nil
    var action: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            if let action { action() } else { dismiss() }
        } label: {
            label
        }
        .buttonStyle(ModulaCloseButtonStyle())
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: "xmark") }
        .modifier(ModulaOptionalIdentifier(identifier: identifier))
    }

    @ViewBuilder private var label: some View {
        switch style {
        case .glass:
            glyph(.system(size: max(11, size * 0.38), weight: .semibold))
                .frame(width: size, height: size)
                // Non-interactive glass (see ModulaCloseButtonMetrics):
                // interactive glass ballooned on press and ate the tap.
                .modulaGlass(in: Circle(), interactive: ModulaCloseButtonMetrics.glassIsInteractive,
                             tint: tint, specular: true)
                // The drawn circle may be smaller than a finger; the
                // target never is.
                .frame(width: ModulaCloseButtonMetrics.hitTarget(visualSize: size),
                       height: ModulaCloseButtonMetrics.hitTarget(visualSize: size))
                .contentShape(Circle())
        case .toolbar:
            glyph(.body.weight(.semibold))
                .frame(minWidth: 32, minHeight: 32)
                .contentShape(Rectangle())
        case .inline:
            glyph(.caption.weight(.bold))
                .frame(width: max(size, 28), height: max(size, 28))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    @ViewBuilder private func glyph(_ font: Font) -> some View {
        let image = Image(systemName: "xmark").font(font)
        if let foreground { image.foregroundStyle(foreground) } else { image }
    }
}

/// Press feedback shared by every close button: one small shrink, no
/// spin and no expansion. Reduce Motion keeps only a dim.
struct ModulaCloseButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let calm = ModulaEffectGate.reduceMotion(reduceMotion)
        configuration.label
            .scaleEffect(ModulaCloseButtonMetrics.scale(isPressed: configuration.isPressed,
                                                         reduceMotion: calm))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(calm ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Applies an accessibility identifier only when one is given, so a caller's own outer
/// `.accessibilityIdentifier` is never shadowed by a generic default.
struct ModulaOptionalIdentifier: ViewModifier {
    var identifier: String?
    func body(content: Content) -> some View {
        if let identifier { content.accessibilityIdentifier(identifier) } else { content }
    }
}

// MARK: - Clear-field button

/// THE "clear this field" button for every search / text field. Shows only while `isVisible`,
/// pops in with a scale and keeps a 44pt target.
struct ModulaClearFieldButton: View {
    var isVisible: Bool
    var title = "Clear search"
    var identifier: String? = nil
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isVisible {
                Button {
                    HapticEngine.shared.play(.selection)
                    action()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .modifier(ModulaOptionalIdentifier(identifier: identifier))
                .transition(ModulaEffectGate.reduceMotion(reduceMotion)
                            ? AnyTransition.opacity
                            : AnyTransition.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy(duration: 0.2), value: isVisible)
    }
}

// MARK: - Floating action pill

/// THE floating pill over a scrolling list: "Back to top", "3 new posts", "2 new comments",
/// "Jump to latest". Glass by default; `prominent` uses the black/white primary fill (never coral).
/// With no title it collapses to a 44pt glass circle (36pt when `compact`).
/// The symbol bounces whenever the title changes.
struct ModulaFloatingPill<Leading: View>: View {
    var title: String?
    var symbol: String?
    var prominent = false
    /// Item 13: compact variant — 36pt circle / tighter pill. 36pt is below
    /// Apple's 44pt minimum touch target; deliberate, per the design ask.
    var compact = false
    var identifier: String
    var action: () -> Void
    @ViewBuilder var leading: () -> Leading

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calm = ModulaEffectGate.reduceMotion(reduceMotion)
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 6) {
                leading()
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption.weight(.bold))
                        .symbolEffect(.bounce, options: .nonRepeating, value: calm ? nil : title)
                }
                if let title {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .contentTransition(.numericText())
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(prominent ? Color.modulaOnPrimary : Color.primary)
            .padding(.horizontal, title == nil ? 0 : (compact ? 10 : 14))
            .frame(minWidth: compact ? 36 : 44, minHeight: compact ? 36 : 44)
            .background {
                if prominent {
                    Capsule().fill(Color.modulaPrimaryFill)
                } else {
                    Capsule().fill(.clear).modulaGlass(in: Capsule(), interactive: true)
                }
            }
            .contentShape(Capsule())
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .animation(calm ? nil : .snappy(duration: 0.25), value: title)
        .animation(calm ? nil : .snappy(duration: 0.25), value: prominent)
        .accessibilityIdentifier(identifier)
    }
}

extension ModulaFloatingPill where Leading == EmptyView {
    init(title: String?, symbol: String?, prominent: Bool = false, compact: Bool = false, identifier: String, action: @escaping () -> Void) {
        self.init(title: title, symbol: symbol, prominent: prominent, compact: compact, identifier: identifier, action: action) { EmptyView() }
    }
}

/// Entrance used wherever a floating pill appears: drops in from its edge, plain fade under Reduce Motion.
extension AnyTransition {
    static func modulaFloatingPill(edge: Edge, reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: edge).combined(with: .scale(scale: 0.85)).combined(with: .opacity)
    }
}
