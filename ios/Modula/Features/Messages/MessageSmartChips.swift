import SwiftUI
import UIKit

// Round 57: smart chips under incoming chat bubbles.
// - A street address gets "Open in Maps".
// - A parcel tracking number (UPS 1Z…, Royal Mail AB123456789GB) gets "Track Parcel".
// Scanned once per bubble appearance into the bubble's own state (no shared cache), and only for
// texts that could contain one (has digits, long enough). Nothing is sent anywhere.

struct MessageSmartDetail: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case address, parcel }
    let kind: Kind
    let value: String
    let url: URL
    var id: String { kind.rawValue + ":" + value }

    var title: String { kind == .address ? "Open in Maps" : "Track Parcel" }
    var symbol: String { kind == .address ? "map" : "shippingbox" }

    nonisolated(unsafe) private static let addressDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)
    nonisolated(unsafe) private static let ups = try? NSRegularExpression(pattern: #"\b1Z[0-9A-Z]{16}\b"#)
    nonisolated(unsafe) private static let royalMail = try? NSRegularExpression(pattern: #"\b[A-Z]{2}[0-9]{9}GB\b"#)

    /// Cheap reject before any scanning.
    static func mightContain(_ text: String) -> Bool {
        text.count >= 8 && text.count <= 600 && text.contains(where: \.isNumber)
    }

    /// At most one address and one parcel, in that order.
    static func scan(_ text: String) -> [MessageSmartDetail] {
        // Find 253a B1: the chip hint carries the address or parcel
        // number, so hidden content must not be scanned for either.
        let text = ModulaRichText.redactingHiddenContent(in: text)
        guard mightContain(text) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var out: [MessageSmartDetail] = []
        if let match = addressDetector?.firstMatch(in: text, range: range), let r = Range(match.range, in: text) {
            let address = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            var components = URLComponents(string: "https://maps.apple.com/")
            components?.queryItems = [URLQueryItem(name: "q", value: address)]
            if !address.isEmpty, let url = components?.url {
                out.append(MessageSmartDetail(kind: .address, value: address, url: url))
            }
        }
        if let number = firstMatch(ups, in: text, range: range),
           let url = URL(string: "https://www.ups.com/track?tracknum=\(number)") {
            out.append(MessageSmartDetail(kind: .parcel, value: number, url: url))
        } else if let number = firstMatch(royalMail, in: text, range: range),
                  let url = URL(string: "https://www.royalmail.com/track-your-item#/tracking-results/\(number)") {
            out.append(MessageSmartDetail(kind: .parcel, value: number, url: url))
        }
        return out
    }

    private static func firstMatch(_ regex: NSRegularExpression?, in text: String, range: NSRange) -> String? {
        guard let regex, let match = regex.firstMatch(in: text, range: range), let r = Range(match.range, in: text) else { return nil }
        return String(text[r])
    }
}

struct MessageSmartChips: View {
    let text: String
    @State private var details: [MessageSmartDetail] = []
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            // Keeps the stack (and its task) alive while nothing has been found.
            Color.clear.frame(width: 0, height: 0)
            ForEach(details) { detail in
                ModulaChip(title: detail.title, selected: false, symbol: detail.symbol, size: .small) {
                    HapticEngine.shared.play(.selection)
                    openURL(detail.url)
                }
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = detail.value }
                }
                .accessibilityHint(detail.kind == .address ? "Opens \(detail.value) in Maps" : "Opens tracking for \(detail.value)")
            }
        }
        .task(id: text) { details = MessageSmartDetail.scan(text) }
        .accessibilityIdentifier("messages.smartChips")
    }
}
