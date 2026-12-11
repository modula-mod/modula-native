import SwiftUI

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
    @State private var watchWorking: Set<String> = []
    /// True once any Handles route answers 404: the whole surface
    /// becomes the not-live-yet state, not a half-working checker.
    @State private var notDeployed = false

    @State private var confirming: HandleResult?
    @State private var claimWorking = false
    @State private var claimMessage: String?
    @State private var claimSucceeded = false
    @State private var stepUpFor: String?
    @State private var rarityExpanded = false
    @FocusState private var searchFocused: Bool

    private var accountID: String? { app.auth.account?.accountId }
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
                        }
                        if let claimMessage {
                            Label(claimMessage,
                                  systemImage: claimSucceeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(claimSucceeded ? Color.green : Color.red)
                                .accessibilityIdentifier("handles.claim.message")
                        }
                        watchlistSection(proxy: proxy)
                        howRarityWorks
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, ModulaSpacing.sm)
                .padding(.bottom, shellChromeMetrics.contentBottomInset + 72)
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
                watchlist = nil; watchlistFailure = nil; confirming = nil
                claimMessage = nil; claimSucceeded = false; notDeployed = false
                generation += 1
                await loadWatchlist()
            }
            .sheet(item: Binding(
                get: { stepUpFor.map { StepUpTarget(handle: $0) } },
                set: { if $0 == nil { stepUpFor = nil } }
            )) { target in
                PasswordStepUpSheet(reason: "Confirm it’s you before changing your handle.") {
                    Task { await claim(target.handle) }
                }
            }
            .accessibilityIdentifier("handles")
        }
    }

    private struct StepUpTarget: Identifiable { let handle: String; var id: String { handle } }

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
            Text("Checking handles needs your Modula identity, so names can’t be swept up in bulk.")
                .font(.subheadline).foregroundStyle(.secondary)
            ModulaButton(title: "Sign in to Modula", symbol: "person.crop.circle") {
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
                Text("When it arrives, you’ll be able to check an exact name here, see whether it’s available, claimed, reserved or blocked, read the working behind its rarity, and keep a watchlist. Nothing is graded on your phone in the meantime — a score Modula’s server didn’t give wouldn’t be worth showing you.")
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
            statusCard(symbol: HandleStatus.invalid.symbol, colour: .orange,
                       title: "Invalid", message: localProblem)
        } else if checking == query, !query.isEmpty {
            HStack(spacing: ModulaSpacing.sm) {
                ProgressView()
                Text("Checking @\(query)…").font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("handles.checking")
        } else if let checkFailure {
            statusCard(symbol: "exclamationmark.circle.fill", colour: .orange,
                       title: "No answer", message: checkFailure.message)
        } else if let result, result.handle == query {
            resultCard(result, proxy: proxy)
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
                    if let rarity = item.rarity { tierBadge(rarity) }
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
        HStack(spacing: ModulaSpacing.sm) {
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
                    "Your Modula Mail address doesn’t change.",
                    "Modula may ask you to confirm it’s you, and may not let you change again straight away.",
                    "An available handle isn’t held for you — if someone else uses it first, Modula will say so.",
                ], id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.xs) {
                        Text("•").accessibilityHidden(true)
                        Text(line)
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(spacing: ModulaSpacing.sm) {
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
                        withAnimation(reduceMotion ? nil : .snappy) { confirming = nil }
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
            Text("Watching a handle gives you no claim, hold or priority on it. Statuses are checked fresh each time this page opens; Modula doesn’t notify you if one frees up.")
                .font(.footnote).foregroundStyle(.secondary)
            if let watchlistFailure {
                Label(watchlistFailure.message, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.orange)
                Button("Try again") { Task { await loadWatchlist() } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            } else if let watchlist {
                if watchlist.isEmpty {
                    Text("You aren’t watching any handles. Check a name above and tap Watch to keep an eye on it.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("handles.watchlist.empty")
                } else {
                    ForEach(watchlist) { item in watchlistRow(item, proxy: proxy) }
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
                withAnimation(reduceMotion ? nil : .snappy) { rarityExpanded.toggle() }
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
            .accessibilityIdentifier("handles.rarity.how")
            if rarityExpanded {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Modula’s server scores the shape of the name only — length, character mix and patterns. There is no dictionary in it, on purpose: a word list would call English words rarer than Romanian ones, and nobody could explain the result. So a beloved long word is Common, and any clean three letters are Legend, because there are only 17,576 of them. Rarity is never worth, demand or a price, and handles can’t be bought or sold.")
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
                        ("All the same character, like aaa", "+20"),
                        ("A full sequence, like abcd or 1234", "+14"),
                        ("Reads the same backwards, like racecar", "+10"),
                        ("A repeated pattern, like abcabc", "+8"),
                        ("Pattern points together", "at most +24"),
                    ])
                    Text("Only available handles are graded. Modula doesn’t score other people’s names, and a name’s score never changes unless the rules themselves are versioned and announced.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("handles.rarity.explanation")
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

    private func statusColour(_ status: HandleStatus) -> Color {
        switch status {
        case .available: .green
        case .claimed: .secondary
        case .reserved: .indigo
        case .blocked: .red
        case .invalid: .orange
        }
    }

    private func tierColour(_ tier: HandleRarityTier) -> Color {
        switch tier {
        case .common: .secondary
        case .rare: Color(red: 0x1E / 255, green: 0x8A / 255, blue: 0x9C / 255)
        case .epic: .purple
        case .legend: Color(red: 0xA9 / 255, green: 0x7A / 255, blue: 0x24 / 255)
        }
    }

    /// Unfold the confirmation in place, then bring it under the thumb
    /// once it exists in the hierarchy.
    private func presentConfirmation(_ item: HandleResult, proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .snappy) { confirming = item }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(reduceMotion ? nil : .snappy) {
                proxy.scrollTo("handles.confirmation", anchor: .center)
            }
        }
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
        guard !Task.isCancelled, candidate == query,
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
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/me/handle-watchlist")
            guard account == accountID else { return }
            guard let parsed = HandleResult.parseWatchlist(value) else {
                watchlistFailure = .failed
                return
            }
            watchlist = parsed
            watchlistFailure = nil
            // The answer card and the watchlist are one truth.
            if var current = result {
                current.watching = parsed.contains { $0.handle == current.handle }
                result = current
            }
        } catch {
            guard account == accountID else { return }
            let failure = HandlesFailure.classify(error)
            if failure == .notDeployed { notDeployed = true } else { watchlistFailure = failure }
        }
    }

    private func setWatching(_ item: HandleResult, watching: Bool) async {
        guard let account = accountID, !watchWorking.contains(item.handle) else { return }
        watchWorking.insert(item.handle)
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
            if failure == .notDeployed { notDeployed = true } else { watchlistFailure = failure }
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
                claimMessage = UsernameChangeOutcome.unconfirmedMessage(submission: submission)
                HapticEngine.shared.play(.failure)
            }
        } catch {
            app.auth.endAccountChange(change)
            guard app.auth.account?.accountId == submission.accountID else { return }
            if case APIError.stepUpRequired = error {
                stepUpFor = submission.submittedHandle
                return
            }
            if UsernameChangeOutcome.isUncertain(error) {
                let refresh = await app.auth.refreshAccount()
                guard app.auth.account?.accountId == submission.accountID, refresh != .superseded else { return }
                claimMessage = UsernameChangeOutcome.unconfirmedMessage(submission: submission)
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
