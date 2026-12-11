import SwiftUI

/// A glass trigger that becomes its own panel (X-UI foundation, 11 Dec 2026).
///
/// Trigger and panel live in one `ModulaGlassGroup` under the same
/// `modulaGlassID`, one `modulaGlass` surface in each state — real Liquid Glass
/// morphing on iOS 26, `matchedGeometryEffect` on iOS 18–25, opaque under
/// Reduce Transparency (that falls out of `modulaGlass`). It is ordinary state,
/// so the morph is interruptible and reversible: tap outside, Escape, the close
/// button, or the caller flipping the binding all close it. Reduced motion —
/// through `ModulaEffectGate`, so Modula's Extra motion reduction counts too —
/// is opacity only, no scale or offset: the state change carries no animation
/// and neither state claims the glass id, so there is no matched-geometry or
/// Liquid Glass morph for a shortened timing to run; only the panel's own
/// opacity transition animates.
///
/// Honest limit: `glassEffectID` morphs only inside one GlassEffectContainer in
/// one hierarchy. This cannot morph into a sheet, a navigation push or the
/// shell's full-body panels; those keep `ModulaSheet` / the zoom transitions.
///
/// Guidance: a plain action list stays a native `Menu` / `ModulaContextMenu`
/// (system behaviour, submenus and VoiceOver for free). This panel, and
/// `ModulaGlassMorphMenu` below, are for custom content — badges, Focus states,
/// identity rows, filter pills. Replacing the app's native menus with a custom
/// one would be over-engineering and an accessibility regression.
///
/// The trigger closure is the trigger's label content only; the Button, glass
/// and accessibility label come from here, and `triggerLabel` is required so no
/// panel ever announces a hard-coded "Open sheet". The panel is laid out over
/// the trigger at `alignment` and is not clipped by it, but an ancestor that
/// clips (a scroll row, a masked card) will clip the panel — place it in chrome
/// or a container that does not.
struct ModulaGlassMorphPanel<Trigger: View, Panel: View>: View {
    @Binding var isPresented: Bool
    var alignment: Alignment = .bottomTrailing
    var triggerLabel: String
    var panelLabel: String
    var panelWidth: CGFloat = 320
    var maxPanelHeight: CGFloat = 480
    @ViewBuilder var trigger: () -> Trigger
    @ViewBuilder var panel: () -> Panel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @Namespace private var glass
    @AccessibilityFocusState private var panelFocused: Bool
    @AccessibilityFocusState private var triggerFocused: Bool
    @FocusState private var panelKeyFocused: Bool

    private var reduced: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    var body: some View {
        ModulaGlassGroup {
            Group {
                if isPresented {
                    // The trigger's label stays in layout, invisible, so nothing
                    // around the panel jumps while it is open. No glass and no
                    // glass id here: the panel owns both in this state.
                    trigger()
                        .opacity(0)
                        .accessibilityHidden(true)
                } else {
                    Button {
                        ModulaFeedback.play(.open)
                        isPresented = true
                    } label: {
                        trigger().contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Capsule(), specular: true)
                    .modifier(ModulaMorphIdentity(active: !reduced, namespace: glass))
                    .accessibilityLabel(triggerLabel)
                    .accessibilityFocused($triggerFocused)
                }
            }
            .overlay(alignment: alignment) {
                if isPresented {
                    ZStack(alignment: alignment) {
                        // Tap-outside dismissal. Clear, but a real hit area; the
                        // panel sits above it in the stack, so panel taps win.
                        Color.black.opacity(0.001)
                            .frame(width: 3000, height: 3000)
                            .onTapGesture { close() }
                            .accessibilityHidden(true)
                        panelBody
                    }
                }
            }
        }
        // No state animation at all when reduced: ModulaMotion's shortened
        // ease-out would still interpolate size and position. The fade lives
        // on the panel's transition alone, so opacity is all that moves.
        .animation(reduced ? nil
                   : ModulaMotion.animation(.morph, personality: app?.appearance.motion ?? .standard,
                                            reduceMotion: reduceMotion),
                   value: isPresented)
        .onChange(of: isPresented) { _, presented in
            // VoiceOver focus moves into the panel on open and back to the
            // trigger on close, whoever flipped the binding.
            if presented { panelFocused = true; panelKeyFocused = true } else { triggerFocused = true }
        }
    }

    private var panelBody: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack {
                Spacer()
                ModulaCloseButton(style: .inline) { close(haptics: false) }
            }
            panel()
        }
        .padding(ModulaSpacing.md)
        .frame(width: panelWidth, alignment: .leading)
        .frame(maxHeight: maxPanelHeight)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous),
                     interactive: false)
        .modifier(ModulaMorphIdentity(active: !reduced, namespace: glass))
        .transition(reduced
                    ? .opacity.animation(ModulaMotion.animation(.morph,
                                                                 personality: app?.appearance.motion ?? .standard,
                                                                 reduceMotion: reduceMotion))
                    : .opacity.combined(with: .scale(scale: 0.92, anchor: UnitPoint(alignment))))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panelLabel)
        .accessibilityAddTraits(.isModal)
        .accessibilityFocused($panelFocused)
        .accessibilityAction(named: "Dismiss") { close() }
        .accessibilityAction(.escape) { close() }
        .focusable()
        .focused($panelKeyFocused)
        .onKeyPress(.escape) { close(); return .handled }
    }

    private func close(haptics: Bool = true) {
        ModulaFeedback.play(.close, haptics: haptics)
        isPresented = false
    }
}

/// The shared morph identity, claimed only when motion is permitted. Reduced
/// motion drops it in both states, so no matched geometry (iOS 18–25) or
/// Liquid Glass morph (iOS 26) exists to interpolate size or position.
private struct ModulaMorphIdentity: ViewModifier {
    var active: Bool
    var namespace: Namespace.ID

    func body(content: Content) -> some View {
        if active {
            content.modulaGlassID("modula.morphPanel", in: namespace)
        } else {
            content
        }
    }
}

private extension UnitPoint {
    /// The scale anchor matching where the panel grows from.
    init(_ alignment: Alignment) {
        switch alignment {
        case .topLeading: self = .topLeading
        case .top: self = .top
        case .topTrailing: self = .topTrailing
        case .leading: self = .leading
        case .trailing: self = .trailing
        case .bottomLeading: self = .bottomLeading
        case .bottom: self = .bottom
        case .bottomTrailing: self = .bottomTrailing
        default: self = .center
        }
    }
}

/// Custom-content actions on a `ModulaGlassMorphPanel`: real Buttons with
/// symbols, destructive and disabled/loading roles, and one level of children
/// expanded in place. For a plain action list use `ModulaContextMenu` instead
/// (see the panel's guidance); this exists for rows a native menu cannot draw.
struct ModulaGlassMorphMenu<Trigger: View>: View {
    @Binding var isPresented: Bool
    var actions: [ModulaContextAction]
    var alignment: Alignment = .bottomTrailing
    var triggerLabel: String
    var panelLabel: String
    var onSelect: (ModulaContextAction) -> Void
    @ViewBuilder var trigger: () -> Trigger

    @State private var expandedID: String?

    var body: some View {
        ModulaGlassMorphPanel(isPresented: $isPresented, alignment: alignment,
                              triggerLabel: triggerLabel, panelLabel: panelLabel,
                              trigger: trigger) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                ForEach(actions) { action in
                    row(action, indented: false)
                    if expandedID == action.id {
                        ForEach(action.children) { child in
                            row(child, indented: true)
                        }
                    }
                }
            }
            .onDisappear { expandedID = nil }
        }
    }

    @ViewBuilder
    private func row(_ action: ModulaContextAction, indented: Bool) -> some View {
        Button {
            if action.children.isEmpty {
                isPresented = false
                onSelect(action)
            } else {
                HapticEngine.shared.play(.selection)
                expandedID = expandedID == action.id ? nil : action.id
            }
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                if let systemImage = action.systemImage {
                    Image(systemName: systemImage)
                        .frame(width: ModulaLayout.listRowIconWidth)
                }
                Text(action.title)
                    .lineLimit(2)
                Spacer(minLength: ModulaSpacing.sm)
                if action.role == .loading {
                    ProgressView().controlSize(.small)
                } else if !action.children.isEmpty {
                    Image(systemName: expandedID == action.id ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(action.role == .destructive ? Color.red : Color.primary)
            .padding(.leading, indented ? ModulaSpacing.lg : 0)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!action.isInteractive)
        .opacity(action.isInteractive ? 1 : 0.45)
        .accessibilityLabel(action.resolvedAccessibilityLabel)
    }
}
