import SwiftUI

// MARK: - Moliboo Genesis reveal (master doc §3)
//
// The flow shown after registration, once FirstRun finishes: the Moliboo is
// BORN, not chosen. Chapters: Meet (reveal) → Name → Together (hello, two
// skippable getting-to-know questions, an optional starter plan) →
// Certificate. There is no egg to pick, no reroll and no rarity: the server
// already birthed exactly one companion for this account, and nothing in
// this flow can change who arrived. Presented as a full-screen cover from FirstRunView (see
// genesis-onboarding/MANIFEST.md); it dismisses itself and the presenter
// takes the user Home.
//
// Honesty rules for this flow:
//   - Nothing is shown until the server returns the companion. While loading,
//     the screen says the Moliboo is hatching — it never shows a placeholder
//     character as if it were the real one.
//   - If the server has no companion yet (404), the flow says so with a
//     retry. It never generates a companion on-device.
//   - If the built-in 2D art has no kind for the server's character key
//     (the mascot enum may not contain a Genesis character), the reveal
//     shows a hatching placeholder and the character's name, number and
//     family as text — never another character's art.
//   - Naming is mutable: the copy says so, and renaming never invalidates
//     the certificate (§4.1).
//   - 2D artwork only. No 3D, no RealityKit anywhere in this flow.
//   - The Together questions ask only what something real consumes (the
//     existing presence-mode store, and the order of a starter plan the
//     person can tick by hand in Moliboo World). Answers are device-local,
//     keyed to this account and purged on account change; the copy says so
//     and never claims they sync or teach a server. Notifications are NOT
//     asked again here: signed-out onboarding and FirstRun already own the
//     one primer, its example preview and its "Another time" back-off.
struct MolibooGenesisRevealView: View {
    private enum Phase: Equatable {
        case loading
        case reveal
        case naming
        case bonding
        case together
        case firstStep
        case plan
        case certificate
        case notBorn
        case failed
    }

    let accountID: String
    @State private var store: MolibooGenesisStore
    @State private var phase: Phase = .loading
    @State private var name = ""
    @State private var saidHello = false
    @State private var mood: MascotMood = .idle
    @State private var journey: MolibooBirthJourney
    /// When the current reaction clip started, so a tap answers at once
    /// instead of joining a clip already half played.
    @State private var reactionStarted = Date()
    @State private var revealArrived = false
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(AppEnvironment.self) private var app

    init(client: GreenfieldClient, accountID: String) {
        self.accountID = accountID
        _store = State(initialValue: MolibooGenesisStore(client: client, accountID: accountID))
        _journey = State(initialValue: MolibooBirthJourneyStore().load(accountID: accountID))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    if let chapter = currentChapter {
                        MolibooBirthChapterHeader(chapter: chapter, accent: app.appearance.liveAccent)
                    }
                    switch phase {
                    case .loading: loadingStep
                    case .reveal: revealStep
                    case .naming: namingStep
                    case .bonding: bondingStep
                    case .together: togetherStep
                    case .firstStep: firstStepStep
                    case .plan: planStep
                    case .certificate: certificateStep
                    case .notBorn: notBornStep
                    case .failed: failedStep
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.top, ModulaSpacing.md)
                .padding(.bottom, ModulaSpacing.lg)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .modulaSoftScrollEdge()
            .modulaCanvas()
            .navigationTitle("Your Moliboo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if phase != .loading && phase != .certificate && phase != .notBorn && phase != .failed {
                        Button("Meet them later") { dismiss() }
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("genesis.skip")
                    }
                }
            }
        }
        .accessibilityIdentifier("genesis.root")
        .task { await begin() }
    }

    // MARK: - Load

    private func begin() async {
        await store.load()
        if store.phase == .loaded {
            // Presence S6: the companion is being revealed NOW — stamp
            // it server-side (POST /genesis/reveal, exactly once). The
            // flow never waits on or reads back the stamp; the call is
            // the record, fired alongside the experience it belongs to.
            Task { await store.recordReveal() }
        }
        switch store.phase {
        case .loaded:
            if store.genesis?.isNamed == true {
                phase = .certificate
                await store.loadCertificates()
            } else {
                phase = .reveal
            }
        case .notBorn:
            phase = .notBorn
        case .failed:
            phase = .failed
        case .idle, .loading:
            phase = .loading
        }
    }

    // MARK: - Steps

    private var loadingStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            hatchingArt
            Text("Your Moliboo is hatching…")
                .font(.largeTitle.bold())
            Text("modula is bringing your companion to life. This takes a moment — nothing to choose, nothing to do.")
                .foregroundStyle(.secondary)
            ProgressView()
                .accessibilityIdentifier("genesis.loading")
        }
    }

    private var revealStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            genesisArt(mood: .happy,
                       reaction: MolibooBirthReaction.greeting(reduceMotion: calm),
                       rays: true)
                .scaleEffect(calm || revealArrived ? 1 : 0.82)
                .opacity(calm || revealArrived ? 1 : 0)
                .onAppear {
                    reactionStarted = Date()
                    withAnimation(calm ? nil : .spring(duration: 0.7, bounce: 0.25)) {
                        revealArrived = true
                    }
                }
            MolibooBirthSpeechBubble(
                text: "Hello. I was born with your account — nobody picked me from a shelf, and there is no other me to swap for.")
            Text("A Moliboo is born")
                .font(.largeTitle.bold())
            if let genesis = store.genesis {
                Text("Your Moliboo · Not named yet · \(genesis.displayFamilyLabel)")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Registry ID \(genesis.registryID)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            dnaTraits
            Text("You cannot choose your Moliboo. But you can choose who it becomes, what it remembers, and what it is allowed to do.")
                .font(.body)
                .foregroundStyle(.secondary)
            AuthPrimaryButton(title: "Meet your Moliboo", busy: false, enabled: true) {
                HapticEngine.shared.play(.navigation)
                withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .naming }
            }
            .accessibilityIdentifier("genesis.reveal.continue")
        }
    }

    private var namingStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            genesisArt(mood: .happy)
            Text("Give your Moliboo a name")
                .font(.largeTitle.bold())
            Text("They were born unnamed — no default name, ever. This first naming is free, and skipping keeps it free for later. A name never changes who your Moliboo is, and never invalidates its birth certificate.")
                .foregroundStyle(.secondary)
            TextField("", text: $name, prompt: Text("A name for your Moliboo").foregroundStyle(.tertiary))
                .font(.title2.bold())
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($nameFocused)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Your Moliboo's name")
                .accessibilityIdentifier("genesis.name.field")
                .onSubmit { Task { await saveName() } }
            HStack(spacing: ModulaSpacing.sm) {
                Button {
                    HapticEngine.shared.play(.navigation)
                    name = MolibooBirthNames.suggestion(
                        avoiding: name, seed: Int.random(in: 0..<10_000))
                } label: {
                    Label("Suggest a name", systemImage: "shuffle")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                }
                .accessibilityIdentifier("genesis.name.suggest")
                .accessibilityHint("Fills the field with a suggestion you can edit or clear")
            }
            Text("A suggestion is only words in the field — edit it, clear it, or shuffle again. Nothing is saved until you tap Save name, and no name is ever chosen for you.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let errorMessage = store.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            AuthPrimaryButton(title: "Save name", busy: store.busy, enabled: !store.busy && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                Task { await saveName() }
            }
            .accessibilityIdentifier("genesis.name.save")
            Button("Name later") {
                HapticEngine.shared.play(.navigation)
                withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .bonding }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
            .accessibilityIdentifier("genesis.name.later")
        }
        .onAppear { if name.isEmpty { nameFocused = true } }
    }

    private var bondingStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            genesisArt(mood: mood)
            Text("Say hello")
                .font(.largeTitle.bold())
            Text("This is the start of your bond. Your Moliboo grows with you — what it learns stays yours, on this device, unless you choose otherwise.")
                .foregroundStyle(.secondary)
            if saidHello {
                MolibooBirthSpeechBubble(text: "Hello, hello. Two small questions next — skip either, or both.")
            }
            AuthPrimaryButton(title: saidHello ? "Hello!" : "Say hello", busy: false, enabled: true) {
                HapticEngine.shared.play(.confirmation)
                saidHello = true
                withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { mood = .happy }
            }
            .accessibilityIdentifier("genesis.bond.hello")
            if saidHello {
                AuthPrimaryButton(title: "Get to know each other", busy: false, enabled: true) {
                    HapticEngine.shared.play(.navigation)
                    reactionStarted = Date()
                    withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .together }
                }
                .accessibilityIdentifier("genesis.bond.continue")
            }
        }
    }


    // MARK: - Together (two skippable questions, each with a real consumer)

    private var togetherStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            genesisArt(mood: .happy,
                       reaction: MolibooBirthReaction.plan(mode: journey.mode, reduceMotion: calm))
            MolibooBirthSpeechBubble(
                text: journey.mode?.postureLine ?? "How would you like me to be with you, to start with?")
            Text("A posture, never a new Moliboo")
                .font(.largeTitle.bold())
            Text("Same name, face, body, colours and certificate in every posture — this only sets how I start out in Moliboo World, and you can change it there any time. Saved on this device for this account; it does not sync anywhere.")
                .foregroundStyle(.secondary)
            ForEach(MolibooMode.allCases, id: \.self) { mode in
                MolibooBirthChoiceRow(
                    symbol: mode.symbol, title: mode.title,
                    detail: mode.postureLine,
                    selected: journey.mode == mode,
                    accent: app.appearance.liveAccent) {
                    HapticEngine.shared.play(.confirmation)
                    journey.mode = mode
                    saveJourney()
                    // The existing presence store is the consumer: this is
                    // the posture Moliboo World actually starts in. It is
                    // purged on account change like the journey itself.
                    MolibooModeStore().homeDefault = mode
                    reactionStarted = Date()
                }
                .accessibilityIdentifier("genesis.together.mode.\(mode.rawValue)")
            }
            AuthPrimaryButton(title: "Continue", busy: false, enabled: journey.mode != nil) {
                HapticEngine.shared.play(.navigation)
                reactionStarted = Date()
                withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .firstStep }
            }
            .accessibilityIdentifier("genesis.together.continue")
            skipButton("Skip this question", identifier: "genesis.together.skip") { phase = .firstStep }
        }
    }

    private var firstStepStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            genesisArt(mood: .happy,
                       reaction: MolibooBirthReaction.plan(mode: journey.mode, reduceMotion: calm))
            MolibooBirthSpeechBubble(text: "And where shall we start?")
            Text("One first step")
                .font(.largeTitle.bold())
            Text("This only puts that step first on the starter plan on the next screen. Saved on this device for this account; it does not sync, and nothing is opened for you.")
                .foregroundStyle(.secondary)
            ForEach(MolibooBirthFirstStep.allCases, id: \.self) { step in
                MolibooBirthChoiceRow(
                    symbol: step.symbol, title: step.title, detail: step.detail,
                    selected: journey.firstStep == step,
                    accent: app.appearance.liveAccent) {
                    HapticEngine.shared.play(.confirmation)
                    journey.firstStep = step
                    saveJourney()
                    reactionStarted = Date()
                }
                .accessibilityIdentifier("genesis.first.\(step.rawValue)")
            }
            AuthPrimaryButton(title: "See our starter plan", busy: false, enabled: journey.firstStep != nil) {
                HapticEngine.shared.play(.navigation)
                withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .plan }
            }
            .accessibilityIdentifier("genesis.first.continue")
            skipButton("Skip this question", identifier: "genesis.first.skip") { phase = .plan }
        }
    }

    private var planStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            MolibooBirthSpeechBubble(text: "I wrote us a little plan. Only keep it if it is useful.")
            Text("Our starter plan")
                .font(.largeTitle.bold())
            MolibooBirthPlanNotepad(steps: journey.orderedSteps, ticked: journey.tickedSteps)
            Text("Three real places in modula, nothing more. If you keep it, it lives in Moliboo World on this device and you tick each step yourself — modula does not watch you to tick them for you.")
                .foregroundStyle(.secondary)
            AuthPrimaryButton(title: "Keep this plan", busy: false, enabled: true) {
                HapticEngine.shared.play(.confirmation)
                journey.planSaved = true
                saveJourney()
                showCertificate()
            }
            .accessibilityIdentifier("genesis.plan.keep")
            skipButton("No plan for now", identifier: "genesis.plan.skip") {
                journey.planSaved = false
                saveJourney()
                showCertificate()
            }
        }
    }

    private func skipButton(_ title: String, identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(title) {
            HapticEngine.shared.play(.navigation)
            withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { action() }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
        .accessibilityIdentifier(identifier)
    }

    private func saveJourney() {
        MolibooBirthJourneyStore().save(journey, accountID: accountID)
    }

    private func showCertificate() {
        Task {
            await store.loadCertificates()
            withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .certificate }
        }
    }

    private var currentChapter: MolibooBirthChapter? {
        switch phase {
        case .reveal: .meet
        case .naming: .name
        case .bonding, .together, .firstStep, .plan: .together
        case .certificate: .certificate
        case .loading, .notBorn, .failed: nil
        }
    }

    private var certificateStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Your Moliboo's birth certificate")
                .font(.largeTitle.bold())
            Text("One identity. One origin. One bond.")
                .foregroundStyle(.secondary)
            if let genesis = store.genesis {
                if let certificate = store.originCertificate {
                    MolibooGenesisCertificateView(genesis: genesis, certificate: certificate)
                } else {
                    // No certificate was loaded (none issued yet, or the
                    // load failed and the store swallowed it): show the
                    // pending state, never a certificate card — the card
                    // would fill origin / bond / transfer from literal
                    // fallbacks, i.e. fabricate a certificate the
                    // Registry has not issued. Same rule as the Studio
                    // panel. The retry re-runs the certificate load.
                    MolibooGenesisCertificatePendingView()
                    Button("Try loading the certificate again") {
                        Task { await store.loadCertificates() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("genesis.certificate.retry")
                }
            }
            AuthPrimaryButton(title: "Start with my Moliboo", busy: false, enabled: true) {
                MolibooGenesisCompletionStore().markComplete(accountID: accountID)
                HapticEngine.shared.play(.success)
                dismiss()
            }
            .accessibilityIdentifier("genesis.certificate.done")
        }
    }

    private var notBornStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            hatchingArt
            Text("Your Moliboo hasn't hatched yet")
                .font(.largeTitle.bold())
            Text("modula hasn't created your companion yet. Check your connection and try again — your Moliboo is born on modula's side, never on this device alone.")
                .foregroundStyle(.secondary)
            AuthPrimaryButton(title: "Try again", busy: store.phase == .loading, enabled: true) {
                Task {
                    phase = .loading
                    await begin()
                }
            }
            .accessibilityIdentifier("genesis.notborn.retry")
            Button("Meet them later") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                .accessibilityIdentifier("genesis.notborn.later")
        }
    }

    private var failedStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            hatchingArt
            Text("Couldn't reach modula")
                .font(.largeTitle.bold())
            Text(store.errorMessage ?? "Something went wrong while meeting your Moliboo. Your companion is safe on modula's side — try again.")
                .foregroundStyle(.secondary)
            AuthPrimaryButton(title: "Try again", busy: store.phase == .loading, enabled: true) {
                Task {
                    phase = .loading
                    await begin()
                }
            }
            .accessibilityIdentifier("genesis.failed.retry")
            Button("Meet them later") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                .accessibilityIdentifier("genesis.failed.later")
        }
    }

    // MARK: - DNA traits (real server data)

    /// The companion's digital DNA as the server returned it: body form,
    /// palette (rendered from the server's own hex values), temperament
    /// and first aptitudes. A Genesis companion is not a canon character —
    /// its DNA is its identity, so this is what the reveal shows. Renders
    /// nothing when the payload carried no DNA.
    @ViewBuilder
    private var dnaTraits: some View {
        if let dna = store.genesis?.dna {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("Born with")
                    .font(.subheadline.weight(.bold))
                HStack(spacing: 10) {
                    ForEach([dna.palettePrimary, dna.paletteSecondary, dna.paletteAccent].compactMap { $0 }, id: \.self) { hex in
                        Circle()
                            .fill(Color(genesisHex: hex))
                            .frame(width: 26, height: 26)
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
                    }
                    if let paletteName = dna.paletteName {
                        Text("\(paletteName.capitalized) palette")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                let form = [dna.body, dna.silhouette, dna.eyes].compactMap { $0 }
                if !form.isEmpty {
                    Text("Form: \(form.joined(separator: " · "))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                let temperament = [
                    dna.curiosity.map { "Curiosity \($0)" },
                    dna.energy.map { "Energy \($0)" },
                    dna.sociability.map { "Sociability \($0)" },
                ].compactMap { $0 }
                if !temperament.isEmpty {
                    Text(temperament.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if !dna.aptitudes.isEmpty {
                    Text("First aptitudes: \(dna.aptitudes.map { $0.replacingOccurrences(of: "-", with: " ") }.joined(separator: ", "))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("genesis.reveal.dna")
        }
    }

    // MARK: - Actions

    private func saveName() async {
        nameFocused = false
        guard await store.rename(name) else { return }
        HapticEngine.shared.play(.confirmation)
        withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .bonding }
    }

    // MARK: - Art (2D only)

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    /// The companion's built-in 2D art when the server's character key maps
    /// to a mascot kind; a hatching placeholder otherwise. Never another
    /// character's art, never a guessed character.
    @ViewBuilder
    private func genesisArt(mood: MascotMood, reaction: AliveMolibooPlan? = nil,
                            rays: Bool = false) -> some View {
        if let dna = store.genesis?.dna {
            ZStack {
                if rays {
                    MolibooBirthRays(accent: app.appearance.liveAccent)
                }
                dnaFigure(dna: dna, mood: mood, reaction: reaction)
            }
                .frame(maxWidth: .infinity).frame(height: 180)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(store.genesis?.displayName ?? "Your Moliboo")
                .accessibilityIdentifier("genesis.art")
        } else if let key = store.genesis?.characterKey,
           let kind = ModulaMascotKind(rawValue: key) {
            MolibooEmptyArt(kind: kind, mood: mood, size: 120, animated: !calm && mood == .happy)
                .frame(maxWidth: .infinity)
                .frame(height: 180)
                .accessibilityLabel(store.genesis?.displayName ?? "Your Moliboo")
                .accessibilityIdentifier("genesis.art")
        } else {
            hatchingArt
        }
    }

    /// The companion's own DNA figure, playing a real alive-behaviour
    /// plan when one is handed in. Reduce Motion (or the app's calm gate)
    /// holds the plan's readable still pose instead of ticking a timeline;
    /// a body whose rig lacks a clip simply drops it in the evaluator,
    /// never a faked squash and never another being.
    @ViewBuilder
    private func dnaFigure(dna: MolibooGenesisDNA, mood: MascotMood,
                           reaction: AliveMolibooPlan?) -> some View {
        if let reaction, !reaction.isStill {
            TimelineView(.periodic(from: reactionStarted, by: 0.07)) { context in
                MolibooGenesisDNAFigure(
                    dna: dna, size: 150, smiling: mood == .happy,
                    poseClips: reaction.playing(
                        at: max(0, context.date.timeIntervalSince(reactionStarted))))
            }
            .id(reactionStarted)
        } else if let reaction {
            MolibooGenesisDNAFigure(dna: dna, size: 150, smiling: mood == .happy,
                                    poseClips: reaction.playing(at: 0))
        } else {
            MolibooGenesisDNAFigure(dna: dna, size: 150, smiling: mood == .happy)
        }
    }

    private var hatchingArt: some View {
        VStack(spacing: 8) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 64))
                .foregroundStyle(app.appearance.liveAccent)
            Text("Hatching…")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityIdentifier("genesis.art.hatching")
    }
}

// MARK: - Birth journey (chapters, questions, starter plan)
//
// Small value types and components, so a later round can add a chapter or
// a question without unpicking the flow. Nothing here is a placeholder:
// every answer has a named consumer today (see the flow's honesty rules),
// and there is no server route for any of it, so none is implied.

enum MolibooBirthChapter: Int, CaseIterable, Equatable, Sendable {
    case meet = 1, name, together, certificate
    var title: String {
        switch self {
        case .meet: "Meet"
        case .name: "Name"
        case .together: "Together"
        case .certificate: "Certificate"
        }
    }
}

/// The three real places a starter plan may name. Each exists in the app
/// today (Moliboo World, the Product Hub, the identity photo FirstRun
/// already points at); a step is words on a notepad the person ticks by
/// hand, never a deep link this flow pretends to have opened and never
/// completion detection.
enum MolibooBirthFirstStep: String, CaseIterable, Codable, Equatable, Sendable {
    case world, productHub, identity
    var symbol: String {
        switch self {
        case .world: "pawprint.fill"
        case .productHub: "square.stack.3d.up.fill"
        case .identity: "person.crop.circle.fill"
        }
    }
    var title: String {
        switch self {
        case .world: "Spend time together"
        case .productHub: "See what modula can become"
        case .identity: "Make my identity mine"
        }
    }
    var detail: String {
        switch self {
        case .world: "Visit your Moliboo at home in Moliboo World."
        case .productHub: "Look through the Product Hub and see what can be added."
        case .identity: "Add an identity photo from your identity."
        }
    }
    var planLine: String { detail }
}

/// What the Together chapter remembers: the posture chosen, the step put
/// first, and the hand-ticked plan. Device-local only.
struct MolibooBirthJourney: Codable, Equatable, Sendable {
    var mode: MolibooMode?
    var firstStep: MolibooBirthFirstStep?
    var planSaved = false
    var tickedSteps: [MolibooBirthFirstStep] = []

    /// The chosen step first, then the rest in their plain order. No step
    /// is ever dropped or invented by a choice.
    var orderedSteps: [MolibooBirthFirstStep] {
        guard let firstStep else { return MolibooBirthFirstStep.allCases }
        return [firstStep] + MolibooBirthFirstStep.allCases.filter { $0 != firstStep }
    }
    var planComplete: Bool {
        planSaved && MolibooBirthFirstStep.allCases.allSatisfy { tickedSteps.contains($0) }
    }
}

/// One slot per account ID, exactly like the genesis completion flag, and
/// listed in `AccountScopedDefaultsPurge` so account-keying is not asked
/// to do a purge's job. There is no backend route for these answers.
struct MolibooBirthJourneyStore: Sendable {
    static let keyPrefix = "moliboo.birth.journey.v1."
    nonisolated(unsafe) private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load(accountID: String) -> MolibooBirthJourney {
        guard !accountID.isEmpty,
              let data = defaults.data(forKey: Self.keyPrefix + accountID),
              let journey = try? JSONDecoder().decode(MolibooBirthJourney.self, from: data)
        else { return MolibooBirthJourney() }
        return journey
    }
    func save(_ journey: MolibooBirthJourney, accountID: String) {
        guard !accountID.isEmpty, let data = try? JSONEncoder().encode(journey) else { return }
        defaults.set(data, forKey: Self.keyPrefix + accountID)
    }
    func clear(accountID: String) {
        defaults.removeObject(forKey: Self.keyPrefix + accountID)
    }
}

/// Name suggestions for the shuffle: plain words, never a citizen's name
/// handed out as a baby's, never a default, and never saved by the
/// shuffle itself.
enum MolibooBirthNames {
    static let suggestions = ["Junie", "Marlo", "Orla", "Sable", "Tova", "Wren",
                              "Hollis", "Linden", "Sorrel", "Thistle", "Kestrel", "Anouk"]
    /// Pure, so the shuffle is testable: one suggestion from the seed,
    /// stepping on when it would repeat what is already in the field.
    static func suggestion(avoiding current: String, seed: Int) -> String {
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        var index = ((seed % suggestions.count) + suggestions.count) % suggestions.count
        if suggestions[index] == trimmed { index = (index + 1) % suggestions.count }
        return suggestions[index]
    }
}

/// Reactions come only from the alive behaviour plan the stage already
/// uses — real clips for this body, fenced by Reduce Motion there, not a
/// second animation vocabulary invented for onboarding. There is no wave
/// clip in the art, so the greeting is the World's own jump and smile,
/// called what it is.
enum MolibooBirthReaction {
    static func greeting(reduceMotion: Bool) -> AliveMolibooPlan {
        AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: .jump, expression: .smile, reduceMotion: reduceMotion))
    }
    /// One readable answer per posture: Companion bounces, Planner sets
    /// off, Coach runs, Focus stays still and present. No posture changes
    /// the being — only the clip it plays.
    static func plan(mode: MolibooMode?, reduceMotion: Bool) -> AliveMolibooPlan {
        let movement: AliveMolibooMovement
        let expression: AliveMolibooExpression
        switch mode {
        case .companion, nil: movement = .jump; expression = .laugh
        case .planner: movement = .walk; expression = .smile
        case .coach: movement = .run; expression = .smile
        case .focus: movement = .rest; expression = .smile
        }
        return AliveMolibooBehaviour.plan(AliveMolibooContext(
            movement: movement, expression: expression, reduceMotion: reduceMotion))
    }
}

// MARK: - Small components

struct MolibooBirthChapterHeader: View {
    let chapter: MolibooBirthChapter
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: 6) {
                ForEach(MolibooBirthChapter.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item.rawValue <= chapter.rawValue
                              ? accent : Color.primary.opacity(0.18))
                        .frame(maxWidth: .infinity)
                        .frame(height: 6)
                }
            }
            Text("Chapter \(chapter.rawValue) of \(MolibooBirthChapter.allCases.count) · \(chapter.title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chapter \(chapter.rawValue) of \(MolibooBirthChapter.allCases.count), \(chapter.title)")
        .accessibilityIdentifier("genesis.chapter")
    }
}

/// The Moliboo's own line. A solid system surface rather than a material,
/// so Reduce Transparency and both appearances need no second palette.
struct MolibooBirthSpeechBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.body.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .topLeading) {
                Triangle()
                    .fill(Color(uiColor: .secondarySystemBackground))
                    .frame(width: 16, height: 9)
                    .offset(x: 28, y: -8)
            }
            .accessibilityLabel("Your Moliboo says: \(text)")
    }
    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}

/// One big tappable answer. Selection is a ring, a tick and words for
/// VoiceOver — never colour alone, and never a gesture-only control.
struct MolibooBirthChoiceRow: View {
    let symbol: String
    let title: String
    let detail: String
    let selected: Bool
    let accent: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.md) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(selected ? accent : Color.secondary)
                    .frame(width: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? accent : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(selected ? accent : Color.primary.opacity(0.1),
                                  lineWidth: selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Decorative rays behind the one real reveal. Still by construction —
/// the being carries the motion, and under Reduce Motion nothing moves.
struct MolibooBirthRays: View {
    let accent: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let inner = min(size.width, size.height) * 0.34
            let outer = min(size.width, size.height) * 0.52
            for index in 0..<16 {
                let angle = Double(index) / 16 * 2 * .pi
                let long = index.isMultiple(of: 2)
                let end = long ? outer : outer * 0.82
                var path = Path()
                path.move(to: CGPoint(x: centre.x + cos(angle) * inner,
                                      y: centre.y + sin(angle) * inner))
                path.addLine(to: CGPoint(x: centre.x + cos(angle) * end,
                                         y: centre.y + sin(angle) * end))
                context.stroke(path,
                               with: .color(accent.opacity(reduceTransparency ? 0.9 : 0.45)),
                               style: StrokeStyle(lineWidth: long ? 4 : 3, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The notepad itself, shared by the flow and Moliboo World so the plan a
/// person kept is the plan they later tick.
struct MolibooBirthPlanNotepad: View {
    let steps: [MolibooBirthFirstStep]
    let ticked: [MolibooBirthFirstStep]
    var toggle: ((MolibooBirthFirstStep) -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element) { index, step in
                if index > 0 { Divider().padding(.leading, 52) }
                row(step)
            }
        }
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    @ViewBuilder
    private func row(_ step: MolibooBirthFirstStep) -> some View {
        let done = ticked.contains(step)
        let content = HStack(spacing: ModulaSpacing.md) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(done ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).font(.headline)
                    .strikethrough(done)
                    .fixedSize(horizontal: false, vertical: true)
                Text(step.planLine).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
        .contentShape(Rectangle())
        if let toggle {
            Button { toggle(step) } label: { content }
                .buttonStyle(.plain)
                .accessibilityLabel("\(step.title). \(step.planLine)")
                .accessibilityValue(done ? "Ticked" : "Not ticked")
                .accessibilityHint(done ? "Unticks this step" : "Ticks this step yourself")
                .accessibilityIdentifier("genesis.plan.step.\(step.rawValue)")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}

/// The starter plan's home after the flow: Moliboo World, only while a
/// plan was actually kept. Ticks are the person's own taps, saved on this
/// device for this account; removing the plan clears only the plan.
struct MolibooBirthStarterPlanCard: View {
    let accountID: String
    @State private var journey: MolibooBirthJourney
    init(accountID: String) {
        self.accountID = accountID
        _journey = State(initialValue: MolibooBirthJourneyStore().load(accountID: accountID))
    }
    var body: some View {
        if journey.planSaved {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("Our starter plan").font(.headline)
                Text(journey.planComplete
                     ? "All three, ticked by you. Remove it whenever you like."
                     : "Tick each step yourself — modula does not watch you to tick them for you. Saved on this device only.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                MolibooBirthPlanNotepad(steps: journey.orderedSteps,
                                        ticked: journey.tickedSteps) { step in
                    HapticEngine.shared.play(.confirmation)
                    if journey.tickedSteps.contains(step) {
                        journey.tickedSteps.removeAll { $0 == step }
                    } else {
                        journey.tickedSteps.append(step)
                    }
                    MolibooBirthJourneyStore().save(journey, accountID: accountID)
                }
                Button("Remove this plan") {
                    journey.planSaved = false
                    journey.tickedSteps = []
                    MolibooBirthJourneyStore().save(journey, accountID: accountID)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .accessibilityIdentifier("genesis.plan.remove")
            }
            .accessibilityIdentifier("genesis.plan.card")
        }
    }
}
