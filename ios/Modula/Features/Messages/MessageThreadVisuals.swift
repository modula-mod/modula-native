import SwiftUI

// Round 28: chat thread visuals. Day separators get fading hairlines and a small symbol, the typing
// pill gets an iMessage-style tail, "New messages" becomes a glass capsule, and the read ticks pop once
// when a message flips to Read.

enum MessageDaySymbol {
    /// Symbol for a separator label made by `MessageTimeline.label` ("Today 14:32", "Yesterday 09:10", "Monday 18:00", "3 Nov 12:00").
    static func symbol(for label: String) -> String {
        if label.hasPrefix("Today") { return "clock" }
        if label.hasPrefix("Yesterday") { return "clock.arrow.circlepath" }
        return "calendar"
    }
}

/// Hairline that fades out away from the centred label.
struct MessageSeparatorRule: View {
    var leading: Bool
    var opacity: Double = 0.22

    var body: some View {
        LinearGradient(
            colors: leading ? [Color.primary.opacity(0), Color.primary.opacity(opacity)] : [Color.primary.opacity(opacity), Color.primary.opacity(0)],
            startPoint: .leading, endPoint: .trailing
        )
        .frame(height: 1)
        .accessibilityHidden(true)
    }
}

/// Two small glass dots trailing off the typing pill (bottom-leading), like a thought tail.
struct MessageTypingTail: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Circle().fill(.regularMaterial).frame(width: 10, height: 10)
            Circle().fill(.regularMaterial).frame(width: 5, height: 5).offset(x: -8, y: 9)
        }
        .frame(width: 16, height: 16, alignment: .topTrailing)
        .accessibilityHidden(true)
    }
}

/// One-shot bounce when the ticks turn to Read (no loop; off with Reduce Motion).
struct MessageReadPop: ViewModifier {
    let isRead: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popped = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(popped ? 1.22 : 1, anchor: .trailing)
            .onChange(of: isRead) { _, read in
                guard read, !reduceMotion else { return }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { popped = true }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7).delay(0.18)) { popped = false }
            }
    }
}
