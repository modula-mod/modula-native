import SwiftUI

/// Round 16: a collapsed long post fades out over its last lines (instead of stopping dead on "…"),
/// so it reads as "there's more". The fade lifts as Show more expands the text. Pure mask: no
/// motion of its own, so it's the same with Reduce Motion.
struct PostCollapsedFade: ViewModifier {
    let active: Bool

    /// Where the fade starts (fraction of the text's height) and the opacity it ends at.
    static let fadeStart: CGFloat = 0.55
    static let endOpacity: Double = 0.18

    func body(content: Content) -> some View {
        content.mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: active ? Self.fadeStart : 1),
                    .init(color: .black.opacity(active ? Self.endOpacity : 1), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

extension View {
    func postCollapsedFade(_ active: Bool) -> some View { modifier(PostCollapsedFade(active: active)) }
}
