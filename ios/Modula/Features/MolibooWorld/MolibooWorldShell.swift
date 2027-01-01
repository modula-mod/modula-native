import SwiftUI

/// The panels that live INSIDE the Moliboo shell (Moliboo Overhaul
/// §3, rule 1). Stickers and Care used to be system sheets presented
/// over pushed destinations — a sheet dismissing over a popping push
/// was one of the three ghosting sources. They are bottom panels of
/// the shell now: the tab underneath never moves, no second
/// hierarchy ever exists, and the panel's presentation is the
/// `molibooPanel` spring on shell state, so it is interruptible like
/// every other morph in the shell.
enum MolibooWorldPanel: Equatable {
    case stickers
    case care
}

/// The clearance every tab but Home keeps below the shell's chrome:
/// the header inset plus the section bar — the same fixed heights
/// the home scene geometry is anchored to, read from that geometry
/// so the two can never drift. Home keeps its own clearance inside
/// its scroller (its facts sheet scrolls under the floating chrome
/// by design); the other tabs are not scrollers over a scene, so
/// their content simply starts below the chrome.
struct MolibooShellTabClearance: ViewModifier {
    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: MolibooHomeStageGeometry.headerInsetHeight
                           + MolibooHomeStageGeometry.sectionBarHeight)
                    .accessibilityHidden(true)
            }
    }
}

/// The one bottom-panel chrome of the shell: a grab handle that
/// drags to dismiss, a title, a close button, and the panel's own
/// content scrolling beneath. The shell owns presentation (scrim,
/// height, the panel spring); this view owns only the panel's own
/// frame, so Stickers and Care can never drift into two panel
/// designs.
struct MolibooShellPanel<Content: View>: View {
    let title: String
    let panelIdentifier: String
    let reduceMotion: Bool
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    /// How far the person has pulled the panel down from its rest.
    /// Rendered clamped at zero; the raw value decides dismissal.
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            content()
        }
        .background(Color(uiColor: .systemBackground),
                    in: UnevenRoundedRectangle(topLeadingRadius: 26,
                                               topTrailingRadius: 26,
                                               style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 24, y: -8)
        .offset(y: max(0, dragOffset))
        .accessibilityIdentifier(panelIdentifier)
    }

    private var header: some View {
        ZStack {
            ModulaSheetHandle(topPadding: 0, bottomPadding: 0)
            HStack(spacing: ModulaSpacing.sm) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button { onClose() } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.07), in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(title)")
                .accessibilityIdentifier("world.panel.close")
            }
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.top, 9)
        .padding(.bottom, ModulaSpacing.xs)
        .contentShape(Rectangle())
        .gesture(dismissDrag)
        .accessibilityElement(children: .contain)
    }

    /// Pull down past a hand's throw and the panel closes on the
    /// same panel spring it arrived on; let go short of that and it
    /// settles back. The drag never lifts the panel above its rest.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { dragOffset = $0.translation.height }
            .onEnded { value in
                if value.translation.height > 110 {
                    onClose()
                } else {
                    withAnimation(MolibooMotionLanguage.resolve(.panel, reduceMotion: reduceMotion)) {
                        dragOffset = 0
                    }
                }
            }
    }
}
