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
        case .creatorStudio: "Create, reply and analytics. Only you see this row."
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

// MARK: - Expressive identity and transparent mode
//
// An original modula surface: the cover notch and overlapping image
// the identity already had, a larger name, and cards made only from
// fields this screen already loaded. There is no map, pin, music,
// streak or invented person here. A place is the public words the
// identity itself chose to share, never a device location or a
// coordinate inferred from those words.

enum IdentityLayoutStyle: String, CaseIterable, Identifiable, Sendable {
    case expressive
    case standard

    var id: String { rawValue }
    var title: String { self == .expressive ? "Expressive" : "Standard" }
    var symbol: String { self == .expressive ? "sparkles" : "rectangle" }
}

/// What was actually chosen. Both fields stay optional, so "never
/// chose" is a real state distinct from an explicit Standard: the
/// unset identity gets the new Expressive default, an explicit
/// choice is never migrated away, and switching transparency alone
/// does not silently turn an unset layout into a chosen one.
struct IdentitySurfaceChoice: Equatable, Sendable {
    var layout: IdentityLayoutStyle?
    var transparent: Bool?

    init(layout: IdentityLayoutStyle? = nil, transparent: Bool? = nil) {
        self.layout = layout
        self.transparent = transparent
    }

    init(encoded: String?) {
        let parts = (encoded ?? "").split(separator: "|", omittingEmptySubsequences: false)
        layout = parts.indices.contains(0) ? IdentityLayoutStyle(rawValue: String(parts[0])) : nil
        transparent = parts.indices.contains(1)
            ? (parts[1] == "transparent" ? true : parts[1] == "opaque" ? false : nil)
            : nil
    }

    var encoded: String {
        (layout?.rawValue ?? "") + "|" + (transparent.map { $0 ? "transparent" : "opaque" } ?? "")
    }

    var resolvedLayout: IdentityLayoutStyle { layout ?? .expressive }
    var wantsTransparent: Bool { transparent ?? false }
}

/// Device-local, like the widget order: Greenfield has no identity
/// surface route, so one slot per account and identity on this
/// iPhone, in the account purge. The editor says so plainly.
enum IdentitySurfaceStore {
    static let revisionKey = "identity.surface.revision.v1"

    static func key(account: String?, handle: String) -> String {
        "identity.surface.v1.\((account ?? "signed-out").lowercased()).\(handle.lowercased())"
    }

    static func load(account: String?, handle: String,
                     defaults: UserDefaults = .standard) -> IdentitySurfaceChoice {
        IdentitySurfaceChoice(encoded: defaults.string(forKey: key(account: account, handle: handle)))
    }

    static func save(_ choice: IdentitySurfaceChoice, account: String?, handle: String,
                     defaults: UserDefaults = .standard) {
        defaults.set(choice.encoded, forKey: key(account: account, handle: handle))
        defaults.set(defaults.integer(forKey: revisionKey) + 1, forKey: revisionKey)
    }
}

/// Speed: the identity body asks several times per pass, so the
/// saved choice is read once per account, identity and revision.
final class IdentitySurfaceMemo {
    private var key: String?
    private var cached = IdentitySurfaceChoice()

    func choice(account: String?, handle: String, revision: Int) -> IdentitySurfaceChoice {
        let key = "\(IdentitySurfaceStore.key(account: account, handle: handle))|\(revision)"
        if key == self.key { return cached }
        cached = IdentitySurfaceStore.load(account: account, handle: handle)
        self.key = key
        return cached
    }
}

enum IdentityTransparentPolicy {
    /// Reduce Transparency, system or in-app, always wins.
    static func isActive(requested: Bool, systemReduceTransparency: Bool,
                         inAppReduceTransparency: Bool) -> Bool {
        requested && !systemReduceTransparency && !inAppReduceTransparency
    }

    /// One stop of the canvas scrim over the ambient cover.
    struct ScrimStop: Equatable, Sendable {
        var location: Double
        var opacity: Double
    }

    /// The scrim is a gradient, not a flat wash. A flat 0.78 of
    /// light canvas over a light cover is what Andrei filmed on
    /// 2026-12-17: the whole identity bleached pale, the cover's
    /// colour gone and nothing to show for the mode. The cover
    /// keeps its colour at the top, where the hero's own cover
    /// stands over it; by the name's band the ground is already
    /// four-fifths canvas, and the cards and posts below rest on
    /// nearly the canvas itself, tinted rather than exposed.
    /// Never raw transparency in any band, and increased contrast
    /// brings the whole ground nearly to opaque.
    static func scrimStops(increasedContrast: Bool) -> [ScrimStop] {
        if increasedContrast {
            return [ScrimStop(location: 0, opacity: 0.95),
                    ScrimStop(location: 1, opacity: 0.95)]
        }
        return [ScrimStop(location: 0, opacity: 0.62),
                ScrimStop(location: 0.34, opacity: 0.80),
                ScrimStop(location: 1, opacity: 0.90)]
    }
}

/// Whether the suggested-people rail may mount on an identity at
/// all. Checked before mounting, not while rendering: the rail
/// loads people in its task, so a rail that only hides itself has
/// already fetched. Personalisation off, signed out, somebody
/// else's identity, visitor preview or the Standard layout all
/// mean no mount and therefore no fetch.
enum IdentitySuggestedPeopleGate {
    static func shouldMount(isExpressive: Bool, isOwn: Bool, visitorPreview: Bool,
                            isSignedIn: Bool, personalisationOn: Bool) -> Bool {
        isExpressive && isOwn && !visitorPreview && isSignedIn && personalisationOn
    }
}

/// The place, as the person looking may know it. A non-public
/// place is not a missing place: its owner gets the real words,
/// their visibility and the editor, while everyone else gets
/// exactly what a missing place gives them, so neither the words
/// nor their existence leak. Visitor preview is not the owner
/// here (the cards are handed `isOwn` with preview already
/// excluded, and the preview profile has the field stripped).
enum IdentityPlaceState: Equatable, Sendable {
    case missing
    case shared(String)
    case ownerOnly(label: String, visibility: ProfileVisibility)

    static func make(location: ProfileLocation?, isOwn: Bool) -> IdentityPlaceState {
        guard let location else { return .missing }
        let label = location.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return .missing }
        if ProfileFieldPrivacy.isPublic(location.visibility) { return .shared(label) }
        return isOwn ? .ownerOnly(label: label, visibility: location.visibility) : .missing
    }

    var ownerVisibilityTitle: String? {
        guard case .ownerOnly(_, let visibility) = self else { return nil }
        return visibility == .followers ? "Followers only" : visibility.displayTitle
    }
}

/// The real fields the expressive cards may show, filtered once.
/// Missing data is nil and its card is absent; it is never
/// replaced with a placeholder. The place keeps the distinction
/// above instead of collapsing non-public into missing.
struct IdentityExpressiveContent: Equatable, Sendable {
    var focus: String?
    var placeState: IdentityPlaceState

    /// The publicly shared place only; a non-public one is never this.
    var place: String? {
        if case .shared(let place) = placeState { return place }
        return nil
    }
    var websiteLabel: String?
    var websiteURL: URL?
    var joined: Date?
    var languages: [String]
    var restrictedTitle: String?

    var hasAbout: Bool {
        websiteLabel != nil || joined != nil || !languages.isEmpty || restrictedTitle != nil
    }

    static func make(_ profile: ModulaProfile, isOwn: Bool = false) -> IdentityExpressiveContent {
        var focus: String?
        if let status = profile.focusStatus {
            let text = (status.message ?? status.label)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            // The same rule as the standard chips: a Focus message
            // talking about visibility is not a status.
            if !text.isEmpty, !lower.contains("public"), !lower.contains("private"),
               !lower.contains("sharing") {
                // The same display rule as the standard chips: the one
                // rewordable Focus string goes through IdentityFocusDisplay.
                focus = IdentityFocusDisplay.text(text)
            }
        }
        let placeState = IdentityPlaceState.make(location: profile.location, isOwn: isOwn)
        let website = profile.website.flatMap {
            ProfileFieldPrivacy.isPublic($0.visibility) && $0.url != nil ? $0 : nil
        }
        return IdentityExpressiveContent(
            focus: focus,
            placeState: placeState,
            websiteLabel: website.map { $0.domain ?? $0.label },
            websiteURL: website?.url,
            joined: profile.joinedAt,
            languages: Array(profile.languages.prefix(3)),
            restrictedTitle: profile.visibility.flatMap {
                $0 == .public ? nil : ($0 == .followers ? "Followers only" : $0.displayTitle)
            })
    }
}

/// Transparent mode's ground: this identity's own cover as
/// ambience, under the canvas gradient above. No cover means its
/// own aurora colours, not somebody else's picture. Identity page
/// only; sheets, posts and the rest of modula keep their own
/// surfaces.
///
/// This view may never take part in the page's layout. It first
/// stood as a child of the page ZStack, an unframed
/// `scaledToFill` image: a wide cover filled the screen's height
/// by running far past its width, the ZStack grew to the picture,
/// and the identity itself was carried off with it -- the huge
/// faded cover and the blank page Andrei filmed. The caller puts
/// it in `.background`, and in here the picture is framed to the
/// exact container and clipped, so whatever the cover's shape,
/// the layout is the opaque page's layout, point for point.
struct IdentityTransparentBackground: View {
    let profile: ModulaProfile
    let tint: Color
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var increasedContrast: Bool {
        contrast == .increased || app.appearance.contrastTransparency == .higherContrast
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let url = profile.coverURL {
                    ModulaRemoteImage(url: url, cacheKey: "cover:\(url.path)",
                                      maximumPixelSize: 900) { phase in
                        switch phase {
                        case .success(let image):
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                // Blur takes the picture's detail, not
                                // its colour: a little saturation back,
                                // so the ambience is the cover's own
                                // rather than a grey memory of it.
                                .saturation(1.25)
                                .contrast(1.05)
                                .scaleEffect(1.12)
                                .blur(radius: 30, opaque: true)
                        default:
                            aurora
                        }
                    }
                } else {
                    aurora
                }
                let canvas = ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
                LinearGradient(
                    stops: IdentityTransparentPolicy.scrimStops(
                        increasedContrast: increasedContrast)
                        .map { Gradient.Stop(color: canvas.opacity($0.opacity),
                                             location: $0.location) },
                    startPoint: .top, endPoint: .bottom)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var aurora: some View {
        ModulaAuroraBackground(
            tint: tint,
            secondary: profile.coverColour.flatMap { $0.isEmpty ? nil : Color(hex: $0) },
            intensity: 1)
    }
}

/// The expressive cards, replacing the standard chips and count row
/// rather than repeating them. Connections and sharing are the
/// server's real counts and open the same shelves the count row
/// opened, under the same openable rules; place and about appear
/// only when their fields do.
struct IdentityExpressiveCards: View {
    let profile: ModulaProfile
    let isOwn: Bool
    let tint: Color
    let canOpenPosts: Bool
    let canOpenModules: Bool
    /// The ambient cover is under these cards: their glass is
    /// regular whatever the chosen intensity, and the tinted
    /// place card carries a surface ground, so no card's words
    /// ever fight the picture behind them.
    var transparent = false
    var onPosts: () -> Void
    var onFollowers: () -> Void
    var onFollowing: () -> Void
    var onModules: () -> Void
    var onEdit: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @ModulaLivePalette private var palette

    private var content: IdentityExpressiveContent { .make(profile, isOwn: isOwn) }

    var body: some View {
        let content = content
        VStack(alignment: .leading, spacing: 10) {
            if let focus = content.focus {
                Label {
                    Text(focus).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(.green)
                        .imageScale(.small)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .modulaGlass(in: Capsule(), interactive: false, neverClear: transparent)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Focus, \(focus)")
                .accessibilityIdentifier("profile.expressive.focus")
            }
            if let place = content.place {
                placeCard(place)
            } else if case .ownerOnly(let label, _) = content.placeState {
                ownerPlaceCard(label: label,
                               title: content.placeState.ownerVisibilityTitle ?? "Private")
            } else if isOwn {
                Button {
                    HapticEngine.shared.play(.selection)
                    onEdit()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "signpost.right")
                            .foregroundStyle(tint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Add a place").font(.subheadline.weight(.semibold))
                            Text("Only the words you choose to share. No tracking.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous),
                             interactive: true, neverClear: transparent)
                .accessibilityIdentifier("profile.expressive.addPlace")
            }
            LazyVGrid(
                columns: dynamicTypeSize.isAccessibilitySize
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10) {
                connectionsCard
                sharingCard
            }
            if content.hasAbout {
                aboutCard(content)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.expressive")
    }

    private func placeCard(_ place: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "signpost.right.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(place)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(isOwn ? "The place you chose to share" : "The place they chose to share")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .trailing) {
                // A tint wash alone was a ground only while the
                // canvas stood behind it; over the ambient cover
                // the card carries its own.
                if transparent { palette.surface.opacity(0.85) }
                LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.05)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().strokeBorder(tint.opacity(0.22), lineWidth: 1.5)
                    .frame(width: 110, height: 110).offset(x: 34)
                Circle().strokeBorder(tint.opacity(0.14), lineWidth: 1.5)
                    .frame(width: 66, height: 66).offset(x: 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile.expressive.place")
    }

    /// The owner's own non-public place: the real words and who
    /// may see them, opening the same editor "Add a place" opens.
    /// Never the add prompt, which would claim there is no place.
    private func ownerPlaceCard(label: String, title: String) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            onEdit()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "signpost.right")
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Label(title, systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous),
                     interactive: true, neverClear: transparent)
        .accessibilityLabel("Your place, \(label), \(title)")
        .accessibilityHint("Opens Edit Identity")
        .accessibilityIdentifier("profile.expressive.ownerPlace")
    }

    private var connectionsCard: some View {
        card(title: "Connections", symbol: "person.2") {
            count(profile.followerCount,
                  label: profile.followerCount == 1 ? "follower" : "followers",
                  openable: true, action: onFollowers)
            count(profile.followingCount, label: "following",
                  openable: true, action: onFollowing)
        }
    }

    private var sharingCard: some View {
        card(title: "Sharing", symbol: "square.grid.2x2") {
            count(profile.postCount, label: profile.postCount == 1 ? "post" : "posts",
                  openable: canOpenPosts, action: onPosts)
            if profile.moduleCount > 0 {
                count(profile.moduleCount,
                      label: profile.moduleCount == 1 ? "module" : "modules",
                      openable: canOpenModules, action: onModules)
            }
        }
    }

    private func card<Rows: View>(title: String, symbol: String,
                                  @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            rows()
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                     interactive: false, neverClear: transparent)
    }

    @ViewBuilder
    private func count(_ value: Int, label: String, openable: Bool,
                       action: @escaping () -> Void) -> some View {
        let words = HStack(spacing: 5) {
            Text(ModulaCountFormat.compact(value) ?? "0")
                .font(.title3.weight(.bold)).monospacedDigit()
            Text(label).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if openable {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
            }
        }
        // A tappable count is a full touch target across the row;
        // only a count with no door keeps the tighter visual row.
        .frame(maxWidth: .infinity,
               minHeight: openable ? ModulaLayout.minimumTouch : 32,
               alignment: .leading)
        .contentShape(Rectangle())
        if openable {
            Button {
                HapticEngine.shared.play(.selection)
                action()
            } label: { words }
            .buttonStyle(.plain)
            .accessibilityLabel("\(value) \(label)")
        } else {
            // A hidden built-in's real number, with no door, exactly
            // as the standard count row treats it.
            words.accessibilityElement(children: .combine)
                .accessibilityLabel("\(value) \(label)")
        }
    }

    private func aboutCard(_ content: IdentityExpressiveContent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let label = content.websiteLabel, let url = content.websiteURL {
                Button {
                    HapticEngine.shared.play(.selection)
                    ProfileAboutGrid.openSafely(url, openURL: openURL)
                } label: {
                    Label(label, systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch,
                               alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Website, \(label)")
            }
            if !content.languages.isEmpty {
                Label(content.languages.joined(separator: ", "), systemImage: "globe")
                    .font(.subheadline)
            }
            if let joined = content.joined {
                Label("Joined \(joined.formatted(.dateTime.month(.abbreviated).year()))",
                      systemImage: "calendar")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let restricted = content.restrictedTitle {
                Label(restricted, systemImage: "lock.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                     interactive: false, neverClear: transparent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.expressive.about")
    }
}

/// Edit Identity's personalisation home: every real control in one
/// place -- layout, transparent mode, the identity code and the
/// widget editor. No app-icon row: no alternate icons exist yet,
/// and a row that cannot change anything would be a fake.
struct IdentityPersonalisationSection: View {
    let profile: ModulaProfile
    let account: String?
    @State private var choice: IdentitySurfaceChoice
    @State private var showsCode = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(profile: ModulaProfile, account: String?) {
        self.profile = profile
        self.account = account
        _choice = State(initialValue: IdentitySurfaceStore.load(
            account: account, handle: profile.handle))
    }

    private var transparencyReduced: Bool {
        reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                ModulaSectionHeader(
                    title: "Personalise",
                    subtitle: "How your identity looks on this iPhone. Changes apply straight away.",
                    style: .compact)
                ModulaSegmentedControl(segments: IdentityLayoutStyle.allCases.map {
                    .init(id: $0, title: $0.title, systemImage: $0.symbol)
                }, selection: Binding(
                    get: { choice.resolvedLayout },
                    set: { layout in
                        choice.layout = layout
                        save()
                    }), accessibilityLabel: "Identity layout",
                   identifier: { "profile.edit.layout.\($0.rawValue)" })
                .accessibilityIdentifier("profile.edit.layout")
                Text(choice.resolvedLayout == .expressive
                     ? "A larger name and cards made from your real place, connections and posts."
                     : "The identity as it was: chips and one count row. It stays yours to choose.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: Binding(
                    get: { choice.wantsTransparent },
                    set: { on in
                        choice.transparent = on
                        save()
                    })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Transparent mode").font(.body.weight(.semibold))
                        Text("Your cover, blurred, behind your identity and its cards, with a readable scrim. The rest of modula is unchanged.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: ModulaLayout.minimumTouch)
                .accessibilityIdentifier("profile.edit.transparent")
                if choice.wantsTransparent, transparencyReduced {
                    Label("Reduce Transparency is on, so your identity stays opaque.",
                          systemImage: "circle.righthalf.filled")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    HapticEngine.shared.play(.selection)
                    showsCode = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "qrcode").foregroundStyle(.primary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Identity code").font(.body.weight(.semibold))
                            Text("Share, save, copy or scan a code for @\(profile.handle).")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.edit.code")
                Label("Layout and transparent mode are saved on this iPhone for now. Other people see the expressive identity.",
                      systemImage: "iphone")
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            IdentityWidgetEditor(account: account, handle: profile.handle)
        }
        .sheet(isPresented: $showsCode) {
            Group {
                ModulaSheet(sizing: .form) {
                    ModulaProfileCodeView(profile: profile) { showsCode = false }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.edit.personalise")
    }

    private func save() {
        IdentitySurfaceStore.save(choice, account: account, handle: profile.handle)
    }
}

/// A gentle drag tilt for the identity code card. Drag only, never
/// the gyroscope; nothing moves under Reduce Motion, and the card
/// settles flat again so the code stays easy to scan.
struct IdentityCodeTilt: ViewModifier {
    let reduceMotion: Bool
    @State private var drag: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : min(max(Double(drag.width) / 18, -7), 7)),
                axis: (x: 0, y: 1, z: 0), perspective: 0.45)
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : min(max(-Double(drag.height) / 22, -5), 5)),
                axis: (x: 1, y: 0, z: 0), perspective: 0.45)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { if !reduceMotion { drag = $0.translation } }
                    .onEnded { _ in
                        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8)) {
                            drag = .zero
                        }
                    })
    }
}
