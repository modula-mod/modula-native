import SwiftUI
import UIKit

// Round 41: one-time codes in chats.
// An incoming message that reads like a verification code ("Your code is 482 913", "OTP: 5521")
// gets a glass "Copy code" chip under the bubble. Tapping copies just the digits and flips the
// chip to "Copied" for a moment. On device only; nothing is sent anywhere.

enum MessageOneTimeCode {
    /// Whole words only, so "shopping" doesn't count as "pin".
    nonisolated(unsafe) private static let keywords = try? NSRegularExpression(
        pattern: #"\b(codes?|otp|passcode|pin|verification|verify|one[- ]time|2fa|login|log in|sign in|security)\b"#,
        options: [.caseInsensitive]
    )

    nonisolated(unsafe) private static let pattern = try? NSRegularExpression(pattern: #"(?<![\d\w])(\d{3}[ \-]\d{3}|\d{4,8})(?![\d\w])"#)
    /// Round 46: main-actor memo (bubbles call this from `body`), no lock or shared mutable global.
    @MainActor private static var memo: [String: String?] = [:]

    /// The digits of the code, or nil when the text doesn't look like a code message.
    /// Speed: bubbles re-render often; each distinct text is scanned once (bounded memo).
    @MainActor
    static func extract(_ text: String) -> String? {
        // Cheap rejects first: short enough to be a code text, has a digit.
        guard text.count <= 280, text.contains(where: \.isNumber) else { return nil }
        if let hit = memo[text] { return hit }
        let found = scan(text)
        if memo.count > 400 { memo.removeAll(keepingCapacity: true) }
        memo[text] = .some(found)
        return found
    }

    static func scan(_ text: String) -> String? {
        // Find 253a B1: the chip shows the digits, so a code inside a
        // spoiler or details body must not be extracted.
        let text = ModulaRichText.redactingHiddenContent(in: text)
        let range = NSRange(text.startIndex..., in: text)
        guard let keywords, keywords.firstMatch(in: text, range: range) != nil, let pattern else { return nil }
        let candidates = pattern.matches(in: text, range: range).compactMap { match -> String? in
            guard let r = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[r]).filter(\.isNumber)
        }
        // A lone year ("2026") next to a code is more likely a date than the code.
        let likely = candidates.filter { !(($0.count == 4) && ($0.hasPrefix("19") || $0.hasPrefix("20")) && candidates.count > 1) }
        guard likely.count == 1 || Set(likely).count == 1 else { return nil }
        return likely.first
    }

    /// "482913" → "482 913" for reading; short codes unchanged.
    static func display(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return String(code.prefix(3)) + " " + String(code.suffix(3))
    }
}

struct MessageCodeChip: View {
    let code: String
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        ModulaChip(
            title: copied ? "Copied" : "Copy code \(MessageOneTimeCode.display(code))",
            selected: copied,
            symbol: copied ? "checkmark" : "doc.on.doc",
            size: .small
        ) {
            UIPasteboard.general.string = code
            HapticEngine.shared.play(.success)
            copied = true
            resetTask?.cancel()
            resetTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                copied = false
            }
        }
        .onDisappear { resetTask?.cancel() }
        .accessibilityLabel(copied ? "Code copied" : "Copy code \(code.map(String.init).joined(separator: " "))")
        .accessibilityIdentifier("messages.copyCode")
    }
}
