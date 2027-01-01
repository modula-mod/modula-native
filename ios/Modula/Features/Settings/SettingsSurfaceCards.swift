import SwiftUI

// MARK: - Live appearance preview

/// Settings root card: tap an accent or theme and see it applied to a sample row and CTA right away.
/// Writes through `AppearanceStore` (the sole theme authority); the full Appearance pages are unchanged.
/// Psychology: immediate feedback / WYSIWYG lowers the cost of trying a look (reversibility encourages exploration).
struct SettingsLiveAppearanceCard: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    var onOpenAppearance: () -> Void

    /// Find 443: the preview travelling from the toggle that was tapped.
    /// Both layers are the real sample forced to a scheme -- the palette
    /// selection resolves at the leaf against its own scheme, which is
    /// what it was built for -- so nothing is a screenshot and nothing
    /// is a guessed colour.
    private struct ThemeTravel: Equatable {
        var from: ColorScheme
        var to: ColorScheme
        var originFraction: CGFloat
        var progress: CGFloat = 0
    }
    @State private var travel: ThemeTravel?

    var body: some View {
        let appearance = app.appearance
        let calm = ModulaEffectGate.reduceMotion(systemReduceMotion)
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            previewSample

            HStack(spacing: 10) {
                ForEach(AppearanceStore.Accent.allCases) { accent in
                    let selected = appearance.customAccentHex == nil && appearance.accent == accent
                    Button {
                        HapticEngine.shared.play(.selection)
                        withAnimation(ModulaSurfaceMotion.animation(reduce: calm)) { appearance.selectNamedAccent(accent) }
                    } label: {
                        Circle()
                            .fill(accent.color)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(.white, lineWidth: selected ? 3 : 0))
                            .overlay(Circle().strokeBorder(accent.color, lineWidth: selected ? 1.5 : 0).padding(-3))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                    .accessibilityLabel(accent.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: ModulaSpacing.xs) {
                ForEach(Array(AppearanceStore.Theme.allCases.enumerated()), id: \.element.id) { index, theme in
                    let selected = appearance.theme == theme
                    Button {
                        HapticEngine.shared.play(.selection)
                        choose(theme, at: index, calm: calm)
                    } label: {
                        Text(theme.rawValue.capitalized)
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .modifier(SettingsChoiceChrome(selected: selected))
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            Button(action: onOpenAppearance) {
                Label("More appearance options", systemImage: "paintbrush.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .selection))
            .modulaPrimaryCTA()
            .accessibilityIdentifier("settings.live-appearance.more")
        }
        .padding(14)
        .accessibilityIdentifier("settings.live-appearance")
    }

    /// Sample: what a post row and the primary button will look like.
    /// While a theme change travels, the old scheme stays underneath and
    /// the new one is revealed by a circle growing from the tapped
    /// toggle's place along the bottom edge; otherwise one live sample.
    @ViewBuilder private var previewSample: some View {
        if let travel {
            sampleRow
                .environment(\.colorScheme, travel.from)
                .overlay {
                    GeometryReader { geometry in
                        let origin = CGPoint(x: travel.originFraction * geometry.size.width,
                                             y: geometry.size.height)
                        let radius = ModulaThemeTravelMetrics.radius(
                            progress: travel.progress, size: geometry.size, origin: origin)
                        sampleRow
                            .environment(\.colorScheme, travel.to)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .mask {
                                Circle()
                                    .frame(width: radius * 2, height: radius * 2)
                                    .position(origin)
                            }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview of the current accent")
        } else {
            sampleRow
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview of the current accent")
        }
    }

    private var sampleRow: some View {
        HStack(spacing: 10) {
            MolibooEmptyArt(mood: .happy, size: 18, animated: false)
                .frame(width: 44, height: 40)
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.75)).frame(width: 110, height: 8)
                RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.35)).frame(width: 160, height: 6)
            }
            Spacer(minLength: 0)
            Text("Follow")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14).frame(height: 32)
                .modulaPrimaryCTA()
                .accessibilityHidden(true)
        }
        .padding(10)
        .settingsThemeSurface(radius: ModulaRadius.medium)
    }

    /// Find 443. The store is written at once in every mode -- the travel
    /// is only how the preview shows a change that has already happened,
    /// never a delay before it. System has no scheme of its own to travel
    /// to, and guessing the phone's would be wrong the moment it differs,
    /// so it fades; so do Reduce Motion and the Calm personality.
    private func choose(_ theme: AppearanceStore.Theme, at index: Int, calm: Bool) {
        let appearance = app.appearance
        guard appearance.theme != theme else { return }
        let target: ColorScheme? = switch theme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
        switch ModulaThemeTravelMetrics.mode(reduceMotion: calm, personality: appearance.motion,
                                             from: colorScheme, to: target) {
        case .instant:
            travel = nil
            appearance.theme = theme
        case .fade:
            travel = nil
            withAnimation(.easeOut(duration: 0.2)) { appearance.theme = theme }
        case .travel:
            guard let target else { return }
            travel = ThemeTravel(from: colorScheme, to: target,
                                 originFraction: layoutDirection == .rightToLeft
                                    ? 1 - ModulaThemeTravelMetrics.originFraction(
                                        index: index, count: AppearanceStore.Theme.allCases.count)
                                    : ModulaThemeTravelMetrics.originFraction(
                                        index: index, count: AppearanceStore.Theme.allCases.count))
            withAnimation(.easeOut(duration: 0.25)) { appearance.theme = theme }
            // A turn later, so the two layers exist at progress 0 before
            // anything animates; in the same turn the new layer can be
            // inserted already finished.
            Task { @MainActor in
                await Task.yield()
                guard travel != nil else { return }
                withAnimation(.easeInOut(duration: ModulaThemeTravelMetrics.duration)) {
                    travel?.progress = 1
                } completion: {
                    travel = nil
                }
            }
        }
    }
}

/// Find 443, pure and unit-tested: when a theme change may travel, where
/// it starts, and how far the circle must reach to cover the preview.
/// The audit found theme, canvas and accent choices all real and all
/// applied through AppearanceStore, with no spatial transition anywhere
/// and no per-identity theme preference on the server -- so this is the
/// device preview only, and claims nothing about an identity.
enum ModulaThemeTravelMetrics {
    /// Long enough to read as travelling, short enough that nobody waits
    /// on it. One pass, no flash and no repeat.
    static let duration: Double = 0.45

    enum Mode: Equatable { case instant, fade, travel }

    static func mode(reduceMotion: Bool, personality: AppearanceStore.MotionPersonality,
                     from: ColorScheme, to: ColorScheme?) -> Mode {
        guard let to else { return .fade }
        if to == from { return .instant }
        if reduceMotion || personality == .calm { return .fade }
        return .travel
    }

    /// The centre of the tapped toggle, as a fraction of the row.
    static func originFraction(index: Int, count: Int) -> CGFloat {
        guard count > 0 else { return 0.5 }
        let clamped = min(max(index, 0), count - 1)
        return (CGFloat(clamped) + 0.5) / CGFloat(count)
    }

    /// Progress 0 is nothing revealed; 1 reaches the furthest corner, so
    /// the preview is wholly the new scheme before the layers collapse.
    static func radius(progress: CGFloat, size: CGSize, origin: CGPoint) -> CGFloat {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0),
                       CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
        let furthest = corners.map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? 0
        return min(max(progress, 0), 1) * furthest
    }
}

private struct SettingsChoiceChrome: ViewModifier {
    let selected: Bool
    @Environment(AppEnvironment.self) private var app
    func body(content: Content) -> some View {
        if selected {
            content.modulaPrimaryCTA()
        } else {
            content.foregroundStyle(app.appearance.liveAccent).modulaGlass(in: Capsule(), interactive: true)
        }
    }
}

// MARK: - Privacy dashboard

/// One glanceable view of the privacy and security switches that are real on this build.
///
/// Every row reads live state (App Lock store, local preferences) and links to the page that changes it.
/// No server privacy score is invented: the ring counts only the local protections listed here.
/// Psychology: goal-gradient + progress feedback ("3 of 5 on") nudges people to finish securing their account,
/// and grouping by "who can see me / what this device does / your data" follows chunking.
struct SettingsPrivacyDashboard: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @ModulaLivePalette private var palette
    @State private var shown = false
    /// Where a row asked to go, opened only once this sheet is gone:
    /// dismissing and pushing in the same turn cut the page in half.
    @State private var pendingRoute: SettingsRoute?

    private struct Check: Identifiable {
        let id: String; let title: String; let detail: String; let symbol: String; let on: Bool; let route: SettingsRoute
    }

    private var checks: [Check] {
        let lock = app.appLock.settings
        return [
            Check(id: "lock", title: "App Lock", detail: lock.enabled ? "On" : "Off", symbol: "lock.fill", on: lock.enabled, route: .privacy(.appLock)),
            Check(id: "bio", title: "Face ID / Touch ID", detail: lock.biometricsEnabled ? "On" : "Off", symbol: "faceid", on: lock.enabled && lock.biometricsEnabled, route: .privacy(.biometrics)),
            Check(id: "switcher", title: "Hide in App Switcher", detail: lock.hideInAppSwitcher ? "On" : "Off", symbol: "eye.slash.fill", on: lock.hideInAppSwitcher, route: .privacy(.appLock)),
            Check(id: "receipts", title: "Read receipts shown", detail: ModulaPreferences.chatShowReadReceipts ? "Shown" : "Hidden", symbol: "checkmark.message.fill", on: !ModulaPreferences.chatShowReadReceipts, route: .chats(.root)),
            Check(id: "suggest", title: "Suggested people", detail: ModulaPreferences.showsSuggestedPeople ? "On" : "Off", symbol: "person.2.wave.2.fill", on: !ModulaPreferences.showsSuggestedPeople, route: .personalisation(.root))
        ]
    }

    var body: some View {
        let accent = app.appearance.liveAccent
        let calm = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let onCount = checks.filter(\.on).count
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: ModulaSpacing.md) {
                        ZStack {
                            Circle().stroke(accent.opacity(0.18), lineWidth: 8)
                            Circle()
                                .trim(from: 0, to: shown || calm ? Double(onCount) / Double(max(checks.count, 1)) : 0)
                                .stroke(accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(onCount)/\(checks.count)").font(.headline.monospacedDigit())
                        }
                        .frame(width: 74, height: 74)
                        VStack(alignment: .leading, spacing: 5) {
                            SettingsStatusPill(
                                text: onCount == checks.count ? "All active" : "\(onCount) of \(checks.count) active",
                                symbol: "checkmark.shield.fill",
                                tint: accent
                            )
                            Text("Device protections").font(.title3.weight(.semibold))
                            Text("Switches on this iPhone that keep modula private. Your identity’s visibility and blocks live with your account.")
                                .font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsThemeSurface(radius: 26, tint: accent)
                    .accessibilityElement(children: .combine)

                    group("On this iPhone") {
                        ForEach(checks) { check in
                            row(check.title, check.detail, check.symbol, on: check.on) { open(check.route) }
                        }
                    }
                    group("Who can reach you") {
                        row("Privacy settings", "Identity visibility, mentions, messages", "hand.raised.fill", on: nil) { open(.privacy(.privacy)) }
                        row("Blocked accounts", "People who can't see or contact you", "nosign", on: nil) { open(.privacy(.blocked)) }
                        row("Muted accounts", "Hidden from your feeds", "speaker.slash.fill", on: nil) { open(.safety(.muted)) }
                    }
                    group("Your data") {
                        row("Signed-in devices", "Review and sign out sessions", "laptopcomputer.and.iphone", on: nil) { open(.account(.sessions)) }
                        row("Export your data", "Request a copy of your account data", "square.and.arrow.up.on.square.fill", on: nil) { open(.dataStorage(.export)) }
                        row("Privacy Policy", "What modula keeps", "doc.text.fill", on: nil) { open(.about(.privacy)) }
                    }
                }
                .padding(ModulaSpacing.md)
            }
            .background(palette.canvas.ignoresSafeArea())
            .navigationTitle("Privacy Dashboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .padding(.horizontal, ModulaSpacing.sm)
                        .modulaPrimaryCTA()
                }
            }
            .onAppear { withAnimation(calm ? nil : .spring(response: 0.8, dampingFraction: 0.9)) { shown = true } }
        }
        .onDisappear {
            if let pendingRoute {
                self.pendingRoute = nil
                app.navigation.open(.settings(pendingRoute))
            }
        }
        .accessibilityIdentifier("settings.privacy-dashboard")
    }

    private func open(_ route: SettingsRoute) {
        pendingRoute = route
        dismiss()
    }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        SettingsGroup(title: title) { content() }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, on: Bool?, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(app.appearance.liveAccent))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let on {
                    Image(systemName: on ? "checkmark.shield.fill" : "shield")
                        .foregroundStyle(on ? app.appearance.liveAccent : .secondary)
                        .accessibilityLabel(on ? "Protected" : "Not enabled")
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
