import SwiftUI

struct ContextCatalogPage: View {
    @State private var latestAction = "None"
    @State private var previewPresented = false

    private var actions: [ModulaContextAction] {
        [
            .init(id: "save", title: "Save", systemImage: "bookmark"),
            .init(id: "disabled", title: "Unavailable", systemImage: "lock", role: .disabled),
            .init(
                id: "more",
                title: "More",
                systemImage: "ellipsis.circle",
                children: [
                    .init(id: "copy", title: "Copy", systemImage: "doc.on.doc"),
                    .init(id: "delete", title: "Delete", systemImage: "trash", role: .destructive)
                ]
            )
        ]
    }

    private var groups: [ModulaContextActionGroup] {
        [
            .init(id: "organize", title: "Organize", actions: [
                .init(id: "pin", title: "Pin", systemImage: "pin"),
                .init(id: "move", title: "Move", systemImage: "folder")
            ]),
            .init(id: "manage", title: "Manage", actions: [
                .init(id: "mute", title: "Mute", systemImage: "bell.slash"),
                .init(id: "remove", title: "Remove", systemImage: "trash", role: .destructive)
            ])
        ]
    }

    private var longActions: [ModulaContextAction] {
        (1...7).map {
            .init(id: "long-\($0)", title: "Long-content action \($0)", systemImage: "list.number")
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: ModulaSpacing.md) {
                CatalogLabSection(title: "Simple Context Menu", note: "Long press. VoiceOver exposes the same actions.") {
                    Text("Latest action: \(latestAction)").font(.caption).foregroundStyle(.secondary)
                    Text("Long-press this source")
                        .frame(maxWidth: .infinity, minHeight: 88)
                        .background(TintShapeStyle().opacity(0.12), in: RoundedRectangle(cornerRadius: ModulaRadius.tile))
                        .modulaContextMenu(actions: actions) { latestAction = $0.title }
                }
                CatalogLabSection(title: "Context Menu + Preview") {
                    Button("Open preview") { previewPresented = true }
                        .buttonStyle(.modulaPrimary)
                    Text("The preview uses the shared overlay host and elevated Modula material.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                CatalogLabSection(title: "Context Menu + Groups") {
                    ModulaContextMenu(actions: [], groups: groups, onSelect: { latestAction = $0.title }) {
                        Label("Open grouped actions", systemImage: "square.grid.2x2")
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    }
                }
                CatalogLabSection(
                    title: "Long Content + Edge Placement",
                    note: "Long-press the bottom source, scrub the action list, or dismiss interactively. Reduce Motion substitutes opacity transitions."
                ) {
                    ModulaContextHost(
                        actions: longActions,
                        placement: .bottom,
                        dismissBehavior: .interactive,
                        onSelect: { latestAction = $0.title }
                    ) {
                        Label("Edge source", systemImage: "hand.tap")
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                            .background(TintShapeStyle().opacity(0.12), in: RoundedRectangle(cornerRadius: ModulaRadius.control))
                    } preview: {
                        Text("A deliberately longer preview verifies wrapping, Dynamic Type, bottom-edge placement, and bounded actions without clipping.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minHeight: 360)
                }
            }.padding()
        }
        .modulaOverlay(isPresented: $previewPresented, presentation: .modal) {
            VStack(alignment: .leading, spacing: 14) {
                Label("Elevated preview", systemImage: "sparkles")
                    .font(.headline)
                Text("Untrusted content never receives authority from presentation context.")
                    .font(.body)
                Button("Dismiss") { previewPresented = false }
            }
            .padding(20)
            .frame(maxWidth: 320)
            .modulaMaterial(.floating, in: RoundedRectangle(cornerRadius: ModulaRadius.large), depth: .overlay)
        }
        .navigationTitle("Context")
        .settingsCatalogChrome()
    }
}

struct ReactionsCatalogPage: View {
    enum Reaction: String, CaseIterable, Hashable, Sendable { case like, love, celebrate, insight, laugh, surprise }
    @State private var selection: Reaction? = .love
    @State private var compact = false
    @State private var counts = true

    private var items: [ModulaReactionItem<Reaction>] {
        Reaction.allCases.map { reaction in
            ModulaReactionItem(
                id: reaction,
                title: reactionName(reaction),
                systemImage: reactionSymbol(reaction),
                count: counts ? (reaction == .love ? 24 : 3) : nil
            )
        }
    }

    var body: some View {
        Form {
            Section("Lab") {
                Toggle("Compact", isOn: $compact)
                Toggle("Counts", isOn: $counts)
                Text("Selected: \(selection.map(reactionName) ?? "None")")
            }
            Section("Tap, press, and drag") {
                ModulaReactionBar(
                    items: items,
                    selectedID: selection,
                    compact: compact,
                    maximumVisibleItems: 5,
                    onSelect: { selection = $0 },
                    onOverflow: { selection = .surprise }
                )
                    .padding(.vertical, ModulaSpacing.sm)
                Text("Drag horizontally across reactions, then release to commit. VoiceOver users can select each reaction as a button.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Reactions")
        .settingsCatalogChrome()
    }

    private func reactionName(_ reaction: Reaction) -> String {
        switch reaction {
        case .like: "Like"; case .love: "Love"; case .celebrate: "Celebrate"
        case .insight: "Insightful"; case .laugh: "Laugh"; case .surprise: "Surprise"
        }
    }

    private func reactionSymbol(_ reaction: Reaction) -> String {
        switch reaction {
        case .like: "hand.thumbsup"; case .love: "heart"; case .celebrate: "party.popper"
        case .insight: "lightbulb"; case .laugh: "face.smiling"; case .surprise: "exclamationmark.bubble"
        }
    }
}

struct OverlaysCatalogPage: View {
    @State private var modal = false
    @State private var bottom = false
    @State private var floating = false

    var body: some View {
        List {
            Section("Presentations") {
                Button("Modal overlay") { modal = true }
                Button("Bottom overlay") { bottom = true }
                Button("Floating overlay") { floating = true }
            }
            Section("Contract") {
                Text("The host owns z-order, background, focus, interactive dismissal, safe-area behavior, and reduced-motion transitions—not navigation.")
            }
        }
        .modulaOverlay(isPresented: $modal, presentation: .modal) { overlayCard("Modal", binding: $modal) }
        .modulaOverlay(isPresented: $bottom, presentation: .bottom) { overlayCard("Bottom", binding: $bottom).padding() }
        .modulaOverlay(isPresented: $floating, presentation: .floating) { overlayCard("Floating", binding: $floating) }
        .navigationTitle("Overlays")
        .settingsCatalogChrome()
    }

    private func overlayCard(_ title: String, binding: Binding<Bool>) -> some View {
        VStack(spacing: ModulaSpacing.sm) {
            Image(systemName: "square.stack.3d.up").font(.largeTitle)
            Text(title).font(.headline)
            Button("Close") { binding.wrappedValue = false }
        }
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: 300)
        .modulaMaterial(.floating, in: RoundedRectangle(cornerRadius: ModulaRadius.large), depth: .overlay)
    }
}

struct SheetsCatalogPage: View {
    @State private var sheetPresented = false
    @State private var detent: ModulaSheetDetent = .medium
    @State private var sizingIndex = 0
    @State private var saveCount = 0
    @State private var scrollable = false
    @State private var dismissible = true
    @State private var backgroundInteraction = false
    @State private var morphPresented = false

    /// The sizings the lab exercises, in picker order.
    private static let sizingOptions: [(label: String, sizing: ModulaSheetSizing)] = [
        ("Content", .content()),
        ("Content · capped at medium", .content(maxHeight: .medium)),
        ("Form", .form),
        ("Card", .card),
        ("Full", .full),
        ("Custom · compact/medium/large", .custom([.compact, .medium, .large])),
    ]

    private var sizing: ModulaSheetSizing { Self.sizingOptions[sizingIndex].sizing }
    private var sizingLabel: String { Self.sizingOptions[sizingIndex].label }

    var body: some View {
        ModulaMorphSheetHost(isPresented: $morphPresented) {
            Form {
                Section("Lab") {
                    Picker("Sizing", selection: $sizingIndex) {
                        ForEach(Self.sizingOptions.indices, id: \.self) { Text(Self.sizingOptions[$0].label).tag($0) }
                    }
                    .accessibilityIdentifier("sheet.sizing.picker")
                    Toggle("Scrollable content", isOn: $scrollable)
                    Toggle("Dismissible", isOn: $dismissible)
                    Toggle("Background interaction", isOn: $backgroundInteraction)
                }
                Section("Examples") {
                    Button("Present sheet") { sheetPresented = true }
                        .buttonStyle(.modulaPrimary)
                    Text("The sheet sizes to its content; the Save action in its header is the shared primary-action slot.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Use the floating source button to exercise the connected morph path — morph lives in ModulaMorphSheetHost, not in a system sheet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Sizing rules") {
                    Text("Content — plain non-greedy VStacks only; the sheet measures the content and clamps it to maxHeight. Greedy containers (NavigationStack, List, Form, ScrollView, Spacer) cannot be measured.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Card — short cards (pickers, confirmations); measured like content but capped at medium.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Form — NavigationStack, List, Form and ScrollView sheets; always [.medium, .large]. A short form still opens at medium — that is the rule, not a bug.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Full — editors, galleries and media; always [.large].")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Custom — escape hatch only, and the call site must carry a comment saying why the standard sizings do not fit.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Small phones & accessibility sizes — the .compact detent drops below 750 pt height and at accessibility Dynamic Type sizes; the component owns this, call sites must not re-implement it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } source: {
            Label("Morph", systemImage: "sparkles")
                .font(.headline)
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .background(.tint, in: Capsule())
                .foregroundStyle(.white)
        } sheet: {
            VStack(spacing: 0) {
                ModulaSheetHeader("Morphing Sheet", subtitle: "Grows from the floating button")
                SheetCatalogContent(scrollable: scrollable, saveCount: saveCount)
            }
        }
        .sheet(isPresented: $sheetPresented) {
            Group {
                ModulaSheet(
                    sizing: sizing,
                    selectedDetent: $detent,
                    title: "Sheet Lab",
                    subtitle: sizingLabel,
                    primaryAction: .init("Save") { saveCount += 1 },
                    dismissible: dismissible,
                    backgroundInteractionEnabled: backgroundInteraction
                ) {
                    SheetCatalogContent(scrollable: scrollable, saveCount: saveCount)
                }
            }
            .modulaSheetStyle()
        }
        .navigationTitle("Sheets")
        .settingsCatalogChrome()
    }
}

/// The sheet body for both the system-sheet and the morph-host demos. The
/// component owns the handle and header, so this is content only — and the
/// non-scrollable variant is intrinsically sized (no Spacer), so `.content`
/// sizing can be seen working: the sheet is exactly this tall.
private struct SheetCatalogContent: View {
    let scrollable: Bool
    var saveCount = 0
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if saveCount > 0 {
                Text("Saved \(saveCount) time\(saveCount == 1 ? "" : "s") via the header action.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if scrollable {
                ScrollView {
                    LazyVStack { ForEach(1...30, id: \.self) { Text("Scrollable row \($0)").frame(maxWidth: .infinity, alignment: .leading).padding() } }
                }
            } else {
                Text("Three short rows, a text field, nothing else — the sheet ends here.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Second row")
                Text("Third row")
                TextField("Keyboard avoidance test", text: $text)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(ModulaSpacing.md)
    }
}
