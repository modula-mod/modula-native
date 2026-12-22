import SwiftUI

/// Settings › Appearance › Engagement & Swipes.
/// Customises the post action row (which real actions, their order, counts,
/// spacing) and what swiping a post left or right does. The preview at the
/// top draws the real icons and layout and follows every change live; it
/// carries no counts, because a preview has no real post behind it.
struct EngagementSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmsReset = false

    private var prefs: EngagementPreferences { .shared }

    var body: some View {
        SettingsScrollCanvas {
            previewCard
            barSection
            actionsSection
            layoutSection
            swipesSection
            resetButton
            Text("Saved on this iPhone, like Custom navigation.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .navigationTitle("Engagement & Swipes")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Reset engagement and swipes?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset to Default", role: .destructive) {
                prefs.reset()
                HapticEngine.shared.play(.selection)
            }
        } message: {
            Text("The action row and post swipes go back to how modula draws them by default.")
        }
    }

    // MARK: Preview

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Preview")
                .font(.caption.weight(.semibold)).tracking(0.6).textCase(.uppercase)
                .foregroundStyle(.secondary).padding(.leading, 16)
            VStack(spacing: 14) {
                if prefs.showBar {
                    EngagementActionRowPreview(actions: prefs.visibleActions, layout: prefs.layout)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    Text("Action bar hidden")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                Divider()
                HStack {
                    swipePreviewChip(direction: "Swipe right", choice: prefs.swipeRight, symbol: "arrow.right")
                    Spacer(minLength: 8)
                    swipePreviewChip(direction: "Swipe left", choice: prefs.swipeLeft, symbol: "arrow.left")
                }
                Text(prefs.showBar ? (prefs.showCounts ? "Counts shown on posts" : "Counts hidden on posts") : " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: prefs.visibleActions)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: prefs.layout)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: prefs.showBar)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(previewLabel)
            .accessibilityIdentifier("engagement.preview")
        }
    }

    private var previewLabel: String {
        let row = prefs.showBar ? "Action bar: " + prefs.visibleActions.map(\.title).joined(separator: ", ") + (prefs.showCounts ? "" : ", counts hidden") : "Action bar hidden"
        return "Preview. \(row). Swipe right: \(prefs.swipeRight.title). Swipe left: \(prefs.swipeLeft.title)."
    }

    private func swipePreviewChip(direction: String, choice: PostSwipeChoice, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(direction).font(.caption).foregroundStyle(.secondary)
                Label(choice.title, systemImage: choice.symbol(saved: false))
                    .font(.subheadline.weight(.semibold))
                    .labelStyle(.titleAndIcon)
            }
        }
    }

    // MARK: Bar

    private var barSection: some View {
        SettingsGroup(title: "Engagement metrics", subtitle: "Counts are the real numbers on each post. Hiding them keeps the buttons.") {
            VStack(spacing: 0) {
                ModulaToggleRow(title: "Show action bar", subtitle: "The row of actions under each post", symbol: "hand.thumbsup",
                                isOn: Binding(get: { prefs.showBar }, set: { prefs.setShowBar($0) }))
                    .accessibilityIdentifier("engagement.showBar")
                SettingsDivider()
                ModulaToggleRow(title: "Show counts", subtitle: "Numbers next to reactions, comments and reposts", symbol: "number",
                                isOn: Binding(get: { prefs.showCounts }, set: { prefs.setShowCounts($0) }))
                    .disabled(!prefs.showBar)
                    .accessibilityIdentifier("engagement.showCounts")
            }
        }
    }

    // MARK: Actions

    private var actionsSection: some View {
        SettingsGroup(title: "Actions", subtitle: "Drag to reorder. Turn an action off to remove it from the row; it stays in the post menu and in VoiceOver actions.") {
            List {
                ForEach(prefs.order) { action in
                    actionRow(action)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                }
                .onMove { source, destination in
                    prefs.move(fromOffsets: source, toOffset: destination)
                    HapticEngine.shared.play(.selection)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .environment(\.editMode, .constant(.active))
            .frame(height: CGFloat(prefs.order.count) * 56 + 8)
            .accessibilityIdentifier("engagement.actions")
        }
    }

    private func actionRow(_ action: PostMetricAction) -> some View {
        let index = prefs.order.firstIndex(of: action) ?? 0
        let count = prefs.order.count
        return HStack(spacing: 12) {
            Image(systemName: action.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(prefs.isVisible(action) ? Color.primary : Color.secondary)
                .frame(width: 28)
            Text(action.title)
                .foregroundStyle(prefs.isVisible(action) ? Color.primary : Color.secondary)
            Spacer(minLength: 8)
            Toggle(action.title, isOn: Binding(get: { prefs.isVisible(action) }, set: { prefs.setVisible(action, $0) }))
                .labelsHidden()
                .toggleStyle(SettingsHapticToggleStyle())
                .accessibilityIdentifier("engagement.action.\(action.rawValue)")
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Move up") {
            if index > 0 { prefs.move(action, by: -1) }
        }
        .accessibilityAction(named: "Move down") {
            if index < count - 1 { prefs.move(action, by: 1) }
        }
    }

    // MARK: Layout

    private var layoutSection: some View {
        SettingsGroup(title: "Spacing") {
            ModulaSegmentedControl(
                segments: PostMetricLayout.allCases.map { .init(id: $0, title: $0.title) },
                selection: Binding(get: { prefs.layout }, set: { prefs.setLayout($0) })
            )
            .padding(12)
            .accessibilityLabel("Spacing")
            .disabled(!prefs.showBar)
            .accessibilityIdentifier("engagement.layout")
        }
    }

    // MARK: Swipes

    private var swipesSection: some View {
        SettingsGroup(title: "Post swipes", subtitle: "Swipe a post sideways in the feed. Posts with several photos or videos keep their own paging.") {
            VStack(spacing: 0) {
                swipePicker(title: "Swipe right", symbol: "arrow.right",
                            selection: Binding(get: { prefs.swipeRight }, set: { prefs.setSwipeRight($0) }),
                            id: "engagement.swipeRight")
                SettingsDivider()
                swipePicker(title: "Swipe left", symbol: "arrow.left",
                            selection: Binding(get: { prefs.swipeLeft }, set: { prefs.setSwipeLeft($0) }),
                            id: "engagement.swipeLeft")
            }
        }
    }

    private func swipePicker(title: String, symbol: String, selection: Binding<PostSwipeChoice>, id: String) -> some View {
        HStack(spacing: 12) {
            SettingsIconTile(symbol: symbol)
            Text(title)
            Spacer(minLength: 8)
            Picker(title, selection: selection) {
                ForEach(PostSwipeChoice.allCases) { choice in
                    Label(choice.title, systemImage: choice.symbol(saved: false)).tag(choice)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier(id)
        }
        .frame(minHeight: 52)
    }

    private var resetButton: some View {
        Button(role: .destructive) { confirmsReset = true } label: {
            Text("Reset to Default")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
        .disabled(prefs.isDefault)
        .accessibilityIdentifier("engagement.reset")
    }
}

extension PostSwipeChoice {
    /// The cue icon for this choice. Save flips to the filled-slash
    /// bookmark when the post is already saved, as it always has.
    func symbol(saved: Bool) -> String {
        switch self {
        case .off: "nosign"
        case .save: saved ? "bookmark.slash.fill" : "bookmark.fill"
        case .share: "square.and.arrow.up"
        case .react: "heart.fill"
        case .comment: "bubble.right.fill"
        case .repost: "arrow.2.squarepath"
        case .copyLink: "link"
        }
    }

    func cueTitle(saved: Bool) -> String {
        self == .save && saved ? "Unsave" : title
    }

    /// Cue colour. Save stays orange and Share keeps the accent, as before.
    func tint(accent: Color) -> Color {
        switch self {
        case .off: .secondary
        case .save: .orange
        case .share: accent
        case .react: Color(red: 1, green: 0.27, blue: 0.4)
        case .comment: .blue
        case .repost: .green
        case .copyLink: .indigo
        }
    }
}

/// The action row as the feed draws it, with icons only.
struct EngagementActionRowPreview: View {
    let actions: [PostMetricAction]
    let layout: PostMetricLayout

    var body: some View {
        HStack(spacing: 0) {
            switch layout {
            case .compact:
                ForEach(actions) { icon($0) }
                Spacer(minLength: 0)
            case .even:
                ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                    if index > 0 { Spacer(minLength: 0) }
                    icon(action)
                }
            case .split:
                let split = EngagementRowSplit.index(count: actions.count)
                ForEach(Array(actions.prefix(split))) { icon($0) }
                Spacer(minLength: 0)
                ForEach(Array(actions.suffix(actions.count - split))) { icon($0) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func icon(_ action: PostMetricAction) -> some View {
        Image(systemName: action.symbol)
            .font(.system(size: action == .react ? 19 : 17, weight: action == .react ? .semibold : .medium))
            .foregroundStyle(Color.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 2)
    }
}

/// Where the default split row breaks: the last two actions sit on the right.
enum EngagementRowSplit {
    static func index(count: Int) -> Int { max(count - 2, 0) }
}
