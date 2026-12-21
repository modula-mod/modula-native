import SwiftUI

// Round 24: "Frequent" strip at the top of Calls › Recents: the people you call most, each with a
// call-again button for the kind you last used. Built from the same records as the list (no new route).

struct CallsFrequentEntry: Identifiable, Equatable {
    var id: String { party.id }
    let party: CallParty
    let conversationID: String
    let count: Int
    let lastKind: CallMediaKind
    let last: Date
}

enum CallsFrequent {
    /// Top people by number of calls (ties: most recent first). One entry per person.
    static func top(_ records: [CallRecord], limit: Int = 6) -> [CallsFrequentEntry] {
        var byParty: [String: CallsFrequentEntry] = [:]
        for r in records where !r.other.id.isEmpty {
            if let e = byParty[r.other.id] {
                let newer = r.createdAt > e.last
                byParty[r.other.id] = CallsFrequentEntry(
                    party: newer ? r.other : e.party,
                    conversationID: newer ? r.conversationID : e.conversationID,
                    count: e.count + 1,
                    lastKind: newer ? r.mediaKind : e.lastKind,
                    last: max(e.last, r.createdAt))
            } else {
                byParty[r.other.id] = CallsFrequentEntry(party: r.other, conversationID: r.conversationID,
                                                         count: 1, lastKind: r.mediaKind, last: r.createdAt)
            }
        }
        return byParty.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
            .prefix(limit)
            .map { $0 }
    }
}

struct CallsFrequentStrip: View {
    let records: [CallRecord]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = CallsFrequent.top(records)
        if entries.count >= 2 {
            VStack(alignment: .leading, spacing: 4) {
                ModulaSectionHeader(title: "Frequent", symbol: "star.circle.fill", style: .caption)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            tile(entry)
                                .modulaAppear(delay: reduceMotion ? 0 : Double(index) * 0.05)
                                // C2 F2: tiles scale + fade at the rail edges.
                                .scrollTransition { content, phase in
                                    content
                                        .scaleEffect(reduceMotion ? 1 : (phase.isIdentity ? 1 : 0.94))
                                        .opacity(reduceMotion ? 1 : (phase.isIdentity ? 1 : 0.6))
                                }
                        }
                    }
                }
                // No rubber-band when the content fits: the strip must not
                // drift or bounce over the call list below it.
                .scrollBounceBehavior(.basedOnSize)
                .scrollClipDisabled()
                // C2 F1: edge fade on the horizontal rail (matches CallsRecentlyCalledRow).
                .modulaHorizontalRail()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calls.frequent")
        }
    }

    private func tile(_ entry: CallsFrequentEntry) -> some View {
        VStack(spacing: 4) {
            ModulaAvatar(initials: entry.party.initials, url: entry.party.avatarURL, size: 40, name: entry.party.name)
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        HapticEngine.shared.play(.selection)
                        CallsActions.call(entry.conversationID, kind: entry.lastKind, app: app)
                    } label: {
                        Image(systemName: entry.lastKind == .video ? "video.fill" : "phone.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.modulaOnPrimary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.modulaPrimaryFill).shadow(color: .black.opacity(0.3), radius: 3, y: 1))
                            .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 2))
                            .frame(width: 44, height: 44, alignment: .bottomTrailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
                    .offset(x: 10, y: 10)
                    .accessibilityLabel("\(entry.lastKind == .video ? "Video call" : "Call") \(entry.party.name)")
                    .accessibilityIdentifier("calls.frequent.call.\(entry.party.id)")
                }
                // The call badge hangs ~10 pt below the avatar; keep it clear of the name.
                .padding(.bottom, 10)
            Text(entry.party.name)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(entry.count == 1 ? "1 call" : "\(entry.count) calls")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(entry.count)))
        }
        .frame(width: 60)
    }
}
