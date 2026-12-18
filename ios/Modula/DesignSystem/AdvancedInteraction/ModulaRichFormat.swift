import SwiftUI
import UIKit

// MARK: - Comment markup
//
// Comments stay plain text on the server (verbatim, ≤5000 chars). The client understands:
// inline  **bold** _italic_ *italic* ++underline++ ~~strike~~ ==highlight== ||spoiler|| `code`
//         ^sup^ ~sub~ $math$ [text](https://…)
// HTML whitelist  <kbd> <mark> <sub> <sup> <u> <s> <abbr title="…"> <span color="name">
//         <details><summary>…</summary>…</details>
// blocks  # / ## / ### heading, > quote, - bullet, 1. numbered, - [ ] / - [x] checklist,
//         ``` code block ```, --- divider
// Anything else renders as literal text, so older comments are unaffected.

enum MarkupStyle: Hashable {
    case bold, italic, underline, strike, highlight, spoiler, code, sup, sub, math, link, kbd, abbr, color
    case details, summary
    case heading(Int), quote, bullet, numbered, checklist(Bool), divider, codeBlock
}

struct MarkupMarker {
    var range: NSRange
    var replacement: String? = nil   // shown instead of the marker when rendered (e.g. "• ")
}

struct MarkupRun {
    var style: MarkupStyle
    var content: NSRange
    var markers: [MarkupMarker]
    var value: String? = nil         // url, colour name, abbr title
}

enum ModulaMarkup {
    static let colors: [String: Color] = [
        "red": .red, "orange": .orange, "yellow": .yellow, "green": .green, "mint": .mint, "teal": .teal,
        "blue": .blue, "indigo": .indigo, "purple": .purple, "pink": .pink, "gray": .gray,
    ]
    static let colorUI: [String: UIColor] = [
        "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen, "mint": .systemMint, "teal": .systemTeal,
        "blue": .systemBlue, "indigo": .systemIndigo, "purple": .systemPurple, "pink": .systemPink, "gray": .systemGray,
    ]

    /// Find 253a: the only text an unrevealed run contributes to a rendered
    /// string. One fixed wording per kind, never length-proportional and
    /// never a word or character count, so it cannot leak what it hides.
    static let hiddenSpoilerPlaceholder = "Spoiler hidden"
    static let hiddenDetailsPlaceholder = "Details hidden"

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: []) }

    private static let inline: [(MarkupStyle, NSRegularExpression, Int, Int)] = [
        // style, regex, open marker length, close marker length
        (.bold, rx(#"\*\*(?=\S)([^\n]+?)\*\*"#), 2, 2),
        (.strike, rx(#"~~(?=\S)([^\n]+?)~~"#), 2, 2),
        (.underline, rx(#"\+\+(?=\S)([^\n]+?)\+\+"#), 2, 2),
        (.highlight, rx(#"==(?=\S)([^\n]+?)=="#), 2, 2),
        (.spoiler, rx(#"\|\|([\s\S]+?)\|\|"#), 2, 2),
        (.italic, rx(#"(?<![\w*])_(?=\S)([^_\n]+?)_(?!\w)"#), 1, 1),
        (.italic, rx(#"(?<![\*\w])\*(?=[^\s*])([^*\n]+?)\*(?![\*\w])"#), 1, 1),
        (.sup, rx(#"\^(?=\S)([^\^\n]+?)\^"#), 1, 1),
        (.sub, rx(#"(?<![~\w])~(?=[^\s~])([^~\n]+?)~(?![~\w])"#), 1, 1),
        (.math, rx(#"(?<![\w$])\$(?=[^\s\d])([^$\n]*?\S)\$(?![\w$])"#), 1, 1),
    ]
    private static let codeRx = rx(#"`([^`\n]+)`"#)
    private static let linkRx = rx(#"\[([^\]\n]+)\]\((https?://[^)\s]+)\)"#)
    private static let tagRx = try! NSRegularExpression(pattern: #"<(kbd|mark|sub|sup|u|s|b|i)\s*>([\s\S]+?)</\1\s*>"#, options: [.caseInsensitive])
    private static let abbrRx = try! NSRegularExpression(pattern: #"<abbr\s+title\s*=\s*["“”„'‘’]([^"“”„<>]{0,80}?)["“”„'‘’]\s*>([^<\n]+?)</abbr\s*>"#, options: [.caseInsensitive])
    private static let spanRx = try! NSRegularExpression(pattern: #"<span\s+(?:color|style\s*=\s*["“”„']color:)\s*=?\s*["“”„']?\s*([a-zA-Z]+)\s*;?["“”„']?\s*>([^<]+?)</span\s*>"#, options: [.caseInsensitive])
    private static let detailsRx = try! NSRegularExpression(pattern: #"<details(?:\s+open)?\s*>\s*<summary\s*>([^<\n]+?)</summary\s*>([\s\S]*?)</details\s*>"#, options: [.caseInsensitive])

    /// Parses `text` into styled runs (UTF-16 ranges into `text`).
    static func parse(_ text: String) -> [MarkupRun] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var runs: [MarkupRun] = []
        var protected: [NSRange] = []   // code spans / code blocks: no inline parsing inside

        // Code blocks.
        var lineStart = 0
        var fenceOpen: NSRange?
        var lines: [NSRange] = []
        while lineStart <= ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: min(lineStart, ns.length), length: 0))
            let content = lineRange.length > 0 && ns.substring(with: lineRange).hasSuffix("\n") ? NSRange(location: lineRange.location, length: lineRange.length - 1) : lineRange
            lines.append(content)
            if lineRange.length == 0 { break }
            lineStart = NSMaxRange(lineRange)
            if lineStart >= ns.length { break }
        }
        var inBlock = Set<Int>()
        for (i, line) in lines.enumerated() {
            let s = ns.substring(with: line)
            if s.hasPrefix("```") {
                if let open = fenceOpen {
                    let body = NSRange(location: NSMaxRange(open) + 1, length: max(line.location - NSMaxRange(open) - 2, 0))
                    runs.append(MarkupRun(style: .codeBlock, content: body, markers: [MarkupMarker(range: NSRange(location: open.location, length: min(open.length + 1, ns.length - open.location))), MarkupMarker(range: NSRange(location: max(line.location - 1, 0), length: min(line.length + 1, ns.length - max(line.location - 1, 0))))]))
                    protected.append(NSRange(location: open.location, length: NSMaxRange(line) - open.location))
                    fenceOpen = nil
                } else {
                    fenceOpen = line
                }
                inBlock.insert(i)
            } else if fenceOpen != nil {
                inBlock.insert(i)
            }
        }

        // Line blocks.
        for (i, line) in lines.enumerated() where !inBlock.contains(i) && line.length > 0 {
            let s = ns.substring(with: line)
            func marker(_ len: Int, _ rep: String?) -> MarkupMarker { MarkupMarker(range: NSRange(location: line.location, length: len), replacement: rep) }
            func body(_ len: Int) -> NSRange { NSRange(location: line.location + len, length: line.length - len) }
            if s == "---" || s == "***" {
                runs.append(MarkupRun(style: .divider, content: NSRange(location: line.location, length: 0), markers: [marker(line.length, "────────────")]))
            } else if let m = s.range(of: #"^#{1,3} "#, options: .regularExpression) {
                let len = s.distance(from: m.lowerBound, to: m.upperBound)
                runs.append(MarkupRun(style: .heading(len - 1), content: body(len), markers: [marker(len, nil)]))
            } else if s.hasPrefix("> ") {
                runs.append(MarkupRun(style: .quote, content: body(2), markers: [marker(2, "┃ ")]))
            } else if s.hasPrefix("- [ ] ") || s.hasPrefix("* [ ] ") {
                runs.append(MarkupRun(style: .checklist(false), content: body(6), markers: [marker(6, "☐ ")]))
            } else if s.hasPrefix("- [x] ") || s.hasPrefix("* [x] ") || s.hasPrefix("- [X] ") {
                runs.append(MarkupRun(style: .checklist(true), content: body(6), markers: [marker(6, "☑ ")]))
            } else if s.hasPrefix("- ") || s.hasPrefix("* ") {
                runs.append(MarkupRun(style: .bullet, content: body(2), markers: [marker(2, "•  ")]))
            } else if let m = s.range(of: #"^\d{1,3}\. "#, options: .regularExpression) {
                let len = s.distance(from: m.lowerBound, to: m.upperBound)
                runs.append(MarkupRun(style: .numbered, content: body(len), markers: []))
            }
        }

        func free(_ r: NSRange) -> Bool { !protected.contains { NSIntersectionRange($0, r).length > 0 } }
        // Find 253a: a spoiler or details body may contain a whole code span
        // or block. Rejecting the hidden run for that (the old `free` test)
        // left the entire spoiler as literal, readable text. Code that
        // crosses the hidden boundary, or contains the markers, still wins,
        // so a spoiler written inside code stays code.
        func freeExceptContained(_ r: NSRange, in containers: [NSRange]) -> Bool {
            !protected.contains { p in
                NSIntersectionRange(p, r).length > 0
                    && !containers.contains { $0.location <= p.location && NSMaxRange(p) <= NSMaxRange($0) }
            }
        }

        // Inline code first (protects its content).
        for m in codeRx.matches(in: text, range: full) where free(m.range) {
            runs.append(MarkupRun(style: .code, content: m.range(at: 1), markers: [MarkupMarker(range: NSRange(location: m.range.location, length: 1)), MarkupMarker(range: NSRange(location: NSMaxRange(m.range) - 1, length: 1))]))
            protected.append(m.range)
        }
        // Links.
        for m in linkRx.matches(in: text, range: full) where free(m.range) {
            let textRange = m.range(at: 1)
            runs.append(MarkupRun(style: .link, content: textRange, markers: [MarkupMarker(range: NSRange(location: m.range.location, length: 1)), MarkupMarker(range: NSRange(location: NSMaxRange(textRange), length: NSMaxRange(m.range) - NSMaxRange(textRange)))], value: ns.substring(with: m.range(at: 2))))
        }
        // HTML whitelist.
        for m in detailsRx.matches(in: text, range: full) where freeExceptContained(m.range, in: [m.range(at: 1), m.range(at: 2)]) {
            let summary = m.range(at: 1), bodyR = m.range(at: 2)
            runs.append(MarkupRun(style: .summary, content: summary, markers: [MarkupMarker(range: NSRange(location: m.range.location, length: summary.location - m.range.location), replacement: "▸ ")]))
            runs.append(MarkupRun(style: .details, content: bodyR, markers: [MarkupMarker(range: NSRange(location: NSMaxRange(summary), length: bodyR.location - NSMaxRange(summary)), replacement: "\n"), MarkupMarker(range: NSRange(location: NSMaxRange(bodyR), length: NSMaxRange(m.range) - NSMaxRange(bodyR)))]))
        }
        for m in tagRx.matches(in: text, range: full) where free(m.range) {
            let tag = ns.substring(with: m.range(at: 1)).lowercased(), inner = m.range(at: 2)
            let style: MarkupStyle = switch tag { case "kbd": .kbd; case "mark": .highlight; case "sub": .sub; case "sup": .sup; case "u": .underline; case "b": .bold; case "i": .italic; default: .strike }
            runs.append(MarkupRun(style: style, content: inner, markers: [MarkupMarker(range: NSRange(location: m.range.location, length: inner.location - m.range.location)), MarkupMarker(range: NSRange(location: NSMaxRange(inner), length: NSMaxRange(m.range) - NSMaxRange(inner)))]))
        }
        for m in abbrRx.matches(in: text, range: full) where free(m.range) {
            let inner = m.range(at: 2)
            runs.append(MarkupRun(style: .abbr, content: inner, markers: [MarkupMarker(range: NSRange(location: m.range.location, length: inner.location - m.range.location)), MarkupMarker(range: NSRange(location: NSMaxRange(inner), length: NSMaxRange(m.range) - NSMaxRange(inner)))], value: ns.substring(with: m.range(at: 1))))
        }
        for m in spanRx.matches(in: text, range: full) where free(m.range) {
            let name = ns.substring(with: m.range(at: 1)).lowercased(), inner = m.range(at: 2)
            guard colors[name] != nil else { continue }
            runs.append(MarkupRun(style: .color, content: inner, markers: [MarkupMarker(range: NSRange(location: m.range.location, length: inner.location - m.range.location)), MarkupMarker(range: NSRange(location: NSMaxRange(inner), length: NSMaxRange(m.range) - NSMaxRange(inner)))], value: name))
        }
        // Inline delimiters.
        for (style, regex, open, close) in inline {
            for m in regex.matches(in: text, range: full) where style == .spoiler ? freeExceptContained(m.range, in: [m.range(at: 1)]) : free(m.range) {
                let overlapsMarker = runs.contains { run in run.markers.contains { NSIntersectionRange($0.range, m.range).length > 0 && !(NSLocationInRange($0.range.location, m.range(at: 1)) ) && $0.range.length > 0 && NSIntersectionRange($0.range, NSRange(location: m.range.location, length: open)).length > 0 } }
                // Find 253a: a spoiler is never dropped for starting inside
                // another run's marker (a link address, an abbreviation
                // title). Dropping it left the hidden text in a live link.
                if overlapsMarker && style != .spoiler { continue }
                runs.append(MarkupRun(style: style, content: m.range(at: 1), markers: [MarkupMarker(range: NSRange(location: m.range.location, length: open)), MarkupMarker(range: NSRange(location: NSMaxRange(m.range) - close, length: close))]))
            }
        }
        return runs
    }

    // MARK: Render (posted comments)

    /// Rendered comment text: styles applied, markers removed or replaced, @mentions/#tags/URLs linked.
    private final class RenderBox { let value: AttributedString; init(_ v: AttributedString) { value = v } }
    nonisolated(unsafe) private static let renderCache: NSCache<NSString, RenderBox> = {
        let c = NSCache<NSString, RenderBox>(); c.countLimit = 400; return c
    }()

    /// Memoised: comment and post bodies are re-rendered on every list body evaluation.
    static func render(_ text: String, revealSpoilers: Bool) -> AttributedString {
        let key = ((revealSpoilers ? "1" : "0") + text) as NSString
        if let hit = renderCache.object(forKey: key) { return hit.value }
        let value = renderUncached(text, revealSpoilers: revealSpoilers)
        renderCache.setObject(RenderBox(value), forKey: key)
        return value
    }

    private struct HiddenRun {
        var range: NSRange
        var placeholder: String
    }

    /// Unrevealed spoiler/details content, with overlapping or nested runs
    /// merged into one range each, in source order. Adjacent but separate
    /// runs stay separate; empty details bodies hide nothing.
    private static func hiddenRuns(in runs: [MarkupRun]) -> [HiddenRun] {
        let found = runs.compactMap { run -> HiddenRun? in
            guard run.content.length > 0 else { return nil }
            switch run.style {
            case .spoiler: return HiddenRun(range: run.content, placeholder: hiddenSpoilerPlaceholder)
            case .details: return HiddenRun(range: run.content, placeholder: hiddenDetailsPlaceholder)
            default: return nil
            }
        }.sorted {
            $0.range.location < $1.range.location
                || ($0.range.location == $1.range.location && $0.range.length > $1.range.length)
        }
        var merged: [HiddenRun] = []
        for run in found {
            if var last = merged.last, run.range.location < NSMaxRange(last.range) {
                let end = max(NSMaxRange(last.range), NSMaxRange(run.range))
                last.range = NSRange(location: last.range.location, length: end - last.range.location)
                merged[merged.count - 1] = last
            } else {
                merged.append(run)
            }
        }
        return merged
    }

    /// The source with every hidden run's content replaced by its fixed
    /// placeholder, markers and visible markup kept. For the callers that
    /// must work on source text: truncating a collapsed post (cutting the
    /// raw text could remove a closing marker and expose the spoiler) and
    /// detecting links (a link inside a spoiler must not become a card or a
    /// preconnect). Unclosed markers are not a recognised spoiler and stay
    /// literal, exactly as the parser has always treated them.
    static func redactingHiddenContent(in text: String) -> String {
        // Cheap reject for the extraction helpers that call this on every
        // render: hidden runs can only come from these two markers.
        guard text.contains("||") || text.range(of: "<details", options: .caseInsensitive) != nil else { return text }
        let hidden = hiddenRuns(in: parse(text))
        guard !hidden.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for run in hidden.reversed() {
            result.replaceCharacters(in: run.range, with: run.placeholder)
        }
        return result as String
    }

    /// UTF-16 ranges of the unrevealed spoiler/details content in `text`,
    /// merged and in source order. For extractors that must leave the
    /// source itself intact (so a later reveal still has its words) but
    /// may not act on anything touching a hidden run.
    static func hiddenContentRanges(in text: String) -> [NSRange] {
        guard text.contains("||") || text.range(of: "<details", options: .caseInsensitive) != nil else { return [] }
        return hiddenRuns(in: parse(text)).map(\.range)
    }

    private static func renderUncached(_ text: String, revealSpoilers: Bool) -> AttributedString {
        let runs = parse(text)
        var result = PostTextLinks.attributed(text)
        guard !runs.isEmpty else { return result }
        // Find 253a: unrevealed content is removed below, not recoloured.
        // Clear-coloured characters were still the string VoiceOver read,
        // the share excerpt and the caption.
        let hidden = revealSpoilers ? [] : hiddenRuns(in: runs)
        func range(_ r: NSRange) -> Range<AttributedString.Index>? {
            guard r.length > 0, let sr = Range(r, in: text) else { return nil }
            return Range(sr, in: result)
        }
        // PostTextLinks ran over the RAW source, so a URL or mention
        // touching hidden content already carries a live .link whose
        // address contains the secret. Removing the hidden characters
        // left that attribute on the visible remainder. Strip every
        // pre-detected link that intersects a hidden run.
        if !hidden.isEmpty {
            let hiddenCharacters: [Range<Int>] = hidden.compactMap { h in
                guard let sr = Range(h.range, in: text) else { return nil }
                return text.distance(from: text.startIndex, to: sr.lowerBound)
                    ..< text.distance(from: text.startIndex, to: sr.upperBound)
            }
            let leaked = result.runs.compactMap { run -> Range<AttributedString.Index>? in
                guard run.link != nil else { return nil }
                let start = result.characters.distance(from: result.characters.startIndex, to: run.range.lowerBound)
                let end = result.characters.distance(from: result.characters.startIndex, to: run.range.upperBound)
                return hiddenCharacters.contains { $0.overlaps(start..<end) } ? run.range : nil
            }
            for leakedRange in leaked { result[leakedRange].link = nil }
        }
        for run in runs {
            // A link whose label or address touches hidden content is not
            // applied at all: its address must not survive on visible text.
            if run.style == .link, hidden.contains(where: { h in
                NSIntersectionRange(h.range, run.content).length > 0
                    || run.markers.contains { NSIntersectionRange(h.range, $0.range).length > 0 }
            }) { continue }
            guard let r = range(run.content) else { continue }
            switch run.style {
            case .bold: result[r].inlinePresentationIntent = (result[r].inlinePresentationIntent ?? []).union(.stronglyEmphasized)
            case .italic: result[r].inlinePresentationIntent = (result[r].inlinePresentationIntent ?? []).union(.emphasized)
            case .underline: result[r].underlineStyle = .single
            case .strike: result[r].strikethroughStyle = .single
            case .highlight: result[r].backgroundColor = Color.yellow.opacity(0.4)
            case .code: result[r].inlinePresentationIntent = .code; result[r].backgroundColor = Color.secondary.opacity(0.15)
            case .kbd: result[r].inlinePresentationIntent = .code; result[r].backgroundColor = Color.secondary.opacity(0.22)
            case .sup: result[r].baselineOffset = 6; result[r].font = .caption
            case .sub: result[r].baselineOffset = -3; result[r].font = .caption
            case .math: result[r].font = .system(.body, design: .serif).italic()
            case .abbr: result[r].underlineStyle = Text.LineStyle(pattern: .dot)
            case .color: if let c = colors[run.value ?? ""] { result[r].foregroundColor = c }
            case .link: if let url = URL(string: run.value ?? "") { result[r].link = url; result[r].foregroundColor = .accentColor; result[r].underlineStyle = .single }
            case .spoiler:
                // Unrevealed: replaced by the fixed placeholder below.
                if revealSpoilers { result[r].backgroundColor = Color.secondary.opacity(0.12) }
            case .summary: result[r].inlinePresentationIntent = .stronglyEmphasized
            case .details:
                if revealSpoilers { result[r].foregroundColor = .secondary }
            case .heading(let level): result[r].font = level == 1 ? .title3.bold() : (level == 2 ? .headline : .subheadline.bold())
            case .quote: result[r].foregroundColor = .secondary; result[r].inlinePresentationIntent = .emphasized
            case .codeBlock: result[r].inlinePresentationIntent = .code; result[r].backgroundColor = Color.secondary.opacity(0.12)
            case .checklist(let done): if done { result[r].strikethroughStyle = .single; result[r].foregroundColor = .secondary }
            case .bullet, .numbered, .divider: break
            }
        }
        // Hidden runs and markers together, back to front over the original
        // UTF-16 ranges. A marker inside or crossing hidden content is
        // dropped with it, so formatting, links, mentions or code inside a
        // spoiler can neither leak a fragment nor leave a live link; the
        // placeholder is a fresh, unstyled piece.
        struct Edit {
            var range: NSRange
            var replacement: String?
            var hidden: Bool
        }
        var edits = hidden.map { Edit(range: $0.range, replacement: $0.placeholder, hidden: true) }
        edits += runs.flatMap(\.markers)
            .filter { marker in
                marker.range.length > 0
                    && !hidden.contains { NSIntersectionRange($0.range, marker.range).length > 0 }
            }
            .map { Edit(range: $0.range, replacement: $0.replacement, hidden: false) }
        edits.sort {
            $0.range.location > $1.range.location
                || ($0.range.location == $1.range.location && $0.hidden && !$1.hidden)
        }
        var lastStart = Int.max
        for edit in edits where NSMaxRange(edit.range) <= lastStart {
            guard let sr = Range(edit.range, in: text), let ar = Range(sr, in: result) else { continue }
            if let rep = edit.replacement {
                var piece = AttributedString(rep)
                piece.foregroundColor = .secondary
                if edit.hidden { piece.backgroundColor = Color.secondary.opacity(0.18) }
                result.replaceSubrange(ar, with: piece)
            } else {
                result.removeSubrange(ar)
            }
            lastStart = edit.range.location
        }
        return result
    }

    static func hasHiddenContent(_ text: String) -> Bool {
        parse(text).contains { $0.style == .spoiler || $0.style == .details }
    }

    // MARK: Editor highlighting (live WYSIWYG over the raw markup)

    static func highlight(_ storage: NSTextStorage, baseFont: UIFont, textColor: UIColor = .label) {
        let text = storage.string
        let full = NSRange(location: 0, length: (text as NSString).length)
        storage.beginEditing()
        storage.setAttributes([.font: baseFont, .foregroundColor: textColor], range: full)
        let runs = parse(text)
        func traits(_ r: NSRange, _ t: UIFontDescriptor.SymbolicTraits) {
            storage.enumerateAttribute(.font, in: r) { value, sub, _ in
                let f = (value as? UIFont) ?? baseFont
                if let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(t)) {
                    storage.addAttribute(.font, value: UIFont(descriptor: d, size: f.pointSize), range: sub)
                }
            }
        }
        let mono = UIFont.monospacedSystemFont(ofSize: baseFont.pointSize * 0.92, weight: .regular)
        for run in runs {
            let r = run.content
            guard r.location != NSNotFound, NSMaxRange(r) <= full.length else { continue }
            switch run.style {
            case .bold, .summary: traits(r, .traitBold)
            case .italic, .quote: traits(r, .traitItalic); if run.style == .quote { storage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: r) }
            case .underline: storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            case .strike: storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            case .highlight: storage.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.35), range: r)
            case .spoiler: storage.addAttribute(.backgroundColor, value: UIColor.secondaryLabel.withAlphaComponent(0.28), range: r); storage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: r)
            case .code, .kbd, .codeBlock:
                storage.addAttribute(.font, value: mono, range: r)
                storage.addAttribute(.backgroundColor, value: UIColor.secondaryLabel.withAlphaComponent(0.14), range: r)
            case .sup: storage.addAttribute(.baselineOffset, value: 5, range: r); storage.addAttribute(.font, value: baseFont.withSize(baseFont.pointSize * 0.72), range: r)
            case .sub: storage.addAttribute(.baselineOffset, value: -3, range: r); storage.addAttribute(.font, value: baseFont.withSize(baseFont.pointSize * 0.72), range: r)
            case .math:
                if let d = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withDesign(.serif)?.withSymbolicTraits(.traitItalic) { storage.addAttribute(.font, value: UIFont(descriptor: d, size: baseFont.pointSize), range: r) }
            case .abbr: storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue, range: r)
            case .color: if let c = colorUI[run.value ?? ""] { storage.addAttribute(.foregroundColor, value: c, range: r) }
            case .link:
                storage.addAttribute(.foregroundColor, value: UIColor.tintColor, range: r)
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            case .details: storage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: r)
            case .heading(let level):
                let size = baseFont.pointSize * (level == 1 ? 1.3 : (level == 2 ? 1.15 : 1.05))
                storage.addAttribute(.font, value: UIFont.systemFont(ofSize: size, weight: .bold), range: r)
            case .checklist(let done): if done { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
            case .bullet, .numbered, .divider: break
            }
            // Markers: very faint and slightly smaller.
            for marker in run.markers where marker.range.length > 0 && NSMaxRange(marker.range) <= full.length {
                storage.addAttribute(.foregroundColor, value: UIColor.tertiaryLabel.withAlphaComponent(0.45), range: marker.range)
                storage.addAttribute(.font, value: baseFont.withSize(baseFont.pointSize * 0.78), range: marker.range)
                storage.removeAttribute(.backgroundColor, range: marker.range)
                storage.removeAttribute(.underlineStyle, range: marker.range)
                storage.removeAttribute(.strikethroughStyle, range: marker.range)
            }
        }
        storage.endEditing()
    }
}

// MARK: - Tools

enum ModulaFormatTool: String, CaseIterable, Identifiable {
    case bold, italic, underline, strike, highlight
    case heading, quote, bullet, numbered, checklist
    case code, codeBlock, sup, math, color
    case mention, hashtag, divider, link
    case kbd, mark, sub, htmlSup, details, abbr
    case clear
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bold: "Bold"; case .italic: "Italic"; case .underline: "Underline"; case .strike: "Strikethrough"; case .highlight: "Highlight"
        case .heading: "Heading"; case .quote: "Quote"; case .bullet: "Bulleted list"; case .numbered: "Numbered list"; case .checklist: "Checklist"
        case .code: "Code"; case .codeBlock: "Code block"; case .sup: "Superscript"; case .math: "Inline math"; case .color: "Text colour"
        case .mention: "Mention"; case .hashtag: "Hashtag"; case .divider: "Divider"; case .link: "Link"
        case .kbd: "Keyboard key"; case .mark: "Mark"; case .sub: "Subscript"; case .htmlSup: "Superscript (HTML)"; case .details: "Collapsible details"; case .abbr: "Abbreviation"
        case .clear: "Clear formatting"
        }
    }

    var systemImage: String {
        switch self {
        case .bold: "bold"; case .italic: "italic"; case .underline: "underline"; case .strike: "strikethrough"; case .highlight: "highlighter"
        case .heading: "textformat.size"; case .quote: "text.quote"; case .bullet: "list.bullet"; case .numbered: "list.number"; case .checklist: "checklist"
        case .code: "chevron.left.forwardslash.chevron.right"; case .codeBlock: "curlybraces.square"; case .sup: "textformat.superscript"; case .math: "function"; case .color: "paintpalette"
        case .mention: "at"; case .hashtag: "number"; case .divider: "minus"; case .link: "link"
        case .kbd: "keyboard"; case .mark: "rectangle.dashed"; case .sub: "textformat.subscript"; case .htmlSup: "textformat.superscript"; case .details: "chevron.right.square"; case .abbr: "character.book.closed"
        case .clear: "eraser"
        }
    }

    static let groups: [(String, [ModulaFormatTool])] = [
        ("Text", [.bold, .italic, .underline, .strike, .highlight]),
        ("Blocks", [.heading, .quote, .bullet, .numbered, .checklist]),
        ("Code", [.code, .codeBlock, .sup, .math, .color]),
        ("Insert", [.mention, .hashtag, .divider, .link]),
        ("HTML", [.kbd, .mark, .sub, .htmlSup, .details, .abbr]),
        ("", [.clear]),
    ]

    /// What the composer's "Aa" bar shows (no HTML group). The modula
    /// keyboard's own formatting strip reads the same groups, so the
    /// keyboard can never offer a tool the bar does not, or lose one.
    static var barGroups: [(String, [ModulaFormatTool])] { groups.filter { $0.0 != "HTML" } }

    /// The text colours both formatting surfaces offer, in one place.
    static let colourNames = ["red", "orange", "yellow", "green", "teal", "blue", "purple", "pink", "gray"]

    var inlineMarkers: (String, String)? {
        switch self {
        case .bold: ("**", "**"); case .italic: ("_", "_"); case .underline: ("++", "++"); case .strike: ("~~", "~~"); case .highlight: ("==", "==")
        case .code: ("`", "`"); case .sup: ("^", "^"); case .math: ("$", "$")
        case .kbd: ("<kbd>", "</kbd>"); case .mark: ("<mark>", "</mark>"); case .sub: ("<sub>", "</sub>"); case .htmlSup: ("<sup>", "</sup>")
        default: nil
        }
    }

    var linePrefix: String? {
        switch self {
        case .heading: "## "; case .quote: "> "; case .bullet: "- "; case .numbered: "1. "; case .checklist: "- [ ] "
        default: nil
        }
    }

    /// Styles that light this tool up in the bar.
    func matches(_ style: MarkupStyle) -> Bool {
        switch (self, style) {
        case (.bold, .bold), (.italic, .italic), (.underline, .underline), (.strike, .strike), (.highlight, .highlight),
             (.quote, .quote), (.bullet, .bullet), (.numbered, .numbered), (.code, .code), (.codeBlock, .codeBlock),
             (.sup, .sup), (.math, .math), (.color, .color), (.link, .link), (.kbd, .kbd), (.sub, .sub), (.abbr, .abbr), (.details, .details), (.details, .summary):
            true
        case (.heading, .heading), (.checklist, .checklist): true
        default: false
        }
    }
}

// MARK: - Caret text (I12)
//
// Inserts used to follow the end of the draft, not the caret: suggestion
// regexes were anchored to the end of the text, panel emoji and GIFs were
// appended by each host, and an external write forced the selection to the
// end. This is the one place that decides where a piece of text lands.
// Everything here is pure and works in UTF-16 ranges, because that is what
// UITextView selections are; graphemes are never split.

/// A mention or hashtag token at the caret, with the exact draft it was
/// read from. Applying a suggestion replaces this range only, and only
/// while the draft is still that draft: a suggestion the person has typed
/// past is dropped, never applied to whatever is at the end now.
struct ModulaComposerToken: Equatable {
    let query: String
    let range: NSRange
    let source: String
}

enum ModulaCaretText {
    static func mentionToken(in text: String, selection: NSRange) -> ModulaComposerToken? {
        token(in: text, selection: selection, sigil: "@", allowsDot: true, minimum: 0, maximum: 30)
    }

    static func hashtagToken(in text: String, selection: NSRange) -> ModulaComposerToken? {
        token(in: text, selection: selection, sigil: "#", allowsDot: false, minimum: 1, maximum: 40)
    }

    /// The token the caret is in, whole: a caret in the middle of a mention
    /// still names that mention, so replacing it leaves no tail behind. The
    /// character sets and limits are the ones the end-anchored regexes had;
    /// only the anchor moved. A selection is not a caret, and an email
    /// address is not a mention.
    private static func token(in text: String, selection: NSRange, sigil: Character, allowsDot: Bool, minimum: Int, maximum: Int) -> ModulaComposerToken? {
        guard selection.length == 0, let caretRange = Range(clamped(selection, in: text), in: text) else { return nil }
        let caret = caretRange.lowerBound
        var bodyStart = caret
        while bodyStart > text.startIndex {
            let previous = text.index(before: bodyStart)
            guard isTokenCharacter(text[previous], allowsDot: allowsDot) else { break }
            bodyStart = previous
        }
        guard bodyStart > text.startIndex else { return nil }
        let sigilIndex = text.index(before: bodyStart)
        guard text[sigilIndex] == sigil else { return nil }
        if sigilIndex > text.startIndex {
            guard text[text.index(before: sigilIndex)].isWhitespace else { return nil }
        }
        var end = caret
        while end < text.endIndex, isTokenCharacter(text[end], allowsDot: allowsDot) {
            end = text.index(after: end)
        }
        let query = String(text[bodyStart..<end])
        guard query.count >= minimum, query.count <= maximum else { return nil }
        return ModulaComposerToken(query: query, range: NSRange(sigilIndex..<end, in: text), source: text)
    }

    private static func isTokenCharacter(_ character: Character, allowsDot: Bool) -> Bool {
        guard character.isASCII else { return false }
        return character.isLetter || character.isNumber || character == "_" || (allowsDot && character == ".")
    }

    /// One edit replacing a token with the chosen word, or nil when the
    /// draft has moved on. At the end the word gets the space typing
    /// continues after, as before; mid-draft no second space is added, and
    /// the caret steps over the one that was already there.
    static func replacing(_ token: ModulaComposerToken, with word: String, in text: String) -> (range: NSRange, replacement: String, caret: NSRange)? {
        guard token.source == text, let range = Range(token.range, in: text) else { return nil }
        let after: Character? = range.upperBound < text.endIndex ? text[range.upperBound] : nil
        let replacement = word + (after == nil ? " " : "")
        var caret = token.range.location + (replacement as NSString).length
        if after == " " { caret += 1 }
        return (token.range, replacement, NSRange(location: caret, length: 0))
    }

    /// One edit putting a piece at the selection, replacing it when there
    /// is one. No known caret (the field was never focused) means the end,
    /// which is where a panel pick into an untouched draft belongs.
    /// Separated pieces (chat emoji, GIF URLs, sticker emoji) keep a space
    /// between themselves and the words on either side, so a URL dropped
    /// mid-sentence stays a URL; verbatim pieces (comment and post emoji)
    /// land exactly as picked.
    static func insertion(of piece: String, in text: String, selection: NSRange?, separated: Bool) -> (range: NSRange, replacement: String, caret: NSRange) {
        let range = clamped(selection ?? NSRange(location: (text as NSString).length, length: 0), in: text)
        var lead = ""
        var trail = ""
        if separated, let swiftRange = Range(range, in: text) {
            if swiftRange.lowerBound > text.startIndex, !text[text.index(before: swiftRange.lowerBound)].isWhitespace { lead = " " }
            if swiftRange.upperBound < text.endIndex, !text[swiftRange.upperBound].isWhitespace { trail = " " }
        }
        let caret = range.location + ((lead + piece) as NSString).length
        return (range, lead + piece + trail, NSRange(location: caret, length: 0))
    }

    /// One edit putting a block (a quoted post, a contact, an event, a
    /// code fence) at the selection, replacing it when there is one. A
    /// block keeps its own line, as the old end-append did with its
    /// newline separator: a newline is added on a side only where the
    /// words already there do not provide one, so an empty draft and a
    /// caret on a blank line gain no blank lines of their own. The caret
    /// lands after the block, before any newline added after it.
    static func blockInsertion(of piece: String, in text: String, selection: NSRange?) -> (range: NSRange, replacement: String, caret: NSRange) {
        let range = clamped(selection ?? NSRange(location: (text as NSString).length, length: 0), in: text)
        var lead = ""
        var trail = ""
        if let swiftRange = Range(range, in: text) {
            if swiftRange.lowerBound > text.startIndex, !text[text.index(before: swiftRange.lowerBound)].isNewline { lead = "\n" }
            if swiftRange.upperBound < text.endIndex, !text[swiftRange.upperBound].isNewline { trail = "\n" }
        }
        let caret = range.location + ((lead + piece) as NSString).length
        return (range, lead + piece + trail, NSRange(location: caret, length: 0))
    }

    /// The word the caret has just finished, for suggestions that follow
    /// a word (the studio word-emoji rail). Only a caret at the end of a
    /// word names one: mid-word the word is not finished, after a space
    /// there is nothing to follow, and a selection is not a caret. No
    /// known caret reads as the end of an untouched draft, which is
    /// where the rail read the last word before.
    static func wordEndingAtCaret(in text: String, selection: NSRange?) -> String? {
        let range = selection ?? NSRange(location: (text as NSString).length, length: 0)
        guard range.length == 0, let caretRange = Range(clamped(range, in: text), in: text) else { return nil }
        let caret = caretRange.lowerBound
        if caret < text.endIndex, !text[caret].isWhitespace { return nil }
        var start = caret
        while start > text.startIndex, !text[text.index(before: start)].isWhitespace {
            start = text.index(before: start)
        }
        guard start < caret else { return nil }
        return String(text[start..<caret])
    }

    /// Where the selection belongs after an external write (draft restore,
    /// dictation, translation): text around it unchanged keeps it exactly,
    /// a change before it shifts it, and a change through it collapses to
    /// the end of that change. A caret sitting on the change itself follows
    /// it, so a restored draft and an append at the caret end up after the
    /// new words rather than before them. Nothing is forced to the end of
    /// the whole draft.
    static func preservedSelection(from old: String, to new: String, selection: NSRange) -> NSRange {
        let oldChars = Array(old)
        let newChars = Array(new)
        var prefix = 0
        while prefix < oldChars.count, prefix < newChars.count, oldChars[prefix] == newChars[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < oldChars.count - prefix, suffix < newChars.count - prefix,
              oldChars[oldChars.count - 1 - suffix] == newChars[newChars.count - 1 - suffix] { suffix += 1 }
        let oldChangeEnd = oldChars.count - suffix
        let newChangeEnd = newChars.count - suffix
        let bounded = clamped(selection, in: old)
        let start = characterOffset(bounded.location, in: oldChars)
        let end = characterOffset(bounded.location + bounded.length, in: oldChars)
        let result: (Int, Int)
        if start == end, start == prefix, oldChangeEnd != prefix || newChangeEnd != prefix {
            result = (newChangeEnd, newChangeEnd)
        } else if end <= prefix {
            result = (start, end)
        } else if start >= oldChangeEnd {
            let delta = newChangeEnd - oldChangeEnd
            result = (start + delta, end + delta)
        } else {
            result = (newChangeEnd, newChangeEnd)
        }
        let location = utf16Offset(result.0, in: newChars)
        return NSRange(location: location, length: utf16Offset(result.1, in: newChars) - location)
    }

    /// A range the text can actually hold, snapped out of any grapheme it
    /// would split: a caret inside an emoji stands before it, a selection
    /// covers whole characters. Boundaries are Swift Characters, not
    /// NSString composed sequences, so a ZWJ family emoji is one
    /// character here too and never splits into its people.
    static func clamped(_ range: NSRange, in text: String) -> NSRange {
        let total = (text as NSString).length
        guard total > 0 else { return NSRange(location: 0, length: 0) }
        let location = min(max(range.location, 0), total)
        let length = min(max(range.length, 0), total - location)
        var boundaries = [0]
        for character in text { boundaries.append(boundaries[boundaries.count - 1] + String(character).utf16.count) }
        let start = boundaries.last { $0 <= location } ?? 0
        guard length > 0 else { return NSRange(location: start, length: 0) }
        let end = boundaries.first { $0 >= location + length } ?? total
        return NSRange(location: start, length: end - start)
    }

    private static func characterOffset(_ utf16: Int, in characters: [Character]) -> Int {
        var total = 0
        for (index, character) in characters.enumerated() {
            if total >= utf16 { return index }
            total += String(character).utf16.count
        }
        return characters.count
    }

    private static func utf16Offset(_ characters: Int, in all: [Character]) -> Int {
        all.prefix(max(characters, 0)).reduce(0) { $0 + String($1).utf16.count }
    }
}

// MARK: - Editor controller

@MainActor @Observable
final class ModulaRichEditorController {
    @ObservationIgnored weak var textView: UITextView?
    @ObservationIgnored var commit: ((String) -> Void)?
    private(set) var active: Set<ModulaFormatTool> = []
    /// The caret the person last left in this field. Opening a panel
    /// resigns the field, so the text view alone cannot be asked where the
    /// pick belongs; nil until the field has been edited, which insertion
    /// reads as the end of an untouched draft.
    @ObservationIgnored private(set) var lastSelection: NSRange?

    /// The live selection while editing, the remembered one after.
    var knownSelection: NSRange? {
        if let textView, textView.isFirstResponder { return textView.selectedRange }
        return lastSelection
    }

    /// An IME composition is on screen: it owns the field until it commits,
    /// so nothing inserts, queries or rehighlights over it.
    var hasMarkedText: Bool { textView?.markedTextRange != nil }

    func noteSelection(_ range: NSRange) { lastSelection = range }

    /// The one selection-aware insertion command (I12): emoji, GIF and
    /// sticker text land at the caret, replace a selection, and leave the
    /// caret after themselves, as one text-view edit. False when there is
    /// no editor to insert into or a composition owns the field; a host
    /// may only fall back to its own text in the first case, never over
    /// marked text.
    @discardableResult
    func insert(_ piece: String, separated: Bool = false) -> Bool {
        guard let tv = textView, tv.markedTextRange == nil, !piece.isEmpty else { return false }
        let edit = ModulaCaretText.insertion(of: piece, in: tv.text, selection: knownSelection, separated: separated)
        return replace(edit.range, with: edit.replacement, select: edit.caret)
    }

    /// The same command for a block that keeps its own line (comment
    /// Quote post, Contact, Event): at the caret, never appended, with
    /// the newline separation the old append gave it. False on the same
    /// terms as insert, so a host fallback is no-editor only.
    @discardableResult
    func insertBlock(_ piece: String) -> Bool {
        guard let tv = textView, tv.markedTextRange == nil, !piece.isEmpty else { return false }
        let edit = ModulaCaretText.blockInsertion(of: piece, in: tv.text, selection: knownSelection)
        return replace(edit.range, with: edit.replacement, select: edit.caret)
    }

    /// Apply a suggestion to the token it was offered for. False, with the
    /// draft untouched, when the draft has moved on since the token was
    /// read or a composition is active.
    @discardableResult
    func apply(_ token: ModulaComposerToken, word: String) -> Bool {
        guard let tv = textView, tv.markedTextRange == nil,
              let edit = ModulaCaretText.replacing(token, with: word, in: tv.text) else { return false }
        return replace(edit.range, with: edit.replacement, select: edit.caret)
    }

    func refreshActive() {
        guard let tv = textView else { if !active.isEmpty { active = [] }; return }
        // No markup characters: nothing can be active, skip the parse.
        if !tv.text.contains(where: { "*_~=|`<>[]^$#-".contains($0) }) {
            if !active.isEmpty { active = [] }
            return
        }
        let sel = tv.selectedRange
        let runs = ModulaMarkup.parse(tv.text)
        var set = Set<ModulaFormatTool>()
        for run in runs {
            let outer = NSRange(location: run.content.location - (run.markers.first?.range.length ?? 0), length: run.content.length + run.markers.reduce(0) { $0 + $1.range.length })
            let hit = sel.length == 0 ? (NSLocationInRange(sel.location, run.content) || sel.location == NSMaxRange(run.content) && run.content.length >= 0 && NSLocationInRange(sel.location, outer)) : NSIntersectionRange(sel, run.content).length == sel.length
            if hit { for tool in ModulaFormatTool.allCases where tool.matches(run.style) { set.insert(tool) } }
        }
        if set != active { active = set }
    }

    @discardableResult
    private func replace(_ range: NSRange, with string: String, select: NSRange? = nil) -> Bool {
        guard let tv = textView, let start = tv.position(from: tv.beginningOfDocument, offset: range.location),
              let end = tv.position(from: start, offset: range.length), let r = tv.textRange(from: start, to: end) else { return false }
        tv.replace(r, withText: string)
        if let select { tv.selectedRange = select }
        // The edit moves the caret whether or not the field is first
        // responder, so a panel pick after this one lands after it.
        lastSelection = tv.selectedRange
        commit?(tv.text)
        refreshActive()
        return true
    }

    func apply(_ tool: ModulaFormatTool, value: String? = nil) {
        guard let tv = textView else { return }
        if !tv.isFirstResponder { tv.becomeFirstResponder() }
        let ns = tv.text as NSString
        let sel = tv.selectedRange
        switch tool {
        case .clear:
            clear(in: sel.length > 0 ? sel : NSRange(location: 0, length: ns.length))
        case .mention, .hashtag:
            let needsSpace = sel.location > 0 && !(ns.substring(with: NSRange(location: sel.location - 1, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            let token = (needsSpace ? " " : "") + (tool == .mention ? "@" : "#")
            replace(sel, with: token, select: NSRange(location: sel.location + (token as NSString).length, length: 0))
        case .divider:
            let lead = sel.location > 0 && ns.substring(with: NSRange(location: sel.location - 1, length: 1)) != "\n" ? "\n" : ""
            let insert = lead + "---\n"
            replace(sel, with: insert, select: NSRange(location: sel.location + (insert as NSString).length, length: 0))
        case .codeBlock:
            let inner = ns.substring(with: sel)
            let lead = sel.location > 0 && ns.substring(with: NSRange(location: sel.location - 1, length: 1)) != "\n" ? "\n" : ""
            let insert = lead + "```\n" + inner + "\n```\n"
            let caret = sel.location + (lead as NSString).length + 4 + (inner as NSString).length
            replace(sel, with: insert, select: NSRange(location: caret, length: 0))
        case .color:
            wrap(sel, open: "<span color=\"\(value ?? "pink")\">", close: "</span>", tool: tool)
        case .details:
            let inner = sel.length > 0 ? ns.substring(with: sel) : ""
            let open = "<details><summary>Summary</summary>"
            let insert = open + inner + "</details>"
            replace(sel, with: insert, select: NSRange(location: sel.location + 18, length: 7))
        case .abbr:
            wrap(sel, open: "<abbr title=\"\(value ?? "meaning")\">", close: "</abbr>", tool: tool)
        default:
            if let prefix = tool.linePrefix { toggleLinePrefix(prefix, tool: tool, sel: sel) }
            else if let (open, close) = tool.inlineMarkers { wrap(sel, open: open, close: close, tool: tool) }
        }
        HapticEngine.shared.play(.selection)
    }

    func insertLink(text: String, url: String) {
        guard let tv = textView else { return }
        let sel = tv.selectedRange
        let label = text.isEmpty ? url : text
        let insert = "[\(label)](\(url))"
        replace(sel, with: insert, select: NSRange(location: sel.location + (insert as NSString).length, length: 0))
    }

    func insertAbbreviation(_ abbr: String, title: String) {
        guard let tv = textView else { return }
        let sel = tv.selectedRange
        let safeTitle = title.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "")
        let insert = "<abbr title=\"\(String(safeTitle.prefix(80)))\">\(abbr)</abbr>"
        replace(sel, with: insert, select: NSRange(location: sel.location + (insert as NSString).length, length: 0))
    }

    var selectedText: String {
        guard let tv = textView else { return "" }
        return (tv.text as NSString).substring(with: tv.selectedRange)
    }

    /// Toggles a wrapping style on the selection, or on the typing position.
    private func wrap(_ sel: NSRange, open: String, close: String, tool: ModulaFormatTool) {
        guard let tv = textView else { return }
        let ns = tv.text as NSString
        let o = (open as NSString).length, c = (close as NSString).length
        // Already styled → unwrap (or step out of an empty pair / past the closing marker).
        if let run = ModulaMarkup.parse(tv.text).first(where: { tool.matches($0.style) && (sel.length == 0 ? (NSLocationInRange(sel.location, $0.content) || sel.location == NSMaxRange($0.content)) : NSIntersectionRange(sel, $0.content).length == sel.length) }),
           let first = run.markers.first, let last = run.markers.last, run.markers.count == 2 {
            if sel.length == 0 && run.content.length > 0 {
                // Step out: move caret after the closing marker so typing continues unstyled.
                tv.selectedRange = NSRange(location: NSMaxRange(last.range), length: 0)
                refreshActive()
                return
            }
            let inner = ns.substring(with: run.content)
            let whole = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
            replace(whole, with: inner, select: NSRange(location: first.range.location, length: (inner as NSString).length))
            return
        }
        // Empty pair right at the caret → remove it.
        if sel.length == 0, sel.location >= o, sel.location + c <= ns.length,
           ns.substring(with: NSRange(location: sel.location - o, length: o)) == open, ns.substring(with: NSRange(location: sel.location, length: c)) == close {
            replace(NSRange(location: sel.location - o, length: o + c), with: "", select: NSRange(location: sel.location - o, length: 0))
            return
        }
        let inner = ns.substring(with: sel)
        if sel.length == 0 {
            replace(sel, with: open + close, select: NSRange(location: sel.location + o, length: 0))
        } else {
            replace(sel, with: open + inner + close, select: NSRange(location: sel.location + o, length: sel.length))
        }
    }

    private func toggleLinePrefix(_ prefix: String, tool: ModulaFormatTool, sel: NSRange) {
        guard let tv = textView else { return }
        let ns = tv.text as NSString
        let lineRange = ns.lineRange(for: sel)
        var lines = ns.substring(with: lineRange).components(separatedBy: "\n")
        let trailingNewline = lines.last == "" && lines.count > 1
        if trailingNewline { lines.removeLast() }
        let prefixes = ["# ", "## ", "### ", "> ", "- [ ] ", "- [x] ", "- ", "* "]
        let allHave = lines.allSatisfy { line in tool == .numbered ? line.range(of: #"^\d{1,3}\. "#, options: .regularExpression) != nil : line.hasPrefix(prefix) }
        var number = 1
        let updated = lines.map { line -> String in
            var stripped = line
            if let r = stripped.range(of: #"^\d{1,3}\. "#, options: .regularExpression) { stripped.removeSubrange(r) }
            else if let p = prefixes.first(where: { stripped.hasPrefix($0) }) { stripped.removeFirst(p.count) }
            if allHave { return stripped }
            defer { number += 1 }
            return (tool == .numbered ? "\(number). " : prefix) + stripped
        }
        let joined = updated.joined(separator: "\n") + (trailingNewline ? "\n" : "")
        let delta = (joined as NSString).length - lineRange.length
        replace(lineRange, with: joined, select: NSRange(location: max(lineRange.location, NSMaxRange(sel) + delta), length: 0))
    }

    private func clear(in range: NSRange) {
        guard let tv = textView else { return }
        let runs = ModulaMarkup.parse(tv.text)
        var markers = runs.filter { NSIntersectionRange($0.content, range).length > 0 || NSLocationInRange($0.content.location, range) }.flatMap(\.markers).map(\.range).filter { $0.length > 0 }
        markers.sort { $0.location > $1.location }
        var text = tv.text as NSString
        var lastStart = Int.max
        for m in markers where NSMaxRange(m) <= lastStart {
            text = text.replacingCharacters(in: m, with: "") as NSString
            lastStart = m.location
        }
        replace(NSRange(location: 0, length: (tv.text as NSString).length), with: text as String, select: NSRange(location: min(range.location, text.length), length: 0))
    }
}

// MARK: - Return-to-send (I03)

/// Send is an input EVENT, never a property of the text value. The composer
/// used to observe its text and send whenever the value ended in a newline,
/// so a multi-line paste ending in one, an external draft restore, or a
/// translation could send a message nobody asked to send. The only thing
/// that sends now is the editor delegate seeing Return itself: the keyboard
/// replacing the selection with exactly one newline, outside a paste, with
/// no IME marked text on screen, and not a hardware Shift/Option-Return
/// (which means "new line" even when Return sends).
enum ModulaComposerReturnPolicy {
    static func shouldSend(
        replacement: String,
        returnSends: Bool,
        isPasting: Bool,
        hasMarkedText: Bool,
        isHardwareNewline: Bool
    ) -> Bool {
        returnSends
            && replacement == "\n"
            && !isPasting
            && !hasMarkedText
            && !isHardwareNewline
    }
}

/// The composer's text view. It exists so the delegate can tell Return apart
/// from the other ways a newline can arrive: a paste (even of a single
/// newline, which is otherwise indistinguishable from Return in
/// shouldChangeTextIn) and a hardware Shift/Option-Return.
final class ModulaComposerTextView: UITextView {
    /// True only for the synchronous duration of super.paste, which is when
    /// the delegate is asked about the pasted text.
    var isPasting = false
    var isHardwareNewline = false
    var returnSends = false

    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        super.paste(sender)
    }

    override var keyCommands: [UIKeyCommand]? {
        // Only claim these when Return would otherwise send, and never while
        // an IME composition is on screen: the input method owns the keys
        // until it commits.
        guard returnSends, markedTextRange == nil else { return super.keyCommands }
        return (super.keyCommands ?? []) + [
            UIKeyCommand(title: "New Line", action: #selector(insertHardwareNewline), input: "\r", modifierFlags: .shift),
            UIKeyCommand(title: "New Line", action: #selector(insertHardwareNewline), input: "\r", modifierFlags: .alternate),
        ]
    }

    @objc private func insertHardwareNewline() {
        guard markedTextRange == nil else { return }
        isHardwareNewline = true
        defer { isHardwareNewline = false }
        insertText("\n")
    }
}

// MARK: - Live editor (UITextView)

struct ModulaRichTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var controller: ModulaRichEditorController
    var enabled = true
    var spellCheck = true
    var autocapitalize = true
    var returnSends = false
    /// False is the plain composer field: no markup highlighting, no list
    /// continuation, smart quotes left alone. The plain field comes through
    /// this editor only when Return sends, because a vertical SwiftUI
    /// TextField reports no Return event at all — the newline simply appears
    /// in the binding, which is what made paste look like Send (I03).
    var richText = true
    var maxLines: CGFloat = 6
    var onReturn: () -> Void = {}
    /// The caret moved while editing: suggestion queries are read at the
    /// caret, so moving it into or out of a token matters as much as typing.
    var onSelectionChange: (() -> Void)? = nil
    /// Identity whose local learned words the optional modula keyboard
    /// may use. Nil still allows the keyboard; nothing is learned.
    var keyboardIdentity: String? = nil
    /// Eligible editors only. Secure, password, payment, email and
    /// handle fields are never this editor, and a host can still refuse.
    var keyboardEligible = false
    /// The surface's own colour for the keyboard material (a chat theme
    /// accent); nil leaves the keyboard on the app accent.
    var keyboardTint: Color? = nil
    /// The real formatting tools for the modula keyboard's own "Aa"
    /// (Andrei, 2026-12-17), supplied only by a rich surface. Nil keeps
    /// the keyboard a keyboard: no dead "Aa" on a plain field.
    var keyboardFormatting: ModulaKeyboardFormatting? = nil
    /// Which keyboard is really showing, so a host can hand its field
    /// tools back the moment the person switches to Apple's.
    var onModulaKeyboardChange: ((Bool) -> Void)? = nil
    /// The surface's real emoji panel, for the modula keyboard's emoji
    /// key (Andrei, 2026-12-18): the same panel, state and presentation
    /// the surface's own emoji button uses. Nil leaves the keyboard
    /// without an emoji key, never with a lesser grid of its own.
    var onKeyboardEmojiPanel: (() -> Void)? = nil
    /// Find 560: fail closed. A surface opts in by name; chat, In-Mail
    /// and other sensitive composers never do until Writing Tools data
    /// handling is verified on a real device.
    var writingTools: ModulaWritingToolsPolicy = .disabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ModulaComposerTextView {
        let tv = ModulaComposerTextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.font = UIFont.preferredFont(forTextStyle: .body)
        tv.adjustsFontForContentSizeCategory = true
        tv.textContainerInset = UIEdgeInsets(top: 11, left: 0, bottom: 11, right: 0)
        tv.textContainer.lineFragmentPadding = 0
        tv.isScrollEnabled = false
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.text = text
        tv.writingToolsBehavior = writingTools.uiKit
        tv.accessibilityIdentifier = richText ? "composer.richfield" : "composer.plainfield"
        controller.textView = tv
        controller.commit = { [weak coordinator = context.coordinator] value in coordinator?.push(value) }
        context.coordinator.rehighlight(tv)
        return tv
    }

    func updateUIView(_ tv: ModulaComposerTextView, context: Context) {
        context.coordinator.parent = self
        tv.isEditable = enabled
        tv.autocorrectionType = spellCheck ? .default : .no
        tv.spellCheckingType = spellCheck ? .default : .no
        tv.autocapitalizationType = autocapitalize ? .sentences : .none
        tv.returnKeyType = returnSends ? .send : .default
        context.coordinator.keyboardHost.update(
            tv,
            enabled: keyboardEligible && ModulaPreferences.modulaKeyboard,
            configuration: ModulaKeyboardConfiguration(
                identity: keyboardIdentity,
                returnSends: returnSends,
                autoCapitalise: autocapitalize,
                tint: keyboardTint,
                formatting: keyboardFormatting,
                onKeyboardChange: onModulaKeyboardChange,
                onReturn: onReturn,
                onEmojiPanel: onKeyboardEmojiPanel))
        tv.returnSends = returnSends
        tv.writingToolsBehavior = writingTools.uiKit
        // Smart quotes/dashes would break HTML attributes like title="…".
        tv.smartQuotesType = richText ? .no : .default
        tv.smartDashesType = richText ? .no : .default
        // Never overwrite an IME composition in progress: an external write
        // landing mid-composition would destroy the marked text. The
        // composition owns the field until it commits, and textViewDidChange
        // then pushes what the person actually typed.
        // Writing Tools owns the field while it is active (find 560):
        // the binding is deliberately stale then, so an external write
        // must not overwrite a proofread in progress.
        if tv.text != text, tv.markedTextRange == nil, !tv.isWritingToolsActive {
            // I12: an external write preserves the selection where the text
            // around it is unchanged. This used to force the caret to the
            // end, so a restore, a dictation update or a translation threw
            // away the place the person was editing.
            let preserved = ModulaCaretText.preservedSelection(
                from: tv.text, to: text, selection: controller.knownSelection ?? tv.selectedRange)
            tv.text = text
            context.coordinator.rehighlight(tv)
            tv.selectedRange = preserved
            if controller.lastSelection != nil { controller.noteSelection(preserved) }
        }
        if isFocused && !tv.isFirstResponder && tv.window != nil {
            DispatchQueue.main.async { tv.becomeFirstResponder() }
        } else if !isFocused && tv.isFirstResponder {
            DispatchQueue.main.async { tv.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ModulaComposerTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        // Layout passes re-ask often; only re-measure text when the text or width changed.
        if let cached = context.coordinator.cachedSize(width: width, text: uiView.text) { return cached }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let lineHeight = (uiView.font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let maxHeight = lineHeight * maxLines + 22
        let shouldScroll = fitting.height > maxHeight
        if uiView.isScrollEnabled != shouldScroll { DispatchQueue.main.async { uiView.isScrollEnabled = shouldScroll } }
        let size = CGSize(width: width, height: max(min(fitting.height, maxHeight), 44))
        context.coordinator.storeSize(size, width: width, text: uiView.text)
        return size
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ModulaRichTextEditor
        let keyboardHost = ModulaKeyboardHost()
        init(_ parent: ModulaRichTextEditor) { self.parent = parent }

        func push(_ value: String) {
            if let tv = parent.controller.textView { rehighlight(tv) }
            if parent.text != value { parent.text = value }
        }

        /// Plain text (no markup characters) skips the full re-parse + attribute reset per keystroke.
        private var hadMarkup = true
        private static let markupChars = CharacterSet(charactersIn: "*_~=|`<>[]^$#-:")
        private var sizeCache: (width: CGFloat, text: String, size: CGSize)?

        func cachedSize(width: CGFloat, text: String) -> CGSize? {
            guard let c = sizeCache, c.width == width, c.text == text else { return nil }
            return c.size
        }
        func storeSize(_ size: CGSize, width: CGFloat, text: String) { sizeCache = (width, text, size) }

        func rehighlight(_ tv: UITextView) {
            // Rewriting attributes under marked text can break the IME
            // composition; the commit runs textViewDidChange again and the
            // highlight catches up then.
            guard parent.richText, tv.markedTextRange == nil else { return }
            let hasMarkup = tv.text.unicodeScalars.contains { Self.markupChars.contains($0) }
            defer { hadMarkup = hasMarkup }
            guard hasMarkup || hadMarkup else { return }
            let sel = tv.selectedRange
            let base = UIFont.preferredFont(forTextStyle: .body)
            ModulaMarkup.highlight(tv.textStorage, baseFont: base)
            tv.typingAttributes = [.font: base, .foregroundColor: UIColor.label]
            tv.selectedRange = sel
        }

        func textViewDidChange(_ tv: UITextView) {
            // Paused sync (find 560): no rehighlight, no binding push and
            // therefore no draft save downstream while Writing Tools is
            // manipulating the field. DidEnd pushes the settled text once.
            guard !tv.isWritingToolsActive else { return }
            rehighlight(tv)
            if parent.text != tv.text { parent.text = tv.text }
            // refreshActive runs from textViewDidChangeSelection, which follows every edit.
        }

        func textViewDidChangeSelection(_ tv: UITextView) {
            // Only the person's own caret is remembered. Programmatic
            // selection writes on an unfocused field (rehighlight, an
            // external update) must not invent one.
            if tv.isFirstResponder {
                parent.controller.noteSelection(tv.selectedRange)
                parent.onSelectionChange?()
            }
            parent.controller.refreshActive()
            // The caret may have landed in styled text by a tap, not a
            // keystroke: the keyboard's strip (suggestions, or the lit
            // formatting tools) follows it either way.
            keyboardHost.selectionChanged()
        }
        func textViewDidBeginEditing(_ tv: UITextView) {
            parent.controller.noteSelection(tv.selectedRange)
            if !parent.isFocused { parent.isFocused = true }
        }
        func textViewDidEndEditing(_ tv: UITextView) { if parent.isFocused { parent.isFocused = false } }

        func textViewWritingToolsDidEnd(_ textView: UITextView) {
            rehighlight(textView)
            if parent.text != textView.text { parent.text = textView.text }
        }

        /// Protected ranges (find 560), relative to the enclosing
        /// substring as the delegate contract asks: code, quoted lines,
        /// links and typed references are never proposed for rewriting.
        func textView(_ textView: UITextView, writingToolsIgnoredRangesIn enclosingRange: NSRange) -> [NSRange] {
            let ns = textView.text as NSString
            guard enclosingRange.location != NSNotFound,
                  NSMaxRange(enclosingRange) <= ns.length else { return [] }
            return ModulaWritingToolsPolicy.protectedRanges(in: ns.substring(with: enclosingRange))
        }

        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            let field = tv as? ModulaComposerTextView
            if ModulaComposerReturnPolicy.shouldSend(
                replacement: text,
                returnSends: parent.returnSends,
                isPasting: field?.isPasting ?? false,
                hasMarkedText: tv.markedTextRange != nil,
                isHardwareNewline: field?.isHardwareNewline ?? false
            ) {
                // Return itself, and nothing else. onReturn is the composer's
                // send(), which re-checks canSend, so Return on an empty,
                // over-limit or in-flight composer sends nothing and inserts
                // nothing, exactly as the old observer behaved.
                parent.onReturn()
                return false
            }
            // An IME composition owns its keystrokes, Return included: let
            // the input method commit or cancel it.
            if tv.markedTextRange != nil { return true }
            // Continue lists on Return. A paste is the person's text as they
            // copied it, so it is never rewritten into a list item either.
            if text == "\n", parent.richText, field?.isPasting != true {
                let ns = tv.text as NSString
                let line = ns.substring(with: ns.lineRange(for: NSRange(location: range.location, length: 0))).trimmingCharacters(in: .newlines)
                for prefix in ["- [ ] ", "- [x] ", "- ", "* ", "> "] where line.hasPrefix(prefix) {
                    if line == prefix.trimmingCharacters(in: .whitespaces) || line == prefix {
                        return true
                    }
                    let next = prefix == "- [x] " ? "- [ ] " : prefix
                    tv.insertText("\n" + next)
                    return false
                }
                if let r = line.range(of: #"^(\d{1,3})\. "#, options: .regularExpression), let n = Int(line[r].dropLast(2)) {
                    if line.count > line.distance(from: r.lowerBound, to: r.upperBound) {
                        tv.insertText("\n\(n + 1). ")
                        return false
                    }
                }
            }
            return true
        }
    }
}

// MARK: - Grouped Liquid Glass formatting bar

struct ModulaRichFormattingBar: View {
    var controller: ModulaRichEditorController
    var onLink: () -> Void
    var onAbbr: () -> Void
    var onTranslate: (() -> Void)?
    /// Drawn inside another glass surface (the composer card): no own capsule, edge fades on overflow.
    var embedded = false
    /// Composer context: borderless regular glass at normal
    /// contrast; accessibility borders still come from the kit.
    var borderless = false
    /// Called after a tool is used, so the host can keep the editor focused.
    var onToolUsed: (() -> Void)? = nil

    var body: some View {
        if embedded {
            bar.frame(height: 32)
        } else {
            bar
                .frame(height: 42)
                .clipShape(Capsule())
                .modulaGlass(in: Capsule(), interactive: false, specular: !borderless,
                             neverClear: borderless, borderless: borderless)
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.hairline) {
                    // The HTML tag tools stay supported when received, but aren't offered in the bar.
                    ForEach(Array(ModulaFormatTool.barGroups.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Capsule().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 20).padding(.horizontal, ModulaSpacing.xxs)
                        }
                        ForEach(group.1) { tool in toolButton(tool) }
                    }
                }
                .padding(.horizontal, embedded ? 10 : 6)
            }
            .frame(maxWidth: .infinity)
            // Horizontal only, and never a keyboard gesture: holding
            // this bar and swiping down, even by accident, must not
            // dismiss the keyboard (2026-12-14). The bar states it
            // itself so no host's scroll policy can reintroduce it.
            .scrollDismissesKeyboard(.never)
            .clipped()
            .scrollClipDisabled(false)
            // System soft edges (no per-frame gradient mask / offscreen pass while scrolling).
            .modulaSoftHorizontalScrollEdge()
            if let onTranslate {
                Button(action: onTranslate) {
                    Image(systemName: "translate").font(.subheadline.weight(.semibold)).frame(width: 36, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Translate")
                .accessibilityIdentifier("composer.translate")
                .padding(.trailing, 6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.formatting")
    }

    @ViewBuilder
    private func toolButton(_ tool: ModulaFormatTool) -> some View {
        let on = controller.active.contains(tool)
        let label = Image(systemName: tool.systemImage)
            .font(.system(size: 15, weight: on ? .bold : .semibold))
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .frame(width: embedded ? 32 : 36, height: embedded ? 28 : 32)
            .background { if on { Capsule().fill(Color.accentColor.opacity(0.16)) } }
            .contentShape(Capsule())
        Group {
            if tool == .color {
                Menu {
                    ForEach(ModulaFormatTool.colourNames, id: \.self) { name in
                        Button { controller.apply(.color, value: name); onToolUsed?() } label: {
                            Label(name.capitalized, systemImage: "circle.fill")
                        }
                        .tint(ModulaMarkup.colors[name])
                    }
                } label: { label }
            } else {
                Button {
                    switch tool {
                    case .link: onLink()
                    case .abbr: onAbbr()
                    default: controller.apply(tool)
                    }
                    onToolUsed?()
                } label: { label }
            }
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.18), value: on)
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("composer.format.\(tool.rawValue)")
    }
}

extension View {
    @ViewBuilder
    func modulaSoftHorizontalScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: [.leading, .trailing])
        } else {
            self
        }
    }
}

/// Small glass sheet for inserting a link (or abbreviation).
struct ModulaLinkInsertSheet: View {
    enum Mode { case link, abbr }
    var mode: Mode = .link
    var initialText: String
    var onInsert: (_ text: String, _ value: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var value = ""
    @FocusState private var focus: Int?

    private var valid: Bool {
        switch mode {
        case .link:
            let v = value.trimmingCharacters(in: .whitespaces)
            let url = URL(string: v.contains("://") ? v : "https://" + v)
            return url?.host?.contains(".") == true
        case .abbr: return !label.isEmpty && !value.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(mode == .link ? "Add link" : "Abbreviation").font(.headline)
            VStack(spacing: 10) {
                TextField(mode == .link ? "Text (optional)" : "Abbreviation, e.g. HTML", text: $label)
                    .focused($focus, equals: 0)
                    .padding(.horizontal, 14).frame(height: 44)
                    .modulaGlass(in: Capsule(), interactive: false, specular: true)
                TextField(mode == .link ? "https://example.com" : "Meaning", text: $value)
                    .focused($focus, equals: 1)
                    .keyboardType(mode == .link ? .URL : .default)
                    .textInputAutocapitalization(mode == .link ? .never : .sentences)
                    .autocorrectionDisabled(mode == .link)
                    .padding(.horizontal, 14).frame(height: 44)
                    .modulaGlass(in: Capsule(), interactive: false, specular: true)
            }
            HStack {
                Button("Cancel") { dismiss() }
                    .padding(.horizontal, ModulaSpacing.md).frame(height: 40)
                    .modulaGlass(in: Capsule())
                Spacer()
                Button(mode == .link ? "Add link" : "Insert") {
                    var v = value.trimmingCharacters(in: .whitespaces)
                    if mode == .link && !v.contains("://") { v = "https://" + v }
                    onInsert(label, v)
                    dismiss()
                }
                .font(.headline)
                .foregroundStyle(valid ? Color.white : Color.secondary)
                .padding(.horizontal, ModulaLayout.contentInset).frame(height: 40)
                .modulaGlass(in: Capsule(), tint: valid ? .accentColor : nil, prominent: valid)
                .disabled(!valid)
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        // Shared-sheet step 4b: the fixed .height(250) goes; the sizing
        // lives at the two hosts now (.card). The clear background stays:
        // this sheet floats clear over the composer by design.
        .modulaSheetStyle()
        .presentationBackground(.clear)
        .onAppear {
            label = initialText
            focus = mode == .link ? 1 : (initialText.isEmpty ? 0 : 1)
        }
    }
}

// MARK: - Writing Tools policy (find 560)

/// Per-surface Writing Tools policy, verified against the installed
/// iPhoneOS SDK: SwiftUI `writingToolsBehavior` and UIKit
/// `UIWritingToolsBehavior` / ignored-range delegate are iOS 18.0,
/// which is the deployment target. Disabled is the default everywhere;
/// only a named public or long-form surface opts in. No E2EE, chat,
/// In-Mail or otherwise sensitive composer opts in, and nothing here
/// claims where Apple processes the text — that is unverified on device.
enum ModulaWritingToolsPolicy: Sendable, Equatable {
    case disabled, limited, complete

    var swiftUI: WritingToolsBehavior {
        switch self {
        case .disabled: .disabled
        case .limited: .limited
        case .complete: .complete
        }
    }

    var uiKit: UIWritingToolsBehavior {
        switch self {
        case .disabled: .none
        case .limited: .limited
        case .complete: .complete
        }
    }

    /// SwiftUI text fields cannot declare ignored ranges, so long-form
    /// SwiftUI surfaces get the full tool only while they hold nothing
    /// protected; code or a quoted line turns it off for that field
    /// rather than risking a rewrite of either.
    static func longForm(text: String) -> Self {
        protectedRanges(in: text).isEmpty ? .complete : .disabled
    }

    /// Compiled once: `longForm(text:)` is evaluated in the article
    /// editor body, so recompiling six expressions per call meant six
    /// compilations per render of a draft. Same patterns, same order;
    /// a pattern that failed to compile was skipped before and is
    /// simply absent here. Read-only after creation.
    nonisolated(unsafe) private static let protectedExpressions: [NSRegularExpression] = [
        "```[\\s\\S]*?```",
        "`[^`\\n]+`",
        "(?m)^>.*$",
        "https?://\\S+",
        "\\$[^$\\n]+\\$",
        "(?<![\\w.])[@#][\\w.]+",
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Code blocks and spans, quoted lines, links, maths and typed
    /// references (@identity, #topic), merged where they overlap.
    static func protectedRanges(in text: String) -> [NSRange] {
        let full = NSRange(location: 0, length: (text as NSString).length)
        var ranges: [NSRange] = []
        for regex in protectedExpressions {
            ranges += regex.matches(in: text, range: full).map(\.range)
        }
        var merged: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) where range.length > 0 {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

extension View {
    func modulaWritingTools(_ policy: ModulaWritingToolsPolicy) -> some View {
        writingToolsBehavior(policy.swiftUI)
    }
}
