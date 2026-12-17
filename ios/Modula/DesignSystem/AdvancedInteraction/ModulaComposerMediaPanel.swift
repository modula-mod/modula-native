import SwiftUI
import UIKit

/// Telegram-style media panel shown in place of the keyboard: Emoji, Faces (kaomoji), Stickers and GIFs.
struct ModulaComposerMediaPanel: View {
    enum Tab: String, CaseIterable, Identifiable {
        case emoji = "Emoji", kaomoji = "Faces", stickers = "Stickers", gifs = "GIFs"
        var id: String { rawValue }
        var systemImage: String {
            switch self {
            case .emoji: "face.smiling"
            case .kaomoji: "textformat.abc.dottedunderline"
            case .stickers: "seal"
            case .gifs: "play.square.stack"
            }
        }
    }

    /// A selectable tab: a built-in tab, or a tab contributed by a registered panel extension.
    /// Equality and hashing are by id only, so an extension tab survives a re-registration
    /// of its extension (e.g. after a module update) without losing selection.
    enum PanelTab: Hashable, Identifiable {
        case builtIn(Tab)
        case extensionTab(ModulaMediaPanelExtension)

        var id: String {
            switch self {
            case .builtIn(let tab): tab.rawValue
            case .extensionTab(let ext): "ext.\(ext.id)"
            }
        }
        var title: String {
            switch self {
            case .builtIn(let tab): tab.rawValue
            case .extensionTab(let ext): ext.title
            }
        }
        var systemImage: String {
            switch self {
            case .builtIn(let tab): tab.systemImage
            case .extensionTab(let ext): ext.systemImage
            }
        }
        /// Persisted value for `persistTabKey`: the built-in raw value (so the composer's
        /// one-shot tab request, which writes the raw value, keeps working), or `ext.<id>`.
        var persistedValue: String { id }

        static func fromPersisted(_ value: String, available: [PanelTab]) -> PanelTab? {
            available.first { $0.persistedValue == value }
        }

        /// The selection that may actually render and insert, given the tabs
        /// available right now. A refresh can disable, quarantine, toggle
        /// off or remove the selected extension while the panel is open, or
        /// replace its items under the same id: the stale value held in
        /// state must never render. A surviving id resolves to the fresh
        /// tab from `available` (never the held copy); an absent one fails
        /// closed to a built-in.
        static func reconciled(_ selected: PanelTab, available: [PanelTab]) -> PanelTab {
            if let fresh = available.first(where: { $0.id == selected.id }) { return fresh }
            return available.first { $0 == .builtIn(.emoji) } ?? available.first ?? .builtIn(.emoji)
        }

        func hash(into hasher: inout Hasher) { hasher.combine(id) }
        static func == (lhs: PanelTab, rhs: PanelTab) -> Bool { lhs.id == rhs.id }
    }

    var client: GreenfieldClient
    var initialTab: Tab = .emoji
    var initialStickerSection: String? = nil
    var allowsGifs = true
    /// Nil is the composer dock: the shared panel height the keyboard
    /// and the tray also take, with the scrolling content keeping what
    /// the tab row leaves it. A value is a surface that is not the dock
    /// (the story sticker sheet) naming its own content height.
    var contentHeight: CGFloat? = nil
    /// When set, the selected tab persists per surface under this UserDefaults key.
    var persistTabKey: String? = nil
    var onEmoji: (String) -> Void
    var onGif: (ModulaGif) -> Void
    var onSticker: ((ModulaSticker) -> Void)? = nil
    /// Which composer surface this panel is in. Extension tabs only appear
    /// when the tab declares this surface (chat first; others opt in later).
    var surface: PanelExtensionSurface = .chat
    /// Pick handler for extension tabs, wired in chat, comments and creation.
    /// Nil in stories, which has no handler: declarative tabs are not offered
    /// there at all, in the tab row or the + sheet.
    /// Slice A: a Forge tool tapped in the dock asks for its tab by
    /// extension id. An id that is not a live tab here changes nothing.
    var requestedExtensionID: String? = nil
    var onPanelPick: ((PanelExtensionPick) -> Void)? = nil

    @State private var tab: PanelTab = .builtIn(.emoji)
    /// True while the emoji search field is focused (or holds a query): the tab row fades out
    /// and the search field morphs into the search state.
    @State private var searchActive = false
    @State private var showingExtensions = false
    /// Observed so a feed refresh that lands while the panel is open re-renders the tab row.
    @State private var extensionFeed = PanelExtensionFeedStore.shared
    /// Extra bottom padding when a parent ignores the safe area and the panel would run under the home indicator.
    @State private var homeIndicatorPadding: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Selectable tabs: the built-ins (filtered as before) plus any tabs contributed by
    /// registered panel extensions. The segmented control scrolls once there are more than five.
    private var tabs: [PanelTab] {
        _ = extensionFeed.contributions
        return Tab.allCases.filter { ($0 != .gifs || allowsGifs) && ($0 != .stickers || onSticker != nil) }.map(PanelTab.builtIn)
            + ModulaMediaPanelExtensionRegistry.extensions(for: surface, canPickDeclarative: onPanelPick != nil)
                .map(PanelTab.extensionTab)
    }

    /// What renders: the held selection reconciled against the tabs
    /// available on this render, so a tab a refresh just removed cannot
    /// stay on screen with a live pick handler even for one frame, and a
    /// same-id update renders its fresh items, not the held ones.
    private var selectedTab: PanelTab { PanelTab.reconciled(tab, available: tabs) }

    /// Last-used tab for this surface wins over the initial tab; the initial
    /// tab applies only on the first open, before anything is persisted.
    private func restoredTab() -> PanelTab {
        if let key = persistTabKey,
           let saved = UserDefaults.standard.string(forKey: key),
           let restored = PanelTab.fromPersisted(saved, available: tabs) {
            return restored
        }
        let initial = PanelTab.builtIn(initialTab)
        return tabs.contains(initial) ? initial : .builtIn(.emoji)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: ComposerDockPanelLayout.cornerRadius, style: .continuous)
    }

    /// The shared dock height, or nil where a caller named its own
    /// content height and the panel sizes around it as it always did.
    private var dockHeight: CGFloat? {
        guard contentHeight == nil else { return nil }
        return ComposerDockPanelLayout.height(
            verticalSizeClass: verticalSizeClass, horizontalSizeClass: horizontalSizeClass,
            accessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }

    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas
        VStack(spacing: 0) {
            // No handle: the drawer is keyboard-height with the composer above it.
            // One shared segmented control for the tabs (the bespoke pill row is gone:
            // ModulaComponentUnificationTests requires every tab row to render through
            // ModulaSegmentedControl), plus the + that opens the panel extensions.
            if tabs.count > 1 {
                HStack(spacing: 8) {
                    ModulaSegmentedControl("Panel tabs", selection: Binding(get: { selectedTab }, set: { tab = $0 }), options: tabs, symbol: { $0.systemImage }, identifier: { "composer.panel.\($0.id.lowercased())" }) { $0.title }
                        .symmetricEdgeFade()
                    Button {
                        showingExtensions = true
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("Panel extensions")
                    .accessibilityIdentifier("composer.panel.addExtension")
                }
                .padding(.horizontal, ModulaSpacing.sm)
                .padding(.bottom, 10)
                // Search morph: the row fades out while the emoji search is active (its space
                // is kept, so the grid below never jumps).
                .opacity(searchActive ? 0 : 1)
                .disabled(searchActive)
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: searchActive)
            }
            Group {
                switch selectedTab {
                case .builtIn(.emoji): ModulaEmojiGrid(onPick: onEmoji, searchActive: $searchActive)
                case .builtIn(.kaomoji): ModulaKaomojiGrid(onPick: onEmoji)
                case .builtIn(.stickers): ModulaStickerPicker(client: client, initialSection: initialStickerSection) { onSticker?($0) }
                case .builtIn(.gifs):
                    ModulaGifPicker(repository: GreenfieldGifRepository(client: client), onPick: onGif) { alt in
                        withAnimation(.snappy) { tab = alt }
                    }
                case .extensionTab(let ext):
                    if ext.items.isEmpty { ext.content() } else {
                        ModulaPanelExtensionItemGrid(items: ext.items, onPick: onPanelPick)
                    }
                }
            }
            // Docked, the content flexes inside the shared height; a
            // named content height still wins exactly.
            .frame(maxHeight: .infinity)
            .frame(height: contentHeight)
            .transition(.opacity)
            // Keep content clear of the home indicator; the opaque fill still covers it.
            Color.clear.frame(height: 6)
                .padding(.bottom, ModulaSpacing.xxs)
        }
        .padding(.top, 10)
        .padding(.bottom, homeIndicatorPadding)
        .frame(maxWidth: .infinity)
        .frame(height: dockHeight)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { maxY in
            // Stable when bottom-pinned (maxY doesn't move with padding); clamped to the inset otherwise.
            guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            let inset = window.safeAreaInsets.bottom
            let limit = window.bounds.height - inset
            let needed = min(inset, max(0, maxY - limit))
            if abs(needed - homeIndicatorPadding) > 1 { homeIndicatorPadding = needed }
        }
        // Keyboard-replacement surface in the chat drawer language: the thread shows
        // through blurred at 0.55 system background under glass. The opaque canvas
        // stays only for Reduce Transparency, where glass would go solid anyway.
        // (A full-bleed glassEffect is still avoided — it composited above the
        // composer and chopped the mascot.)
        .background {
            Group {
                if reduceTransparency {
                    shape.fill(canvas)
                } else {
                    shape.fill(canvas.opacity(0.55))
                }
            }
            // Extend the fill under the home indicator without clipping it away.
            .ignoresSafeArea(edges: .bottom)
        }
        .clipShape(shape)
        .modulaGlass(in: shape, interactive: false)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selectedTab)
        .transition(reduceMotion ? .opacity : .offset(y: 40).combined(with: .opacity))
        .onAppear {
            tab = restoredTab()
            if let requestedExtensionID, let wanted = tabs.first(where: { $0.id == "ext." + requestedExtensionID }) {
                tab = wanted
            }
        }
        .onChange(of: requestedExtensionID) { _, requested in
            if let requested, let wanted = tabs.first(where: { $0.id == "ext." + requested }) {
                tab = wanted
            }
        }
        .task { await PanelExtensionFeedStore.shared.refreshIfNeeded(client: client) }
        // A refresh that removes the selected tab also cleans the held
        // state (and, through onChange(of: tab), the persisted value), so
        // closing and reopening cannot restore a tab that is gone.
        // Rendering never waits for this: selectedTab reconciles every body.
        .onChange(of: tabs.map(\.id)) { _, _ in
            let reconciled = PanelTab.reconciled(tab, available: tabs)
            if reconciled.id != tab.id { tab = reconciled }
        }
        .onChange(of: tab) { _, new in
            if let key = persistTabKey { UserDefaults.standard.set(new.persistedValue, forKey: key) }
            // Leaving the emoji tab ends the search morph (the grid rebuilds on tab change,
            // so its query goes with it).
            if new != .builtIn(.emoji) { searchActive = false }
        }
        .sheet(isPresented: $showingExtensions) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ModulaMediaPanelExtensionsSheet(surface: surface, canPickDeclarative: onPanelPick != nil) { selected in
                        tab = selected
                        showingExtensions = false
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("composer.panel")
    }
}

// MARK: - Emoji (search, frequently used, categories bar, skin tones)

struct ModulaEmojiGrid: View {
    var onPick: (String) -> Void
    /// Driven by the panel: true while the search field is focused (or holds a query), so the
    /// panel can fade the tab row and the field can morph into the search state.
    /// Defaults to a constant false binding: the post-reaction sheet embeds the grid on its
    /// own (no tab row to morph), so it uses the trailing-closure call with no binding.
    @Binding var searchActive: Bool

    /// The binding defaults to constant false so the post-reaction sheet can embed the
    /// grid with just its pick closure; the panel passes its own binding.
    init(onPick: @escaping (String) -> Void, searchActive: Binding<Bool> = .constant(false)) {
        self.onPick = onPick
        self._searchActive = searchActive
    }
    @AppStorage("composer.recentEmoji") private var recentRaw = ""
    @AppStorage("composer.emojiCounts") private var countsRaw = ""
    @AppStorage("composer.emojiSkinTone") private var skinTone = 0
    @State private var query = ""
    @State private var visibleSection = "Frequently used"
    /// The section at the top of the scroll view, tracked by the framework (scrollPosition).
    /// The old per-block `onGeometryChange` writes fired on every scroll frame and re-laid
    /// out the lazy grid underneath the scroll, which is what made the recents row jump
    /// and the headers flicker.
    @State private var scrollPosition: String? = nil
    @State private var jumping = false
    @State private var jumpResetTask: Task<Void, Never>? = nil
    @State private var searchFocused = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tones: [String] = ["", "\u{1F3FB}", "\u{1F3FC}", "\u{1F3FD}", "\u{1F3FE}", "\u{1F3FF}"]
    private static let columns = Array(repeating: GridItem(.flexible(minimum: 34), spacing: 0), count: 8)

    private static let sections: [(String, String, [ClosedRange<UInt32>])] = [
        ("Smileys & people", "face.smiling", [0x1F600...0x1F64F, 0x1F910...0x1F92F, 0x1F970...0x1F97F, 0x1F44A...0x1F450, 0x1F466...0x1F469, 0x1F590...0x1F596]),
        ("Animals & nature", "pawprint", [0x1F400...0x1F43F, 0x1F330...0x1F343]),
        ("Food & drink", "fork.knife", [0x1F345...0x1F37F, 0x1F950...0x1F96F]),
        ("Activities", "soccerball", [0x1F380...0x1F3FF]),
        ("Travel & places", "car", [0x1F680...0x1F6C5]),
        ("Objects", "lightbulb", [0x1F4A0...0x1F4FF, 0x1F9E0...0x1F9FF]),
        ("Symbols", "heart", [0x2600...0x26FF, 0x2700...0x27BF])
    ]

    struct Item: Hashable { let base: Unicode.Scalar; let name: String }

    private static let emoji: [(String, String, [Item])] = sections.map { title, icon, ranges in
        (title, icon, ranges.flatMap { range in
            range.compactMap { value -> Item? in
                guard let scalar = Unicode.Scalar(value), scalar.properties.isEmojiPresentation else { return nil }
                return Item(base: scalar, name: (scalar.properties.name ?? "").lowercased())
            }
        })
    }

    private var recents: [String] { recentRaw.split(separator: " ").map(String.init) }

    /// Most-used first (counts persisted), topped up with recents.
    private var frequent: [String] {
        let counts = countsRaw.split(separator: " ").reduce(into: [String: Int]()) { dict, pair in
            let parts = pair.split(separator: "=")
            if parts.count == 2, let n = Int(parts[1]) { dict[String(parts[0])] = n }
        }
        var list = counts.sorted { $0.value > $1.value }.map(\.key)
        for r in recents where !list.contains(r) { list.append(r) }
        // Whole rows only, so a lone emoji never wraps onto a second line.
        let columns = 8
        let count = list.count >= columns ? min(list.count / columns * columns, columns * 2) : list.count
        return Array(list.prefix(count))
    }

    /// Everyday keywords that Unicode names don't contain.
    private static let aliases: [String: [String]] = [
        "love": ["❤️", "😍", "🥰", "😘", "💕", "💖"], "lol": ["😂", "🤣", "😆"], "haha": ["😂", "🤣", "😆"],
        "cry": ["😭", "😢", "🥲"], "sad": ["😢", "😭", "😞", "🥺"], "happy": ["😀", "😊", "😁", "🥳"],
        "fire": ["🔥"], "lit": ["🔥"], "ok": ["👌", "👍"], "yes": ["👍", "✅"], "no": ["👎", "❌"],
        "thanks": ["🙏", "🫶"], "party": ["🥳", "🎉", "🎊"], "angry": ["😡", "😠", "🤬"], "cool": ["😎", "🆒"],
        "wow": ["😮", "🤯", "😲"], "think": ["🤔"], "eyes": ["👀"], "clap": ["👏"], "heart": ["❤️", "💜", "💙", "💚", "🧡", "💛"],
        "dead": ["💀"], "skull": ["💀"], "100": ["💯"], "star": ["⭐️", "🌟", "✨"], "sparkle": ["✨"], "pray": ["🙏"],
    ]

    private func render(_ item: Item, tone: Int? = nil) -> String {
        let tone = tone ?? skinTone
        guard tone > 0, item.base.properties.isEmojiModifierBase else { return String(Character(item.base)) }
        return String(Character(item.base)) + Self.tones[tone]
    }

    var body: some View {
        VStack(spacing: ModulaSpacing.xs) {
            HStack(spacing: ModulaSpacing.xs) {
                ModulaGlassSearchField(prompt: "Search emoji or words like “love”", text: $query, onFocusChange: { focused in
                    searchFocused = focused
                    updateSearchActive()
                }, identifier: "composer.emoji.search")
                // The skin-tone menu collapses as the field morphs into search mode.
                if !searchActive {
                    Menu {
                        Picker("Skin tone", selection: $skinTone) {
                            ForEach(0..<Self.tones.count, id: \.self) { index in
                                Text("👋" + Self.tones[index]).tag(index)
                            }
                        }
                    } label: {
                        Text("👋" + Self.tones[skinTone])
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.2).padding(ModulaSpacing.hairline))
                            .contentShape(Circle())
                    }
                    .modulaGlass(in: Circle(), interactive: true)
                    .onChange(of: skinTone) { _, _ in HapticEngine.shared.play(.selection) }
                    .accessibilityLabel("Skin tone")
                    .accessibilityIdentifier("composer.emoji.skintone")
                    .transition(.scale.combined(with: .opacity))
                }
                if searchActive {
                    Button("Cancel") {
                        query = ""
                        searchFocused = false
                        updateSearchActive()
                        // Resign the keyboard focus the field still holds.
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.accent)
                    .accessibilityIdentifier("composer.emoji.search.cancel")
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: searchActive)
            .onChange(of: query) { _, _ in updateSearchActive() }

            // Explicit VStack so the category strip sits under the scroll view (never overlays labels).
            VStack(spacing: 0) {
                ScrollView {
                    // Pinned headers (Telegram behaviour): a header sticks to the top while its
                    // section scrolls under it, instead of clipping half-way and flickering.
                    // Each section keeps its own LazyVGrid, so the dense keyboard layout is unchanged.
                    LazyVStack(alignment: .leading, spacing: ModulaSpacing.sm, pinnedViews: [.sectionHeaders]) {
                        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
                        if trimmed.isEmpty {
                            if !frequent.isEmpty {
                                emojiSection(title: "Frequently used", cells: frequent.map { EmojiCell(id: "freq.\($0)", glyph: $0, item: nil) })
                            }
                            ForEach(Self.emoji, id: \.0) { title, _, items in
                                emojiSection(
                                    title: title,
                                    cells: items.enumerated().map { index, item in
                                        EmojiCell(id: "\(title).\(index)", glyph: render(item), item: item)
                                    }
                                )
                            }
                        } else {
                            let aliasGlyphs = Self.aliases.filter { $0.key.hasPrefix(trimmed) }.flatMap(\.value)
                            let matches = Self.emoji.flatMap(\.2).filter { $0.name.contains(trimmed) }
                            if !aliasGlyphs.isEmpty {
                                emojiSection(title: "Suggested", cells: Array(NSOrderedSet(array: aliasGlyphs)).compactMap { $0 as? String }.map { EmojiCell(id: "alias.\($0)", glyph: $0, item: nil) })
                            }
                            if matches.isEmpty && aliasGlyphs.isEmpty {
                                Text("No emoji for “\(query)”")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, ModulaSpacing.lg)
                            } else if !matches.isEmpty {
                                emojiSection(
                                    title: "Results",
                                    cells: matches.prefix(120).enumerated().map { index, item in
                                        EmojiCell(id: "result.\(index)", glyph: render(item), item: item)
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.xs)
                    // Last row scrolls fully clear of the category bar.
                    .padding(.bottom, ModulaLayout.contentInset)
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                // No edge blur of any kind over the grid (Andrei,
                // 2026-12-14): the pinned label carries its own small
                // capsule, and the shell's soft edge leaks into descendant
                // scroll views, so hide the system top effect here too --
                // otherwise it would draw the band we just deleted.
                .modulaCustomScrollEdge(.top)
                // Framework-driven position: no per-frame state writes while scrolling, so the
                // lazy grid is never re-laid-out underneath the scroll.
                .scrollPosition(id: $scrollPosition, anchor: .top)
                .onChange(of: scrollPosition) { _, new in
                    if jumping { return }
                    guard let new, new.hasPrefix("section.") else { return }
                    let title = String(new.dropFirst("section.".count))
                    if title != "Suggested", title != "Results", title != visibleSection {
                        visibleSection = title
                    }
                }
                .onScrollPhaseChange { _, new in
                    if jumping, new == .idle {
                        jumpResetTask?.cancel()
                        jumping = false
                    }
                }

                if query.isEmpty {
                    // Trackless segmented control: no background of its own, the
                    // sliding thumb marks the selected category.
                    categoryBar
                        .padding(.top, ModulaSpacing.xxs)
                        .padding(.bottom, ModulaSpacing.hairline)
                }
            }
        }
        .accessibilityIdentifier("composer.panel.emoji.grid")
        .onAppear {
            if frequent.isEmpty { visibleSection = "Smileys & people" }
        }
    }

    private struct EmojiCell: Identifiable {
        let id: String
        let glyph: String
        let item: Item?
    }

    @ViewBuilder
    private func emojiSection(title: String, cells: [EmojiCell]) -> some View {
        Section {
            LazyVGrid(columns: Self.columns, spacing: 2) {
                ForEach(cells) { cell in
                    Button { pick(cell.glyph) } label: {
                        Text(cell.glyph)
                            .font(.system(size: 30))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(EmojiKeyStyle())
                    .accessibilityLabel(cell.item?.name ?? cell.glyph)
                    // Touch and hold: big preview + skin tones (when the emoji supports them).
                    .contextMenu {
                        if let item = cell.item, item.base.properties.isEmojiModifierBase {
                            ForEach(0..<Self.tones.count, id: \.self) { tone in
                                Button(render(item, tone: tone)) { pick(render(item, tone: tone)) }
                            }
                        } else {
                            Button("Insert \(cell.glyph)") { pick(cell.glyph) }
                        }
                    } preview: {
                        VStack(spacing: 6) {
                            Text(cell.glyph).font(.system(size: 88))
                            if let name = cell.item?.name, !name.isEmpty {
                                Text(name.capitalized).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(20)
                    }
                }
            }
        } header: {
            // The header pins to the top while its section scrolls, so it never clips
            // half-way -- but only the label itself is backed, by a small frosted
            // capsule (Andrei, 2026-12-14: delete the progressive blur, still
            // readable, but better). The old header drew ModulaEdgeBlur at its
            // default base: a full-width rectangle settling to the opaque page
            // canvas at 94%, held over 60% of 50 pt. That component is built for
            // content scrolling under a page header, where the canvas is what is
            // actually behind it; inside this panel the backing is canvas at 0.55
            // under glass, so the plateau could only ever read as a harsh black
            // band across the glass, in every section, pinned or not. A capsule
            // around the words alone leaves the emoji scrolling visibly past it,
            // and modulaChromePanel is the shared answer for real text over live
            // content: frosted material under the glass (never clear glass, so a
            // yellow emoji behind the label cannot fight it), opaque under Reduce
            // Transparency from either source, a real border at increased
            // contrast, and the same in light and dark. Primary text, not
            // secondary: the label is the one thing that has to stay readable.
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .modulaChromePanel(in: Capsule())
                .padding(.top, 6)
                .padding(.bottom, ModulaSpacing.hairline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
        .id("section.\(title)")
    }

    /// The category strip is a segmented control like the tab row above it, with no
    /// background behind it: the sliding thumb alone marks the selected category.
    /// Full width (Andrei, 2026-12-14): the categories share the panel evenly
    /// with larger symbols and a 44 pt target height, instead of the intrinsic
    /// scrolling row eight segments used to trigger. Eight across a phone panel
    /// is ~43 pt each -- as close to a 44 pt width as the panel allows, and past
    /// it on wider phones and in the reaction sheet; at the largest
    /// accessibility text sizes the row scrolls rather than crowding. The panel
    /// height is fixed, so the taller bar comes out of the grid, never the
    /// keyboard. Tap jumps the grid; scrolling the grid moves the selection the
    /// same way the bespoke row did (scroll position drives `visibleSection`).
    private var categoryBar: some View {
        let items: [(String, String)] = (frequent.isEmpty ? [] : [("Frequently used", "clock")]) + Self.emoji.map { ($0.0, $0.1) }
        return ModulaSegmentedControl(
            "Emoji categories",
            selection: $visibleSection,
            options: items.map(\.0),
            compact: true,
            symbol: { title in items.first { $0.0 == title }?.1 },
            identifier: { "composer.emoji.category.\($0.lowercased())" },
            onSelection: { jumpToSection($0) }
        ) { $0 }
        .trackless()
        .fullWidthIconBar()
        .scrollInset(ModulaSpacing.xxs)
    }

    /// Jumps the grid to a section via `scrollPosition` — the framework scrolls to the
    /// section id even when its rows are not yet materialised, which the old
    /// `ScrollViewReader.scrollTo` silently failed to do for far sections (the highlight
    /// moved, the grid did not). The guard clears when the scroll settles
    /// (onScrollPhaseChange) or after a 1 s timeout, so a missed target can never
    /// leave the highlight stuck.
    private func jumpToSection(_ name: String) {
        jumping = true
        visibleSection = name
        scrollPosition = "section.\(name)"
        jumpResetTask?.cancel()
        jumpResetTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { jumping = false }
        }
    }

    /// The search morph is active while the field is focused or holds a query.
    private func updateSearchActive() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            searchActive = searchFocused || !query.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func pick(_ emoji: String) {
        onPick(emoji)
        var list = recents.filter { $0 != emoji }
        list.insert(emoji, at: 0)
        recentRaw = list.prefix(24).joined(separator: " ")
        var counts = countsRaw.split(separator: " ").reduce(into: [String: Int]()) { dict, pair in
            let parts = pair.split(separator: "=")
            if parts.count == 2, let n = Int(parts[1]) { dict[String(parts[0])] = n }
        }
        counts[emoji, default: 0] += 1
        countsRaw = counts.sorted { $0.value > $1.value }.prefix(40).map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        HapticEngine.shared.play(.selection)
    }
}

// MARK: - Stickers (first-party packs from Greenfield)

struct ModulaSticker: Identifiable, Hashable, Sendable {
    let id: String
    let packID: String
    let emoji: String
    let label: String
    var asset: ModulaStickerAsset? = nil
}

struct ModulaStickerAsset: Hashable, Sendable {
    let ref: String
    let sha256: String
    let bytes: Int
}

struct ModulaStickerPack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let icon: String
    var series: Int? = nil
    let stickers: [ModulaSticker]
}

@MainActor
enum ModulaStickerCatalog {
    private struct SignedManifest: Codable {
        struct Sticker: Codable { var id: String; var label: String; var path: String; var mediaType: String; var sha256: String; var bytes: Int }
        var schemaVersion: String
        var packId: String
        var version: String
        var stickers: [Sticker]
    }

    private static var cacheByOrigin: [String: [ModulaStickerPack]] = [:]

    static func packs(client: GreenfieldClient) async throws -> [ModulaStickerPack] {
        let origin = await client.apiOriginIdentifier ?? "unconfigured"
        if let cached = cacheByOrigin[origin] { return cached }
        var rawPacks: [JSONValue] = []
        var cursor: String?
        repeat {
            var path = "/v1/stickers/packs?limit=50"
            if let cursor { path += "&cursor=\(cursor)" }
            let value = try await client.json("GET", path: path)
            rawPacks += value["packs"]?.array ?? []
            cursor = value["hasMore"]?.bool == true ? value["nextCursor"]?.string : nil
        } while cursor != nil

        var verified: [ModulaStickerPack] = []
        for pack in rawPacks {
            if pack["package"] != nil {
                if let signed = try? await signedPack(pack, client: client) { verified.append(signed) }
            } else if let legacy = legacyPack(pack) {
                verified.append(legacy)
            }
        }
        cacheByOrigin[origin] = verified
        return verified
    }

    private static func legacyPack(_ pack: JSONValue) -> ModulaStickerPack? {
        guard let id = pack["id"]?.string, let title = pack["title"]?.string else { return nil }
        let stickers: [ModulaSticker] = (pack["stickers"]?.array ?? []).compactMap { sticker in
            guard let sid = sticker["id"]?.string, let emoji = sticker["emoji"]?.string else { return nil }
            return ModulaSticker(id: sid, packID: id, emoji: emoji, label: sticker["label"]?.string ?? emoji)
        }
        guard !stickers.isEmpty else { return nil }
        return ModulaStickerPack(id: id, title: title, icon: pack["icon"]?.string ?? stickers[0].emoji,
                                 series: pack["series"]?.int, stickers: stickers)
    }

    private static func signedPack(_ pack: JSONValue, client: GreenfieldClient) async throws -> ModulaStickerPack {
        guard let id = pack["id"]?.string, let title = pack["title"]?.string,
              let version = pack["version"]?.string, let package = pack["package"],
              let packageSchema = package["schemaVersion"]?.string,
              let packageMediaType = package["mediaType"]?.string,
              PackageMediaCompatibility.dispatch(
                schemaVersion: packageSchema,
                category: PackageMediaCompatibility.stickerManifest.category,
                mediaType: packageMediaType
              ) == .stickerManifest,
              let digest = package["sha256"]?.string, let declaredBytes = package["bytes"]?.int,
              let ref = package["download"]?["pathOrUrl"]?.string,
              package["signature"]?["algorithm"]?.string?.lowercased() == "ed25519",
              let keyID = package["signature"]?["keyId"]?.string,
              let signature = package["signature"]?["signature"]?.string,
              declaredBytes > 0, declaredBytes <= 1_048_576 else { throw APIError.invalidResponse }
        let bytes = try await client.downloadVerifiedArtifact(ref: ref, expectedSha256: digest, maximumBytes: 1_048_576)
        guard bytes.count == declaredBytes,
              let facts = ModuleSignedFacts(data: try JSONSerialization.data(withJSONObject: [
                "algorithm": "ed25519", "signature": signature, "keyId": keyID,
                "digest": digest, "digestAlgorithm": "sha256"
              ])) else { throw APIError.invalidResponse }
        do {
            try ModuleReleaseTrust.verify(facts: facts, packagedDigest: nil, artifact: bytes, policy: .current)
        } catch {
            throw APIError.invalidResponse
        }
        let manifest = try JSONDecoder().decode(SignedManifest.self, from: bytes)
        guard manifest.schemaVersion == PackageMediaCompatibility.stickerSchemaVersion,
              manifest.packId == id, manifest.version == version,
              !manifest.stickers.isEmpty, manifest.stickers.count <= 100 else { throw APIError.invalidResponse }
        var manifestByID: [String: SignedManifest.Sticker] = [:]
        for fact in manifest.stickers {
            guard manifestByID.updateValue(fact, forKey: fact.id) == nil,
                  fact.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                  (1...(4 * 1_024 * 1_024)).contains(fact.bytes) else { throw APIError.invalidResponse }
        }
        let stickers: [ModulaSticker] = try (pack["stickers"]?.array ?? []).map { sticker in
            guard let sid = sticker["id"]?.string, let emoji = sticker["emoji"]?.string,
                  let label = sticker["label"]?.string, let asset = sticker["asset"],
                  let fact = manifestByID[sid], fact.label == label,
                  PackageMediaCompatibility.dispatch(
                    schemaVersion: manifest.schemaVersion,
                    category: PackageMediaCompatibility.stickerAsset.category,
                    mediaType: fact.mediaType
                  ) == .stickerAsset,
                  fact.path.range(
                    of: "^stickers/[A-Za-z0-9][A-Za-z0-9_-]{1,99}\\.png$",
                    options: .regularExpression
                  ) != nil,
                  asset["mediaType"]?.string == PackageMediaCompatibility.stickerAsset.mediaType,
                  asset["sha256"]?.string == fact.sha256,
                  asset["bytes"]?.int == fact.bytes,
                  let assetRef = asset["url"]?.string else { throw APIError.invalidResponse }
            return ModulaSticker(id: sid, packID: id, emoji: emoji, label: label,
                                 asset: .init(ref: assetRef, sha256: fact.sha256, bytes: fact.bytes))
        }
        guard stickers.count == manifest.stickers.count else { throw APIError.invalidResponse }
        return ModulaStickerPack(id: id, title: title, icon: pack["icon"]?.string ?? stickers[0].emoji,
                                 series: pack["series"]?.int, stickers: stickers)
    }
}

private actor ModulaSignedStickerCache {
    static let shared = ModulaSignedStickerCache()
    private var data: [String: Data] = [:]

    func image(for asset: ModulaStickerAsset, client: GreenfieldClient) async throws -> Data {
        if let cached = data[asset.sha256] { return cached }
        guard asset.bytes > 0, asset.bytes <= 4 * 1_024 * 1_024 else { throw APIError.invalidResponse }
        let bytes = try await client.downloadVerifiedArtifact(ref: asset.ref, expectedSha256: asset.sha256, maximumBytes: 4 * 1_024 * 1_024)
        guard bytes.count == asset.bytes, bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw APIError.invalidResponse }
        data[asset.sha256] = bytes
        return bytes
    }
}

private struct ModulaDeliveredStickerView: View {
    let sticker: ModulaSticker
    let client: GreenfieldClient
    var size: CGFloat = 64
    /// Round 46 speed: decoded once, downsampled to the tile size off the main thread. The body used
    /// to run `UIImage(data:)` (a full decode of the sticker) on every redraw.
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ModulaStickerView(emoji: sticker.emoji, size: size)
            }
        }
        .frame(width: size, height: size)
        .task(id: sticker.asset?.sha256) {
            guard let asset = sticker.asset,
                  let bytes = try? await ModulaSignedStickerCache.shared.image(for: asset, client: client) else { return }
            let pixels = size * max(displayScale, 2)
            image = await Task.detached(priority: .userInitiated) {
                ModulaRemoteImageDecoder.downsample(data: bytes, maximumPixelSize: pixels) ?? UIImage(data: bytes)
            }.value
        }
    }
}

struct ModulaStickerPicker: View {
    var client: GreenfieldClient
    var initialSection: String? = nil
    var onPick: (ModulaSticker) -> Void
    @State private var packs: [ModulaStickerPack] = []
    @State private var selected: String = "animated"
    @State private var failed = false
    @State private var loading = true
    @State private var editingPack: ModulaCustomStickerPack?
    @State private var creatingPack = false
    @State private var premiumKind: ModulaMascotKind?
    @State private var custom = ModulaCustomStickerStore.shared
    @AppStorage("composer.recentStickers") private var recentStickersRaw = ""

    /// Recent stickers persist between sessions as "id|pack|emoji|label" records.
    private var recentStickers: [ModulaSticker] {
        recentStickersRaw.split(separator: "\u{1E}").compactMap { record in
            let p = record.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            if p.count == 4 { return ModulaSticker(id: p[0], packID: p[1], emoji: p[2], label: p[3]) }
            if p.count == 7, let bytes = Int(p[6]) {
                return ModulaSticker(id: p[0], packID: p[1], emoji: p[2], label: p[3],
                                     asset: .init(ref: p[4], sha256: p[5], bytes: bytes))
            }
            return nil
        }
    }

    private func pickSticker(_ sticker: ModulaSticker) {
        onPick(sticker)
        var list = recentStickers.filter { $0.id != sticker.id }
        list.insert(sticker, at: 0)
        recentStickersRaw = list.prefix(16).map { sticker in
            let base = "\(sticker.id)|\(sticker.packID)|\(sticker.emoji)|\(sticker.label)"
            guard let asset = sticker.asset else { return base }
            return base + "|\(asset.ref)|\(asset.sha256)|\(asset.bytes)"
        }.joined(separator: "\u{1E}")
        HapticEngine.shared.play(.success)
    }

    private struct Section: Identifiable { let id: String; let title: String; let icon: String; let isSymbol: Bool }

    private var sections: [Section] {
        (recentStickers.isEmpty ? [] : [Section(id: "recent", title: "Recent", icon: "clock", isSymbol: true)])
        + [Section(id: "animated", title: "Animated", icon: "sparkles", isSymbol: true),
         Section(id: "mascots", title: "Moliboos", icon: "pawprint.fill", isSymbol: true),
         Section(id: "sprout", title: "Sprout", icon: "leaf.fill", isSymbol: true)]
        + packs.filter { $0.series == nil }.map { Section(id: $0.id, title: $0.title, icon: $0.icon, isSymbol: false) }
        + custom.packs.map { Section(id: "custom.\($0.id)", title: $0.title, icon: $0.emoji.first ?? "⭐️", isSymbol: false) }
        + [Section(id: "mine", title: "My packs", icon: "plus.square.on.square", isSymbol: true)]
    }

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sections) { section in
                        Button {
                            selected = section.id
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Group {
                                if section.isSymbol { Image(systemName: section.icon).font(.title3.weight(.semibold)).foregroundStyle(selected == section.id ? Color.modulaOnPrimary : Color.primary) }
                                else { Text(section.icon).font(.title2) }
                            }
                            // Packs are unbounded, so this row legitimately
                            // scrolls where the emoji categories now share the
                            // width; the target is the same 44 pt either way.
                            .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        // No pill: the icons float on the panel; the selected
                        // section keeps its filled capsule.
                        .background { if selected == section.id { Capsule().fill(Color.modulaPrimaryFill) } }
                        .accessibilityLabel(section.title)
                        .accessibilityAddTraits(selected == section.id ? .isSelected : [])
                    }
                    if loading { ProgressView().padding(.horizontal, ModulaSpacing.xs) }
                }
                .padding(.vertical, ModulaSpacing.xxs)
            }
            .contentMargins(.horizontal, 12, for: .scrollContent)
            .modulaHorizontalEdgeFade()
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text(sections.first { $0.id == selected }?.title ?? "")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    content
                }
                .padding(.horizontal, ModulaSpacing.sm)
                .padding(.bottom, 10)
            }
        }
        .task { await load() }
        .onAppear { if let initialSection { selected = initialSection } }
        .sheet(isPresented: $creatingPack) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ModulaCustomPackEditor(pack: nil)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $editingPack) { pack in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ModulaCustomPackEditor(pack: pack)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $premiumKind) { kind in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .content()) {
                    MascotPremiumSheet(kind: kind)
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("composer.panel.stickers.grid")
    }

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 8), count: 4) }

    @ViewBuilder
    private var content: some View {
        switch selected {
        case "recent":
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(recentStickers) { sticker in
                    Button { pickSticker(sticker) } label: {
                        if let local = ModulaLocalSticker.from(sticker) {
                            ModulaLocalStickerView(sticker: local, size: 64)
                        } else {
                            ModulaDeliveredStickerView(sticker: sticker, client: client)
                        }
                    }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(sticker.label) sticker")
                        .contextMenu { Button("Send") { pickSticker(sticker) } } preview: { ModulaStickerView(emoji: sticker.emoji, size: 180).padding(ModulaSpacing.sm) }
                }
            }
        case "animated":
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(ModulaAnimatedSticker.Style.allCases) { style in
                    stickerButton(ModulaLocalSticker(kind: .anim, value: style.rawValue)) { ModulaAnimatedSticker(style: style, size: 70) }
                }
            }
        case "sprout":
            let delivered = packs.filter { $0.series != nil }.flatMap(\.stickers)
            LazyVGrid(columns: columns, spacing: 10) {
                if delivered.isEmpty {
                    ForEach(SproutStickerPack.all) { item in
                        Button { pickSticker(item.local.asSticker) } label: {
                            SproutStickerImage(assetName: item.assetName, size: 64)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.title) sticker")
                        .accessibilityIdentifier("stickers.sprout.\(item.id)")
                    }
                } else {
                    ForEach(delivered) { sticker in
                        Button { pickSticker(sticker) } label: {
                            ModulaDeliveredStickerView(sticker: sticker, client: client)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(sticker.label) sticker")
                    }
                }
            }
        case "mascots":
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(ModulaMascotKind.roster) { kind in
                    let locked = !MascotEntitlements.canUse(kind)
                    Button {
                        if locked { premiumKind = kind; HapticEngine.shared.play(.lightImpact) }
                        else { pickSticker(ModulaLocalSticker(kind: .mascot, value: kind.rawValue).asSticker) }
                    } label: {
                        ModulaMascotSticker(kind: kind, size: 70)
                            .opacity(locked ? 0.55 : 1)
                            .overlay(alignment: .topTrailing) {
                                if kind.isPremium { MascotPremiumBadge(locked: locked, compact: true).offset(x: 4, y: -4) }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(kind.name) sticker\(locked ? ", Premium" : "")")
                    .contextMenu { if !locked { Button("Send") { pickSticker(ModulaLocalSticker(kind: .mascot, value: kind.rawValue).asSticker) } } } preview: {
                        ModulaMascotSticker(kind: kind, size: 180).padding(ModulaSpacing.sm)
                    }
                }
            }
        case "mine":
            VStack(alignment: .leading, spacing: 10) {
                Button { creatingPack = true } label: {
                    Label("New sticker pack", systemImage: "plus").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, ModulaSpacing.md).frame(height: 44).frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.modulaOnPrimary)
                .background(Capsule().fill(Color.modulaPrimaryFill))
                ForEach(custom.packs) { pack in
                    HStack {
                        Text(pack.emoji.prefix(5).joined()).font(.title3)
                        VStack(alignment: .leading) {
                            Text(pack.title).font(.subheadline.weight(.semibold))
                            Text(pack.emoji.count == 1 ? "1 sticker" : "\(pack.emoji.count) stickers").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { editingPack = pack } label: { Image(systemName: "pencil").frame(width: 36, height: 36) }
                            .buttonStyle(.plain).modulaGlass(in: Circle())
                            .accessibilityLabel("Edit \(pack.title)")
                        Button(role: .destructive) { custom.delete(pack) } label: { Image(systemName: "trash").frame(width: 36, height: 36) }
                            .buttonStyle(.plain).foregroundStyle(.red).modulaGlass(in: Circle())
                            .accessibilityLabel("Delete \(pack.title)")
                    }
                    .padding(10)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
                }
                if custom.packs.isEmpty {
                    Text("Make your own packs from any emoji. They’re saved on this device and send as stickers in comments.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        default:
            if selected.hasPrefix("custom."), let pack = custom.packs.first(where: { "custom.\($0.id)" == selected }) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(pack.emoji, id: \.self) { emoji in
                        stickerButton(ModulaLocalSticker(kind: .emoji, value: emoji)) { ModulaStickerView(emoji: emoji, size: 64) }
                    }
                }
            } else if let pack = packs.first(where: { $0.id == selected }) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(pack.stickers) { sticker in
                        Button { pickSticker(sticker) } label: {
                            ModulaDeliveredStickerView(sticker: sticker, client: client)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(sticker.label) sticker")
                        .contextMenu { Button("Send") { pickSticker(sticker) } } preview: { ModulaStickerView(emoji: sticker.emoji, size: 180).padding(ModulaSpacing.sm) }
                    }
                }
            } else if failed {
                HStack {
                    Text("Couldn’t load the Modula packs.").font(.footnote).foregroundStyle(.secondary)
                    Button("Retry") { Task { await load() } }.font(.footnote.weight(.semibold))
                }
            }
        }
    }

    private func stickerButton<V: View>(_ sticker: ModulaLocalSticker, @ViewBuilder label: () -> V) -> some View {
        Button { pickSticker(sticker.asSticker) } label: { label() }
            .buttonStyle(.plain)
            .accessibilityLabel("\(sticker.label) sticker")
    }

    private func load() async {
        failed = false
        loading = true
        do { packs = try await ModulaStickerCatalog.packs(client: client) } catch { failed = true }
        loading = false
    }
}

/// A first-party sticker: a large emoji on a soft glass disc with a die-cut white outline.
struct ModulaStickerView: View {
    let emoji: String
    var size: CGFloat = 96
    var body: some View {
        Text(emoji)
            .font(.system(size: size * 0.62))
            .shadow(color: .white, radius: 0, x: 1.5, y: 1.5)
            .shadow(color: .white, radius: 0, x: -1.5, y: -1.5)
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            .frame(width: size, height: size)
            // No circle: big-emoji comments render as just the emoji.
    }
}

// MARK: - GIFs

struct ModulaGifPicker: View {
    var repository: GreenfieldGifRepository
    var onPick: (ModulaGif) -> Void
    var onAlternative: ((ModulaComposerMediaPanel.PanelTab) -> Void)? = nil

    @State private var query = ""
    @State private var items: [ModulaGif] = []
    @State private var nextOffset: Int?
    @State private var state: LoadState = .idle
    @State private var showingFavourites = false
    @State private var favourites = ModulaGifFavourites.shared

    enum LoadState: Equatable { case idle, loading, loaded, notConfigured, failed(String) }

    private static let categories = ["Trending", "Reactions", "LOL", "Love", "Happy", "Sad", "Celebrate", "Thumbs up", "Wow", "Yes", "No", "Thank you", "Hello"]

    var body: some View {
        VStack(spacing: 10) {
            ModulaGlassSearchField(prompt: "Search GIPHY", text: $query).padding(.horizontal, ModulaSpacing.sm)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("★ Favourites", active: showingFavourites) { showingFavourites = true }
                    ForEach(Self.categories, id: \.self) { category in
                        let active = !showingFavourites && (category == "Trending" ? query.isEmpty : query.caseInsensitiveCompare(category) == .orderedSame)
                        chip(category, active: active) {
                            showingFavourites = false
                            query = category == "Trending" ? "" : category
                        }
                    }
                }
                // Room for the glass rim and selected tint so nothing is clipped.
                .padding(.vertical, 5)
            }
            .contentMargins(.horizontal, 12, for: .scrollContent)
            .scrollClipDisabled()
            .modulaHorizontalEdgeFade()
            .frame(height: 44)
            content
        }
        .task(id: query) {
            if !query.isEmpty { showingFavourites = false; try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            await load(reset: true)
        }
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 14).frame(height: 32)
                .foregroundStyle(active ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
        .background {
            // Selection only: the chips float on the panel with no pill behind them.
            if active { Capsule().fill(Color.accentColor.opacity(0.18)) }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        if showingFavourites {
            if favourites.items.isEmpty {
                emptyState(symbol: "star", title: "No favourite GIFs yet", message: "Touch and hold any GIF and choose Favourite to keep it here.")
            } else {
                grid(favourites.items, paging: false)
            }
        } else {
            switch state {
            case .notConfigured:
                emptyState(symbol: "play.square.stack", title: "GIFs are taking a nap", message: "GIF search isn’t switched on for this server yet. Stickers and emoji work right now.", alternatives: true)
                    .accessibilityIdentifier("composer.gifs.unconfigured")
            case .failed(let message):
                emptyState(symbol: "wifi.exclamationmark", title: "Couldn’t load GIFs", message: message, alternatives: true, retry: true)
            default:
                if state == .loaded && items.isEmpty {
                    emptyState(symbol: "magnifyingglass", title: "No GIFs for “\(query)”", message: "Try another word, or send a sticker instead.", alternatives: true)
                } else {
                    grid(items, paging: true)
                }
            }
        }
    }

    /// Two-column masonry: each GIF keeps its aspect ratio; columns are balanced by height.
    private func masonry(_ gifs: [ModulaGif]) -> [[ModulaGif]] {
        var columns: [[ModulaGif]] = [[], []]
        var heights: [CGFloat] = [0, 0]
        for gif in gifs {
            let ratio = CGFloat(gif.height ?? 1) / CGFloat(max(gif.width ?? 1, 1))
            let i = heights[0] <= heights[1] ? 0 : 1
            columns[i].append(gif)
            heights[i] += min(max(ratio, 0.5), 1.8)
        }
        return columns
    }

    private func grid(_ gifs: [ModulaGif], paging: Bool) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: ModulaSpacing.xxs) {
                ForEach(Array(masonry(gifs).enumerated()), id: \.offset) { _, column in
                    LazyVStack(spacing: ModulaSpacing.xxs) {
                        ForEach(column) { gif in
                            gifCell(gif, paging: paging)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            if paging && state == .loading { ProgressView().padding() }
            Text("Powered by GIPHY").font(.caption2).foregroundStyle(.tertiary).padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func gifCell(_ gif: ModulaGif, paging: Bool) -> some View {
        let ratio = min(max(CGFloat(gif.height ?? 1) / CGFloat(max(gif.width ?? 1, 1)), 0.5), 1.8)
        return Button { onPick(gif) } label: {
                        ModulaAnimatedRemoteImage(url: gif.previewURL)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1 / ratio, contentMode: .fill)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if favourites.contains(gif) {
                                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow).padding(5)
                                        .shadow(radius: 2)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(gif.title ?? "GIF")
                    .contextMenu {
                        Button(favourites.contains(gif) ? "Remove from favourites" : "Favourite",
                               systemImage: favourites.contains(gif) ? "star.slash" : "star") { favourites.toggle(gif) }
                    }
                    .onAppear {
                        if paging, gif.id == items.last?.id, nextOffset != nil { Task { await load(reset: false) } }
                    }
    }

    private func emptyState(symbol: String, title: String, message: String, alternatives: Bool = false, retry: Bool = false) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 60, height: 60)
                    .modulaGlass(in: Circle(), interactive: false, specular: true)
                    // Find 109: an empty picker is not an ongoing state, so
                    // no repeating pulse (it also ignored Reduce Motion).
                Text(title).font(.headline)
                Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if retry {
                    Button("Try again") { Task { await load(reset: true) } }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, ModulaSpacing.md).frame(height: 36)
                        .modulaGlass(in: Capsule())
                }
                if alternatives, let onAlternative {
                    HStack(spacing: ModulaSpacing.xs) {
                        ForEach(ModulaAnimatedSticker.Style.allCases.prefix(4)) { style in
                            ModulaAnimatedSticker(style: style, size: 52)
                        }
                    }
                    .padding(.top, ModulaSpacing.hairline)
                    HStack(spacing: ModulaSpacing.xs) {
                        Button { onAlternative(.builtIn(.stickers)) } label: {
                            Label("Stickers", systemImage: "seal").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 36)
                        }
                        .buttonStyle(.plain).modulaGlass(in: Capsule(), tint: .accentColor)
                        Button { onAlternative(.builtIn(.emoji)) } label: {
                            Label("Emoji", systemImage: "face.smiling").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 36)
                        }
                        .buttonStyle(.plain).modulaGlass(in: Capsule())
                        Button { onAlternative(.builtIn(.kaomoji)) } label: {
                            Text("(◕‿◕)").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 36)
                        }
                        .buttonStyle(.plain).modulaGlass(in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, ModulaSpacing.lg)
            .padding(.vertical, ModulaSpacing.sm)
        }
    }

    private func load(reset: Bool) async {
        guard state != .loading || reset else { return }
        let offset = reset ? 0 : (nextOffset ?? 0)
        state = .loading
        do {
            let result = query.trimmingCharacters(in: .whitespaces).isEmpty
                ? try await repository.trending(offset: offset)
                : try await repository.search(query, offset: offset)
            items = reset ? result.items : items + result.items.filter { gif in !items.contains { $0.id == gif.id } }
            nextOffset = result.nextOffset
            state = .loaded
        } catch ModulaGifError.notConfigured {
            state = .notConfigured
        } catch ModulaGifError.failed(let message) {
            state = .failed(message)
        } catch {
            state = .failed("Try again in a moment.")
        }
    }
}

/// iOS-keyboard-like key press: a soft lift + highlight, with no lingering selection state.
private struct EmojiKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0))
            )
            .scaleEffect(configuration.isPressed ? 1.18 : 1)
            .animation(.spring(response: 0.18, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

extension View {
    /// The shared floating keyboard-replacement presentation for the composer media panel:
    /// chat's geometry — 8pt gap above the composer, 18pt side margins, the panel's own
    /// 28pt corners. Every surface that embeds the panel below its composer uses this,
    /// so chat and comments float identically.
    func modulaFloatingMediaPanel() -> some View {
        self
            .padding(.top, ComposerDockPanelLayout.gap)
            .padding(.horizontal, ComposerDockPanelLayout.horizontalInset)
    }
}
