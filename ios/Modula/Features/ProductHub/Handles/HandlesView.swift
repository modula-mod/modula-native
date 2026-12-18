import SwiftUI
import UIKit

// MARK: - Handles (Product Hub)
//
// One continuous place, per the Hub overhaul: search, the answer, its
// rarity working, the watchlist, "How rarity works" and the use-this-
// handle confirmation all unfold in place in this one scroll — nothing
// jumps to another screen, and the only sheet is the system-style
// password step-up the server may ask for. `HandlesView` assumes nothing
// about its host beyond a navigation title, so the Hub can re-host it in
// its place system without touching this file; the one seam today is
// `HandlesProductHubEntry` below, a single line in ProductHubView.
//
// Honesty fences (HANDLES-AUDIT-DESIGN §2): exact-handle search only, no
// browsing of free names, no buying or selling, rarity only from the
// server and only for available handles, watching confers no claim, and
// a server without the routes yet gets a designed "not live yet" state
// instead of a phone-side imitation.

/// Find 905: clipboard text becomes a handle only when it already is
/// one (an optional leading @ and letter case aside). Spaces, sentences
/// and punctuation are refused rather than silently sanitised into a
/// different name, and nothing is checked with the server before the
/// person confirms the exact preview.
enum HandlePastePolicy {
    static func candidate(from clipboard: String) -> String? {
        let trimmed = clipboard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 64 else { return nil }
        let bare = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        let lowered = bare.lowercased()
        guard UsernameRules.sanitize(lowered) == lowered,
              UsernameRules.problem(lowered) == nil else { return nil }
        return lowered
    }
}

/// The Hub door. "Handles", not "Handle Marketplace": nothing here is
/// for sale, and the subtitle says so before anyone taps.
struct HandlesProductHubEntry: View {
    var body: some View {
        NavigationLink {
            HandlesView()
        } label: {
            HStack(spacing: ModulaSpacing.md) {
                Image(systemName: "at.circle.fill")
                    .font(.title2)
                    .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text("Handles").font(.headline)
                    Text("Find a handle and see how rare its shape is. Handles can’t be bought or sold.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(ModulaSpacing.md)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: true)
        .accessibilityIdentifier("product-hub.handles")
    }
}

struct HandlesView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var query = ""
    /// The server answer, bound to the exact candidate it was asked
    /// about (the parser refuses anything else) and cleared on any edit.
    @State private var result: HandleResult?
    @State private var checking: String?
    @State private var checkFailure: HandlesFailure?
    /// Bumped by every edit and every explicit check, so an answer asked
    /// earlier can never land over a newer one.
    @State private var generation = 0

    /// nil until the first watchlist read settles: loading never renders
    /// as an empty watchlist.
    @State private var watchlist: [HandleResult]?
    @State private var watchlistFailure: HandlesFailure?
    /// A failed watch/unwatch write, kept apart from the read failure:
    /// it is a line above the rows, never a reason to hide them.
    @State private var watchActionFailure: HandlesFailure?
    @State private var watchWorking: Set<String> = []
    /// Bumped by every watchlist read, so an older read finishing late
    /// can never land pre-write rows over a newer one.
    @State private var watchlistGeneration = 0
    /// True once any Handles route answers 404: the whole surface
    /// becomes the not-live-yet state, not a half-working checker.
    @State private var notDeployed = false

    @State private var confirming: HandleResult?
    @State private var claimWorking = false
    @State private var claimMessage: String?
    @State private var claimSucceeded = false
    @State private var stepUpFor: StepUpTarget?
    @State private var rarityExpanded = false
    @FocusState private var searchFocused: Bool
    @State private var pendingPaste: String?
    @State private var pasteProblem: String?

    private var accountID: String? { app.auth.account?.accountId }
    /// System Reduce Motion or Modula's own extra reduction — one gate.
    private var motionReduced: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }
    /// Cards arrive with a short settle, never a show: the answer is
    /// readable immediately and nothing is delayed for effect. Reduced
    /// motion gets a plain fade, no travel.
    private var cardTransition: AnyTransition {
        motionReduced ? .opacity
            : .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.99, anchor: .top))
    }
    private var cardAnimation: Animation? { motionReduced ? .easeOut(duration: 0.15) : .snappy(duration: 0.3) }
    private var localProblem: String? { query.isEmpty ? nil : UsernameRules.problem(query) }
    private var isCurrentQuery: Bool { !query.isEmpty && query == app.auth.account?.primaryHandle }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    header
                    if app.auth.account == nil {
                        signedOut
                    } else if notDeployed {
                        notLiveYet
                        howRarityWorks
                    } else {
                        search
                        answer(proxy: proxy)
                        if let confirming {
                            confirmation(confirming).id("handles.confirmation")
                                .transition(cardTransition)
                        }
                        if let claimMessage {
                            Label(claimMessage,
                                  systemImage: claimSucceeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(claimSucceeded ? statusColour(.available) : statusColour(.blocked))
                                .accessibilityIdentifier("handles.claim.message")
                        }
                        watchlistSection(proxy: proxy)
                        howRarityWorks
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, ModulaSpacing.sm)
                .padding(.bottom, shellChromeMetrics.contentBottomInset + 72)
                .animation(cardAnimation, value: result)
                .animation(cardAnimation, value: checkFailure)
                .animation(cardAnimation, value: confirming?.handle)
                .animation(cardAnimation, value: watchlist?.map(\.handle))
                .animation(cardAnimation, value: notDeployed)
            }
            .modulaSoftScrollEdge()
            .modulaCanvas()
            .navigationTitle("Handles")
            .navigationBarTitleDisplayMode(.inline)
            .modulaRefreshable { await loadWatchlist() }
            .task(id: accountID) {
                // A different identity is a different watchlist and a
                // different current handle: nothing carries over.
                query = ""; result = nil; checking = nil; checkFailure = nil
                watchlist = nil; watchlistFailure = nil; watchActionFailure = nil
                watchWorking = []; confirming = nil; stepUpFor = nil
                claimMessage = nil; claimSucceeded = false; notDeployed = false
                generation += 1; watchlistGeneration += 1
                await loadWatchlist()
            }
            .sheet(item: $stepUpFor) { target in
                Group {
                    ModulaSheet(sizing: .form) {
                        PasswordStepUpSheet(reason: "Confirm it’s you before changing your handle.") {
                            // Bound to the identity that chose the handle: if the
                            // account changed while the sheet was up, this must
                            // never claim it for whoever is signed in now.
                            guard target.accountID == accountID else { return }
                            Task { await claim(target.handle) }
                        }
                    }
                }
                .modulaSheetStyle()
            }
            .accessibilityIdentifier("handles")
        }
    }

    private struct StepUpTarget: Identifiable {
        let handle: String
        let accountID: String
        var id: String { "\(accountID)-\(handle)" }
    }

    /// Button rows stack instead of squeezing at accessibility sizes.
    private var actionLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: ModulaSpacing.sm))
            : AnyLayout(HStackLayout(spacing: ModulaSpacing.sm))
    }

    // MARK: Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Find a handle").font(.title2.bold())
            Text("Type the exact name you want. Handles can’t be bought or sold — an available handle is simply free to use.")
                .font(.subheadline).foregroundStyle(.secondary)
            if let account = app.auth.account {
                Label("You are @\(account.primaryHandle)", systemImage: "at")
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, ModulaSpacing.xxs)
                    .accessibilityIdentifier("handles.current")
            }
        }
    }

    private var signedOut: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Checking handles needs your modula identity, so names can’t be swept up in bulk.")
                .font(.subheadline).foregroundStyle(.secondary)
            ModulaButton(title: "Sign in to modula", symbol: "person.crop.circle") {
                app.navigation.open(.auth(.login))
            }
        }
        .accessibilityIdentifier("handles.signed-out")
    }

    /// The undeployed state, designed rather than apologised for: one
    /// true sentence, what will live here, and no checker, score or
    /// watchlist pretending to work.
    private var notLiveYet: some View {
        ModulaCard {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Image(systemName: "at.circle")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Handles isn’t live on this server yet").font(.headline)
                Text("When it arrives, you’ll be able to check an exact name here, see whether it’s available, claimed, reserved or blocked, read the working behind its rarity, and keep a watchlist. Nothing is graded on your phone in the meantime — a score modula’s server didn’t give wouldn’t be worth showing you.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    Task { notDeployed = false; watchlist = nil; await loadWatchlist() }
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("handles.not-live.retry")
            }
        }
        .accessibilityIdentifier("handles.not-live")
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: ModulaSpacing.sm) {
                HStack(spacing: 2) {
                    Text("@").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                    TextField("the-name-you-want", text: $query)
                        .font(.title3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit { explicitCheck() }
                        .accessibilityIdentifier("handles.search.field")
                }
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: 56)
                .modulaGlass(in: Capsule(), interactive: true)
                // Debounce is never the only path: an explicit Check is
                // the accessible one, and it spends one request, not one
                // per pause in typing.
                Button("Check") { explicitCheck() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(query.isEmpty || localProblem != nil || isCurrentQuery || checking == query)
                    .accessibilityIdentifier("handles.search.check")
            }
            Text("3–30 lowercase letters or numbers. Dots, dashes and underscores can go in between.")
                .font(.footnote).foregroundStyle(.secondary)
            // Find 905: the system Paste button, text only. It delivers
            // the clipboard only after this tap; a valid exact handle is
            // previewed for confirmation, anything else is refused here.
            PasteButton(payloadType: String.self) { strings in
                guard let first = strings.first, let candidate = HandlePastePolicy.candidate(from: first) else {
                    pasteProblem = "That clipboard text isn’t a handle, so nothing was filled in or checked."
                    return
                }
                pasteProblem = nil
                pendingPaste = candidate
            }
            .accessibilityIdentifier("handles.search.paste")
            if let pasteProblem {
                Text(pasteProblem).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("handles.search.paste.problem")
            }
        }
        .confirmationDialog(
            pendingPaste.map { "Check @\($0)?" } ?? "Check handle?",
            isPresented: Binding(get: { pendingPaste != nil }, set: { if !$0 { pendingPaste = nil } }),
            titleVisibility: .visible
        ) {
            Button("Use this handle") {
                if let pendingPaste { query = pendingPaste }
                pendingPaste = nil
            }
            Button("Cancel", role: .cancel) { pendingPaste = nil }
        } message: {
            Text("Only now is the exact name checked with modula.")
        }
        .onChange(of: query) { _, value in
            let cleaned = UsernameRules.sanitize(value)
            if cleaned != value { query = cleaned; return }
            generation += 1
            result = nil
            checkFailure = nil
            if confirming?.handle != value { confirming = nil }
        }
        .task(id: query) { await debouncedCheck() }
    }

    @ViewBuilder
    private func answer(proxy: ScrollViewProxy) -> some View {
        if isCurrentQuery {
            statusCard(symbol: "at.circle.fill", colour: .secondary,
                       title: "@\(query) — this is you",
                       message: "This is your current handle.")
        } else if let localProblem {
            // Strings that cannot be handles never spend a server check.
            statusCard(symbol: HandleStatus.invalid.symbol, colour: statusColour(.invalid),
                       title: "Invalid", message: localProblem)
        } else if checking == query, !query.isEmpty {
            HStack(spacing: ModulaSpacing.sm) {
                ProgressView()
                Text("Checking @\(query)…").font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("handles.checking")
        } else if let checkFailure {
            statusCard(symbol: "exclamationmark.circle.fill", colour: statusColour(.invalid),
                       title: "No answer", message: checkFailure.message)
        } else if let result, result.handle == query {
            resultCard(result, proxy: proxy)
                .transition(cardTransition)
                // Long-press is a shortcut, never the only path: Use and
                // Watch stay visible buttons on the card.
                .contextMenu {
                    Button("Copy @\(result.handle)", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = "@\(result.handle)"
                    }
                }
        }
    }

    private func statusCard(symbol: String, colour: Color, title: String, message: String) -> some View {
        ModulaCard {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Label(title, systemImage: symbol)
                    .font(.headline).foregroundStyle(colour)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("handles.status")
    }

    private func resultCard(_ item: HandleResult, proxy: ScrollViewProxy) -> some View {
        ModulaCard(tint: item.rarity.map { tierColour($0.tier) }) {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.sm) {
                    Text("@\(item.handle)").font(.title3.bold())
                    Spacer(minLength: 0)
                    if let rarity = item.rarity {
                        Button {
                            withAnimation(motionReduced ? nil : .snappy) { rarityExpanded = true }
                            Task {
                                try? await Task.sleep(for: .milliseconds(60))
                                withAnimation(motionReduced ? nil : .snappy) {
                                    proxy.scrollTo("handles.rarity.how", anchor: .top)
                                }
                            }
                        } label: { tierBadge(rarity).frame(minHeight: 44) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens how rarity works")
                    }
                }
                Label(item.isCurrent ? "This is you" : item.status.title,
                      systemImage: item.isCurrent ? "at.circle.fill" : item.status.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColour(item.status))
                Text(item.message).font(.subheadline).foregroundStyle(.secondary)
                if let rarity = item.rarity { rarityWorking(rarity) }
                actions(item, proxy: proxy)
            }
        }
        .accessibilityIdentifier("handles.result.\(item.status.rawValue)")
    }

    private func tierBadge(_ rarity: HandleRarity) -> some View {
        Label(rarity.tier.title, systemImage: rarity.tier.symbol)
            .font(.footnote.weight(.bold))
            .foregroundStyle(tierColour(rarity.tier))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(tierColour(rarity.tier).opacity(0.14), in: Capsule())
            .accessibilityLabel("\(rarity.tier.title), score \(rarity.score)")
    }

    /// The server’s working, in front of the person: every factor it
    /// sent, then the total it sent. Nothing is recomputed here.
    private func rarityWorking(_ rarity: HandleRarity) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Divider()
            ForEach(rarity.factors) { factor in
                HStack {
                    Text(factor.label).font(.subheadline)
                    Spacer()
                    Text(factor.pointsLabel)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(factor.points < 0 ? Color.secondary : Color.primary)
                }
            }
            HStack {
                Text("Score").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(rarity.score)").font(.subheadline.weight(.semibold).monospacedDigit())
            }
            Text("Rarity is about the shape of the name — its length and pattern — not its value or how much anyone wants it.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("handles.rarity.working")
    }

    @ViewBuilder
    private func actions(_ item: HandleResult, proxy: ScrollViewProxy) -> some View {
        actionLayout {
            if item.status == .available, !item.isCurrent {
                Button {
                    presentConfirmation(item, proxy: proxy)
                } label: {
                    Text("Use this handle").font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("handles.use.\(item.handle)")
            }
            if item.isWatchable {
                Button {
                    Task { await setWatching(item, watching: !item.watching) }
                } label: {
                    Label(item.watching ? "Watching" : "Watch",
                          systemImage: item.watching ? "eye.fill" : "eye")
                        .contentTransition(motionReduced ? ContentTransition.identity
                                           : ContentTransition.symbolEffect(.replace))
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(watchWorking.contains(item.handle))
                .accessibilityIdentifier("handles.watch.\(item.handle)")
            }
        }
    }

    /// Consequences before confirming, in place over the same scroll —
    /// the answer stays visible above it.
    private func confirmation(_ item: HandleResult) -> some View {
        ModulaCard {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("Become @\(item.handle)?").font(.headline)
                if let current = app.auth.account?.primaryHandle {
                    Text("@\(current)  →  @\(item.handle)")
                        .font(.subheadline.weight(.semibold))
                }
                ForEach([
                    "Your old handle stops working straight away, and links to it won’t redirect.",
                    "Your modula Mail address doesn’t change.",
                    "modula may ask you to confirm it’s you, and may not let you change again straight away.",
                    "An available handle isn’t held for you — if someone else uses it first, modula will say so.",
                ], id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.xs) {
                        Text("•").accessibilityHidden(true)
                        Text(line)
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                actionLayout {
                    Button {
                        Task { await claim(item.handle) }
                    } label: {
                        HStack {
                            if claimWorking { ProgressView() }
                            Text("Use @\(item.handle)").font(.subheadline.weight(.semibold))
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.modulaPrimary)
                    .disabled(claimWorking || app.auth.accountChangeInFlight)
                    .accessibilityIdentifier("handles.claim.confirm")
                    Button("Not now") {
                        withAnimation(motionReduced ? nil : .snappy) { confirming = nil }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(claimWorking)
                }
            }
        }
    }

    @ViewBuilder
    private func watchlistSection(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Watchlist").font(.headline)
            Text("Watching a handle gives you no claim, hold or priority on it. Statuses are checked fresh each time this page opens; modula doesn’t notify you if one frees up.")
                .font(.footnote).foregroundStyle(.secondary)
            if let watchActionFailure {
                Label(watchActionFailure.watchlistMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline).foregroundStyle(statusColour(.invalid))
                    .accessibilityIdentifier("handles.watchlist.action-failure")
            }
            if let watchlistFailure {
                Label(watchlistFailure.watchlistMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline).foregroundStyle(statusColour(.invalid))
                Button("Try again") { Task { await loadWatchlist() } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            } else if let watchlist {
                if watchlist.isEmpty {
                    Text("You aren’t watching any handles. Check a name above and tap Watch to keep an eye on it.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("handles.watchlist.empty")
                } else {
                    ForEach(watchlist) { item in
                        watchlistRow(item, proxy: proxy)
                            .transition(cardTransition)
                            // Long-press mirrors the visible eye button;
                            // no swipe-to-delete on a scrolling card, where
                            // a stray drag could unwatch by accident.
                            .contextMenu {
                                Button("Copy @\(item.handle)", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = "@\(item.handle)"
                                }
                                Button("Stop watching", systemImage: "eye.slash", role: .destructive) {
                                    Task { await setWatching(item, watching: false) }
                                }
                            }
                    }
                }
            } else {
                HStack(spacing: ModulaSpacing.sm) {
                    ProgressView()
                    Text("Checking your watchlist…").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("handles.watchlist")
    }

    private func watchlistRow(_ item: HandleResult, proxy: ScrollViewProxy) -> some View {
        ModulaCard {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(spacing: ModulaSpacing.sm) {
                    Text("@\(item.handle)").font(.body.weight(.semibold))
                    if let rarity = item.rarity { tierBadge(rarity) }
                    Spacer(minLength: 0)
                    Button {
                        Task { await setWatching(item, watching: false) }
                    } label: {
                        Image(systemName: "eye.slash").frame(width: 44, height: 44)
                    }
                    .disabled(watchWorking.contains(item.handle))
                    .accessibilityLabel("Stop watching @\(item.handle)")
                    .accessibilityIdentifier("handles.unwatch.\(item.handle)")
                }
                Label(item.isCurrent ? "This is you" : item.status.title,
                      systemImage: item.isCurrent ? "at.circle.fill" : item.status.symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(statusColour(item.status))
                Text(item.message).font(.footnote).foregroundStyle(.secondary)
                if item.status == .available, !item.isCurrent {
                    Button {
                        presentConfirmation(item, proxy: proxy)
                    } label: {
                        Text("Use this handle").font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityIdentifier("handles.watchlist.use.\(item.handle)")
                }
            }
        }
    }

    private var howRarityWorks: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Button {
                withAnimation(motionReduced ? nil : .snappy) { rarityExpanded.toggle() }
            } label: {
                HStack {
                    Label("How rarity works", systemImage: "diamond")
                        .font(.headline)
                    Spacer()
                    Image(systemName: rarityExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(rarityExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("handles.rarity.how")
            .id("handles.rarity.how")
            if rarityExpanded {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text((notDeployed ? "When Handles arrives, modula’s server will score the shape" : "modula’s server scores the shape") + " of the name only — length, character mix and patterns. There is no dictionary in it, on purpose: a word list would call English words rarer than Romanian ones, and nobody could explain the result. So a beloved long word is Common, and any clean three letters are Legend, because there are only 17,576 of them. Rarity is never worth, demand or a price, and handles can’t be bought or sold.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    rarityTable("Tiers", [
                        ("Legend", "95 or more"), ("Epic", "72–94"),
                        ("Rare", "42–71"), ("Common", "under 42"),
                    ])
                    rarityTable("Starting points, by length", [
                        ("3 characters", "100"), ("4", "80"), ("5", "62"), ("6", "46"),
                        ("7", "34"), ("8", "24"), ("9", "16"), ("10", "10"),
                        ("11", "6"), ("12", "3"), ("13 or more", "0"),
                    ])
                    rarityTable("Character mix", [
                        ("Letters only", "+8"), ("Digits only", "+2"),
                        ("Letters and digits mixed", "−6"),
                        ("Numbers at the end, like nova123", "−6 more"),
                        ("Each separator", "−7, at most −14"),
                    ])
                    rarityTable("Patterns", [
                        ("All the same character, like aaa", "+20, and no other pattern points"),
                        ("A full sequence, like abcd or 1234", "+14"),
                        ("Reads the same backwards, like racecar", "+10"),
                        ("A repeated pattern, like abcabc", "+8"),
                        ("The other pattern points together", "at most +24"),
                    ])
                    Text("Only available handles are graded. modula doesn’t score other people’s names, and a name’s score never changes unless the rules themselves are versioned and announced.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("handles.rarity.explanation")
                .transition(cardTransition)
            }
        }
    }

    private func rarityTable(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.0).font(.subheadline)
                    Spacer(minLength: ModulaSpacing.md)
                    Text(row.1).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // Text colours, chosen for contrast rather than system brights
    // (system green/orange are ~2.2:1 on white; the first tier teal and
    // gold were 4.06/3.82:1, worse on their own 14% badge tint). Light
    // values are 5.9–6.8:1 on white and >=5.0:1 on that tint; dark
    // values 6.7–9.5:1 on a dark card. Colour still never carries the
    // meaning alone — every state has its icon and words.
    private func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        let c = colorScheme == .dark ? dark : light
        return Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
    }

    private func statusColour(_ status: HandleStatus) -> Color {
        switch status {
        case .available: adaptive(light: (0x1A, 0x6B, 0x2E), dark: (0x5B, 0xD9, 0x7A))
        case .claimed: .secondary
        case .reserved: adaptive(light: (0x46, 0x43, 0xC2), dark: (0xA5, 0xA3, 0xFF))
        case .blocked: adaptive(light: (0xB4, 0x23, 0x18), dark: (0xFF, 0x7A, 0x70))
        case .invalid: adaptive(light: (0x8A, 0x4B, 0x00), dark: (0xFF, 0xB3, 0x40))
        }
    }

    private func tierColour(_ tier: HandleRarityTier) -> Color {
        switch tier {
        case .common: .secondary
        case .rare: adaptive(light: (0x14, 0x6B, 0x7A), dark: (0x4F, 0xC3, 0xD9))
        case .epic: adaptive(light: (0x7D, 0x3C, 0xA6), dark: (0xC4, 0x8F, 0xF5))
        case .legend: adaptive(light: (0x7A, 0x56, 0x0F), dark: (0xD9, 0xA8, 0x3C))
        }
    }

    /// Unfold the confirmation in place, then bring it under the thumb
    /// once it exists in the hierarchy.
    private func presentConfirmation(_ item: HandleResult, proxy: ScrollViewProxy) {
        withAnimation(motionReduced ? nil : .snappy) { confirming = item }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(motionReduced ? nil : .snappy) {
                proxy.scrollTo("handles.confirmation", anchor: .center)
            }
        }
    }

    /// Settings' unconfirmed line points at its "Current" row; this
    /// screen labels the same truth "You are @x", so it says that.
    private static func unconfirmedMessage(_ submission: UsernameChangeSubmission) -> String {
        "modula didn’t confirm @\(submission.submittedHandle). Check the \"You are\" line above before trying again."
    }

    // MARK: Server

    private func debouncedCheck() async {
        let candidate = query
        guard !candidate.isEmpty, UsernameRules.problem(candidate) == nil,
              candidate != app.auth.account?.primaryHandle, !notDeployed else { return }
        try? await Task.sleep(for: .milliseconds(450))
        // Generation is read after the pause, not before it: an edit
        // restarts this task outright, and an explicit Check in the
        // meantime has already answered (or is answering) this name.
        // A failure counts as answered too: an explicit Check that
        // failed inside this window is not retried against the rate
        // budget. Editing clears it, so a new name still checks.
        guard !Task.isCancelled, candidate == query, checkFailure == nil,
              checking != candidate, result?.handle != candidate else { return }
        await performCheck(candidate, asked: generation)
    }

    private func explicitCheck() {
        generation += 1
        let candidate = query
        let asked = generation
        Task { await performCheck(candidate, asked: asked) }
    }

    private func performCheck(_ candidate: String, asked: Int) async {
        guard let account = accountID, !candidate.isEmpty,
              UsernameRules.problem(candidate) == nil,
              candidate != app.auth.account?.primaryHandle else { return }
        checking = candidate
        checkFailure = nil
        claimMessage = nil
        defer { if checking == candidate { checking = nil } }
        do {
            // POST, not GET: searched names do not sit in URLs or logs.
            let value = try await app.client.authenticatedJSON(
                "POST", path: "/v1/handles/check",
                body: .object(["handle": .string(candidate)]))
            guard candidate == query, asked == generation, account == accountID else { return }
            guard let parsed = HandleResult.parse(value, candidate: candidate) else {
                checkFailure = .failed
                return
            }
            result = parsed
        } catch {
            guard candidate == query, asked == generation, account == accountID else { return }
            let failure = HandlesFailure.classify(error)
            if failure == .notDeployed { notDeployed = true } else { checkFailure = failure }
        }
    }

    private func loadWatchlist() async {
        guard let account = accountID else { return }
        watchlistGeneration += 1
        let asked = watchlistGeneration
        do {
            // Never coalesced: a read already in flight from before a
            // watch write must not be the answer to the post-write
            // reload, and the generation drops it if it lands late.
            let value = try await app.client.authenticatedJSON(
                "GET", path: "/v1/me/handle-watchlist", coalesceGET: false)
            guard account == accountID, asked == watchlistGeneration else { return }
            guard let parsed = HandleResult.parseWatchlist(value) else {
                watchlistFailure = .failed
                return
            }
            watchlist = parsed
            watchlistFailure = nil
            watchActionFailure = nil
            // The answer card and the watchlist are one truth.
            if var current = result {
                current.watching = parsed.contains { $0.handle == current.handle }
                result = current
            }
        } catch {
            guard account == accountID, asked == watchlistGeneration else { return }
            let failure = HandlesFailure.classify(error)
            if failure == .notDeployed { notDeployed = true } else { watchlistFailure = failure }
        }
    }

    private func setWatching(_ item: HandleResult, watching: Bool) async {
        guard let account = accountID, !watchWorking.contains(item.handle) else { return }
        watchWorking.insert(item.handle)
        watchActionFailure = nil
        defer { watchWorking.remove(item.handle) }
        let escaped = item.handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.handle
        do {
            _ = try await app.client.authenticatedJSON(
                watching ? "PUT" : "DELETE",
                path: "/v1/me/handle-watchlist/\(escaped)")
            guard account == accountID else { return }
            HapticEngine.shared.play(.success)
            if var current = result, current.handle == item.handle {
                current.watching = watching
                result = current
            }
            // Re-read rather than editing rows locally: statuses stay the
            // server’s fresh ones, and a failed re-read says so.
            await loadWatchlist()
        } catch {
            guard account == accountID else { return }
            let failure = HandlesFailure.classify(error)
            if failure == .notDeployed { notDeployed = true } else { watchActionFailure = failure }
            HapticEngine.shared.play(.failure)
        }
    }

    /// The existing handle-change flow, with Settings’ outcome machinery:
    /// a snapshot taken before the first await, the store’s single
    /// change flight, success only on the server’s own confirmation, and
    /// honest copy when the outcome is unknown. A step-up refusal opens
    /// the shared password sheet and retries the same handle once.
    private func claim(_ handle: String) async {
        guard !claimWorking, let account = app.auth.account,
              UsernameRules.problem(handle) == nil, handle != account.primaryHandle,
              let change = app.auth.beginAccountChange() else { return }
        let submission = UsernameChangeSubmission(
            accountID: account.accountId, previousHandle: account.primaryHandle,
            submittedHandle: handle)
        claimWorking = true
        claimMessage = nil
        claimSucceeded = false
        defer { app.auth.endAccountChange(change); claimWorking = false }
        do {
            let response = try await app.client.authenticatedJSON(
                "POST", path: "/v1/accounts/me/handle",
                body: .object(["handle": .string(submission.submittedHandle)]))
            app.auth.endAccountChange(change)
            guard app.auth.account?.accountId == submission.accountID else { return }
            switch UsernameChangeOutcome.resolve(response: response, submission: submission) {
            case .confirmed(let serverHandle):
                let refresh = await app.auth.refreshAccount()
                guard let current = app.auth.account, current.accountId == submission.accountID,
                      let final = UsernameChangeOutcome.finalHandle(confirmed: serverHandle, refresh: refresh)
                else { return }
                if final != current.primaryHandle {
                    app.auth.applyConfirmedHandle(final, accountID: submission.accountID)
                }
                confirming = nil
                result = nil
                query = ""
                claimSucceeded = true
                claimMessage = "Your handle is now @\(final)."
                HapticEngine.shared.play(.success)
                await loadWatchlist()
            case .unconfirmed:
                let refresh = await app.auth.refreshAccount()
                guard app.auth.account?.accountId == submission.accountID, refresh != .superseded else { return }
                claimMessage = Self.unconfirmedMessage(submission)
                HapticEngine.shared.play(.failure)
            }
        } catch {
            app.auth.endAccountChange(change)
            guard app.auth.account?.accountId == submission.accountID else { return }
            if case APIError.stepUpRequired = error {
                stepUpFor = StepUpTarget(handle: submission.submittedHandle, accountID: submission.accountID)
                return
            }
            if UsernameChangeOutcome.isUncertain(error) {
                let refresh = await app.auth.refreshAccount()
                guard app.auth.account?.accountId == submission.accountID, refresh != .superseded else { return }
                claimMessage = Self.unconfirmedMessage(submission)
            } else if HandlesFailure.classify(error) == .cooldown {
                claimMessage = HandlesFailure.cooldown.message
            } else {
                claimMessage = UsernameChangeOutcome.failureMessage(error, submission: submission)
                if UsernameChangeOutcome.isUnavailable(error) {
                    // The free answer is stale the moment the server says
                    // no: drop it and let a fresh check tell the truth.
                    confirming = nil
                    result = nil
                }
            }
            HapticEngine.shared.play(.failure)
        }
    }
}
