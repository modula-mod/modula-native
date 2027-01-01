import SwiftUI

// Round 25: Settings search. Matched words are highlighted in results, and a "Did you mean…"
// chip appears when a typo finds nothing (edit distance over every setting's title and terms).

enum ModulaSearchHighlight {
    /// `text` with every case-insensitive occurrence of `query` in bold (and the rest unchanged).
    static func attributed(_ text: String, query: String) -> AttributedString {
        var out = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return out }
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<text.endIndex) {
            if let lower = AttributedString.Index(r.lowerBound, within: out),
               let upper = AttributedString.Index(r.upperBound, within: out) {
                out[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
            searchStart = r.upperBound
        }
        return out
    }
}

enum SettingsSearchSuggest {
    /// Every distinct lower-cased word a setting can be found by (titles + search terms), built once.
    /// Only destinations this build actually offers contribute, so a
    /// suggestion never leads to a hidden preview or developer page.
    static let vocabulary: [String] = vocabulary(developerMode: SettingsEligibility.currentDeveloperMode)

    static func vocabulary(developerMode: Bool) -> [String] {
        var seen = Set<String>()
        var words: [String] = []
        for d in SettingsRegistry.destinations where SettingsEligibility.decision(for: d, developerMode: developerMode).isOffered {
            for phrase in [d.title] + d.searchTerms {
                for w in phrase.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count >= 3 {
                    let s = String(w)
                    if seen.insert(s).inserted { words.append(s) }
                }
            }
        }
        return words
    }

    /// Closest vocabulary word to a mistyped query (distance ≤ 1 for short words, ≤ 2 from 6 letters).
    static func suggestion(for query: String, in words: [String] = vocabulary) -> String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 3, !words.contains(q) else { return nil }
        let limit = q.count >= 6 ? 2 : 1
        var best: (word: String, distance: Int)?
        for w in words where abs(w.count - q.count) <= limit {
            let d = distance(q, w)
            if d <= limit, d < (best?.distance ?? .max) { best = (w, d) }
        }
        return best?.word
    }

    /// Levenshtein distance (small strings only).
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

/// "Did you mean ‘privacy’?" chip under the no-results state.
struct SettingsDidYouMean: View {
    let query: String
    var apply: (String) -> Void

    var body: some View {
        if let word = SettingsSearchSuggest.suggestion(for: query) {
            HStack(spacing: 8) {
                Text("Did you mean").font(.subheadline).foregroundStyle(.secondary)
                ModulaChip(title: word, symbol: "sparkle.magnifyingglass") { apply(word) }
                    .accessibilityIdentifier("settings.search.didYouMean")
            }
            .frame(maxWidth: .infinity)
            .transition(.opacity)
        }
    }
}

// MARK: - Find 63: scope and current value in Settings search
//
// Search already had the registry, synonyms, breadcrumbs, eligibility
// and the exact-control anchor. What a result never said was who a
// setting affects or what it is set to now.
//
// Scope is stated only where the write path was verified in code:
// "This phone" is a UserDefaults write (ModulaPreferences keys, the
// appearance snapshot, App Lock); "Your identity" is a server record
// for the signed-in account. Mixed roots (Privacy, Notifications, Data
// & Storage), information pages, unavailable destinations and anything
// not verified get no scope rather than a guessed one. There is no
// "Module" scope yet: the dynamic per-module route is deliberately not
// a registry destination, so search cannot offer a module setting, and
// uninstalled modules are not invented as results here (the Hub and the
// Settings install sheet own that).
//
// A current value is shown only from state this phone already holds
// truthfully. Server settings (Quiet Hours, social notifications) show
// none: their local mirrors can be absent or stale for this identity,
// and a wrong "now" is worse than none. Local writes are synchronous,
// so there is no saving/saved/failed state to report for these; server
// pages keep their own save state where the write happens.

enum SettingsSearchDetail {
    enum Scope: String, Equatable, Sendable {
        case thisPhone = "This phone"
        case identity = "Your identity"
    }

    /// Display-ready values read once per search from the live stores.
    struct Values: Equatable, Sendable {
        var theme = ""
        var darkStyle = ""
        var accent = ""
        var fontFamily = ""
        var textSize = ""
        var density = ""
        var motion = ""
        var haptics = ""
        var iconStyle = ""
        var interfaceShape = ""
        var tabCount = 0
        var postPresentation = ""
        var dataSaver = false
        var feedMode = ""
        var videoQuality = ""
        var autoplayPreviews = false
        var creatorAudience = ""
    }

    static func scope(for route: SettingsRoute) -> Scope? {
        switch route {
        case .appearance, .audio, .language, .media, .feed, .battery,
             .camera, .gestures, .finder, .sharing, .labs, .photos,
             .network, .focus, .translate, .timeUnits, .keyboard,
             .chats, .intelligence, .accessibility,
             .privacy(.appLock), .privacy(.biometrics),
             .notifications(.push),
             .dataStorage(.storage), .dataStorage(.packages),
             .dataStorage(.cache), .dataStorage(.downloads),
             .creator(.studio):
            .thisPhone
        case .account, .verification, .passkeys, .family, .moliboo,
             .safety(.reporting), .safety(.muted),
             .privacy(.privacy), .privacy(.security), .privacy(.blocked),
             .notifications(.social), .notifications(.quietHours),
             .modules(.installed), .dataStorage(.export),
             .creator(.insights),
             .monetisation(.dashboard), .monetisation(.payouts),
             .monetisation(.invoices):
            .identity
        default:
            nil
        }
    }

    /// What the setting is set to now, named so a root page with several
    /// controls never implies the value is the whole page. Nil whenever
    /// this phone does not hold the truth.
    static func value(for route: SettingsRoute, values: Values) -> String? {
        func named(_ label: String, _ value: String) -> String? {
            value.isEmpty ? nil : "\(label): \(value)"
        }
        switch route {
        case .appearance(.theme): return named("Now", values.theme)
        case .appearance(.darkStyle): return named("Now", values.darkStyle)
        case .appearance(.accent): return named("Now", values.accent)
        case .appearance(.typography):
            let parts = [values.fontFamily, values.textSize].filter { !$0.isEmpty }
            return parts.isEmpty ? nil : "Now: " + parts.joined(separator: " · ")
        case .appearance(.fontFamily): return named("Now", values.fontFamily)
        case .appearance(.textSize): return named("Now", values.textSize)
        case .appearance(.density): return named("Now", values.density)
        case .appearance(.motion): return named("Now", values.motion)
        case .appearance(.haptics): return named("Now", values.haptics)
        case .appearance(.iconStyle): return named("Now", values.iconStyle)
        case .appearance(.interfaceShape): return named("Now", values.interfaceShape)
        case .appearance(.tabBar):
            return values.tabCount > 0 ? "Now: \(values.tabCount) tabs" : nil
        case .appearance(.postPresentation):
            return named("Now", values.postPresentation)
        case .battery(.root): return "Data Saver \(values.dataSaver ? "on" : "off")"
        case .feed(.root): return named("Opens on", values.feedMode)
        case .media(.video): return named("Now", values.videoQuality)
        case .audio(.playback): return "Autoplay previews \(values.autoplayPreviews ? "on" : "off")"
        case .creator(.studio): return named("New posts", values.creatorAudience)
        default: return nil
        }
    }

    /// Breadcrumb, then scope, then the current value when there is one;
    /// the registry subtitle only when no value says something better.
    static func subtitle(crumb: String, registrySubtitle: String, route: SettingsRoute?, values: Values) -> String {
        var parts = [crumb]
        if let route, let scope = scope(for: route) { parts.append(scope.rawValue) }
        if let route, let value = value(for: route, values: values) {
            parts.append(value)
        } else if !registrySubtitle.isEmpty {
            parts.append(registrySubtitle)
        }
        return parts.joined(separator: " · ")
    }
}
