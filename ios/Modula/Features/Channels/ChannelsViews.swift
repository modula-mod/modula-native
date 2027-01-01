import SwiftUI
import AVFoundation
import AVKit
import PhotosUI
import UniformTypeIdentifiers

// Broadcast channels: list, channel page, composer, create, edit.
// Followers react and vote but cannot reply: there is no reply composer,
// comment field or reply affordance anywhere in this file — that is the
// product rule, not a missing piece.
//
// The 2026-12-15 overhaul (Andrei, from his phone: "Channels needs an
// more better UI Overhaul") replaces the grey cards, the list's segmented
// capsule and the eight empty reaction circles with an editorial, frameless
// surface: shared text tabs with a travelling accent underline,
// generated channel art, a real timeline, and only the reactions that exist.
//
// What is still deliberately not offered, because the server does not have
// it or it is not production-real: private channels, server search (the
// list filter says it only filters what is loaded), unread, mute, channel
// notifications, members, pinning, sharing, saving, and media
// announcements (photo / video / voice), which ARE offered: they upload
// through the shared attachments pipeline, the same one posts and web
// use. There is no cover field, owner name or owner avatar in
// the DTO: the art is generated on device from the stable channel id and
// the page says so. No decorative blur on the content surfaces; the shared
// control's selection indicators do not travel under Reduce Motion.

extension AppEnvironment {
    /// Why channel writes are paused right now, or nil when they are not.
    /// The repository refuses the same writes again before any request, so
    /// an identity switch mid-sheet can never misattribute one.
    var channelsMutationBlock: String? {
        if !auth.isSignedIn { return ChannelsClientError.signedOut.message }
        if actingActor.isActingAsNonPrimary { return ChannelsClientError.actingAsNonPrimary.message }
        return nil
    }
}

func channelCountLabel(_ count: Int, _ singular: String, _ plural: String) -> String {
    "\(count.formatted(.number)) \(count == 1 ? singular : plural)"
}

/// Optical breathing room only. The shell already supplies the bottom
/// scroll margin for its floating chrome, so this must never grow into a
/// second clearance (and no contentMargins are set here).
let channelBottomClearance: CGFloat = 32

/// Finds 936/921: dirty means real unsaved content against the original,
/// never a touched control. Whitespace-only text and putting every field
/// back are clean again. Pure so the sheet rules can be tested.
enum ChannelSheetPolicy {
    static func editorDirty(title: String, description: String,
                            originalTitle: String, originalDescription: String) -> Bool {
        trimmed(title) != trimmed(originalTitle) || trimmed(description) != trimmed(originalDescription)
    }

    static func composerDirty(text: String, pollOptions: [String], hasMedia: Bool = false) -> Bool {
        hasMedia || !trimmed(text).isEmpty || pollOptions.contains { !trimmed($0).isEmpty }
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ChannelRouteView: View {
    let route: ChannelRoute

    var body: some View {
        if !ChannelFeatureFlags.isEnabled || !ChannelAPIFeatureFlags.isEnabled {
            ScrollView {
                ModulaEmptyState(
                    title: "Channels are turned off on this device.",
                    message: "A local switch is keeping Channels off. Nothing has been deleted — turn the switch back on and your channels are as you left them.",
                    symbol: "megaphone"
                )
                .padding(.top, 40)
                .accessibilityIdentifier("channels.turnedOff")
            }
            .modulaCanvas()
            .navigationTitle("Channels")
        } else {
            switch route {
            case .list:
                ChannelsScreen()
            case .channel(let id):
                ChannelDetailView(channelID: id)
            case .create:
                ChannelCreateView()
            }
        }
    }
}

/// The primary-identity notice, shown wherever the acting identity would
/// otherwise make Channels look like somebody else's.
struct ChannelActingNotice: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if app.actingActor.isActingAsNonPrimary {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .foregroundStyle(app.appearance.liveAccent)
                    .accessibilityHidden(true)
                Text("Channels currently act as your primary identity, so this is your primary identity's view. Posting, following, reacting and voting are paused until you switch back.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("channels.actingNotice")
        }
    }
}

/// The hairline under a tab row or between frameless rows. One place, so
/// light, dark and increased contrast all draw the same edge.
struct ChannelHairline: View {
    @ModulaLivePalette private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Rectangle()
            .fill(contrast == .increased ? Color.primary.opacity(0.32) : palette.separator)
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

// MARK: - Generated channel art

/// A channel's face, drawn — never fetched. Eight jewel palettes and four
/// broadcast patterns (rings, ribbons, petals, signal bars), chosen by the
/// stable id, with the title's initials. The DTO's opaque `icon` string
/// has no defined meaning, so it is never drawn. Flat shapes only: no blur, no shadow, no
/// image decode, so a long list stays cheap to scroll. The colours are the
/// channel's own and deliberately do not follow the viewer's accent —
/// the same channel should look like itself on every phone.
struct ChannelArt: View {
    let identity: ChannelArtIdentity

    private var palette: [Color] { Self.palettes[identity.paletteIndex % Self.palettes.count] }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(
                    colors: palette,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                pattern(in: size)
                // A quiet floor under the initials, so white type holds on
                // the lightest palette without a card or a blur.
                LinearGradient(
                    colors: [.clear, .black.opacity(0.28)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func pattern(in size: CGSize) -> some View {
        let unit = max(size.width, size.height)
        switch identity.patternIndex % 4 {
        case 0:
            // Broadcast rings leaving a point off the trailing shoulder.
            ZStack {
                ForEach(0..<4, id: \.self) { ring in
                    Circle()
                        .stroke(Color.white.opacity(0.30 - Double(ring) * 0.05), lineWidth: max(1.5, unit * 0.018))
                        .frame(width: unit * (0.42 + Double(ring) * 0.34), height: unit * (0.42 + Double(ring) * 0.34))
                }
                Circle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: unit * 0.07, height: unit * 0.07)
            }
            .position(
                x: size.width * (0.68 + identity.phase * 0.18),
                y: size.height * (0.16 + identity.secondaryPhase * 0.20)
            )
        case 1:
            // Ribbons: three soft diagonals, one of them bright.
            ZStack {
                ForEach(0..<3, id: \.self) { ribbon in
                    Capsule()
                        .fill(Color.white.opacity(ribbon == 1 ? 0.34 : 0.16))
                        .frame(width: unit * 1.5, height: unit * (ribbon == 1 ? 0.10 : 0.20))
                        .rotationEffect(.degrees(-24 - identity.phase * 14))
                        .offset(y: unit * (Double(ribbon) - 1) * 0.30)
                }
            }
            .frame(width: size.width, height: size.height)
        case 2:
            // Petals around a quiet centre — modula's own flower, abstracted.
            ZStack {
                ForEach(0..<6, id: \.self) { petal in
                    Ellipse()
                        .fill(Color.white.opacity(petal.isMultiple(of: 2) ? 0.22 : 0.12))
                        .frame(width: unit * 0.30, height: unit * 0.62)
                        .offset(y: -unit * 0.24)
                        .rotationEffect(.degrees(Double(petal) * 60 + identity.phase * 40))
                }
            }
            .position(x: size.width * 0.78, y: size.height * 0.30)
        default:
            // Signal bars rising from the floor, heights from the seed.
            HStack(alignment: .bottom, spacing: unit * 0.045) {
                ForEach(0..<7, id: \.self) { bar in
                    Capsule()
                        .fill(Color.white.opacity(0.14 + Double(bar) * 0.035))
                        .frame(
                            width: unit * 0.055,
                            height: size.height * (0.22 + Self.barHeight(bar: bar, phase: identity.phase) * 0.62)
                        )
                }
            }
            .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
            .padding(.trailing, unit * 0.06)
        }
    }

    private static func barHeight(bar: Int, phase: Double) -> Double {
        let wave = sin((Double(bar) * 0.9) + phase * 6.28)
        return (wave + 1) / 2
    }

    /// Deep, saturated, and dark enough at the floor for white initials in
    /// either theme. Fixed colours on purpose (see the type note).
    static let palettes: [[Color]] = [
        [Color(red: 0.05, green: 0.42, blue: 0.50), Color(red: 0.04, green: 0.20, blue: 0.42), Color(red: 0.16, green: 0.10, blue: 0.38)],
        [Color(red: 0.55, green: 0.16, blue: 0.42), Color(red: 0.36, green: 0.10, blue: 0.46), Color(red: 0.12, green: 0.08, blue: 0.34)],
        [Color(red: 0.82, green: 0.36, blue: 0.14), Color(red: 0.62, green: 0.14, blue: 0.24), Color(red: 0.28, green: 0.07, blue: 0.26)],
        [Color(red: 0.08, green: 0.48, blue: 0.32), Color(red: 0.05, green: 0.30, blue: 0.36), Color(red: 0.04, green: 0.16, blue: 0.30)],
        [Color(red: 0.20, green: 0.32, blue: 0.78), Color(red: 0.24, green: 0.16, blue: 0.58), Color(red: 0.10, green: 0.08, blue: 0.36)],
        [Color(red: 0.78, green: 0.52, blue: 0.10), Color(red: 0.66, green: 0.28, blue: 0.10), Color(red: 0.36, green: 0.12, blue: 0.18)],
        [Color(red: 0.10, green: 0.56, blue: 0.62), Color(red: 0.08, green: 0.38, blue: 0.52), Color(red: 0.06, green: 0.20, blue: 0.44)],
        [Color(red: 0.44, green: 0.22, blue: 0.72), Color(red: 0.20, green: 0.18, blue: 0.58), Color(red: 0.08, green: 0.22, blue: 0.44)],
    ]
}

/// The art as a tile: a rounded square, not a circle, so a channel never
/// reads as a person, with the initials in the middle.
struct ChannelAvatar: View {
    let channel: BroadcastChannel
    var size: CGFloat = 60
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private var side: CGFloat { size * min(scale, 1.5) }
    private var identity: ChannelArtIdentity { ChannelArtIdentity.make(id: channel.id, title: channel.title) }

    var body: some View {
        ChannelArtTile(identity: identity, side: side)
    }
}

/// Shared by the list, the page and the editors' previews, so a preview is
/// the real tile and not an impression of it.
struct ChannelArtTile: View {
    let identity: ChannelArtIdentity
    var side: CGFloat = 60

    var body: some View {
        ZStack {
            ChannelArt(identity: identity)
            if identity.initials.isEmpty {
                Image(systemName: "megaphone.fill")
                    .font(.system(size: side * 0.36, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(identity.initials)
                    .font(.system(size: side * (identity.initials.count > 1 ? 0.34 : 0.42), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: side * 0.30, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

// MARK: - Channels list

struct ChannelsScreen: View {
    @Environment(AppEnvironment.self) private var app
    @State private var filter: ChannelListFilter = .discover
    @State private var query = ""
    @State private var showCreate = false
    @State private var blockMessage = ""
    @State private var showBlockAlert = false

    private var store: ChannelsStore { app.channels }
    private var state: ChannelListState { store.listState(for: filter) }
    private var visible: [BroadcastChannel] { ChannelLoadedFilter.apply(state.channels, query: query) }
    private var filtering: Bool { ChannelLoadedFilter.isActive(query) }

    var body: some View {
        VStack(spacing: 0) {
            // The page's own top-level navigation, so the shared text
            // tabs; the hairline the underline sits on is drawn here,
            // as that presentation asks of its caller.
            ModulaSegmentedControl(
                "Channel lists",
                selection: $filter,
                options: ChannelListFilter.allCases,
                identifier: { "channels.filter.\($0.rawValue)" }
            ) { $0.title }
            .textTabs()
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 4)
            ChannelHairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ChannelActingNotice()
                        .padding(.horizontal, ModulaLayout.contentInset)
                    content
                }
                .padding(.bottom, channelBottomClearance)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Channels")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if let block = app.channelsMutationBlock {
                        explain(block)
                    } else {
                        showCreate = true
                    }
                } label: {
                    Label("New channel", systemImage: "plus")
                }
                .accessibilityIdentifier("channels.create")
            }
        }
        .onChange(of: filter) { _, _ in
            // A filter typed against one list means nothing against the
            // next; carrying it over would hide rows without saying why.
            query = ""
        }
        .task(id: "\(filter.rawValue)-\(app.auth.isSignedIn)") {
            guard !filter.needsSession || app.auth.isSignedIn else { return }
            await store.loadListIfNeeded(filter)
        }
        .modulaRefreshable {
            guard !filter.needsSession || app.auth.isSignedIn else { return }
            await store.refreshList(filter)
        }
        .sheet(isPresented: $showCreate) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack { ChannelCreateView() }
                }
            }
            .modulaSheetStyle()
        }
        .alert("Channels", isPresented: $showBlockAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockMessage)
        }
        .overlay(alignment: .bottom) {
            if let message = store.actionError {
                ModulaErrorBanner(message: message, identifier: "channels.banner") {
                    store.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("channels.list")
    }

    private func explain(_ block: String) {
        blockMessage = block
        showBlockAlert = true
    }

    @ViewBuilder
    private var content: some View {
        if filter.needsSession && !app.auth.isSignedIn {
            ModulaEmptyState(
                title: "Sign in to see this.",
                message: filter == .owned
                    ? "Your channels belong to your account. Discover is open to everyone."
                    : "The channels you follow belong to your account. Discover is open to everyone.",
                symbol: "person.crop.circle",
                secondaryTitle: "See Discover",
                secondaryAction: { filter = .discover }
            )
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 36)
            .accessibilityIdentifier("channels.signedOut")
        } else if state.channels.isEmpty {
            switch state.loadState {
            case .failed(let message):
                ModulaErrorState(message: message) {
                    Task { await store.refreshList(filter) }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 40)
                .accessibilityIdentifier("channels.error")
            case .loaded:
                emptyState
            default:
                ModulaSkeletonList(title: "Loading channels", rows: 5, showsMedia: false)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .accessibilityIdentifier("channels.loading")
            }
        } else {
            loaded
        }
    }

    @ViewBuilder
    private var loaded: some View {
        // The server's order, named: follower count, then newest. There
        // is no recent-activity signal to sort or label by.
        Text("Most followed first")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 14)
            .accessibilityIdentifier("channels.order")
        ChannelLoadedFilterField(query: $query)
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 10)
            .padding(.bottom, 6)
        if filtering {
            // Said every time, because the server has no search and a
            // quiet list must never read as "no such channel exists".
            Text("Filtering the \(channelCountLabel(state.channels.count, "channel", "channels")) loaded here — this is not a search of all of modula.\(state.nextCursor == nil ? "" : " Load more to filter more.")")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 8)
                .accessibilityIdentifier("channels.filter.note")
        }
        if let error = state.lastError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 8)
        }
        if visible.isEmpty {
            ModulaEmptyState(
                title: "Nothing loaded matches.",
                message: "No channel in the pages loaded here matches “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”. There may be one further down the list, or under another name.",
                symbol: "magnifyingglass",
                primaryTitle: "Clear filter",
                primarySymbol: "xmark",
                primaryAction: { query = "" },
                primaryIdentifier: "channels.filter.emptyClear"
            )
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 28)
            .accessibilityIdentifier("channels.filter.empty")
        } else {
            ForEach(visible) { channel in
                ChannelRow(channel: channel, onBlocked: explain)
                    .onAppear {
                        // Auto-pagination only on the server's own list. While
                        // filtering, the last match is rarely the last row,
                        // so loading more stays a button the reader chooses.
                        if !filtering, channel.id == state.channels.last?.id {
                            Task { await store.loadMoreList(filter) }
                        }
                    }
                if channel.id != visible.last?.id {
                    ChannelHairline()
                        .padding(.leading, CGFloat(ModulaLayout.contentInset) + 74)
                }
            }
        }
        if state.loadState == .loadingMore {
            ProgressView()
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 18)
                .accessibilityIdentifier("channels.loadingMore")
        } else if state.nextCursor != nil {
            Button("Load more channels") {
                Task { await store.loadMoreList(filter) }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
            .padding(.top, 10)
            .accessibilityIdentifier("channels.more")
        }
    }

    private var emptyState: some View {
        let canCreate = app.channelsMutationBlock == nil
        return ModulaEmptyState(
            title: emptyTitle,
            message: emptyMessage,
            symbol: "megaphone",
            primaryTitle: emptyPrimaryTitle(canCreate: canCreate),
            primarySymbol: filter == .followed ? "safari" : "plus",
            primaryAction: emptyPrimaryAction(canCreate: canCreate),
            primaryIdentifier: "channels.empty.create"
        )
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, 36)
        .accessibilityIdentifier("channels.empty")
    }

    private func emptyPrimaryTitle(canCreate: Bool) -> String? {
        if filter == .followed { return "See Discover" }
        return canCreate ? "New channel" : nil
    }

    private func emptyPrimaryAction(canCreate: Bool) -> (() -> Void)? {
        if filter == .followed { return { filter = .discover } }
        return canCreate ? { showCreate = true } : nil
    }

    private var emptyTitle: String {
        switch filter {
        case .discover: "No channels yet."
        case .owned: "You have no channels yet."
        case .followed: "You are not following any channels."
        }
    }

    private var emptyMessage: String {
        switch filter {
        case .discover: "Be the first to open a public channel. You post the announcements; people follow, react and vote."
        case .owned: "Open a public channel, post announcements and polls, and people can follow, react and vote. Only you can post — there are no replies to moderate."
        case .followed: "Find one in Discover and follow it, and it will be waiting here."
        }
    }
}

/// The loaded-only filter field. Its placeholder does the honest work
/// before a letter is typed.
struct ChannelLoadedFilterField: View {
    @Binding var query: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter loaded channels", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .accessibilityLabel("Filter the channels already loaded here")
                .accessibilityIdentifier("channels.filter.field")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
                .accessibilityIdentifier("channels.filter.clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(minHeight: ModulaLayout.minimumTouch)
        .background(Color.primary.opacity(0.055), in: Capsule())
    }
}

/// One channel, frameless: art, name, who owns it, what it is about, and
/// the two counts the server really sends. No latest announcement, no
/// unread dot, no suggestion reason — none of those exist.
struct ChannelRow: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let channel: BroadcastChannel
    var onBlocked: (String) -> Void = { _ in }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    mainButton
                    trailing
                        .padding(.leading, 74)
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    mainButton
                    trailing.layoutPriority(1)
                }
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, 14)
    }

    private var mainButton: some View {
        Button {
            app.navigation.open(.channel(.channel(channel.id)))
        } label: {
            HStack(alignment: .top, spacing: 14) {
                ChannelAvatar(channel: channel, size: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let handle = channel.ownerHandle {
                        Text("@\(handle)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let description = channel.description {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 1)
                    }
                    Text("\(channelCountLabel(channel.followerCount, "follower", "followers")) · \(channelCountLabel(channel.messageCount, "announcement", "announcements"))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens the channel")
        .accessibilityIdentifier("channels.row.\(channel.id)")
    }

    @ViewBuilder
    private var trailing: some View {
        if channel.isOwner {
            HStack(spacing: 5) {
                Circle()
                    .fill(app.appearance.liveAccent)
                    .frame(width: 6, height: 6)
                Text("Yours")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
        } else {
            ChannelFollowButton(channel: channel, compact: true, onBlocked: onBlocked)
        }
    }

    private var accessibilityLabel: String {
        var parts = [channel.title]
        if let handle = channel.ownerHandle { parts.append("by @\(handle)") }
        if channel.isOwner { parts.append("your channel") }
        if let description = channel.description { parts.append(description) }
        parts.append(channelCountLabel(channel.followerCount, "follower", "followers"))
        parts.append(channelCountLabel(channel.messageCount, "announcement", "announcements"))
        return parts.joined(separator: ", ")
    }
}

/// Follow, wherever it appears: the server's count wins, a busy channel
/// shows it, and a blocked write explains itself instead of doing nothing.
struct ChannelFollowButton: View {
    @Environment(AppEnvironment.self) private var app
    let channel: BroadcastChannel
    var compact = false
    var onBlocked: (String) -> Void = { _ in }

    private var store: ChannelsStore { app.channels }
    private var busy: Bool { store.followBusyIDs.contains(channel.id) }

    var body: some View {
        Button {
            if let block = app.channelsMutationBlock {
                onBlocked(block)
            } else {
                Task { await store.toggleFollow(channel) }
            }
        } label: {
            Group {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                } else if channel.isFollowing {
                    Label("Following", systemImage: "checkmark")
                } else {
                    Text("Follow")
                }
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, compact ? 14 : 20)
            .frame(minWidth: compact ? 86 : nil, minHeight: ModulaLayout.minimumTouch)
            .frame(maxWidth: compact ? nil : .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(ChannelFollowChrome(following: channel.isFollowing))
        .disabled(busy)
        .accessibilityLabel(
            busy
                ? "Updating \(channel.title)"
                : channel.isFollowing
                    ? "Following \(channel.title). Tap to unfollow"
                    : "Follow \(channel.title)"
        )
        .accessibilityIdentifier(compact ? "channels.follow.\(channel.id)" : "channels.follow")
    }
}

/// Filled to follow, quiet outline once following — state you can read
/// across the room, in either theme.
private struct ChannelFollowChrome: ViewModifier {
    let following: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if following {
            content
                .foregroundStyle(Color.primary)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .overlay(
                    Capsule().stroke(
                        Color.primary.opacity(contrast == .increased ? 0.55 : 0.18),
                        lineWidth: 1
                    )
                )
        } else {
            content.modulaPrimaryCTA()
        }
    }
}

// MARK: - Channel page

struct ChannelDetailView: View {
    @Environment(AppEnvironment.self) private var app
    @ModulaLivePalette private var palette
    @Environment(\.dismiss) private var dismiss
    let channelID: String
    @State private var showComposer = false
    @State private var showEdit = false
    @State private var confirmDeleteChannel = false
    @State private var postToDelete: ChannelPost?
    @State private var blockMessage = ""
    @State private var showBlockAlert = false

    private var store: ChannelsStore { app.channels }
    private var channel: BroadcastChannel? { store.channel(id: channelID) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let channel {
                    ChannelActingNotice()
                        .padding(.horizontal, ModulaLayout.contentInset)
                    detailHeader(channel)
                    if let pending = store.pendingPolls[channelID] {
                        pendingPollCard(pending)
                            .padding(.horizontal, ModulaLayout.contentInset)
                            .padding(.bottom, 18)
                    }
                    postsSection(channel)
                } else if let error = store.detailErrors[channelID] {
                    ModulaErrorState(message: error) {
                        Task { await load() }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 40)
                    .accessibilityIdentifier("channels.detail.error")
                } else {
                    ModulaSkeletonList(title: "Loading channel", rows: 4, showsMedia: false)
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .accessibilityIdentifier("channels.detail.loading")
                }
            }
            .padding(.bottom, channelBottomClearance)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle(channel?.title ?? "Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
        .sheet(isPresented: $showComposer) {
            Group {
                ModulaSheet(sizing: .full) {
                    if let channel {
                        NavigationStack { ChannelComposerSheet(channel: channel) }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showEdit) {
            Group {
                ModulaSheet(sizing: .full) {
                    if let channel {
                        NavigationStack { ChannelEditView(channel: channel) }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .alert("Channels", isPresented: $showBlockAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockMessage)
        }
        .confirmationDialog(
            "Delete this channel?",
            isPresented: $confirmDeleteChannel,
            titleVisibility: .visible
        ) {
            Button("Delete channel", role: .destructive) {
                Task {
                    if await store.deleteChannel(id: channelID) { dismiss() }
                }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("The channel and its announcements will no longer be available to anyone. This cannot be undone.")
        }
        .confirmationDialog(
            "Delete this announcement?",
            isPresented: Binding(get: { postToDelete != nil }, set: { if !$0 { postToDelete = nil } }),
            titleVisibility: .visible,
            presenting: postToDelete
        ) { post in
            Button("Delete announcement", role: .destructive) {
                Task { await store.deleteMessage(channelID: channelID, postID: post.id) }
            }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("It will no longer be available to anyone. This cannot be undone.")
        }
        .overlay(alignment: .bottom) {
            if let message = store.actionError {
                ModulaErrorBanner(message: message, identifier: "channels.banner") {
                    store.clearActionError()
                }
            }
        }
        .accessibilityIdentifier("channels.detail")
    }

    private func load() async {
        await store.refreshChannel(channelID)
        guard store.channel(id: channelID) != nil else { return }
        await store.refreshPosts(channelID)
    }

    private func explainBlock(_ block: String) {
        blockMessage = block
        showBlockAlert = true
    }

    /// Generated cover, the tile overlapping it, then the channel in plain
    /// type. Nothing here is a card and nothing pretends to be an upload.
    private func detailHeader(_ channel: BroadcastChannel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ChannelCover(channel: channel)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom, spacing: 12) {
                    ChannelAvatar(channel: channel, size: 84)
                        .padding(3)
                        .background(palette.canvas, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .offset(y: -34)
                        .padding(.bottom, -34)
                    Spacer(minLength: 4)
                    if channel.isOwner && app.channelsMutationBlock == nil {
                        ownerMenu
                            .padding(.bottom, 2)
                    }
                }
                Text(channel.title)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .accessibilityAddTraits(.isHeader)
                if let handle = channel.ownerHandle {
                    // The one owner identity the server sends, and it is a
                    // real route: the owner's identity page.
                    Button {
                        app.navigation.open(.profile(handle, .overview))
                    } label: {
                        Text("@\(handle)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Channel owner, @\(handle)")
                    .accessibilityHint("Opens their identity")
                    .accessibilityIdentifier("channels.owner")
                }
                if let description = channel.description {
                    Text(description)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                ChannelStatsLine(channel: channel)
                    .padding(.top, 14)
                if let error = store.detailErrors[channelID] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 10)
                }
                headerActions(channel)
                    .padding(.top, 16)
                if channel.isFollowing, !channel.isOwner, let preference = channel.notificationPreference {
                    notificationControls(channel, preference: preference)
                        .padding(.top, 16)
                }
                about(channel)
                    .padding(.top, 18)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 20)
        }
    }

    /// A follower's notification control: their level for this channel
    /// plus a separate mute toggle, exactly as the server holds them.
    /// Shown only while following and only when the server stated a
    /// preference — the owner and non-followers have none (the server
    /// 403s them), so they never see a control that cannot work.
    /// Notifications are in-app only; the copy never promises push.
    private func notificationControls(_ channel: BroadcastChannel, preference: ChannelNotificationPreference) -> some View {
        let busy = store.notificationBusyIDs.contains(channel.id)
        return VStack(alignment: .leading, spacing: 8) {
            Menu {
                Section("Notifications in the app") {
                    ForEach(ChannelNotificationLevel.allCases, id: \.self) { level in
                        Button {
                            if let block = app.channelsMutationBlock {
                                explainBlock(block)
                            } else {
                                Task { await store.updateNotificationPreference(channelID: channel.id, level: level) }
                            }
                        } label: {
                            if preference.level == level {
                                Label(level.title, systemImage: "checkmark")
                            } else {
                                Text(level.title)
                            }
                        }
                    }
                }
                Section {
                    Button {
                        if let block = app.channelsMutationBlock {
                            explainBlock(block)
                        } else {
                            Task { await store.updateNotificationPreference(channelID: channel.id, muted: !preference.muted) }
                        }
                    } label: {
                        Label(
                            preference.muted ? "Unmute this channel" : "Mute this channel",
                            systemImage: preference.muted ? "bell" : "bell.slash"
                        )
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: preference.muted ? "bell.slash" : "bell")
                    Text(preference.muted ? "Notifications muted" : "Notifications: \(preference.level.title)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
                .background(Color.primary.opacity(0.05), in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.16), lineWidth: 1))
            }
            .disabled(busy)
            .accessibilityLabel("Notifications for \(channel.title): \(preference.muted ? "muted" : preference.level.title)")
            .accessibilityIdentifier("channels.notifications")
            Text("In the app only. Highlights means pinned, polls and media only. Muting silences this channel without changing your level.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ownerMenu: some View {
        Menu {
            Button {
                showEdit = true
            } label: {
                Label("Edit channel", systemImage: "pencil")
            }
            Button(role: .destructive) {
                confirmDeleteChannel = true
            } label: {
                Label("Delete channel", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .background(Color.primary.opacity(0.055), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Channel options")
        .accessibilityIdentifier("channels.options")
    }

    @ViewBuilder
    private func headerActions(_ channel: BroadcastChannel) -> some View {
        if channel.isOwner {
            HStack(spacing: 10) {
                Button {
                    if let block = app.channelsMutationBlock { explainBlock(block) } else { showComposer = true }
                } label: {
                    Label("New announcement", systemImage: "square.and.pencil")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .accessibilityIdentifier("channels.compose")
                if app.channelsMutationBlock == nil {
                    Button {
                        showEdit = true
                    } label: {
                        Text("Edit")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.16), lineWidth: 1))
                    .accessibilityLabel("Edit channel")
                    .accessibilityIdentifier("channels.edit.open")
                }
            }
        } else {
            ChannelFollowButton(channel: channel, onBlocked: explainBlock)
        }
    }

    /// The small print, in the open: who can post, who can read, when it
    /// began, and where the art came from.
    private func about(_ channel: BroadcastChannel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(headerNote(channel))
            } icon: {
                Image(systemName: "megaphone")
            }
            Label {
                Text("Public channel — anyone can read it, signed in or not. Followers are never listed, only counted.")
            } icon: {
                Image(systemName: "globe")
            }
            if let createdAt = channel.createdAt {
                Label {
                    Text("Created \(createdAt.formatted(date: .abbreviated, time: .omitted))")
                } icon: {
                    Image(systemName: "calendar")
                }
            }
            Label {
                Text("The art is generated by modula from this channel. It is not an uploaded cover.")
            } icon: {
                Image(systemName: "paintpalette")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(ChannelAboutLabelStyle())
        .accessibilityIdentifier("channels.about")
    }

    private func headerNote(_ channel: BroadcastChannel) -> String {
        if channel.isOwner {
            return "This is your channel. Only you can post; followers react and vote, they cannot reply."
        }
        if !app.auth.isSignedIn {
            return "Only the channel owner can post here. Sign in and follow it to react and vote."
        }
        if app.actingActor.isActingAsNonPrimary {
            return "Only the channel owner can post here."
        }
        return channel.isFollowing
            ? "Only the channel owner can post here. You can react and vote."
            : "Only the channel owner can post here. Follow this channel to react and vote."
    }

    private func pendingPollCard(_ pending: PendingChannelPoll) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your poll did not attach", systemImage: "chart.bar.xaxis")
                .font(.subheadline.weight(.semibold))
            Text("The question is live as a text announcement, so nothing was posted twice. Retry to add the poll to that same announcement, or keep it as text.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !pending.lastError.isEmpty {
                Text(pending.lastError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("Retry poll") {
                    if let block = app.channelsMutationBlock {
                        explainBlock(block)
                    } else {
                        Task { await store.retryPendingPoll(channelID: channelID) }
                    }
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("channels.poll.retry")
                Button("Keep as text") {
                    store.keepPendingPollAsText(channelID: channelID)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("channels.poll.keepText")
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityIdentifier("channels.poll.pending")
    }

    // A builder, not a stack, so the page's LazyVStack keeps the timeline
    // lazy instead of realising every announcement at once.
    @ViewBuilder
    private func postsSection(_ channel: BroadcastChannel) -> some View {
        let state = store.postsState(for: channelID)
        let canInteract = app.channelsMutationBlock == nil && (channel.isOwner || channel.isFollowing)
        Group {
            ChannelHairline()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Announcements")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if channel.messageCount > 0 {
                    Text(channel.messageCount.formatted(.number))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 18)
            .padding(.bottom, 4)
            if state.posts.isEmpty {
                switch state.loadState {
                case .failed(let message):
                    ModulaErrorState(message: message) {
                        Task { await store.refreshPosts(channelID) }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 24)
                    .accessibilityIdentifier("channels.posts.error")
                case .loaded:
                    ModulaEmptyState(
                        title: "No announcements yet.",
                        message: channel.isOwner
                            ? "Post the first announcement or poll and it will show up here for everyone."
                            : "When the owner posts, it will show up here.",
                        symbol: "megaphone",
                        primaryTitle: channel.isOwner && app.channelsMutationBlock == nil ? "New announcement" : nil,
                        primarySymbol: "square.and.pencil",
                        primaryAction: channel.isOwner && app.channelsMutationBlock == nil ? { showComposer = true } : nil,
                        primaryIdentifier: "channels.posts.empty.compose"
                    )
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 20)
                    .accessibilityIdentifier("channels.posts.empty")
                default:
                    ModulaSkeletonList(title: "Loading announcements", rows: 3, showsMedia: false)
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .accessibilityIdentifier("channels.posts.loading")
                }
            } else {
                if let error = state.lastError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.vertical, 8)
                }
                if !canInteract, let note = interactionNote(channel) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("channels.posts.readOnly")
                }
                ForEach(state.posts) { post in
                    ChannelPostRow(
                        channel: channel,
                        post: post,
                        canInteract: canInteract,
                        onDelete: { postToDelete = $0 }
                    )
                    .onAppear {
                        // Record the view once per announcement per
                        // session (the store keeps the set); silent on
                        // failure, and guests / non-primary identities
                        // send nothing — the server refuses both.
                        if app.channelsMutationBlock == nil {
                            Task { await store.recordView(channelID: channelID, postID: post.id) }
                        }
                        if post.id == state.posts.last?.id {
                            Task { await store.loadMorePosts(channelID) }
                        }
                    }
                    if post.id != state.posts.last?.id {
                        ChannelHairline()
                            .padding(.leading, CGFloat(ModulaLayout.contentInset) + 50)
                    }
                }
                if state.loadState == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 18)
                } else if state.nextCursor != nil {
                    Button("Load more announcements") {
                        Task { await store.loadMorePosts(channelID) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    .padding(.top, 10)
                    .accessibilityIdentifier("channels.posts.more")
                }
            }
        }
    }

    /// Once, above the timeline — never repeated under every post.
    private func interactionNote(_ channel: BroadcastChannel) -> String? {
        if !app.auth.isSignedIn {
            return "You are reading as a guest. Sign in to modula and follow this channel to react and vote."
        }
        if app.actingActor.isActingAsNonPrimary {
            return "Reacting and voting are paused while you are acting as another identity."
        }
        if !channel.isOwner && !channel.isFollowing {
            return "Follow this channel to react and vote. Reading needs nothing."
        }
        return nil
    }
}

/// Icon column held to one width so the about lines share a left edge in
/// either reading direction.
private struct ChannelAboutLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .top, spacing: 8) {
            configuration.icon
                .frame(width: 16)
                .accessibilityHidden(true)
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The generated cover: the channel's pattern at full width, its initials
/// large and quiet behind. Decorative, and hidden from VoiceOver — the
/// name below it is the real thing.
struct ChannelCover: View {
    let channel: BroadcastChannel
    @Environment(\.dynamicTypeSize) private var typeSize

    private var identity: ChannelArtIdentity { ChannelArtIdentity.make(id: channel.id, title: channel.title) }
    private var height: CGFloat { typeSize.isAccessibilitySize ? 118 : 152 }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ChannelArt(identity: identity)
            if !identity.initials.isEmpty {
                Text(identity.initials)
                    .font(.system(size: height * 0.86, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.16))
                    .lineLimit(1)
                    .padding(.trailing, 10)
                    .offset(y: height * 0.16)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Followers and announcements as numbers first, public beside them.
/// Counts only — the server sends no roster and none is implied.
struct ChannelStatsLine: View {
    let channel: BroadcastChannel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { stats }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 22) { stats }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(channelCountLabel(channel.followerCount, "follower", "followers")), \(channelCountLabel(channel.messageCount, "announcement", "announcements")), public channel"
        )
        .accessibilityIdentifier("channels.counts")
    }

    @ViewBuilder
    private var stats: some View {
        stat(channel.followerCount, channel.followerCount == 1 ? "follower" : "followers")
        stat(channel.messageCount, channel.messageCount == 1 ? "announcement" : "announcements")
        Label("Public", systemImage: "globe")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private func stat(_ count: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(count.formatted(.number))
                .font(.body.weight(.bold))
                .monospacedDigit()
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Announcement (react / vote only — no replies)

struct ChannelPostRow: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let channel: BroadcastChannel
    let post: ChannelPost
    /// Signed in, primary identity, and the owner or a follower — exactly
    /// who the server lets react and vote.
    let canInteract: Bool
    var onDelete: (ChannelPost) -> Void = { _ in }
    @State private var showReactionPicker = false
    @State private var confirmCancelPoll = false

    private var store: ChannelsStore { app.channels }
    private var indent: CGFloat { typeSize.isAccessibilitySize ? 0 : 50 }
    private var pollIsOpen: Bool {
        guard let poll = post.poll else { return false }
        return !poll.isClosed() && post.pollStatus != "cancelled"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                ChannelAvatar(channel: channel, size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    // The owner posts every announcement and the message DTO
                    // carries no author, so the byline is the channel's.
                    Text(channel.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let createdAt = post.createdAt {
                        Text(ModulaTimeFormat.short(createdAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(createdAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                Spacer(minLength: 4)
                if post.isPinned {
                    Label("Pinned", systemImage: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .labelStyle(.titleAndIcon)
                        .accessibilityIdentifier("channels.post.pinned.\(post.id)")
                }
                if post.kind != .text {
                    Label(post.kind.title, systemImage: post.kind.symbol)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                }
                if channel.isOwner && app.channelsMutationBlock == nil {
                    Menu {
                        Button {
                            Task {
                                await store.setPinned(
                                    channelID: channel.id, postID: post.id, pinned: !post.isPinned
                                )
                            }
                        } label: {
                            Label(
                                post.isPinned ? "Unpin announcement" : "Pin announcement",
                                systemImage: post.isPinned ? "pin.slash" : "pin"
                            )
                        }
                        .disabled(store.pinBusyIDs.contains(post.id))
                        .accessibilityIdentifier("channels.post.pin.\(post.id)")
                        if pollIsOpen && post.pollVersion != nil {
                            Button {
                                confirmCancelPoll = true
                            } label: {
                                Label("End poll now", systemImage: "chart.bar.xaxis")
                            }
                            .accessibilityIdentifier("channels.poll.cancel.\(post.id)")
                        }
                        Button(role: .destructive) {
                            onDelete(post)
                        } label: {
                            Label("Delete announcement", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Announcement options")
                    .accessibilityIdentifier("channels.post.options.\(post.id)")
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if let text = post.text {
                    Text(text)
                        .font(.body)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                ForEach(post.media) { media in
                    ChannelMediaView(media: media, channelTitle: channel.title)
                }
                if let poll = post.poll {
                    ChannelPollView(channelID: channel.id, post: post, poll: poll, canInteract: canInteract)
                }
                reactionRow
                // The server sends a view count only to the announcement's
                // author (the channel owner); for everyone else the field
                // is null and nothing renders here.
                if let viewCount = post.viewCount {
                    Label(ChannelViewCountPresentation.label(for: viewCount), systemImage: "eye")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(ChannelViewCountPresentation.label(for: viewCount)) on this announcement")
                        .accessibilityIdentifier("channels.post.views.\(post.id)")
                }
            }
            .padding(.leading, indent)
            .padding(.top, 10)
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, 18)
        .confirmationDialog(
            "End this poll now?",
            isPresented: $confirmCancelPoll,
            titleVisibility: .visible
        ) {
            Button("End poll", role: .destructive) {
                Task { await store.cancelPoll(channelID: channel.id, postID: post.id) }
            }
            Button("Keep it open", role: .cancel) {}
        } message: {
            Text("Voting stops straight away. The announcement stays, and the results follow the rule you chose when you posted it.")
        }
        .accessibilityIdentifier("channels.post.\(post.id)")
    }

    /// Only the reactions that exist, plus one quiet way in. The full set
    /// lives in modula's shared picker, opened on purpose — eight empty
    /// circles under every announcement said nothing.
    @ViewBuilder
    private var reactionRow: some View {
        let chips = ChannelReactionPresentation.chips(for: post)
        VStack(alignment: .leading, spacing: 10) {
            if showReactionPicker && canInteract {
                ScrollView(.horizontal, showsIndicators: false) {
                    ModulaReactionPicker(
                        options: ChannelReaction.allCases.map {
                            ModulaEmojiReactionOption(id: $0.rawValue, emoji: $0.glyph, title: $0.label)
                        },
                        selectedID: post.viewerReaction,
                        emojiSize: 25,
                        slotWidth: 44,
                        onPick: { option in
                            showReactionPicker = false
                            Task {
                                await store.toggleReaction(
                                    channelID: channel.id, postID: post.id, type: option.id
                                )
                            }
                        }
                    )
                    .padding(.vertical, 4)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .accessibilityIdentifier("channels.react.picker.\(post.id)")
            }
            if !chips.isEmpty || canInteract {
                ModulaFlowLayout(spacing: 8) {
                    ForEach(chips) { chip in
                        reactionChip(chip)
                    }
                    if canInteract {
                        Button {
                            showReactionPicker.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: showReactionPicker ? "xmark" : "face.smiling")
                                    .font(.subheadline)
                                Text(showReactionPicker ? "Close" : "React")
                                    .font(.subheadline.weight(.medium))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.reactBusyIDs.contains(post.id))
                        .accessibilityLabel(showReactionPicker ? "Close reactions" : "React to this announcement")
                        .accessibilityIdentifier("channels.react.open.\(post.id)")
                    }
                }
            }
        }
    }

    private func reactionChip(_ chip: ChannelReactionPresentation.Chip) -> some View {
        Button {
            Task {
                await store.toggleReaction(
                    channelID: channel.id, postID: post.id, type: chip.reaction.rawValue
                )
            }
        } label: {
            HStack(spacing: 5) {
                Text(chip.reaction.glyph)
                    .accessibilityHidden(true)
                if chip.count > 0 {
                    Text(chip.count.formatted(.number))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .background(
                chip.selected ? app.appearance.liveAccent.opacity(0.18) : Color.primary.opacity(0.055),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    chip.selected ? app.appearance.liveAccent : Color.clear,
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canInteract || store.reactBusyIDs.contains(post.id))
        .accessibilityLabel(
            "\(chip.reaction.label) reaction\(chip.count > 0 ? ", \(chip.count)" : "")\(chip.selected ? ", yours. Tap to remove" : "")"
        )
        .accessibilityAddTraits(chip.selected ? [.isSelected] : [])
        .accessibilityIdentifier("channels.react.\(chip.reaction.rawValue).\(post.id)")
    }
}

// MARK: - Poll

/// The results-and-state half of a poll footer, pure so the copy can be
/// pinned in tests. Production keeps after-vote tallies hidden from a
/// non-voter even after the poll closes or is cancelled, so an ended poll
/// must never say results come after voting — voting is no longer
/// possible. There is no owner exception in the server DTO either: an
/// owner who ends an after-vote poll without voting gets the same hidden
/// tallies, so this deliberately takes no owner flag. The vote count is
/// read only when the server showed the tallies; hidden is never zero.
enum ChannelPollFooterPresentation {
    static func parts(
        resultsVisible: Bool,
        totalVotes: Int,
        visibility: ChannelPollResultsVisibility?,
        viewerHasVoted: Bool,
        isClosed: Bool,
        isCancelled: Bool,
        closesLabel: String?
    ) -> [String] {
        let ended = isClosed || isCancelled
        var parts: [String] = []
        if resultsVisible {
            parts.append(channelCountLabel(totalVotes, "vote", "votes"))
        } else if ended {
            if visibility == .afterVote && !viewerHasVoted {
                parts.append("Results are shown only to people who voted")
            } else {
                // Any other hidden ended state (a stale after-close
                // payload, an unknown rule) promises nothing either.
                parts.append("Results are not available to you")
            }
        } else {
            switch visibility {
            case .afterVote where !viewerHasVoted:
                parts.append("Results after you vote")
            case .afterClose:
                parts.append("Results when it closes")
            case .afterVote, .always, nil:
                parts.append("Results are hidden for now")
            }
        }
        if isCancelled {
            parts.append("Ended by the owner")
        } else if ended {
            parts.append(resultsVisible ? "Final results" : "Closed")
        } else if let closesLabel {
            parts.append(closesLabel)
        }
        return parts
    }
}

struct ChannelPollView: View {
    @Environment(AppEnvironment.self) private var app
    @ModulaLivePalette private var palette
    let channelID: String
    let post: ChannelPost
    let poll: SocialPostPoll
    let canInteract: Bool

    private var store: ChannelsStore { app.channels }
    private var isCancelled: Bool { post.pollStatus == "cancelled" }
    private var isClosed: Bool { isCancelled || poll.isClosed() }
    private var canVote: Bool { canInteract && !isClosed }
    /// A locked poll the viewer has already answered: the server refuses a
    /// change, so the other rows stop pretending to be buttons.
    private var voteLocked: Bool { !poll.viewerVotes.isEmpty && !post.pollAllowsVoteChanges }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let question = poll.question, question != post.text {
                Text(question)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            let percentages = poll.percentages()
            ForEach(poll.options) { option in
                optionButton(option, percent: percentages[option.id] ?? 0)
            }
            Text(pollFooter)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.separator, lineWidth: 0.5)
        )
        .accessibilityIdentifier("channels.poll.\(post.id)")
    }

    private var pollFooter: String {
        var parts = ChannelPollFooterPresentation.parts(
            resultsVisible: post.pollResultsVisible,
            totalVotes: poll.totalVotes,
            visibility: post.pollResultsVisibility,
            viewerHasVoted: poll.hasVoted,
            isClosed: isClosed,
            isCancelled: isCancelled,
            closesLabel: poll.closesAt.map { "Closes \(ModulaTimeFormat.absolute($0))" }
        )
        if !isClosed && !post.pollAllowsVoteChanges {
            parts.append(voteLocked ? "Your vote is locked" : "One vote, no changes")
        }
        // Only when following is actually the missing step — not when the
        // viewer is signed out or acting as another identity, which the
        // channel page already explains once.
        if !canInteract && !isClosed && app.channelsMutationBlock == nil {
            parts.append("Follow this channel to vote")
        }
        return parts.joined(separator: " · ")
    }

    private func optionButton(_ option: SocialPostPoll.Option, percent: Int) -> some View {
        let voted = poll.viewerVotes.contains(option.id)
        let isLeader = post.pollResultsVisible && poll.leaders.contains(option.id) && poll.totalVotes > 0
        let enabled = canVote && !voted && !voteLocked && !store.voteBusyIDs.contains(post.id)
        return Button {
            guard enabled else { return }
            Task { await store.vote(channelID: channelID, postID: post.id, optionID: option.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(option.text)
                        .font(.subheadline.weight(voted || isLeader ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if voted {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(app.appearance.liveAccent)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 4)
                    if post.pollResultsVisible {
                        Text("\(percent)%")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
            .background {
                // The tally is the row's own fill, clipped to the row — no
                // separate bar to read against the words.
                ZStack(alignment: .leading) {
                    Color.primary.opacity(0.045)
                    if post.pollResultsVisible && poll.fraction(for: option) > 0 {
                        GeometryReader { proxy in
                            Rectangle()
                                .fill(
                                    voted
                                        ? app.appearance.liveAccent.opacity(0.28)
                                        : app.appearance.liveAccent.opacity(isLeader ? 0.18 : 0.10)
                                )
                                .frame(width: max(6, proxy.size.width * poll.fraction(for: option)))
                        }
                        .accessibilityHidden(true)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(voted ? app.appearance.liveAccent : Color.clear, lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(optionAccessibilityLabel(option, percent: percent, voted: voted))
        .accessibilityAddTraits(voted ? [.isSelected] : [])
        .accessibilityIdentifier("channels.poll.option.\(option.id)")
    }

    private func optionAccessibilityLabel(_ option: SocialPostPoll.Option, percent: Int, voted: Bool) -> String {
        var label = option.text
        if post.pollResultsVisible { label += ", \(percent) percent" }
        if voted { label += ", your vote" }
        return label
    }
}
// MARK: - Existing media (render only in v1)

struct ChannelMediaView: View {
    let media: SocialPostMedia
    var channelTitle = ""

    var body: some View {
        switch media.kind.lowercased() {
        case let kind where kind.contains("audio"):
            if let url = media.url {
                ChannelVoiceNoteRow(url: url, duration: media.duration, channelTitle: channelTitle)
            }
        case let kind where kind.contains("video"):
            ChannelVideoView(media: media)
        default:
            if let url = media.url ?? media.thumbnailURL {
                // modula's authenticated, downsampled pipeline, keyed by the
                // message's own media id — never a bare AsyncImage fetch.
                ModulaRemoteImage(url: url, cacheKey: "channel-media-\(media.id)") { phase in
                    switch phase {
                    case .success(let image):
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    case .failure:
                        Label("Photo unavailable", systemImage: "photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 18)
                    case .loading:
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
                }
                .accessibilityLabel(media.altText ?? "Channel photo")
            }
        }
    }
}

struct ChannelVideoView: View {
    let media: SocialPostMedia
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let player, isPlaying {
                VideoPlayer(player: player)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                playButton
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .background(Color.primary.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            if let duration = media.duration {
                Text("Video · \(Self.durationLabel(duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            // Scrolled away or left the channel: nothing keeps playing
            // from a card nobody can see.
            player?.pause()
            isPlaying = false
        }
    }

    private var playButton: some View {
        Button {
            guard let url = media.url else { return }
            let player = player ?? AVPlayer(url: url)
            self.player = player
            isPlaying = true
            player.play()
        } label: {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.accent)
        }
        .buttonStyle(.plain)
        .disabled(media.url == nil)
        .accessibilityLabel("Play video")
    }

    static func durationLabel(_ duration: TimeInterval) -> String {
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@MainActor @Observable
final class ChannelVoiceNotePlayer {
    private var player: AVPlayer?
    private(set) var isPlaying = false
    private(set) var elapsed: TimeInterval = 0
    private var timeObserver: Any?

    func toggle(url: URL) {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        if player == nil {
            let player = AVPlayer(url: url)
            self.player = player
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
                Task { @MainActor in
                    guard let self else { return }
                    self.elapsed = time.seconds
                    if let duration = self.player?.currentItem?.duration.seconds,
                       duration.isFinite, duration > 0, time.seconds >= duration {
                        self.isPlaying = false
                        self.elapsed = 0
                        self.player?.seek(to: .zero)
                    }
                }
            }
        }
        player?.play()
        isPlaying = true
    }

    func stop() {
        player?.pause()
        isPlaying = false
    }
}

struct ChannelVoiceNoteRow: View {
    let url: URL
    let duration: TimeInterval?
    var channelTitle = ""
    @Environment(AppEnvironment.self) private var app
    @State private var player = ChannelVoiceNotePlayer()

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.toggle(url: url)
            } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.accent)
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause voice note" : "Play voice note")
            Image(systemName: "waveform")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Voice note")
                .font(.subheadline)
            Spacer()
            Text(durationLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            // Find 446: keep this real note playing while browsing. The
            // dock starts at the position this row had reached and is
            // fenced to the current account and acting identity; without
            // one it refuses and the row keeps playing here.
            Button {
                let key = ModulaRecordingIdentity.key(
                    accountId: app.auth.account?.accountId,
                    actingActorId: app.actingActor.actingActorId)
                if ModulaAudioDock.shared.play(
                    url: url, title: "Voice note",
                    subtitle: channelTitle.isEmpty ? "Channel" : channelTitle,
                    durationHint: duration, startAt: player.elapsed, identityKey: key) {
                    player.stop()
                }
            } label: {
                Image(systemName: "rectangle.inset.bottomright.filled")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keep playing while you browse")
            .accessibilityIdentifier("channels.voiceNote.keepPlaying")
        }
        .padding(10)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onDisappear { player.stop() }
    }

    private var durationLabel: String {
        if player.isPlaying, player.elapsed > 0 {
            return ChannelVideoView.durationLabel(player.elapsed)
        }
        guard let duration else { return "" }
        return ChannelVideoView.durationLabel(duration)
    }
}

// MARK: - Create and edit

/// The honest small print, the same in create and edit. Followers really
/// are not listed anywhere: the server sends a count, never a roster.
struct ChannelPublicNote: View {
    var body: some View {
        Text("This is a public channel: anyone can read it, even without following or signing in. It is not private and not end-to-end encrypted. Only you can post; followers react and vote, they cannot reply. Followers are not shown to each other or to you — only the follower count.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// The channel as it will look, drawn with the same art the list and page
/// use. A new channel has no id yet, so its preview seeds from the name
/// and the caption says the pattern settles on creation; an existing
/// channel keeps its art through any rename, because the seed is the id.
struct ChannelEditorPreview: View {
    let channelID: String
    let title: String
    let description: String
    var ownerHandle: String?

    private var shownTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Your channel" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ChannelArtTile(
                    identity: ChannelArtIdentity.make(id: channelID, title: shownTitle),
                    side: 68
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(shownTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let ownerHandle {
                        Text("@\(ownerHandle)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    let about = description.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !about.isEmpty {
                        Text(about)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            Text(channelID.isEmpty
                ? "Art is generated by modula — there is no cover to upload. The final pattern settles when the channel is created, then stays yours."
                : "Art is generated by modula from this channel and stays the same when you rename it. There is no cover to upload.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .accessibilityIdentifier("channels.editor.preview")
    }
}

struct ChannelCreateView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var isCreating = false
    @State private var createError: String?
    @State private var confirmsDiscard = false
    @FocusState private var focus: Field?
    private enum Field: Hashable { case title, description }

    private var store: ChannelsStore { app.channels }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCreate: Bool {
        !trimmedTitle.isEmpty && trimmedTitle.count <= 80 && trimmedDescription.count <= 280 && !isCreating
    }
    private var isDirty: Bool {
        ChannelSheetPolicy.editorDirty(title: title, description: description,
                                       originalTitle: "", originalDescription: "")
    }

    var body: some View {
        Group {
            if let block = app.channelsMutationBlock {
                ScrollView {
                    ModulaEmptyState(
                        title: "Not right now.",
                        message: block,
                        symbol: "megaphone"
                    )
                    .padding(.top, 40)
                    .accessibilityIdentifier("channels.create.blocked")
                }
                .modulaCanvas()
                .scrollBounceBehavior(.basedOnSize)
            } else {
                form
            }
        }
        // Find 936: a genuine sheet resists swipe-dismiss only once dirty
        // (or while its create is in flight); Cancel stays visible.
        .interactiveDismissDisabled(isDirty || isCreating)
        .confirmationDialog("Discard this channel?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Nothing has been created yet, and this draft is not saved.")
        }
        .navigationTitle("New channel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { if isDirty { confirmsDiscard = true } else { dismiss() } }
                    .disabled(isCreating)
            }
            if app.channelsMutationBlock == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task { await create() }
                    }
                    .disabled(!canCreate)
                    .accessibilityIdentifier("channels.create.confirm")
                }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                ChannelEditorPreview(channelID: "", title: title, description: description)
            }
            Section("Channel") {
                TextField("Channel name", text: $title)
                    .modulaTextFieldStyle(.plain)
                    .focused($focus, equals: .title)
                    .submitLabel(.next)
                    .onSubmit { focus = .description }
                    .accessibilityIdentifier("channels.create.title")
                Text("\(trimmedTitle.count)/80")
                    .font(.caption)
                    .foregroundStyle(trimmedTitle.count > 80 ? .red : .secondary)
                // Find 921: Name's return key goes here; this multiline
                // field keeps Return for new lines and never creates.
                TextField("What is this channel about? (optional)", text: $description, axis: .vertical)
                    .modulaTextFieldStyle(.plain)
                    .lineLimit(3...)
                    .focused($focus, equals: .description)
                    .accessibilityIdentifier("channels.create.description")
                Text("\(trimmedDescription.count)/280")
                    .font(.caption)
                    .foregroundStyle(trimmedDescription.count > 280 ? .red : .secondary)
            }
            Section { ChannelPublicNote() }
            if let createError {
                Section {
                    Text(createError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func create() async {
        isCreating = true
        createError = nil
        defer { isCreating = false }
        store.clearActionError()
        if let created = await store.createChannel(title: trimmedTitle, description: trimmedDescription) {
            dismiss()
            app.navigation.open(.channel(.channel(created.id)))
        } else {
            createError = store.actionError ?? "Could not create the channel. Try again."
            store.clearActionError()
        }
    }
}

struct ChannelEditView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channel: BroadcastChannel
    @State private var title: String
    @State private var description: String
    @State private var baseVersion: Int
    @State private var isSaving = false
    @State private var editError: String?
    /// The version that won a 409, kept so the owner can look at it and
    /// choose — their own edits are never silently thrown away.
    @State private var conflictLatest: BroadcastChannel?
    @State private var confirmsDiscard = false
    @State private var originalTitle: String
    @State private var originalDescription: String
    @FocusState private var focus: Field?
    private enum Field: Hashable { case title, description }

    init(channel: BroadcastChannel) {
        self.channel = channel
        _title = State(initialValue: channel.title)
        _description = State(initialValue: channel.description ?? "")
        _originalTitle = State(initialValue: channel.title)
        _originalDescription = State(initialValue: channel.description ?? "")
        _baseVersion = State(initialValue: channel.version)
    }

    private var store: ChannelsStore { app.channels }
    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { description.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !trimmedTitle.isEmpty && trimmedTitle.count <= 80 && trimmedDescription.count <= 280 && !isSaving
    }
    /// Against the last saved values this sheet knows: as opened, or the
    /// conflict winner once the person explicitly takes it.
    private var isDirty: Bool {
        ChannelSheetPolicy.editorDirty(title: title, description: description,
                                       originalTitle: originalTitle,
                                       originalDescription: originalDescription)
    }

    var body: some View {
        Form {
            Section {
                ChannelEditorPreview(
                    channelID: channel.id, title: title,
                    description: description, ownerHandle: channel.ownerHandle
                )
            }
            Section("Channel") {
                TextField("Channel name", text: $title)
                    .modulaTextFieldStyle(.plain)
                    .focused($focus, equals: .title)
                    .submitLabel(.next)
                    .onSubmit { focus = .description }
                    .accessibilityIdentifier("channels.edit.title")
                Text("\(trimmedTitle.count)/80")
                    .font(.caption)
                    .foregroundStyle(trimmedTitle.count > 80 ? .red : .secondary)
                TextField("What is this channel about? (optional)", text: $description, axis: .vertical)
                    .modulaTextFieldStyle(.plain)
                    .lineLimit(3...)
                    .focused($focus, equals: .description)
                    .accessibilityIdentifier("channels.edit.description")
                Text("\(trimmedDescription.count)/280")
                    .font(.caption)
                    .foregroundStyle(trimmedDescription.count > 280 ? .red : .secondary)
            }
            if let conflictLatest {
                Section("Changed somewhere else") {
                    Text("This channel was saved from somewhere else while you were editing, so your save did not go through. The latest version is called “\(conflictLatest.title)”\(conflictLatest.description.map { " — \($0)" } ?? ""). Your edits are still above: save again to use them, or take the latest.")
                        .font(.subheadline)
                    Button("Use the latest") {
                        title = conflictLatest.title
                        description = conflictLatest.description ?? ""
                        originalTitle = conflictLatest.title
                        originalDescription = conflictLatest.description ?? ""
                        self.conflictLatest = nil
                    }
                    .accessibilityIdentifier("channels.edit.useLatest")
                }
            }
            Section { ChannelPublicNote() }
            if let editError {
                Section {
                    Text(editError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .interactiveDismissDisabled(isDirty || isSaving)
        .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("The channel keeps what was last saved.")
        }
        .navigationTitle("Edit channel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { if isDirty { confirmsDiscard = true } else { dismiss() } }
                    .disabled(isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    Task { await save() }
                }
                .disabled(!canSave)
                .accessibilityIdentifier("channels.edit.save")
            }
        }
    }

    private func save() async {
        isSaving = true
        editError = nil
        defer { isSaving = false }
        store.clearActionError()
        switch await store.updateChannel(
            id: channel.id, title: trimmedTitle,
            description: trimmedDescription, expectedVersion: baseVersion
        ) {
        case .saved:
            dismiss()
        case .conflict:
            if let latest = store.channel(id: channel.id) {
                // A second save must carry the version that won.
                baseVersion = latest.version
                conflictLatest = latest
            } else {
                editError = "This channel changed while you were editing. Close this and open the channel again."
            }
        case .failed:
            editError = store.actionError ?? "Could not save the channel. Try again."
            store.clearActionError()
        }
    }
}

// MARK: - Composer (owner only: text, one media item, or a poll)
//
// One announcement is exactly one of those three, because that is the
// server's message model: a poll attaches to a text message, and a media
// message carries one media item. The single kind picker below is what
// enforces that — media and poll can never be combined in one post.

enum ChannelComposerKind: String, Hashable, CaseIterable {
    case text
    case media
    case poll

    var title: String {
        switch self {
        case .text: "Announcement"
        case .media: "Media"
        case .poll: "Poll"
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.quote"
        case .media: "photo.on.rectangle"
        case .poll: "chart.bar"
        }
    }
}

/// One picked or recorded item, held locally until it uploads. Kept in
/// the sheet's state across failures: an upload or post failure never
/// clears it (or the caption), so retrying is always possible.
private struct ChannelPickedMedia: Identifiable {
    let id: String
    let kind: ChannelMediaKind
    let prepared: PreparedMedia
    /// Photo bytes, kept only so the chosen photo can be previewed.
    var photoData: Data? = nil

    var label: String {
        switch kind {
        case .photo: "Photo"
        case .video: "Video"
        case .voice: "Voice note"
        }
    }

    var durationLabel: String? {
        guard let duration = prepared.duration else { return nil }
        return ChannelVideoView.durationLabel(duration)
    }
}

/// A picked video as a real file copy, because the picker's own file is
/// only lent for the import (same rule as the posts composer).
private struct ChannelPickedVideoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("channel-video-\(UUID().uuidString)")
                .appendingPathExtension(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return ChannelPickedVideoFile(url: copy)
        }
    }
}

struct ChannelComposerSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let channel: BroadcastChannel

    @State private var kind: ChannelComposerKind = .text
    @State private var text = ""
    @State private var pollDraft = ChannelPollDraft.empty()
    @State private var pollDuration: TimeInterval = 24 * 60 * 60
    @State private var isPosting = false
    @State private var postError: String?
    /// The question posted and the poll did not: the form locks and the
    /// only ways forward are retrying the attach or keeping the text.
    @State private var attachFailed = false
    @State private var confirmsDiscard = false
    /// The one media item for a media announcement, and the upload it
    /// produced. A failed post keeps the upload, so the retry posts the
    /// same attachment instead of uploading the file twice; picking a
    /// different item clears the upload.
    @State private var pickedMedia: ChannelPickedMedia?
    @State private var uploadedMedia: ChannelMediaAttachment?
    @State private var photoItem: PhotosPickerItem?
    @State private var videoItem: PhotosPickerItem?
    @State private var isPreparingMedia = false
    @StateObject private var voiceRecorder = ModulaVoiceRecorder()

    private var store: ChannelsStore { app.channels }
    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var textLimit: Int { kind == .poll ? 200 : 5000 }

    private var canPost: Bool {
        guard !isPosting, !attachFailed, !isPreparingMedia else { return false }
        switch kind {
        case .text:
            return !trimmedText.isEmpty && trimmedText.count <= 5000
        case .media:
            // The caption is optional; the item is not. One item only —
            // the picker is replaced by the item once one is chosen.
            return pickedMedia != nil && trimmedText.count <= 5000
        case .poll:
            return draftForPosting.isValid
        }
    }

    private var isDirty: Bool {
        ChannelSheetPolicy.composerDirty(text: text, pollOptions: pollDraft.options, hasMedia: pickedMedia != nil)
    }

    private var draftForPosting: ChannelPollDraft {
        var draft = pollDraft
        draft.question = trimmedText
        draft.closesAt = Date().addingTimeInterval(pollDuration)
        return draft
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ChannelAvatar(channel: channel, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(channel.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(channelCountLabel(channel.followerCount, "follower", "followers")) · only you can post")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }
            Section(kind == .poll ? "Poll" : (kind == .media ? "Media announcement" : "Announcement")) {
                // A picker inside the form rather than page navigation,
                // so the shared capsule, not text tabs.
                ModulaSegmentedControl(
                    "Post type",
                    selection: $kind,
                    options: ChannelComposerKind.allCases,
                    identifier: { "channels.composer.kind.\($0.rawValue)" }
                ) { $0.title }
                .accessibilityIdentifier("channels.composer.kind")
                Label("Public — anyone can read this", systemImage: "globe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("channels.composer.public")
                TextEditor(text: $text)
                    .frame(minHeight: 90)
                    .accessibilityLabel(kind == .poll ? "Poll question" : (kind == .media ? "Caption (optional)" : "Announcement"))
                    .accessibilityIdentifier("channels.composer.text")
                Text("\(trimmedText.count)/\(textLimit)")
                    .font(.caption)
                    .foregroundStyle(trimmedText.count > textLimit ? .red : .secondary)
            }
            .disabled(attachFailed)
            if kind == .poll {
                pollEditor.disabled(attachFailed)
            }
            if kind == .media {
                mediaEditor.disabled(attachFailed || isPosting)
            }
            if attachFailed {
                Section("Your poll did not attach") {
                    Text("The question is live as a text announcement, so nothing was posted twice. Retry to add the poll to that same announcement, or keep it as text.")
                        .font(.subheadline)
                    if let error = store.pendingPolls[channel.id]?.lastError, !error.isEmpty {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("Retry poll") {
                        Task {
                            isPosting = true
                            defer { isPosting = false }
                            if await store.retryPendingPoll(channelID: channel.id) { dismiss() }
                        }
                    }
                    .disabled(isPosting)
                    .accessibilityIdentifier("channels.composer.poll.retry")
                    Button("Keep as text") {
                        store.keepPendingPollAsText(channelID: channel.id)
                        dismiss()
                    }
                    .accessibilityIdentifier("channels.composer.poll.keepText")
                }
            }
            if let postError {
                Section {
                    Text(postError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // Find 936: no autosaved draft exists for this sheet, so dirty
        // content resists swipe-dismiss. After a failed poll attach the
        // question is already live and Close must stay free.
        .interactiveDismissDisabled(!attachFailed && (isDirty || isPosting))
        .confirmationDialog("Discard this announcement?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("This draft is not saved.")
        }
        .navigationTitle("New announcement")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(attachFailed ? "Close" : "Cancel") {
                    if !attachFailed && isDirty { confirmsDiscard = true } else { dismiss() }
                }
                .disabled(isPosting)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Post") {
                    Task { await post() }
                }
                .disabled(!canPost)
                .accessibilityIdentifier("channels.composer.post")
            }
        }
    }

    // MARK: Media picking, recording and preview

    private var mediaEditor: some View {
        Section("Media") {
            if let picked = pickedMedia {
                if picked.kind == .photo, let data = picked.photoData, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                HStack(spacing: 10) {
                    Image(systemName: picked.kind == .photo ? "photo" : (picked.kind == .video ? "video" : "waveform"))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(picked.label)
                            .font(.subheadline.weight(.semibold))
                        if let duration = picked.durationLabel {
                            Text(duration)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Button("Remove", role: .destructive) {
                        pickedMedia = nil
                        uploadedMedia = nil
                    }
                    .accessibilityIdentifier("channels.composer.media.remove")
                }
                Text("One photo, video or voice note per announcement. The text above becomes its caption.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 16) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Photo", systemImage: "photo")
                    }
                    .accessibilityIdentifier("channels.composer.media.photo")
                    PhotosPicker(selection: $videoItem, matching: .videos) {
                        Label("Video", systemImage: "video")
                    }
                    .accessibilityIdentifier("channels.composer.media.video")
                }
                if voiceRecorder.isRecording {
                    ModulaRecordingPill(recorder: voiceRecorder, cancelProgress: 0)
                    HStack(spacing: 16) {
                        Button("Stop", systemImage: "stop.circle") {
                            if let note = voiceRecorder.finish() { useVoiceNote(note) }
                        }
                        .accessibilityIdentifier("channels.composer.media.voiceStop")
                        Button("Cancel recording", role: .destructive) { voiceRecorder.cancel() }
                    }
                } else if voiceRecorder.review == nil && voiceRecorder.failure == nil {
                    Button("Record voice note", systemImage: "mic") {
                        Task { await voiceRecorder.start() }
                    }
                    .accessibilityIdentifier("channels.composer.media.voiceRecord")
                }
                ModulaVoiceRecorderStrip(recorder: voiceRecorder, useTitle: "Use voice note") { note in
                    useVoiceNote(note)
                }
                Text("One photo, video or voice note per announcement — a poll can't be added to a media announcement. The text above becomes its caption.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if isPreparingMedia {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Preparing media…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task { await loadPhoto(item) }
        }
        .onChange(of: videoItem) { _, item in
            guard let item else { return }
            videoItem = nil
            Task { await loadVideo(item) }
        }
    }

    private func setPicked(_ picked: ChannelPickedMedia) {
        pickedMedia = picked
        uploadedMedia = nil
        postError = nil
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        isPreparingMedia = true
        defer { isPreparingMedia = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            postError = "That photo could not be read. Your caption is still here — try another photo."
            return
        }
        let type = item.supportedContentTypes.first(where: { $0.conforms(to: .image) }) ?? .jpeg
        let mimeType = type.preferredMIMEType ?? "image/jpeg"
        let ext = type.preferredFilenameExtension ?? "jpg"
        let id = UUID().uuidString
        setPicked(ChannelPickedMedia(
            id: id, kind: .photo,
            prepared: PreparedMedia(id: id, kind: .image, data: data, mimeType: mimeType, filename: "Photo.\(ext)", altText: ""),
            photoData: data
        ))
    }

    private func loadVideo(_ item: PhotosPickerItem) async {
        isPreparingMedia = true
        defer { isPreparingMedia = false }
        guard let picked = try? await item.loadTransferable(type: ChannelPickedVideoFile.self) else {
            postError = "That video could not be read. Your caption is still here — try another video."
            return
        }
        let type = item.supportedContentTypes.first(where: { $0.conforms(to: .movie) }) ?? .mpeg4Movie
        let mimeType = type.preferredMIMEType ?? "video/mp4"
        let byteCount = (try? picked.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let duration = try? await AVURLAsset(url: picked.url).load(.duration).seconds
        let id = UUID().uuidString
        setPicked(ChannelPickedMedia(
            id: id, kind: .video,
            prepared: PreparedMedia(
                id: id, kind: .video, fileURL: picked.url, mimeType: mimeType,
                filename: "Video.\(type.preferredFilenameExtension ?? "mp4")", altText: "",
                byteCount: byteCount, checksum: nil, width: nil, height: nil,
                duration: duration, pageCount: nil
            )
        ))
    }

    private func useVoiceNote(_ note: ModulaVoiceNote) {
        let byteCount = (try? note.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let id = UUID().uuidString
        setPicked(ChannelPickedMedia(
            id: id, kind: .voice,
            prepared: PreparedMedia(
                id: id, kind: .audio, fileURL: note.fileURL, mimeType: "audio/mp4",
                filename: "Voice note.m4a", altText: "",
                byteCount: byteCount, checksum: nil, width: nil, height: nil,
                duration: TimeInterval(note.durationMs) / 1000, pageCount: nil
            )
        ))
    }

    private var pollEditor: some View {
        Section("Poll options") {
            ForEach(pollDraft.options.indices, id: \.self) { index in
                TextField("Option \(index + 1) (max 25 characters)", text: $pollDraft.options[index])
                    .accessibilityIdentifier("channels.composer.poll.option.\(index)")
            }
            .onDelete { offsets in
                guard pollDraft.options.count > 2 else { return }
                pollDraft.options.remove(atOffsets: offsets)
            }
            if pollDraft.options.count < 4 {
                Button("Add option") { pollDraft.options.append("") }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Closes in")
                    .font(.subheadline.weight(.semibold))
                // Likewise an in-form picker: the shared capsule.
                ModulaSegmentedControl(
                    "Closes in",
                    selection: $pollDuration,
                    options: [3600, 86400, 259200, 604800] as [TimeInterval],
                    identifier: { "channels.composer.poll.duration.\(Int($0))" }
                ) { Self.durationTitle($0) }
            }
            Picker("Results", selection: $pollDraft.resultsVisibility) {
                ForEach(ChannelPollResultsVisibility.allCases, id: \.self) { rule in
                    Text(rule.title).tag(rule)
                }
            }
            .accessibilityIdentifier("channels.composer.poll.results")
            Toggle("Allow vote changes", isOn: $pollDraft.allowsVoteChanges)
                .accessibilityIdentifier("channels.composer.poll.changes")
            Text("2–4 options, 25 characters each, all different. \(pollDraft.allowsVoteChanges ? "Followers can change their vote until the poll closes." : "Each follower votes once, with no changes.") You can end the poll early from the announcement.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private static func durationTitle(_ duration: TimeInterval) -> String {
        switch duration {
        case 60 * 60: "1 hour"
        case 24 * 60 * 60: "1 day"
        case 3 * 24 * 60 * 60: "3 days"
        default: "7 days"
        }
    }

    private func post() async {
        postError = nil
        isPosting = true
        defer { isPosting = false }
        store.clearActionError()
        switch kind {
        case .text:
            if await store.postText(channelID: channel.id, text: trimmedText) {
                dismiss()
            } else {
                postError = store.actionError ?? "Could not post. Try again."
                store.clearActionError()
            }
        case .media:
            // Upload first, then post — two steps, one retry story. A
            // failure at either step leaves this sheet exactly as it was
            // (caption and picked item intact); a failed post also keeps
            // the finished upload, so the retry does not upload twice.
            let attachment: ChannelMediaAttachment
            if let uploadedMedia {
                attachment = uploadedMedia
            } else if let pickedMedia {
                guard let uploaded = await store.uploadMedia(pickedMedia.prepared, kind: pickedMedia.kind) else {
                    postError = store.actionError ?? "Could not upload. Your caption and media are still here — try again."
                    store.clearActionError()
                    return
                }
                self.uploadedMedia = uploaded
                attachment = uploaded
            } else {
                return
            }
            if await store.postMedia(channelID: channel.id, caption: trimmedText, media: attachment) {
                dismiss()
            } else {
                postError = store.actionError ?? "Could not post. Your caption and media are still here — try again."
                store.clearActionError()
            }
        case .poll:
            switch await store.postPoll(channelID: channel.id, draft: draftForPosting, duration: pollDuration) {
            case .posted:
                dismiss()
            case .attachFailed:
                attachFailed = true
            case .failed:
                postError = store.actionError ?? "Could not post. Try again."
                store.clearActionError()
            }
        }
    }
}
