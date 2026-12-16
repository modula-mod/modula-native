import SwiftUI

// MARK: - Showcase shelf

/// Your three favourite Moliboos, shown on your own profile.
///
/// Greenfield has no profile-showcase field yet, so the picks are stored on this device and only shown
/// on your own profile, with an honest footnote. Nothing is invented for other people's profiles.
/// Psychology: self-presentation / IKEA effect (curating your shelf makes the profile feel like yours),
/// and three slots keep the choice small (Hick's law).
enum ProfileShowcaseStore {
    static let key = "profile.showcase.moliboos"
    static let slots = 3

    static func decode(_ raw: String) -> [ModulaMascotKind] {
        raw.split(separator: ",").compactMap { ModulaMascotKind(rawValue: String($0)) }.filter(MascotEntitlements.canUse)
    }

    static func encode(_ kinds: [ModulaMascotKind]) -> String {
        kinds.prefix(slots).map(\.rawValue).joined(separator: ",")
    }
}

struct ProfileShowcaseShelf: View {
    @AppStorage(ProfileShowcaseStore.key) private var raw = ""
    @Environment(AppEnvironment.self) private var app
    @State private var editing = false

    private var picks: [ModulaMascotKind] { ProfileShowcaseStore.decode(raw) }

    var body: some View {
        Group {
            if picks.isEmpty {
                // One honest row when nothing is picked, not three
                // big empty cards and a device footnote taking a
                // screen of the identity (2026-12-15 video).
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Showcase").font(.subheadline.weight(.semibold))
                        Text("Add your favourite Moliboos")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Add") { editing = true }
                        .buttonStyle(.modulaSecondary)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .accessibilityIdentifier("profile.showcase.edit")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
            } else {
                filled
            }
        }
        .sheet(isPresented: $editing) {
            Group {
                ModulaSheet(sizing: .form) {
                    ProfileShowcasePicker(selection: Binding(
                        get: { picks },
                        set: { raw = ProfileShowcaseStore.encode($0) }
                    ))
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.showcase")
    }

    private var filled: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                ModulaSectionHeader(title: "Showcase", subtitle: "Your favourite Moliboos")
                Button(picks.isEmpty ? "Add" : "Edit") {
                    editing = true
                }
                .buttonStyle(.modulaSecondary)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("profile.showcase.edit")
            }
            HStack(spacing: 10) {
                ForEach(0..<ProfileShowcaseStore.slots, id: \.self) { index in
                    slot(index < picks.count ? picks[index] : nil)
                }
            }
            Label("Saved on this device for now", systemImage: "iphone")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Showcase is saved on this device until identities can sync it")
        }
    }

    @ViewBuilder private func slot(_ kind: ModulaMascotKind?) -> some View {
        let shape = RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
        Button { editing = true } label: {
            VStack(spacing: ModulaSpacing.xxs) {
                if let kind {
                    MolibooEmptyArt(kind: kind, mood: .idle, size: 24, animated: false)
                        .frame(height: 52)
                    Text(kind.name).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                } else {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(height: 52)
                    Text("Empty slot").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .modulaGlass(in: shape, interactive: true)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel(kind.map { "Showcase: \($0.name)" } ?? "Empty showcase slot")
    }
}

/// Pick up to three Moliboos. Premium kinds are listed with a lock and cannot be picked unless entitled.
struct ProfileShowcasePicker: View {
    @Binding var selection: [ModulaMascotKind]
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ModulaMascotKind.allCases) { kind in
                        cell(kind)
                    }
                }
                .padding(ModulaSpacing.md)
            }
            .modulaCanvas()
            .navigationTitle("Showcase \(selection.count)/\(ProfileShowcaseStore.slots)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .padding(.horizontal, ModulaSpacing.sm)
                        .modulaPrimaryCTA()
                }
            }
        }
    }

    private func cell(_ kind: ModulaMascotKind) -> some View {
        let usable = MascotEntitlements.canUse(kind)
        let index = selection.firstIndex(of: kind)
        let shape = RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
        return Button { toggle(kind) } label: {
            VStack(spacing: ModulaSpacing.xxs) {
                MolibooEmptyArt(kind: kind, mood: index != nil ? .happy : .idle, size: 22, animated: false)
                    .frame(height: 48)
                    .opacity(usable ? 1 : 0.35)
                Text(kind.name).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, ModulaSpacing.xs)
            .modulaGlass(in: shape, interactive: usable, tint: index != nil ? app.appearance.liveAccent.opacity(0.22) : nil)
            .overlay(alignment: .topTrailing) {
                if let index {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(app.appearance.liveAccent))
                        .padding(6)
                } else if !usable {
                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary).padding(ModulaSpacing.xs)
                }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .disabled(!usable)
        .accessibilityLabel(usable ? kind.name : "\(kind.name), Premium")
        .accessibilityAddTraits(index != nil ? .isSelected : [])
    }

    private func toggle(_ kind: ModulaMascotKind) {
        HapticEngine.shared.play(.selection)
        withAnimation(ModulaSurfaceMotion.animation(reduce: ModulaEffectGate.reduceMotion(systemReduceMotion))) {
            if let i = selection.firstIndex(of: kind) {
                selection.remove(at: i)
            } else if selection.count < ProfileShowcaseStore.slots {
                selection.append(kind)
            } else {
                selection.removeFirst()
                selection.append(kind)
            }
        }
    }
}

// MARK: - Progression (flagged)

/// Profile progression as Greenfield would serve it. There is no producer yet, so the profile passes
/// `nil` and nothing renders; the `profile.progression` flag also keeps it off.
struct ProfileProgression: Hashable, Sendable {
    struct Badge: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let symbol: String
        let earnedAt: Date?
    }
    let level: Int
    /// 0...1 progress to the next level.
    let progress: Double
    let badges: [Badge]
}

struct ProfileProgressionCard: View {
    let progression: ProfileProgression
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var shown = false

    var body: some View {
        let accent = app.appearance.liveAccent
        let calm = ModulaEffectGate.reduceMotion(systemReduceMotion)
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(accent.opacity(0.18), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: shown || calm ? progression.progress : 0)
                    .stroke(accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(progression.level)").font(.headline.monospacedDigit())
            }
            .frame(width: 54, height: 54)
            .accessibilityElement()
            .accessibilityLabel("Level \(progression.level), \(Int(progression.progress * 100)) percent to next level")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.xs) {
                    ForEach(progression.badges) { badge in
                        Label(badge.title, systemImage: badge.symbol)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).frame(height: 30)
                            .modulaGlass(in: Capsule(), interactive: false)
                            .opacity(badge.earnedAt == nil ? 0.45 : 1)
                    }
                }
            }
            .modulaHorizontalRail()
            .spatialGesturePriority()
        }
        .padding(ModulaSpacing.sm)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
        .onAppear { withAnimation(calm ? nil : .spring(response: 0.8, dampingFraction: 0.9)) { shown = true } }
    }
}

// MARK: - Identity widgets (show, hide and reorder)

/// The optional blocks above the identity tabs, in the order the
/// identity has always shown them. Honest kinds: posting activity,
/// showcase, featured modules, pinned posts, highlights and links
/// are content widgets; Creator Studio is a navigation row and Year
/// in Review is an entry card, but both are user-facing blocks in
/// the same stretch of page, so the same editor can show, hide and
/// move them. The identity itself -- chips, counts, actions, the
/// support row and the setup checklist -- is not a widget and never
/// moves. Levels and badges have no producer yet, so they are not
/// offered here: a toggle for something that cannot appear would
/// be a dummy control.
enum IdentityWidget: String, CaseIterable, Identifiable, Sendable {
    case highlights
    case showcase
    case creatorStudio = "creator-studio"
    case yearInReview = "year-in-review"
    case featuredModules = "featured-modules"
    case pinnedPosts = "pinned-posts"
    case postingActivity = "posting-activity"
    case links

    var id: String { rawValue }

    var title: String {
        switch self {
        case .highlights: "Highlights"
        case .showcase: "Showcase"
        case .creatorStudio: "Creator Studio"
        case .yearInReview: "Year in Review"
        case .featuredModules: "Featured modules"
        case .pinnedPosts: "Pinned posts"
        case .postingActivity: "Posting activity"
        case .links: "Links"
        }
    }

    /// When the block can actually appear, said plainly, so a switch
    /// for a block with nothing to show yet never looks broken.
    var detail: String {
        switch self {
        case .highlights: "Shows when you have a story or highlights."
        case .showcase: "Your favourite Moliboos. Only you see this."
        case .creatorStudio: "Create, reply, analytics and earnings. Only you see this row."
        case .yearInReview: "Shows in December, or once a recap exists. Only you see this."
        case .featuredModules: "Shows when this identity has modules."
        case .pinnedPosts: "Shows when you have pinned posts."
        case .postingActivity: "Your last 12 weeks, once there are enough posts."
        case .links: "Shows when this identity has public links."
        }
    }

    var symbol: String {
        switch self {
        case .highlights: "sparkles"
        case .showcase: "heart"
        case .creatorStudio: "chart.line.uptrend.xyaxis"
        case .yearInReview: "calendar"
        case .featuredModules: "shippingbox"
        case .pinnedPosts: "pin"
        case .postingActivity: "square.grid.3x3.fill"
        case .links: "link"
        }
    }
}

/// One identity's chosen widget order and hidden set. Decoding is
/// forgiving by construction: unknown or removed ids are dropped,
/// duplicates keep their first place, and a widget added since the
/// choice was saved appears shown, just after the nearest block
/// that precedes it in the standing order.
struct IdentityWidgetLayout: Equatable, Sendable {
    private(set) var order: [IdentityWidget]
    private(set) var hidden: Set<IdentityWidget>

    init() {
        order = IdentityWidget.allCases
        hidden = []
    }

    init(encoded: String?) {
        let parts = (encoded ?? "").split(separator: "|", omittingEmptySubsequences: false)
        func widgets(_ index: Int) -> [IdentityWidget] {
            guard parts.indices.contains(index) else { return [] }
            var seen: Set<IdentityWidget> = []
            return parts[index].split(separator: ",").compactMap { raw in
                guard let widget = IdentityWidget(rawValue: String(raw)),
                      seen.insert(widget).inserted else { return nil }
                return widget
            }
        }
        var order = widgets(0)
        for (index, widget) in IdentityWidget.allCases.enumerated() where !order.contains(widget) {
            let preceding = IdentityWidget.allCases[..<index].reversed()
                .first { order.contains($0) }
            if let preceding, let place = order.firstIndex(of: preceding) {
                order.insert(widget, at: place + 1)
            } else {
                order.insert(widget, at: 0)
            }
        }
        self.order = order
        hidden = Set(widgets(1))
    }

    var encoded: String {
        let hiddenIDs = order.filter { hidden.contains($0) }.map(\.rawValue)
        return order.map(\.rawValue).joined(separator: ",")
            + "|" + hiddenIDs.joined(separator: ",")
    }

    var visible: [IdentityWidget] { order.filter { !hidden.contains($0) } }

    func isVisible(_ widget: IdentityWidget) -> Bool { !hidden.contains(widget) }

    mutating func setVisible(_ widget: IdentityWidget, _ visible: Bool) {
        if visible { hidden.remove(widget) } else { hidden.insert(widget) }
    }

    /// One step up or down; the ends stay put rather than wrapping.
    mutating func move(_ widget: IdentityWidget, by offset: Int) {
        guard let from = order.firstIndex(of: widget) else { return }
        let to = from + offset
        guard order.indices.contains(to) else { return }
        order.swapAt(from, to)
    }
}

/// Greenfield has no identity-widget route (the Board layout route
/// is the Board's own widgets, a different surface), so the choice
/// is saved on this device, one slot per account and identity, the
/// same shape as the identity shelf choices. It survives relaunch,
/// never leaks to another identity or account, and its prefix is in
/// the account purge. Other people, and this identity on another
/// device, still see the standing order -- the editor says so.
enum IdentityWidgetLayoutStore {
    /// Bumped on every save so an identity already on screen reads
    /// the new choice instead of waiting for a relaunch.
    static let revisionKey = "identity.widgets.revision.v1"

    static func key(account: String?, handle: String) -> String {
        "identity.widgets.v1.\((account ?? "signed-out").lowercased()).\(handle.lowercased())"
    }

    static func load(account: String?, handle: String,
                     defaults: UserDefaults = .standard) -> IdentityWidgetLayout {
        IdentityWidgetLayout(encoded: defaults.string(forKey: key(account: account, handle: handle)))
    }

    static func save(_ layout: IdentityWidgetLayout, account: String?, handle: String,
                     defaults: UserDefaults = .standard) {
        defaults.set(layout.encoded, forKey: key(account: account, handle: handle))
        defaults.set(defaults.integer(forKey: revisionKey) + 1, forKey: revisionKey)
    }
}

/// Speed: scrolling the identity re-runs its body, so the saved
/// choice is read and decoded once per account, identity and
/// revision, never per frame.
final class IdentityWidgetLayoutMemo {
    private var key: String?
    private var cached = IdentityWidgetLayout()

    func layout(account: String?, handle: String, revision: Int) -> IdentityWidgetLayout {
        let key = "\(IdentityWidgetLayoutStore.key(account: account, handle: handle))|\(revision)"
        if key == self.key { return cached }
        cached = IdentityWidgetLayoutStore.load(account: account, handle: handle)
        self.key = key
        return cached
    }
}

/// Edit Identity's widget editor: every block above the tabs, a real
/// switch and real move buttons for each. Changes apply straight
/// away, like the look section, so there is no second save to forget.
/// No size or style options: the blocks have no such model, and a
/// control that does nothing would be a fake.
struct IdentityWidgetEditor: View {
    let account: String?
    let handle: String
    @State private var layout: IdentityWidgetLayout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(account: String?, handle: String) {
        self.account = account
        self.handle = handle
        _layout = State(initialValue: IdentityWidgetLayoutStore.load(account: account, handle: handle))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(
                title: "Identity widgets",
                subtitle: "Choose what shows above your tabs, and in what order. Changes apply straight away.",
                style: .compact)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(layout.order.enumerated()), id: \.element.id) { index, widget in
                    row(widget, index: index)
                    if index < layout.order.count - 1 { Divider() }
                }
            }
            Label("Saved on this iPhone for now. Other people still see the usual order.",
                  systemImage: "iphone")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.edit.widgets")
    }

    @ViewBuilder
    private func row(_ widget: IdentityWidget, index: Int) -> some View {
        let words = VStack(alignment: .leading, spacing: 2) {
            Label(widget.title, systemImage: widget.symbol)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(widget.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        let controls = HStack(spacing: 0) {
            moveButton(widget, by: -1, symbol: "chevron.up",
                       label: "Move \(widget.title) up", enabled: index > 0)
            moveButton(widget, by: 1, symbol: "chevron.down",
                       label: "Move \(widget.title) down",
                       enabled: index < layout.order.count - 1)
            Toggle("", isOn: Binding(
                get: { layout.isVisible(widget) },
                set: { shown in
                    layout.setVisible(widget, shown)
                    save()
                }))
                .labelsHidden()
                .accessibilityLabel("Show \(widget.title)")
                .accessibilityIdentifier("profile.edit.widgets.\(widget.rawValue)")
        }
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) { words; controls }
            } else {
                HStack(spacing: ModulaSpacing.sm) { words; Spacer(minLength: ModulaSpacing.xs); controls }
            }
        }
        .padding(.vertical, ModulaSpacing.xs)
        .frame(minHeight: ModulaLayout.minimumTouch)
    }

    private func moveButton(_ widget: IdentityWidget, by offset: Int, symbol: String,
                            label: String, enabled: Bool) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            layout.move(widget, by: offset)
            save()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.25)
        .accessibilityLabel(label)
    }

    private func save() {
        IdentityWidgetLayoutStore.save(layout, account: account, handle: handle)
    }
}
