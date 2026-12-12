import SwiftUI

/// Round 17: which incoming voice notes you have already listened to (on this device only).
/// Unplayed notes get a small accent dot next to their length, as in Messages / WhatsApp.
@MainActor @Observable
final class MessageVoicePlayedStore {
    static let shared = MessageVoicePlayedStore()
    static let defaultsKey = "messages.voice.played.v1"
    /// Oldest entries drop off past this, so the list never grows without bound.
    static let capacity = 500

    private(set) var played: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        played = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    }

    func isPlayed(_ attachmentID: String) -> Bool { played.contains(attachmentID) }

    func markPlayed(_ attachmentID: String) {
        guard !attachmentID.isEmpty, !played.contains(attachmentID) else { return }
        played.append(attachmentID)
        if played.count > Self.capacity { played.removeFirst(played.count - Self.capacity) }
        defaults.set(played, forKey: Self.defaultsKey)
    }

    /// Account change: the key is purged centrally, but the singleton
    /// kept the previous account's attachment ids, so the next voice
    /// note played wrote them all back.
    func resetForAccountChange() {
        played = []
        defaults.removeObject(forKey: Self.defaultsKey)
    }
}

/// "0:07" style label used by the voice-note player: elapsed while playing, total otherwise.
enum MessageVoiceClock {
    static func label(durationMs: Int, progress: CGFloat, active: Bool) -> String {
        let total = max(0, durationMs)
        let shown = active ? Int((CGFloat(total) * min(1, max(0, progress))).rounded(.down)) : total
        return String(format: "%d:%02d", shown / 60_000, (shown / 1000) % 60)
    }
}

/// The unplayed dot: accent fill with a soft breathing halo (still with Reduce Motion).
struct MessageVoiceUnplayedDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tint: Color
    @State private var breathe = false

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 7, height: 7)
            .background {
                Circle()
                    .fill(tint.opacity(0.35))
                    .scaleEffect(breathe ? 2.2 : 1)
                    .opacity(breathe ? 0 : 1)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { breathe = true }
            }
            .transition(.scale.combined(with: .opacity))
            .accessibilityLabel("Not played yet")
    }
}
