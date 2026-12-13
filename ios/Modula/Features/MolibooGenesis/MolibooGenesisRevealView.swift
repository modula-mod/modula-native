import SwiftUI

// MARK: - Moliboo Genesis reveal (master doc §3)
//
// The flow shown after registration, once FirstRun finishes: the Moliboo is
// BORN, not chosen. Steps: loading → reveal → naming → bonding → certificate
// → done. Presented as a full-screen cover from FirstRunView (see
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
struct MolibooGenesisRevealView: View {
    private enum Phase: Equatable {
        case loading
        case reveal
        case naming
        case bonding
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
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(AppEnvironment.self) private var app

    init(client: GreenfieldClient, accountID: String) {
        self.accountID = accountID
        _store = State(initialValue: MolibooGenesisStore(client: client, accountID: accountID))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    switch phase {
                    case .loading: loadingStep
                    case .reveal: revealStep
                    case .naming: namingStep
                    case .bonding: bondingStep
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
                    if phase == .reveal || phase == .naming {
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
            Text("Modula is bringing your companion to life. This takes a moment — nothing to choose, nothing to do.")
                .foregroundStyle(.secondary)
            ProgressView()
                .accessibilityIdentifier("genesis.loading")
        }
    }

    private var revealStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            genesisArt(mood: .happy)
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
            AuthPrimaryButton(title: saidHello ? "Hello!" : "Say hello", busy: false, enabled: true) {
                HapticEngine.shared.play(.confirmation)
                saidHello = true
                withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { mood = .happy }
            }
            .accessibilityIdentifier("genesis.bond.hello")
            if saidHello {
                AuthPrimaryButton(title: "See your certificate", busy: false, enabled: true) {
                    HapticEngine.shared.play(.navigation)
                    Task {
                        await store.loadCertificates()
                        withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { phase = .certificate }
                    }
                }
                .accessibilityIdentifier("genesis.bond.continue")
            }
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
            Text("Modula hasn't created your companion yet. Check your connection and try again — your Moliboo is born on Modula's side, never on this device alone.")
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
            Text("Couldn't reach Modula")
                .font(.largeTitle.bold())
            Text(store.errorMessage ?? "Something went wrong while meeting your Moliboo. Your companion is safe on Modula's side — try again.")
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
    private func genesisArt(mood: MascotMood) -> some View {
        if let dna = store.genesis?.dna {
            MolibooGenesisDNAFigure(dna: dna, size: 150, smiling: mood == .happy)
                .frame(maxWidth: .infinity).frame(height: 180)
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

// MARK: - Hex colour (server DNA palette values, e.g. "#FFD45C")

extension Color {
    /// Builds a colour from a server-provided "#RRGGBB" string. Falls back
    /// to a neutral secondary colour when the value is malformed — the
    /// palette swatch is decorative; the hex string itself is the data.
    init(genesisHex hex: String) {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var value: UInt64 = 0
        guard cleaned.count == 6, Scanner(string: cleaned).scanHexInt64(&value) else {
            self = .secondary
            return
        }
        self = Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// The resident's own figure, drawn only from server DNA (body,
/// silhouette, eyes, palette) — never a catalogue kind. This is the
/// honest A0 figure; A2's rig replaces the drawing, not the identity.
/// Unknown bodies render the plain DNA body, never another being.
struct MolibooGenesisDNAFigure: View {
    let dna: MolibooGenesisDNA
    var size: CGFloat = 180
    var smiling: Bool = true
    private var primary: Color { Color(genesisHex: dna.palettePrimary ?? "#8A6BE8") }
    private var secondary: Color { Color(genesisHex: dna.paletteSecondary ?? "#3A3FA8") }
    private var accent: Color { Color(genesisHex: dna.paletteAccent ?? "#FF8AC2") }
    private var dims: CGSize {
        switch dna.silhouette {
        case "tall": CGSize(width: 0.72, height: 0.96)
        case "wide": CGSize(width: 0.98, height: 0.74)
        case "small": CGSize(width: 0.68, height: 0.68)
        default: CGSize(width: 0.86, height: 0.84)
        }
    }
    var body: some View {
        // One being everywhere (2026-12-13): the same soft-shaded rig
        // renderer at a still pose when the family rig exists — Canvas,
        // no TimelineView — and the plain DNA drawing only for a body
        // with no rig yet, never a substitute being.
        if let figure = AliveMolibooResidentFigure.resolve(dna: dna) {
            Canvas { context, canvasSize in
                let frame = MolibooRigEvaluator.evaluate(figure.rig, input: MolibooRigInput(
                    playing: [MolibooRigPlaying(clip: "idle", time: 0)]
                        + (smiling ? [] : [MolibooRigPlaying(clip: "shy", time: 0.6)]),
                    personality: figure.personality.patch))
                AliveMolibooRigRenderer.draw(rig: figure.rig, frame: frame, in: context,
                                             size: canvasSize, centreFraction: 0.5, facing: 1,
                                             style: figure.style, drawsGround: false,
                                             largeFigure: true)
            }
            .frame(width: size * 1.25, height: size * 1.25)
            .accessibilityHidden(true)
        } else {
        ZStack {
            if dna.body == "sprite" {
                Ellipse().fill(accent.opacity(0.55)).frame(width: size*0.42, height: size*0.2)
                    .rotationEffect(.degrees(-28)).offset(x: -size*0.34, y: -size*0.08)
                Ellipse().fill(accent.opacity(0.55)).frame(width: size*0.42, height: size*0.2)
                    .rotationEffect(.degrees(28)).offset(x: size*0.34, y: -size*0.08)
            }
            if dna.body == "cub" {
                Circle().fill(secondary).frame(width: size*0.24).offset(x: -size*0.3, y: -size*0.34)
                Circle().fill(secondary).frame(width: size*0.24).offset(x: size*0.3, y: -size*0.34)
            }
            if dna.body == "wisp" {
                Capsule().fill(secondary.opacity(0.8)).frame(width: size*0.2, height: size*0.42)
                    .offset(x: size*0.08, y: size*0.42)
            }
            Ellipse()
                .fill(LinearGradient(colors: [primary, secondary], startPoint: .top, endPoint: .bottom))
                .frame(width: size*dims.width, height: size*dims.height)
            Ellipse().fill(Color.white.opacity(0.35))
                .frame(width: size*dims.width*0.58, height: size*dims.height*0.42)
                .offset(y: size*0.16)
            if dna.body == "puff" || dna.body == "orb" {
                Circle().fill(accent).frame(width: size*0.12).offset(y: -size*dims.height*0.52)
            }
            HStack(spacing: size*0.2) {
                eye; eye
            }.offset(y: -size*0.06)
            Capsule().fill(Color.black.opacity(0.75))
                .frame(width: size*(smiling ? 0.16 : 0.08), height: size*0.035)
                .offset(y: size*0.1)
            Circle().fill(accent.opacity(0.65)).frame(width: size*0.1).offset(x: -size*0.26, y: size*0.07)
            Circle().fill(accent.opacity(0.65)).frame(width: size*0.1).offset(x: size*0.26, y: size*0.07)
        }
        .frame(width: size*1.25, height: size*1.25)
        .accessibilityHidden(true)
        }
    }
    @ViewBuilder private var eye: some View {
        if dna.eyes == "sleepy" {
            Capsule().fill(Color.black.opacity(0.8)).frame(width: size*0.1, height: size*0.03)
        } else {
            ZStack {
                Ellipse().fill(Color.black.opacity(0.88)).frame(width: size*0.09, height: size*0.13)
                Circle().fill(Color.white).frame(width: size*0.035)
                    .offset(x: size*0.015, y: -size*0.025)
            }
        }
    }
}
