import SwiftUI

// Round 26: smarter attachments tray. Long-press a tile to pin it to the front; the two options you
// use most (2+ uses) follow the pins with a small clock badge; everything else keeps its usual order,
// so muscle memory for the rest of the grid survives. Stored on device only.

@MainActor @Observable
final class ComposerAttachUsage {
    static let shared = ComposerAttachUsage()
    static let countsKey = "composer.attach.usage"
    static let pinsKey = "composer.attach.pins"
    nonisolated static let recentSlots = 2
    nonisolated static let recentMinimumUses = 2

    enum Badge: Equatable { case pinned, recent }

    private(set) var counts: [String: Int]
    private(set) var pins: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        counts = (defaults.dictionary(forKey: Self.countsKey) as? [String: Int]) ?? [:]
        pins = defaults.stringArray(forKey: Self.pinsKey) ?? []
    }

    func record(_ id: String) {
        counts[id, default: 0] += 1
        defaults.set(counts, forKey: Self.countsKey)
    }

    func togglePin(_ id: String) {
        if let i = pins.firstIndex(of: id) { pins.remove(at: i) } else { pins.append(id) }
        defaults.set(pins, forKey: Self.pinsKey)
    }

    func isPinned(_ id: String) -> Bool { pins.contains(id) }

    func ordered(_ options: [ModulaComposerAttachmentOption]) -> [ModulaComposerAttachmentOption] {
        let ids = Self.order(ids: options.map(\.id), counts: counts, pins: pins)
        let byID = Dictionary(options.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    func badge(for id: String, among options: [ModulaComposerAttachmentOption]) -> Badge? {
        if pins.contains(id) { return .pinned }
        return Self.recentIDs(ids: options.map(\.id), counts: counts, pins: pins).contains(id) ? .recent : nil
    }

    /// Pins (in pin order) → most-used (up to `recentSlots`, at least `recentMinimumUses`) → the rest in their original order.
    nonisolated static func order(ids: [String], counts: [String: Int], pins: [String]) -> [String] {
        let pinned = pins.filter(ids.contains)
        let recent = recentIDs(ids: ids, counts: counts, pins: pins)
        let rest = ids.filter { !pinned.contains($0) && !recent.contains($0) }
        return pinned + recent + rest
    }

    nonisolated static func recentIDs(ids: [String], counts: [String: Int], pins: [String]) -> [String] {
        ids.enumerated()
            .filter { !pins.contains($0.element) && (counts[$0.element] ?? 0) >= recentMinimumUses }
            .sorted { (counts[$0.element] ?? 0, -$0.offset) > (counts[$1.element] ?? 0, -$1.offset) }
            .prefix(recentSlots)
            .map(\.element)
    }
}

/// Small glass badge on a tray tile (pin or clock).
struct ComposerAttachBadge: View {
    let badge: ComposerAttachUsage.Badge

    var body: some View {
        Image(systemName: badge == .pinned ? "pin.fill" : "clock.fill")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.primary)
            .frame(width: 20, height: 20)
            .background(.regularMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .transition(.scale.combined(with: .opacity))
            .accessibilityLabel(badge == .pinned ? "Pinned" : "Recently used")
    }
}
