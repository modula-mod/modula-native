import SwiftUI
import UIKit

// MARK: - Appearance
//
// One page, every route (2026-12-12 overhaul). There used to be two
// divergent Appearances: the root experience and a legacy page every
// focused route landed on, each missing controls the other had (Media
// Grid and Centre Wide only in legacy; effects, haptics preview, chat
// wallpaper, calls, progress, writing and custom navigation only in
// root). A focused route now opens this page scrolled to its anchor.
//
// The preview and every miniature draw the real ModulaPalette of the
// canvas they name — no hardcoded near-black, no invented counts — and
// changes apply immediately, so nothing here says "before you apply".
// There is deliberately no blur slider: Glass Intensity, Effects and
// Reduce Transparency already exist, and the iOS 26 system scroll edge
// takes no intensity, so a slider would only half-work.

struct AppearanceSettingsView: View {
    let focus: AppearanceSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmsReset = false
    /// X find 463: the custom colour picker edits a draft, so opening it
    /// never changes the stored accent.
    @State private var showsAccentPicker = false
    /// The canvas last tapped. On System the iPhone may be showing the
    /// other scheme right now, and the preview still has to show the
    /// canvas the person just picked.
    @State private var previewPick: CanvasPick?
    /// Why a theme action was refused, in words.
    @State private var downloadedThemeRefusal: String?
    /// Find 352: named-look name entry and the refusal, in words.
    @State private var showsSaveLook = false
    @State private var lookName = ""
    @State private var renamingLook: String?
    @State private var renameText = ""
    @State private var lookRefusal: String?

    private enum CanvasPick: Equatable {
        case light(AppearanceStore.LightStyle)
        case dark(AppearanceStore.DarkStyle)
        var scheme: ColorScheme { if case .light = self { .light } else { .dark } }
        var title: String {
            switch self {
            case .light(let style): style.title
            case .dark(let style): style.title
            }
        }
    }

    var body: some View {
        @Bindable var store = app.appearance
        SettingsScrollCanvas {
                VStack(alignment: .leading, spacing: 6) {
                    Text("APPEARANCE")
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(store.liveAccent)
                    Text("Make it yours.")
                        .font(.title2.weight(.bold))
                    Text("One flow, applied as you go. The preview draws your real canvas, accent, type and tabs — not a picture of them.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                AppearanceLivePreview(scheme: previewScheme(store),
                                      lightStyle: previewLight(store),
                                      darkStyle: previewDark(store),
                                      previewingNote: previewingNote(store))
                    .accessibilityIdentifier("appearance.live-preview")

                namedLooksSection(store)
                themeSection(store)
                downloadedThemeSection(store)
                accentSection(store)
                brandingSection(store)
                navigationSection(store)
                postPresentationSection
                typeLayoutSection(store)
                glassMotionSection(store)
                progressWritingSection(store)
                chatsCallsSection
                moduleSection(store)

                Text("Saved on this iPhone. Appearance does not sync to your account yet, so another device keeps its own canvas.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("appearance.storage-note")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 12) {
                    Button("Restore defaults") { confirmsReset = true }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityIdentifier("appearance.restore")
                    Button {
                        app.navigation.open(.settings(.appearance(.preview)))
                    } label: {
                        HStack(spacing: 6) {
                            Text("Preview full screen")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modulaPrimaryCTA()
                    .accessibilityIdentifier("appearance.preview-full")
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 8)
                // Solid enough that scrolling rows never ghost through
                // the controls, and matched to the live canvas.
                .background(ModulaPalette.resolve(store, scheme: scheme).canvas.opacity(0.94))
        }
        .navigationTitle(focus == .root ? "Appearance" : display(focus.rawValue))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Reset Appearance?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset Appearance", role: .destructive) { store.reset(); previewPick = nil }
        } message: {
            Text("This restores every Appearance default — canvas, accent, type, glass, effects, media grid, custom navigation and the Edge Picker — without changing other settings.")
        }
        .alert("Save current look", isPresented: $showsSaveLook) {
            TextField("Name", text: $lookName)
            Button("Save") {
                lookRefusal = store.saveCurrentLook(named: lookName)
                if lookRefusal == nil { lookName = "" }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Saving under a name you already use replaces that look with the dials on screen now.")
        }
        .alert("Rename look", isPresented: Binding(
            get: { renamingLook != nil },
            set: { if !$0 { renamingLook = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let renamingLook {
                    lookRefusal = store.renameLook(named: renamingLook, to: renameText)
                }
                renamingLook = nil
            }
            Button("Cancel", role: .cancel) { renamingLook = nil }
        }
        .sheet(isPresented: $showsAccentPicker) {
            Group {
                ModulaSheet(sizing: .form) {
                    AccentColourPickerView(initialHex: store.storedAccentHex, scheme: effectiveScheme(store)) { hex in
                        if let match = AppearanceStore.Accent.allCases.first(where: { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }) {
                            store.selectNamedAccent(match)
                            return true
                        }
                        return store.selectCustomAccent(hex: hex)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("settings.appearance")
        .onAppear {
            if app.navigation.settingsFocusAnchor == nil {
                app.navigation.settingsFocusAnchor = Self.anchor(for: focus)
            }
        }
    }

    /// Where a focused route lands on the one page.
    static func anchor(for focus: AppearanceSettingsRoute) -> String? {
        switch focus {
        case .root, .tabBar, .postPresentation, .appIcon, .preview, .engagement: nil
        case .theme, .darkStyle: "appearance.theme"
        case .accent: "appearance.accent"
        case .typography: "appearance.typography"
        case .fontFamily: "appearance.fontFamily"
        case .textSize: "appearance.textSize"
        case .density: "appearance.density"
        case .motion: "appearance.motion"
        case .haptics: "appearance.haptics"
        case .contrastTransparency: "appearance.contrastTransparency"
        case .iconStyle: "appearance.iconStyle"
        case .interfaceShape: "appearance.interfaceShape"
        case .moduleBranding: "appearance.moduleBranding"
        }
    }

    private func effectiveScheme(_ store: AppearanceStore) -> ColorScheme {
        switch store.theme {
        case .light: .light
        case .dark: .dark
        case .system: scheme
        }
    }

    private func previewScheme(_ store: AppearanceStore) -> ColorScheme {
        previewPick?.scheme ?? effectiveScheme(store)
    }

    private func previewLight(_ store: AppearanceStore) -> AppearanceStore.LightStyle {
        if case .light(let style) = previewPick { style } else { store.lightStyle }
    }

    private func previewDark(_ store: AppearanceStore) -> AppearanceStore.DarkStyle {
        if case .dark(let style) = previewPick { style } else { store.darkStyle }
    }

    /// Said in words when the preview is not what the phone is showing.
    private func previewingNote(_ store: AppearanceStore) -> String? {
        guard let previewPick, previewPick.scheme != effectiveScheme(store) else { return nil }
        return "Previewing \(previewPick.title) — System is \(effectiveScheme(store) == .dark ? "dark" : "light") right now"
    }

    private func animate(_ change: @escaping () -> Void) {
        if reduceMotion { change() } else { withAnimation(.snappy) { change() } }
    }

    // MARK: Mode and canvases

    /// Find 352, local half: named looks under the real live preview and
    /// above the dials they bundle. Plain visible taps throughout (find
    /// 260, this section only), per-look Voice Control names because every
    /// row otherwise reads "Apply", semantic fonts and no fixed row height
    /// so names wrap at large text (find 203, this section only). No sync,
    /// no share-by-code, and no Home embedded in Settings.
    private func namedLooksSection(_ store: AppearanceStore) -> some View {
        SettingsGroup(
            title: "Named looks",
            subtitle: "A look bundles Light, Dark or System, both canvases, accent, type, text size, density, motion, haptics, contrast, icons, shape, module branding, wordmark, progress and writing surface. It does not include navigation or tabs, the Edge Picker, the accessory bar, glass or effects intensity, media grid, readable width, or a downloaded theme. Looks stay on this iPhone and survive Restore defaults; they do not sync to your account."
        ) {
            VStack(spacing: 0) {
                if store.namedLooks.isEmpty {
                    Text("No looks saved yet. Set the dials below the way you like them, then save them under a name.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                }
                ForEach(store.namedLooks) { look in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(look.name).font(.subheadline.weight(.semibold))
                            if store.matchesCurrent(look) {
                                Text("Current").font(.caption.weight(.semibold)).foregroundStyle(store.liveAccent)
                            }
                        }
                        Text(lookSummary(look))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 16) {
                            Button("Apply") {
                                animate {
                                    lookRefusal = store.applyLook(named: look.name)
                                    if lookRefusal == nil { previewPick = nil }
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityInputLabels(["Apply \(look.name)", "Apply"])
                            Menu {
                                Button("Duplicate") { lookRefusal = store.duplicateLook(named: look.name) }
                                Button("Rename") { renameText = look.name; renamingLook = look.name }
                                Button("Delete", role: .destructive) { store.deleteLook(named: look.name) }
                            } label: {
                                Text("More").font(.subheadline).frame(minHeight: 44)
                            }
                            .accessibilityInputLabels(["More for \(look.name)", "More"])
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("appearance.look.\(look.id)")
                    SettingsDivider()
                }
                Button {
                    lookRefusal = nil
                    showsSaveLook = true
                } label: {
                    Label("Save current look", systemImage: "bookmark")
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
                .accessibilityInputLabels(["Save current look", "Save look"])
                .accessibilityIdentifier("appearance.look.save")
                if let lookRefusal {
                    Text(lookRefusal)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("appearance.look.refusal")
                }
            }
        }
        .accessibilityIdentifier("appearance.looks")
    }

    /// The bundled dials a person can tell two looks apart by, in words.
    private func lookSummary(_ look: AppearanceStore.NamedLook) -> String {
        let canvas: String
        switch look.theme {
        case .light: canvas = "Light, \(look.lightStyle.title)"
        case .dark: canvas = "Dark, \(look.darkStyle.title)"
        case .system: canvas = "System, \(look.lightStyle.title) and \(look.darkStyle.title)"
        }
        let accent = look.customAccentHex == nil ? look.accent.title : "Custom accent"
        return "\(canvas) · \(accent) · \(display(look.density)) density · \(display(look.motion)) motion"
    }

    private func themeSection(_ store: AppearanceStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Canvas").font(.headline).accessibilityAddTraits(.isHeader).settingsAnchor("appearance.theme")
                Spacer()
                Text("Theme").font(.subheadline).foregroundStyle(.secondary)
            }
            // Flexible grid columns, never a plain HStack (B6): the
            // System card's dual-miniature preview is intrinsically about
            // twice as wide as the Light/Dark cards, so an HStack reports
            // the sum of intrinsic widths (424pt) as the row's own width
            // -- wider than the 402pt screen -- and that width propagated
            // up and set the whole page's content width, clipping the
            // leading edge of every heading and paragraph. Grid columns
            // resolve against the proposed width, so this row can never
            // widen the page.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                AppearanceThemeCard(title: "Light", kind: .light, selected: store.theme == .light,
                                    light: store.lightStyle, dark: store.darkStyle, accent: store.liveAccent,
                                    downloaded: store.appliedDownloadedTheme) {
                    select(store, theme: .light)
                }
                AppearanceThemeCard(title: "Dark", kind: .dark, selected: store.theme == .dark,
                                    light: store.lightStyle, dark: store.darkStyle, accent: store.liveAccent,
                                    downloaded: store.appliedDownloadedTheme) {
                    select(store, theme: .dark)
                }
                AppearanceThemeCard(title: "System", kind: .system, selected: store.theme == .system,
                                    light: store.lightStyle, dark: store.darkStyle, accent: store.liveAccent,
                                    downloaded: store.appliedDownloadedTheme) {
                    select(store, theme: .system)
                }
            }
            Text(store.theme == .system ? "System follows your iPhone, switching to dark at night if you've set that up in iOS." : "modula stays \(store.theme == .dark ? "dark" : "light") whatever your iPhone is set to.")
                .font(.footnote).foregroundStyle(.secondary)

            Text("Light canvas").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(AppearanceStore.LightStyle.allCases) { style in
                    AppearanceCanvasCard(
                        title: style.title, character: style.character,
                        palette: ModulaPalette.resolve(scheme: .light, light: style, dark: store.darkStyle, accent: store.storedAccent),
                        // No built-in canvas is selected while a downloaded
                        // theme is applied, and the miniature carries the
                        // stored accent a tap would actually restore.
                        selected: store.appliedDownloadedTheme == nil && store.lightStyle == style,
                        identifier: "appearance.canvas.light.\(style.rawValue)") {
                        animate {
                            // A built-in canvas tap is the explicit choice
                            // to leave a downloaded theme.
                            themeAction { try store.applyDownloadedTheme(id: nil) }
                            store.lightStyle = style
                            // Tapping a canvas is the explicit choice: apply it now,
                            // including from System. Nothing changes without this tap.
                            store.theme = .light
                            previewPick = .light(style)
                            HapticEngine.shared.play(.selection)
                        }
                    }
                }
            }
            Text("Dark canvas").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(AppearanceStore.DarkStyle.allCases) { style in
                    AppearanceCanvasCard(
                        title: style.title, character: style.character,
                        palette: ModulaPalette.resolve(scheme: .dark, light: store.lightStyle, dark: style, accent: store.storedAccent),
                        selected: store.appliedDownloadedTheme == nil && store.darkStyle == style,
                        identifier: "appearance.canvas.dark.\(style.rawValue)") {
                        animate {
                            themeAction { try store.applyDownloadedTheme(id: nil) }
                            store.darkStyle = style
                            // Tapping a canvas is the explicit choice: apply it now,
                            // including from System. Nothing changes without this tap.
                            store.theme = .dark
                            previewPick = .dark(style)
                            HapticEngine.shared.play(.selection)
                        }
                    }
                }
            }
            Text("Standard is charcoal, Dim softer, OLED true black — they are three different canvases now. Tapping a canvas applies it straight away and switches Light or Dark to match, including from System. Tap System above any time to follow your iPhone again.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Installed downloadable themes. Absent entirely when none are
    /// installed — no empty shelf and no catalogue claim here; installing
    /// is the Product Hub's job once theme distribution exists.
    @ViewBuilder
    private func downloadedThemeSection(_ store: AppearanceStore) -> some View {
        if !store.downloadedThemeEntries.isEmpty || store.downloadedThemeError != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text("Downloaded themes").font(.headline)
                ForEach(store.downloadedThemeEntries) { entry in
                    let applied = store.appliedDownloadedTheme?.id == entry.id
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.theme.displayName).font(.subheadline.weight(.semibold))
                                Text(entry.isRevoked ? "Revoked — this release can no longer run."
                                     : "\(entry.theme.displaySummary) Version \(entry.theme.version)\(applied ? ", applied" : "").")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if applied {
                                Button("Use built-in") { themeAction { try store.applyDownloadedTheme(id: nil) } }
                                    .font(.subheadline.weight(.semibold))
                            } else if !entry.isRevoked {
                                Button("Apply") { themeAction { try store.applyDownloadedTheme(id: entry.id) } }
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        if let pending = entry.pending {
                            // Installed is not imposed: the update waits here
                            // until the person chooses it.
                            HStack(spacing: 16) {
                                Text("Version \(pending.version) is installed and waiting. Nothing changes until you choose it.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Spacer()
                                Button("Use \(pending.version)") {
                                    themeAction { try store.usePendingDownloadedThemeUpdate(id: entry.id) }
                                }
                                .font(.footnote.weight(.semibold))
                            }
                        }
                        HStack(spacing: 16) {
                            if entry.hasPrevious {
                                Button("Previous version") { themeAction { try store.rollbackDownloadedTheme(id: entry.id) } }
                                    .font(.footnote)
                            }
                            Button("Remove", role: .destructive) { themeAction { try store.removeDownloadedTheme(id: entry.id) } }
                                .font(.footnote).frame(minHeight: 44)
                        }
                    }
                    .accessibilityIdentifier("appearance.downloaded-theme.\(entry.id)")
                }
                if let error = store.downloadedThemeError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                    Button("Remove downloaded theme data", role: .destructive) {
                        themeAction { try store.discardDownloadedThemeData() }
                    }
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("appearance.downloaded-theme.discard")
                }
                if let downloadedThemeRefusal {
                    Text(downloadedThemeRefusal).font(.footnote).foregroundStyle(.red)
                }
                Text("A downloaded theme changes colours only, and its accent is in use while it is applied. Tapping a built-in canvas above leaves it. Warnings, destructive actions, text size and your accessibility settings stay modula's.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func themeAction(_ action: () throws -> Void) {
        do { try action(); downloadedThemeRefusal = nil }
        catch { downloadedThemeRefusal = (error as? LocalizedError)?.errorDescription ?? "That did not work." }
    }

    private func select(_ store: AppearanceStore, theme: AppearanceStore.Theme) {
        animate {
            store.theme = theme
            previewPick = nil
            HapticEngine.shared.play(.selection)
        }
    }

    private func accentSection(_ store: AppearanceStore) -> some View {
        // While a theme is applied its accent is the live one, so no stored
        // swatch reads selected and the picker does not pretend to work.
        let themeApplied = store.appliedDownloadedTheme != nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Accent colour").font(.headline).accessibilityAddTraits(.isHeader).settingsAnchor("appearance.accent")
                Spacer()
                Text(store.appliedDownloadedTheme.map { "\($0.displayName) accent in use" }
                     ?? "\(store.accentTitle) selected")
                    .font(.subheadline)
                    .foregroundStyle(store.liveAccent)
            }
            AccentLivePreview(accent: store.liveAccent)
            // Adaptive grid, not an HStack (B6): seven 44pt minimum
            // touch targets plus spacing need 380pt -- more than this
            // card's inner width -- so the row's intrinsic width widened
            // the page the same way the theme-card row did. The grid
            // resolves against the proposed width and wraps instead;
            // the same pattern as the colour picker's own swatch grid.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(AppearanceStore.Accent.allCases) { accent in
                    let selected = !themeApplied && store.customAccentHex == nil && store.accent == accent
                    Button {
                        store.selectNamedAccent(accent)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Circle()
                            .fill(accent.color)
                            .frame(width: 34, height: 34)
                            .overlay {
                                Circle().strokeBorder(selected ? Color.primary : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 1).padding(selected ? -5 : 0)
                            }
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(AppearanceChoice<Int>.onColor(accent.color))
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Circle())
                    .contentShape(.hoverEffect, Circle())
                    .hoverEffect(.highlight)
                    .accessibilityLabel(accent.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("appearance.accent.\(accent.rawValue)")
                }
                Button { showsAccentPicker = true } label: {
                    Circle()
                        .fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .teal, .blue, .purple, .red], center: .center))
                        .frame(width: 34, height: 34).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                        .overlay {
                            if !themeApplied && store.customAccentHex != nil {
                                Circle().strokeBorder(Color.primary, lineWidth: 2.5).padding(-5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
                .contentShape(.hoverEffect, Circle())
                .hoverEffect(.highlight)
                .accessibilityLabel("Custom accent colour")
                .accessibilityHint("Opens a grid, spectrum and sliders picker. Nothing changes until you save.")
                .accessibilityIdentifier("appearance.accent.custom")
            }
            .disabled(themeApplied)
            .opacity(themeApplied ? 0.45 : 1)
            Text(themeApplied
                 ? "The applied theme's accent is in use, so this picker is paused. Your own accent (\(store.accentTitle)) is kept exactly as it was and returns when you leave the theme."
                 : "Your accent colours toggles, highlights and selection — inside modules too. Primary buttons stay black or white. Use the custom picker for any colour that stays visible on every canvas.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16)
        .modulaMaterial(.content, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func brandingSection(_ store: AppearanceStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Header branding").font(.headline)
                Spacer()
                Text("Shown on Home").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                ForEach(AppearanceStore.BrandWordmark.allCases) { mark in
                    AppearanceLogoChoice(mark: mark, selected: store.brandWordmark == mark) {
                        store.brandWordmark = mark
                        HapticEngine.shared.play(.selection)
                    }
                }
            }
            Text("The wordmark at the top of Home. It only changes how modula looks to you.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Settings › Appearance › Custom navigation (tab bar destinations).
    private func navigationSection(_ store: AppearanceStore) -> some View {
      VStack(alignment: .leading, spacing: 12) {
        Button {
            app.navigation.open(.settings(.appearance(.tabBar)))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "dock.rectangle")
                    .font(.body.weight(.semibold))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom navigation").font(.headline)
                    Text(store.tabBar.map(\.title).joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityHint("Choose the tabs in your bottom bar")
        .accessibilityIdentifier("appearance.custom-navigation")

        Button {
            app.navigation.open(.settings(.appearance(.engagement)))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "hand.thumbsup")
                    .font(.body.weight(.semibold))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Engagement & Swipes").font(.headline)
                    Text(EngagementPreferences.shared.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityHint("Choose the actions under posts and what swiping a post does")
        .accessibilityIdentifier("appearance.engagement")
      }
    }

    /// Settings › Appearance › Post & Media (feed card density, media framing, composer quick-actions).
    private var postPresentationSection: some View {
        let prefs = PostPresentationPreferences.shared
        return Button {
            app.navigation.open(.settings(.appearance(.postPresentation)))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.stack")
                    .font(.body.weight(.semibold))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Post & Media").font(.headline)
                    Text(prefs.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityHint("Customise feed card density, media framing and composer tools")
        .accessibilityIdentifier("appearance.post-presentation")
    }


    // MARK: Type, layout, glass, motion

    private func typeLayoutSection(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: "Typography", subtitle: "Every sample responds to Dynamic Type. Humanist draws as System and Geometric as Rounded on iOS — the choices are kept, and named for what they draw.", anchor: "appearance.typography") {
                VStack(spacing: 0) {
                    AppearanceMenuRow(title: "Font Family", symbol: "textformat", selection: $store.fontFamily, options: AppearanceStore.FontFamily.allCases, label: Self.fontLabel).settingsAnchor("appearance.fontFamily")
                    SettingsDivider()
                    AppearanceMenuRow(title: "Text Size", symbol: "textformat.size", selection: $store.textSize, options: AppearanceStore.TextSize.allCases, label: display).settingsAnchor("appearance.textSize")
                    Divider().padding(.vertical, 12)
                    TypographyPreviewCard(family: store.fontFamily)
                }
            }
            SettingsGroup(title: "Layout") {
                VStack(spacing: 0) {
                    AppearanceMenuRow(title: "Density", symbol: "arrow.up.left.and.arrow.down.right", selection: $store.density, options: AppearanceStore.Density.allCases, label: display).settingsAnchor("appearance.density")
                    SettingsDivider()
                    MediaGridSizeSettingsRow()
                    SettingsDivider()
                    ReadableWidthSettingsRow()
                    SettingsDivider()
                    AppearanceMenuRow(title: "Icon Style", symbol: "circle.grid.cross", selection: $store.iconStyle, options: AppearanceStore.IconStyle.allCases, label: display).settingsAnchor("appearance.iconStyle")
                    SettingsDivider()
                    AppearanceMenuRow(title: "Interface Shape", symbol: ModulaSystemSymbol.validated("rectangle.roundedtop", fallback: "rectangle"), selection: $store.interfaceShape, options: AppearanceStore.InterfaceShape.allCases, label: display).settingsAnchor("appearance.interfaceShape")
                }
            }
        }
        .accessibilityIdentifier("appearance.advanced")
    }

    /// iOS has four font designs, not six families. The persisted cases
    /// stay — nobody's choice is silently rewritten — and the picker
    /// says what each one actually draws.
    static func fontLabel(_ family: AppearanceStore.FontFamily) -> String {
        switch family {
        case .system: "System"
        case .rounded: "Rounded"
        case .humanist: "Humanist (System)"
        case .geometric: "Geometric (Rounded)"
        case .editorial: "Editorial"
        case .mono: "Mono"
        }
    }

    private func glassMotionSection(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: "Glass, motion and feel", subtitle: "Blur settles into your canvas. Reduce Transparency makes glass and blur solid; higher contrast thins the frost, firms glass borders and sheets, and strengthens the text and separator tokens modules use. Most in-app text keeps Apple’s system colours.") {
                VStack(spacing: 0) {
                    AppearanceMenuRow(title: "Contrast & Transparency", symbol: "circle.righthalf.filled", selection: $store.contrastTransparency, options: AppearanceStore.ContrastTransparency.allCases, label: display).settingsAnchor("appearance.contrastTransparency")
                    SettingsDivider()
                    GlassIntensityRow()
                    SettingsDivider()
                    AppearanceMenuRow(title: "Motion", symbol: "waveform.path", selection: $store.motion, options: AppearanceStore.MotionPersonality.allCases, label: display).settingsAnchor("appearance.motion")
                    SettingsDivider()
                    AppearanceMenuRow(title: "Haptics", symbol: "hand.tap", selection: $store.haptics, options: AppearanceStore.HapticIntensity.allCases, label: display).settingsAnchor("appearance.haptics")
                }
            }
            effectsSection
            SettingsHapticsPreview()
        }
    }

    private var chatsCallsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chats and calls").font(.headline)
            ChatWallpaperSettingsRow()
            CallIDSettingsRow()
            CallsPreferencesRow()
            ModulaNumberSettingsRow()
            ConnectPhoneNumbersRow()
        }
    }

    private func moduleSection(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        return SettingsGroup(title: "Modules and icon", subtitle: "Your canvas, accent and branding choice are passed to modules; a module that honours the host environment follows them.") {
            VStack(spacing: 0) {
                AppearanceMenuRow(title: "Module Branding", symbol: "paintbrush", selection: $store.moduleBranding, options: AppearanceStore.ModuleBranding.allCases, label: display).settingsAnchor("appearance.moduleBranding")
                SettingsDivider()
                ModulaListRow(title: "App Icon", subtitle: "Current: \(store.appIcon.title)", symbol: "app.badge", action: {
                    app.navigation.open(.settings(.appearance(.appIcon)))
                }, style: .settingsTile)
                SettingsDivider()
                ModulaListRow(title: "Full Appearance Preview", subtitle: nil, symbol: "rectangle.inset.filled", action: {
                    app.navigation.open(.settings(.appearance(.preview)))
                }, style: .settingsTile)
                SettingsDivider()
                Button(role: .destructive) { confirmsReset = true } label: {
                    Label("Reset Appearance", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
            }
        }
    }

    /// Finds 317 + 333: two dials that are honoured by named real surfaces
    /// only — no toggle here changes nothing, and the examples are labelled
    /// as examples rather than dressed up as live data.
    private func progressWritingSection(_ store: AppearanceStore) -> some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 12) {
            Text("Progress style").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(AppearanceStore.ProgressStyle.allCases) { style in
                    AppearanceChoice(title: style.title, symbol: nil, value: style, selection: $store.progressStyle)
                        .accessibilityIdentifier("appearance.progress.\(style.rawValue)")
                }
            }
            HStack(spacing: 10) {
                Text("Example").font(.caption).foregroundStyle(.secondary)
                AppearanceProgressView(value: 0.6, style: store.progressStyle, tint: store.liveAccent)
                    .accessibilityHidden(true)
                Text("60%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("Used only where modula knows a real percentage — model downloads, module progress and game loading. The percentage always stays readable.")
                .font(.footnote).foregroundStyle(.secondary)
            Divider()
            Text("Writing surface").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                ForEach(AppearanceStore.WritingSurface.allCases) { surface in
                    AppearanceChoice(title: surface.title, symbol: nil, value: surface, selection: $store.writingSurface)
                        .accessibilityIdentifier("appearance.writing.\(surface.rawValue)")
                }
            }
            Text("Writing in modula, in your own hand.")
                .font(.system(.body, design: store.writingSurface.fontDesign(appDesign: store.fontDesign)))
                .lineSpacing(store.writingSurface.lineSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(store.writingSurface.background(scheme: scheme) ?? Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityIdentifier("appearance.writing.example")
            Text("Changes the long-post and article editor only. iOS does not let modula restyle the system keyboard; the optional modula keyboard in Typing settings is our own keyboard inside the app, not a skin on Apple’s.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(16)
        .modulaMaterial(.content, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("appearance.progress-writing")
    }

    /// App-wide Effects intensity (Off / Subtle / Full): the same single control the wallpaper picker uses.
    private var effectsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Effects", systemImage: "sparkles")
                .font(.headline)
            ModulaEffectsIntensityPicker()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .accessibilityIdentifier("appearance.effects")
    }

    private func display<T: RawRepresentable>(_ value: T) -> String where T.RawValue == String { display(value.rawValue) }
    private func display(_ value: String) -> String {
        value.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).replacingOccurrences(of: "-", with: " ").capitalized
    }
}


/// The live phone: the actual palette of the selected mode and canvas,
/// the real progressive blur settling into that canvas, your handle when
/// signed in, surface and elevated cards, all three text levels, a
/// separator, your accent and your own tab bar. No invented counts, and
/// no colour in here that the app itself would not draw.
struct AppearanceLivePreview: View {
    var scheme: ColorScheme
    var lightStyle: AppearanceStore.LightStyle? = nil
    var darkStyle: AppearanceStore.DarkStyle? = nil
    var previewingNote: String? = nil
    /// X find 463: an unsaved draft accent, drawn on this real identity
    /// preview without touching the store. Nil is the live accent.
    var accentOverride: Color? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast

    private var store: AppearanceStore { app.appearance }
    private var palette: ModulaPalette {
        let increased = systemContrast == .increased || store.contrastTransparency == .higherContrast
        // The preview is the real colours: an applied downloaded theme
        // is what the phone is showing, in the previewed scheme.
        if let downloaded = store.appliedDownloadedTheme {
            return ModulaPalette.resolve(downloaded: downloaded, scheme: scheme, increasedContrast: increased)
        }
        return ModulaPalette.resolve(scheme: scheme, light: lightStyle ?? store.lightStyle,
                              dark: darkStyle ?? store.darkStyle, accent: accentOverride ?? store.liveAccent,
                              increasedContrast: increased)
    }
    private var canvasTitle: String {
        store.appliedDownloadedTheme?.displayName
            ?? (scheme == .dark ? (darkStyle ?? store.darkStyle).title : (lightStyle ?? store.lightStyle).title)
    }
    private var radius: CGFloat {
        switch store.interfaceShape { case .soft: 22; case .balanced: 17; case .precise: 10 }
    }

    var body: some View {
        let label = "\(scheme == .dark ? "Dark" : "Light") · \(canvasTitle)"
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Live preview").font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(accentOverride ?? store.liveAccent).frame(width: 7, height: 7)
                    Text(previewingNote ?? (store.appliedDownloadedTheme == nil ? "\(label) · \(store.accentTitle)" : label))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentOverride ?? store.liveAccent)
                        .multilineTextAlignment(.trailing)
                }
            }
            .accessibilityHidden(true)
            phone
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(reduceTransparency ? AnyShapeStyle(Color.primary.opacity(0.06)) : AnyShapeStyle(.background))
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(palette.separator, lineWidth: 1))
        .shadow(color: palette.accent.opacity(reduceTransparency ? 0 : 0.16), radius: 18, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live preview. \(previewingNote ?? label), \(store.appliedDownloadedTheme.map { "\($0.displayName)" } ?? store.accentTitle) accent, \(store.brandWordmark.title) header.\(installedModuleName.map { " Module: \($0)." } ?? "")")
    }

    /// A real installed module, only when the catalogue is already loaded.
    /// The preview never loads the catalogue just to decorate itself, and
    /// never invents a module name.
    private var installedModuleName: String? {
        app.catalogue.products.first { app.catalogue.installations[$0.id]?.isPresent == true }?.name
    }

    private var identityLine: String {
        app.auth.account.map { "@\($0.primaryHandle) · preview" } ?? "Your identity · preview"
    }

    private var phone: some View {
        let p = palette
        let spacing = 10 * store.density.spacingScale
        return VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: 8) {
                Circle().fill(p.accent).frame(width: 26, height: 26)
                    .overlay(Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(p.onAccent))
                Text("Stories").font(.caption.weight(.semibold)).foregroundStyle(p.primary)
                Text("Following").font(.caption).foregroundStyle(p.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(identityLine)
                    .font(.caption2)
                    .foregroundStyle(p.tertiary)
                Text("A space that feels like yours.")
                    .font(.system(.subheadline, design: store.fontDesign).weight(.semibold))
                    .foregroundStyle(p.primary)
                    .lineLimit(2)
                Text("Secondary text, on your surface.")
                    .font(.caption)
                    .foregroundStyle(p.secondary)
                Rectangle().fill(p.separator).frame(height: 1).padding(.vertical, 2)
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill").foregroundStyle(p.primary)
                    Image(systemName: "bubble.left")
                    Image(systemName: "arrow.2.squarepath")
                    Spacer()
                    Text("Search")
                        .font(.caption2)
                        .foregroundStyle(p.tertiary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(p.elevated, in: Capsule())
                }
                .font(.caption2)
                .foregroundStyle(p.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(p.separator, lineWidth: 1))
            if let installedModuleName {
                Label(installedModuleName, systemImage: "shippingbox.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.accent)
                    .lineLimit(1)
            }
            // Your own tabs, in your order — not a stock five.
            HStack {
                ForEach(Array(store.tabBar.enumerated()), id: \.element.id) { index, tab in
                    if index > 0 { Spacer() }
                    VStack(spacing: 2) {
                        Image(systemName: index == 0 ? tab.selectedIcon : tab.icon)
                        Text(tab.title).font(.system(size: 8)).lineLimit(1)
                    }
                    .foregroundStyle(index == 0 ? p.primary : p.secondary)
                }
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(reduceTransparency || store.contrastTransparency == .reduceTransparency
                        ? AnyShapeStyle(p.surface) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
            .overlay(Capsule().strokeBorder(p.separator, lineWidth: 1))
            .accessibilityHidden(true)
        }
        .padding(12)
        // Room for the pinned header, with the first row close enough
        // that the blur ramp is actually visible over it.
        .padding(.top, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.canvas)
        .overlay(alignment: .top) {
            // The real component, settling into this canvas, over the
            // content and under the header — the order the app draws.
            // Canonical contract: held solid through the preview's pinned
            // header (30 pt), then the one fade below it.
            ModulaEdgeBlur(edge: .top, base: .custom(p.canvas), extendsIntoSafeArea: false, chrome: 30)
                .frame(height: 30 + ModulaEdgeBlur.restingFade)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            HStack {
                switch store.brandWordmark {
                case .modula: ModulaWordmark(height: 16)
                case .moliboos: MoliboosWordmark(height: 18)
                }
                Spacer()
                Image(systemName: "plus").font(.caption.weight(.bold))
                Image(systemName: "ellipsis").font(.caption.weight(.bold)).padding(.leading, 8)
            }
            .foregroundStyle(p.primary)
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(p.separator, lineWidth: 1))
        .environment(\.colorScheme, scheme)
        .tint(p.accent)
    }
}

/// One canvas, drawn in its own tokens: canvas, surface card, elevated
/// chip, primary and secondary ink, accent. Name and character in words,
/// because colour alone is not a label.
private struct AppearanceCanvasCard: View {
    let title: String
    let character: String
    let palette: ModulaPalette
    let selected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                AppearanceMiniature(palette: palette)
                    .frame(height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.primary)
                        Text(character).font(.caption).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    // Reserved whether selected or not, so choosing a
                    // canvas never reflows its name or the grid.
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 24, height: 24)
                        .background(palette.accent, in: Circle())
                        .opacity(selected ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            // The whole card is that canvas — Paper is warm, OLED is
            // true black, Forest and Plum keep their colour in either
            // scheme — rather than a grey card containing a swatch.
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(selected ? palette.accent : palette.separator, lineWidth: selected ? 2.5 : 1))
            .shadow(color: selected ? palette.accent.opacity(0.22) : .clear, radius: 10, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) canvas, \(character)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct AppearanceMiniature: View {
    let palette: ModulaPalette

    /// The width the sketch is drawn at: a full theme card's preview on
    /// the 402pt canvas. At or above it the miniature renders exactly as
    /// drawn; below it every bar, row and capsule scales in proportion,
    /// so the System card's two half-width miniatures (about 50pt, about
    /// 45pt on a 375pt screen) render whole inside their half instead of
    /// their fixed frames overflowing across the centre seam (B6).
    private static let referenceWidth: CGFloat = 100

    var body: some View {
        GeometryReader { proxy in
            let scale = min(1, max(0, proxy.size.width / Self.referenceWidth))
            sketch(scale: scale)
        }
        .accessibilityHidden(true)
    }

    private func sketch(scale s: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6 * s) {
            HStack(spacing: 4 * s) {
                RoundedRectangle(cornerRadius: 3 * s, style: .continuous).fill(palette.primary).frame(width: 30 * s, height: 6 * s)
                Spacer()
                Circle().fill(palette.accent).frame(width: 9 * s, height: 9 * s)
                    .shadow(color: palette.accent.opacity(0.65), radius: 5 * s)
            }
            VStack(alignment: .leading, spacing: 4 * s) {
                RoundedRectangle(cornerRadius: 3 * s, style: .continuous).fill(palette.secondary).frame(width: 52 * s, height: 5 * s)
                RoundedRectangle(cornerRadius: 3 * s, style: .continuous).fill(palette.tertiary).frame(width: 36 * s, height: 5 * s)
            }
            .padding(6 * s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 6 * s, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6 * s, style: .continuous).strokeBorder(palette.separator, lineWidth: 1))
            HStack(spacing: 5 * s) {
                Capsule().fill(palette.accent).frame(width: 18 * s, height: 7 * s)
                Capsule().fill(palette.elevated).frame(width: 34 * s, height: 7 * s)
                Spacer(minLength: 0)
                Circle().fill(palette.secondary).frame(width: 6 * s, height: 6 * s)
            }
        }
        .padding(8 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.canvas)
    }
}

private struct AppearanceThemeCard: View {
    enum Kind { case light, dark, system }
    let title: String
    let kind: Kind
    let selected: Bool
    let light: AppearanceStore.LightStyle
    let dark: AppearanceStore.DarkStyle
    let accent: Color
    /// Light/Dark/System still choose the scheme while a theme is applied,
    /// so the mode selection stays real — but the miniatures must then be
    /// the theme's own palettes, not built-ins wearing its accent.
    var downloaded: DownloadedTheme? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                preview
                    .frame(height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? accent.opacity(0.14) : accent.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(selected ? accent : Color.primary.opacity(0.10), lineWidth: selected ? 2.5 : 1))
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) appearance")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.theme.\(title.lowercased())")
    }

    /// The canvases actually chosen, not a stock light and dark.
    @ViewBuilder private var preview: some View {
        let lightPalette = downloaded.map { ModulaPalette.resolve(downloaded: $0, scheme: .light) }
            ?? ModulaPalette.resolve(scheme: .light, light: light, dark: dark, accent: accent)
        let darkPalette = downloaded.map { ModulaPalette.resolve(downloaded: $0, scheme: .dark) }
            ?? ModulaPalette.resolve(scheme: .dark, light: light, dark: dark, accent: accent)
        switch kind {
        case .light: AppearanceMiniature(palette: lightPalette)
        case .dark: AppearanceMiniature(palette: darkPalette)
        case .system:
            HStack(spacing: 0) {
                AppearanceMiniature(palette: lightPalette)
                AppearanceMiniature(palette: darkPalette)
            }
        }
    }
}

private struct AppearanceChoice<Value: Hashable>: View {
    let title: String
    let symbol: String?
    let value: Value
    @Binding var selection: Value
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            selection = value
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol) }
                Text(title).lineLimit(1).minimumScaleFactor(0.78)
                Image(systemName: "checkmark").opacity(selection == value ? 1 : 0).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            // Text/checkmark colour picked by the accent's luminance (white on yellow was unreadable).
            .foregroundStyle(selection == value ? Color.modulaOnPrimary : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(selection == value ? Color.modulaPrimaryFill : Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }

    static func onColor(_ color: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum > 0.6 ? .black : .white
    }
}

private struct AppearanceMenuRow<Value: Hashable, Options: RandomAccessCollection>: View where Options.Element == Value {
    let title: String
    let symbol: String
    @Binding var selection: Value
    let options: Options
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: ModulaLayout.iconRowSpacing) {
            SettingsIconTile(symbol: symbol)
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Picker(title, selection: $selection) {
                ForEach(Array(options), id: \.self) { option in Text(label(option)).tag(option) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
        .frame(minHeight: ModulaLayout.iconRowHeight)
    }
}

private struct GlassIntensityRow: View {
    @AppStorage(ModulaGlassIntensity.storageKey) private var raw = ModulaGlassIntensity.standard.rawValue

    var body: some View {
        // Same icon tile, spacing and height as the Appearance rows around it (was a bare 31 pt
        // glyph in a 48 pt row, so its title started 1 pt off and the row sat shorter).
        HStack(spacing: ModulaLayout.iconRowSpacing) {
            SettingsIconTile(symbol: "cube.transparent")
            Text("Glass Intensity")
            Spacer(minLength: 8)
            Picker("Glass Intensity", selection: $raw) {
                ForEach(ModulaGlassIntensity.allCases) { level in
                    Text(level.title).tag(level.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .frame(minHeight: ModulaLayout.iconRowHeight)
        .accessibilityIdentifier("appearance.glass-intensity")
    }
}


/// Appearance → header branding. The real wordmark assets, never a retyped logo.
private struct AppearanceLogoChoice: View {
    let mark: AppearanceStore.BrandWordmark
    let selected: Bool
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                switch mark {
                case .modula:
                    ModulaWordmark(height: 20)
                case .moliboos:
                    Image(systemName: "sparkle")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                    MoliboosWordmark(height: 22)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 12)
            .background(selected ? app.appearance.liveAccent.opacity(0.1) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? app.appearance.liveAccent : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mark.title) header")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.logo.\(mark.rawValue)")
    }
}

struct AccentLivePreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let accent: Color
    @State private var on = true

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle().fill(accent).frame(width: 8, height: 8)
                    Text("New message").font(.subheadline.weight(.semibold))
                }
                Text("Read more").font(.footnote.weight(.semibold)).foregroundStyle(accent)
                ProgressView(value: 0.62).tint(accent).frame(maxWidth: 120)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 10) {
                Toggle("Preview toggle", isOn: $on)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(accent)
                HStack(spacing: 14) {
                    Image(systemName: "house.fill").foregroundStyle(accent)
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Image(systemName: "bubble.left").foregroundStyle(.secondary)
                }
                .font(.system(size: 16, weight: .semibold))
            }
        }
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Accent preview")
        .modulaAppear()
        .accessibilityIdentifier("settings.appearance.accentPreview")
    }
}

// MARK: - Three-mode accent colour picker (X find 463)
//
// The system wheel applied every change the moment it was made: there was
// no way to look at a colour on your own identity and then change your
// mind, and a low-contrast colour was only refused after the fact. This
// picker works on a draft instead. Grid, spectrum and sliders all edit the
// same draft, the preview is the real AppearanceLivePreview (your handle,
// canvas, type and tabs) recoloured with that draft, the contrast warning
// is shown before anything is saved, and Cancel simply discards the draft
// -- the stored accent is never touched until Save. There is deliberately
// no opacity control: the accent is stored as #RRGGBB and drawn opaque
// everywhere, so an opacity slider would promise something the app cannot
// keep.

/// One unsaved accent colour. Pure value: nothing here writes to the store.
struct AccentColourDraft: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
    }

    init(hex: String) {
        let normalized = AppearanceStore.normalizedHex(hex) ?? "#369CAA"
        let value = UInt64(normalized.dropFirst(), radix: 16) ?? 0x369CAA
        self.init(red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

    /// X find 813: one stored 8-bit step. The current channel is rounded to
    /// the value the hex would actually store first, so holding a stepper
    /// walks 0...255 exactly and stops at both ends.
    static func steppedChannel(_ value: Double, by steps: Int) -> Double {
        let current = Int((clamp(value) * 255).rounded())
        return Double(min(255, max(0, current + steps))) / 255
    }

    var hex: String {
        String(format: "#%02X%02X%02X",
               Int((Self.clamp(red) * 255).rounded()),
               Int((Self.clamp(green) * 255).rounded()),
               Int((Self.clamp(blue) * 255).rounded()))
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    /// The store's own floor, asked before saving rather than after.
    var isReadable: Bool { AppearanceStore.isReadableAccent(hex: hex) }

    /// The worst contrast this colour meets on the canvases it must survive.
    var worstContrast: Double {
        AppearanceStore.accentCanvases
            .compactMap { AppearanceStore.contrastRatio(hex, $0) }
            .min() ?? 0
    }

    var hue: Double {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
            .getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Double(hue)
    }

    var saturation: Double {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1)
            .getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Double(saturation)
    }

    var brightness: Double { max(red, green, blue) }

    /// The one spectrum saturation mapping, shared by the drag, the thumb
    /// and the drawing so they cannot drift apart again. The field is drawn
    /// fully saturated hues under a grey-at-this-brightness overlay that is
    /// opaque at the top and gone at the bottom, so the top edge is
    /// saturation 0 (the palest, greyest row) and saturation grows
    /// downwards to 1 at the bottom edge.
    static func spectrumSaturation(yFraction: Double) -> Double { clamp(yFraction) }

    /// Where the thumb for a saturation sits: the exact inverse of the drag
    /// mapping above, so a saturated draft's thumb rests in the saturated
    /// band at the bottom, never in the pale band at the top.
    static func spectrumYFraction(saturation: Double) -> Double { clamp(saturation) }

    /// Spectrum input: hue across, saturation growing downwards (see
    /// spectrumSaturation), brightness kept, so dragging the field never
    /// silently changes how light the colour is.
    mutating func setHue(_ hue: Double, saturation: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hue: CGFloat(Self.clamp(hue)), saturation: CGFloat(Self.clamp(saturation)),
                brightness: CGFloat(max(brightness, 0.2)), alpha: 1)
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        red = Double(r); green = Double(g); blue = Double(b)
    }

    /// A spoken name, so VoiceOver never has to rely on the hex alone.
    var colourName: String {
        if saturation < 0.12 {
            return brightness > 0.85 ? "Near white" : brightness < 0.2 ? "Near black" : "Grey"
        }
        let names = ["Red", "Orange", "Yellow", "Lime", "Green", "Teal",
                     "Cyan", "Blue", "Indigo", "Violet", "Magenta", "Pink"]
        let index = Int((hue * 12).rounded()) % 12
        let depth = brightness < 0.45 ? "Deep " : brightness > 0.85 && saturation < 0.55 ? "Pale " : ""
        return depth + names[index]
    }

    var spokenDescription: String { "\(colourName), \(hex)" }

    /// Grid swatches: the named accents first, then a hue ring at three
    /// depths. Some fail the contrast floor on purpose -- the warning says
    /// so in words before Save, rather than the grid pretending they do
    /// not exist.
    static var gridDrafts: [AccentColourDraft] {
        var drafts = AppearanceStore.Accent.allCases.map { AccentColourDraft(hex: $0.hex) }
        for brightness in [0.55, 0.75, 0.95] {
            for step in 0..<12 {
                var draft = AccentColourDraft(red: brightness, green: brightness, blue: brightness)
                draft.setHue(Double(step) / 12, saturation: 0.72)
                if !drafts.contains(where: { $0.hex == draft.hex }) { drafts.append(draft) }
            }
        }
        return drafts
    }
}

struct AccentColourPickerView: View {
    let scheme: ColorScheme
    let onSave: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AccentColourDraft
    @State private var mode: Mode = .grid
    @State private var refusal: String?

    enum Mode: String, CaseIterable, Identifiable {
        case grid = "Grid", spectrum = "Spectrum", sliders = "Sliders"
        var id: Self { self }
    }

    init(initialHex: String, scheme: ColorScheme, onSave: @escaping (String) -> Bool) {
        self.scheme = scheme
        self.onSave = onSave
        _draft = State(initialValue: AccentColourDraft(hex: initialHex))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    AppearanceLivePreview(scheme: scheme,
                                          previewingNote: "Previewing \(draft.spokenDescription)",
                                          accentOverride: draft.color)
                    HStack(spacing: 10) {
                        Circle().fill(draft.color).frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(draft.colourName).font(.headline)
                            Text(draft.hex).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Chosen colour, \(draft.spokenDescription)")

                    if !draft.isReadable {
                        Label("This colour is too close to a light or dark background to stay visible (worst contrast \(String(format: "%.1f", draft.worstContrast)) to 1; modula needs 3 to 1). It cannot be saved as your accent.",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .accessibilityIdentifier("appearance.accent.picker.contrast-warning")
                    }
                    if let refusal {
                        Text(refusal).font(.footnote).foregroundStyle(.red)
                    }

                    ModulaSegmentedControl(segments: Mode.allCases.map { .init(id: $0, title: $0.rawValue) },
                                           selection: $mode,
                                           accessibilityLabel: "Colour picker mode")

                    switch mode {
                    case .grid: grid
                    case .spectrum: spectrum
                    case .sliders: sliders
                    }

                    Text("Your accent is always drawn solid, so there is no opacity control. Nothing changes until you save; cancelling keeps your current accent exactly as it was.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("Custom accent colour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("appearance.accent.picker.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if onSave(draft.hex) {
                            dismiss()
                        } else {
                            refusal = "That colour could not be saved, so your accent has not changed."
                        }
                    }
                    .disabled(!draft.isReadable)
                    .accessibilityIdentifier("appearance.accent.picker.save")
                }
            }
        }
        .accessibilityIdentifier("appearance.accent.picker")
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 10) {
            ForEach(AccentColourDraft.gridDrafts, id: \.hex) { swatch in
                let selected = swatch.hex == draft.hex
                Button { draft = swatch; refusal = nil } label: {
                    Circle().fill(swatch.color).frame(width: 40, height: 40)
                        .overlay(Circle().strokeBorder(selected ? Color.primary : Color.primary.opacity(0.12),
                                                       lineWidth: selected ? 2.5 : 1))
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(AppearanceChoice<Int>.onColor(swatch.color))
                                    .accessibilityHidden(true)
                            }
                        }
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(swatch.spokenDescription + (swatch.isReadable ? "" : ", too low in contrast to save"))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var spectrum: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // Drawn to agree with AccentColourDraft.spectrumSaturation:
            // fully saturated hues under grey at the draft's own brightness,
            // opaque at the top and gone at the bottom, so the colour under
            // a finger at any height is the colour that height selects.
            let spectrumBrightness = max(draft.brightness, 0.2)
            let desaturated = Color(white: spectrumBrightness)
            ZStack {
                LinearGradient(colors: (0...12).map {
                    Color(hue: Double($0) / 12, saturation: 1, brightness: spectrumBrightness)
                }, startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [desaturated, desaturated.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                Circle().strokeBorder(Color.white, lineWidth: 3)
                    .background(Circle().fill(draft.color))
                    .frame(width: 28, height: 28)
                    .shadow(radius: 3)
                    .position(x: CGFloat(draft.hue) * size.width,
                              y: CGFloat(AccentColourDraft.spectrumYFraction(saturation: draft.saturation)) * size.height)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                draft.setHue(Double(value.location.x / max(size.width, 1)),
                             saturation: AccentColourDraft.spectrumSaturation(
                                 yFraction: Double(value.location.y / max(size.height, 1))))
                refusal = nil
            })
        }
        .frame(height: 200)
        .accessibilityElement()
        .accessibilityLabel("Colour spectrum")
        .accessibilityValue(draft.spokenDescription)
        .accessibilityHint("Use the Sliders mode for adjustable red, green and blue values.")
    }

    private var sliders: some View {
        VStack(alignment: .leading, spacing: 14) {
            channel("Red", value: $draft.red)
            channel("Green", value: $draft.green)
            channel("Blue", value: $draft.blue)
        }
    }

    private func channel(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((value.wrappedValue * 255).rounded()))")
                    .font(.subheadline.monospaced()).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                stepButton(title, value: value, by: -1, symbol: "minus", verb: "Decrease")
                Slider(value: value, in: 0...1)
                    .tint(draft.color)
                    .accessibilityLabel("\(title) channel")
                    .accessibilityValue("\(Int((value.wrappedValue * 255).rounded())) of 255, \(draft.spokenDescription)")
                stepButton(title, value: value, by: 1, symbol: "plus", verb: "Increase")
            }
        }
    }

    /// Hold to keep stepping one 8-bit value at a time. Local draft only:
    /// nothing persists until Save, and the Slider stays the adjustable
    /// VoiceOver route beside it.
    private func stepButton(_ title: String, value: Binding<Double>, by steps: Int,
                            symbol: String, verb: String) -> some View {
        let stored = Int((AccentColourDraft.clamp(value.wrappedValue) * 255).rounded())
        return Button {
            value.wrappedValue = AccentColourDraft.steppedChannel(value.wrappedValue, by: steps)
            refusal = nil
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(steps < 0 ? stored <= 0 : stored >= 255)
        .accessibilityLabel("\(verb) \(title.lowercased()) by one")
        .accessibilityIdentifier("appearance.accent.picker.\(title.lowercased()).\(verb.lowercased())")
    }
}
