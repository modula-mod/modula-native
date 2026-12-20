import SwiftUI

// MARK: - TikTok-style right rail

struct ReelTikTokRail: View {
    let reel: Reel
    let post: SocialPost
    var isPlaying: Bool = true
    var onComment: () -> Void
    var onShare: () -> Void
    /// Long-press on Like: opens the shared reaction strip next to it (global frame of the heart).
    var onReactionsRequested: ((CGRect) -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @State private var heartFrame: CGRect = .zero
    @State private var suppressLikeTap = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set only by a follow this rail actually completed; until then the
    /// server's own `isFollowing` is the truth.
    @State private var followedHere = false
    @State private var followBusy = false
    /// Brief "followed" confirmation: the + morphs into a checkmark, then the badge leaves.
    @State private var justFollowed = false

    private var relationship: ReelViewerRelationship {
        ReelViewerRelationship.resolve(
            creatorID: reel.creator.id, creatorActorID: reel.creatorActorID,
            creatorHandle: reel.creator.handle,
            serverIsFollowing: followedHere ? true : reel.creatorIsFollowing,
            isSignedIn: app.auth.isSignedIn,
            ownID: app.profile.ownProfile?.id, ownActorID: app.profile.ownProfile?.actorID,
            ownHandle: app.profile.ownProfile?.handle ?? app.auth.account?.primaryHandle,
            actingActorID: app.actingActor.actingActorId,
            actingHandle: app.actingActor.actingHandle ?? app.actingActor.actingProfile?.handle
        )
    }

    var body: some View {
        // One Liquid Glass rail: the same white SF Symbol family in glass
        // circles, a real count under each, every target at least 44pt.
        // Only the like heart takes colour when active; Save fills white.
        // Like, comments and save are post actions, so a reel with no
        // post behind it does not offer buttons that could only fail.
        VStack(spacing: 10) {
            creator
            if reel.postID != nil {
            railButton("heart.fill", count: max(post.likeCount, post.reactionCount), active: post.liked, tint: .red, label: post.liked ? "Unlike" : "Like") {
                // The release after a long-press (strip opened) must not also toggle the like.
                if suppressLikeTap { suppressLikeTap = false; return }
                Task { await app.postActions.toggleLike(post) }
                if !app.actingActor.isActingAsNonPrimary { HapticEngine.shared.play(.lightImpact) }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { heartFrame = $0 }
            // Quick taps finish long before 0.4 s, so this never delays a normal like.
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                guard let onReactionsRequested else { return }
                suppressLikeTap = true
                HapticEngine.shared.play(.contextOpen)
                onReactionsRequested(heartFrame)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(800))
                    suppressLikeTap = false
                }
            })
            .accessibilityAction(named: "React") { onReactionsRequested?(heartFrame) }
            .accessibilityHint(app.actingActor.engagementPauseHint(.like) ?? "")
            railButton("bubble.right.fill", count: post.replyCount, active: false, label: "Comments", id: "ellipsis.bubble.fill") { onComment() }
            railButton(post.saved ? "bookmark.fill" : "bookmark", count: 0, active: post.saved, label: post.saved ? "Unsave" : "Save", id: "bookmark.fill") {
                Task { await app.postActions.toggleSave(post) }
            }
            }
            railButton("paperplane.fill", count: 0, active: false, label: "Share", id: "arrowshape.turn.up.right.fill") { onShare() }
            if reel.audio != nil { soundDisc }
        }
        .foregroundStyle(.white)
        .padding(.trailing, 10)
        .padding(.bottom, ModulaSpacing.lg)
    }

    private var creator: some View {
        ZStack(alignment: .bottom) {
            Button {
                app.navigation.push(.profile(reel.creator.routeID, .overview))
                HapticEngine.shared.play(.navigation)
            } label: {
                ModulaAvatar(initials: reel.creator.initials, url: reel.creator.avatarURL, size: 48, name: reel.creator.displayName)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("reels.avatar")
            if relationship.showsFollowBadge {
                Button {
                    guard !followBusy else { return }
                    followBusy = true
                    Task {
                        let ok = await app.profile.follow(profileID: reel.creator.id, handle: reel.creator.handle)
                        followBusy = false
                        guard ok else { return }
                        HapticEngine.shared.play(.followComplete)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6)) { justFollowed = true }
                        try? await Task.sleep(for: .milliseconds(reduceMotion ? 300 : 850))
                        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { followedHere = true }
                    }
                } label: {
                    // White badge, black glyph (never accent/coral). Hit area padded to 44 pt.
                    Image(systemName: justFollowed ? "checkmark" : "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(.white))
                        .scaleEffect(justFollowed && !reduceMotion ? 1.12 : 1)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .offset(y: 21)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
                .disabled(justFollowed)
                .accessibilityLabel(justFollowed ? "Following \(reel.creator.displayName)" : "Follow \(reel.creator.displayName)")
                .accessibilityIdentifier("reels.follow")
                .accessibilityHint(app.actingActor.engagementPauseHint(.follow) ?? "")
            }
        }
        .padding(.bottom, ModulaSpacing.xs)
    }

    private var soundDisc: some View {
        let title = ReelSoundPillText.title(audio: reel.audio) ?? ""
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.25), .black.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
            Image(systemName: "music.note")
                .font(.system(size: 16, weight: .semibold))
            ModulaAvatar(initials: reel.creator.initials, url: reel.creator.avatarURL, size: 18)
                .clipShape(Circle())
        }
        // Spins only while the video is actually playing; static under Reduce Motion.
        .modifier(DiscSpin(active: isPlaying && !ModulaEffectGate.reduceMotion(reduceMotion)))
        .accessibilityLabel(title)
    }

    private func railButton(_ symbol: String, count: Int, active: Bool, tint: Color = .white, label: String, id: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: ModulaSpacing.hairline) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(active ? tint : .white)
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : active)
                    .frame(width: 48, height: 48)
                    .modulaGlass(in: Circle(), tint: .black.opacity(0.22), specular: true)
                    .environment(\.colorScheme, .dark)
                // Always reserve the count line so rail spacing stays even.
                Text(count > 0 ? (ModulaCountFormat.compact(count) ?? "\(count)") : " ")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .contentTransition(.numericText())
            }
            .frame(minWidth: 56, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: .selection))
        .accessibilityLabel(label)
        .accessibilityValue(count > 0 ? "\(count)" : "")
        .accessibilityIdentifier("reels.rail.\(id ?? symbol)")
    }
}

// MARK: - Caption + music marquee

struct ReelCaptionBlock: View {
    let reel: Reel
    var showsCaption = true
    /// Round 37: drives the sound pill's equalizer and the marquee (active, playing reel only).
    var isPlaying = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    /// Speed: read twice per render (the `isEmpty` check and the chip row) and re-split the caption each time;
    /// now parsed once per caption and cached alongside the styled caption.
    private var hashtags: [String] {
        guard let text = reel.caption else { return [] }
        return ReelCaptionStyle.hashtags(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Button {
                appOpenProfile()
            } label: {
                Text("@\(reel.creator.handle)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            provenancePill
            if showsCaption, let caption = reel.caption, !caption.isEmpty {
                Button {
                    withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .spring(response: 0.32, dampingFraction: 0.86)) { expanded.toggle() }
                    HapticEngine.shared.play(.selection)
                } label: {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        // Expanded: scrolls inside a capped height instead of pushing the rail off.
                        if expanded {
                            ScrollView(.vertical) {
                                Text(ReelCaptionStyle.styled(caption))
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .scrollIndicators(.hidden)
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(maxHeight: 220)
                        } else {
                            Text(ReelCaptionStyle.styled(caption))
                                .font(.subheadline)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        if caption.count > 80 {
                            Text(expanded ? "less" : "more")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.7))
                                .contentTransition(.opacity)
                        }
                    }
                    .frame(maxWidth: 280, alignment: .leading)
                    .padding(expanded ? 10 : 0)
                    .background {
                        // Legibility backing only while expanded (cheap: a flat colour, no blur).
                        if expanded {
                            RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous).fill(.black.opacity(0.38))
                                .transition(.opacity)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Collapses the caption" : "Shows the full caption")
                .transition(.opacity)
            }
            if showsCaption, !hashtags.isEmpty {
                // Tappable hashtags → Search (was static text).
                // Round 37: glass chips, "+N" for the rest.
                let chips = ReelSoundPillText.chips(hashtags)
                HStack(spacing: 6) {
                    ForEach(chips.shown, id: \.self) { tag in
                        Button {
                            app.navigation.push(.search(.root(tag)))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            ReelTagChip(title: tag)
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .accessibilityLabel("Search \(tag)")
                    }
                    if chips.more > 0 {
                        Button {
                            withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .spring(response: 0.32, dampingFraction: 0.86)) { expanded = true }
                        } label: {
                            ReelTagChip(title: "+\(chips.more)")
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .accessibilityLabel("\(chips.more) more hashtags in the caption")
                    }
                }
            }
            musicMarquee
        }
        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
    }

    @Environment(AppEnvironment.self) private var app
    private func appOpenProfile() {
        app.navigation.push(.profile(reel.creator.routeID, .overview))
        HapticEngine.shared.play(.navigation)
    }

    /// Finds 427/428: permanent credit for a server-linked reel. Not
    /// gated on the captions toggle — turning captions off must not
    /// strip provenance — and absent entirely when the server sends
    /// none, so a withdrawn source is never pointed at from here.
    /// The route opens the original reel itself, where its identity
    /// and context are; no creator name is guessed from an id, and
    /// the clip window is stated, not promised as a seek.
    @ViewBuilder private var provenancePill: some View {
        if let provenance = reel.provenance {
            Button {
                app.navigation.push(.reels(.reel(provenance.sourceReelID)))
                HapticEngine.shared.play(.navigation)
            } label: {
                Label(provenance.label, systemImage: provenance.kind.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(.black.opacity(0.38), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(provenance.accessibilityLabel)
            .accessibilityIdentifier("reels.provenance")
        }
    }

    /// Glass sound pill, only for audio the server actually attributed.
    @ViewBuilder private var musicMarquee: some View {
        if let title = ReelSoundPillText.title(audio: reel.audio) {
            ReelSoundPill(title: title,
                          isPlaying: isPlaying,
                          reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion))
        }
    }
}

// MARK: - Long-press quick menu

struct ReelQuickMenu: View {
    var rate: Float
    var captionsOn: Bool
    var clearDisplay: Bool
    var onRate: (Float) -> Void
    /// Find 164A: a local, in-memory hide — not feed feedback, so it
    /// is not labelled "Not interested".
    var onHide: () -> Void
    /// Nil when the reel has no post to save: no tile, no silent failure.
    var onSave: (() -> Void)? = nil
    var onToggleCaptions: () -> Void
    var onToggleClear: () -> Void
    var autoScroll = false
    var onToggleAutoScroll: () -> Void = {}
    var onCopyLink: (() -> Void)? = nil
    /// Keep watching in the floating dock / system Picture in Picture (nil hides the row).
    var onMiniPlayer: (() -> Void)? = nil
    var onPictureInPicture: (() -> Void)? = nil
    var onCopyCaption: (() -> Void)? = nil
    var onShareCard: (() -> Void)? = nil
    /// Remix / Duet: opens the P7 editor (Duet / Stitch / Remix + templates).
    var onRemix: (() -> Void)? = nil
    /// P7: add this reel to a Series.
    var onAddToSeries: (() -> Void)? = nil
    /// P7: retention insights — only passed for the viewer's own reels.
    var onInsights: (() -> Void)? = nil
    var onSleepTimer: ((Int) -> Void)? = nil
    var sleepMinutesLeft: Int? = nil
    /// Nil unless this reel is a stranger's post the server can be
    /// told about: Reels drew no report row at all, and a row for a
    /// reel with no post would be a fake one.
    var onReport: ((ModulaReportCategory) -> Void)? = nil
    var onDismiss: () -> Void

    private static let rates: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        // Compact Notes-style menu: a row of three icon actions, then a short list with normal
        // row heights. Speed is a picker in the first tile instead of four separate rows.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ModulaSpacing.xs) {
                Menu {
                    Picker("Playback speed", selection: Binding(
                        get: { Self.rates.min(by: { abs($0 - Double(rate)) < abs($1 - Double(rate)) }) ?? 1 },
                        set: { onRate(Float($0)); onDismiss() }
                    )) {
                        ForEach(Self.rates, id: \.self) { value in
                            Text(value == 1 ? "Normal" : String(format: "%g×", value)).tag(value)
                        }
                    }
                } label: {
                    tile(abs(rate - 1) < 0.01 ? "Speed" : String(format: "%g×", Double(rate)), symbol: "gauge.with.needle")
                }
                .accessibilityLabel("Playback speed")
                .accessibilityValue(String(format: "%g times", Double(rate)))
                .accessibilityIdentifier("reels.menu.speed")
                if let onSave {
                    Button { onSave(); onDismiss() } label: { tile("Save", symbol: "bookmark") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reels.menu.save")
                }
                if let onCopyLink {
                    Button { onCopyLink(); onDismiss() } label: { tile("Copy link", symbol: "link") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reels.menu.copylink")
                }
            }
            .padding(ModulaSpacing.xs)

            Divider().padding(.horizontal, ModulaSpacing.sm)

            VStack(spacing: 0) {
                if let onMiniPlayer {
                    row("Mini player", symbol: "rectangle.inset.bottomright.filled", id: "reels.menu.miniplayer", action: onMiniPlayer)
                }
                if let onPictureInPicture {
                    row("Picture in Picture", symbol: "pip.enter", id: "reels.menu.pip", action: onPictureInPicture)
                }
                row("Captions", symbol: "captions.bubble", checked: captionsOn, id: "reels.menu.captions", action: onToggleCaptions)
                row(clearDisplay ? "Show controls" : "Clear display", symbol: "eye", id: "reels.menu.clear", action: onToggleClear)
                row("Auto-scroll", symbol: "arrow.down.to.line.circle", checked: autoScroll, id: "reels.menu.autoscroll", action: onToggleAutoScroll)
                    .accessibilityHint("Moves to the next reel when a video ends")
                if let onSleepTimer {
                    Menu {
                        ForEach([15, 30, 45, 60], id: \.self) { m in
                            Button("\(m) minutes") { onSleepTimer(m); onDismiss() }
                        }
                        if sleepMinutesLeft != nil {
                            Button("Turn Off", systemImage: "xmark", role: .destructive) { onSleepTimer(0); onDismiss() }
                        }
                    } label: {
                        rowLabel(sleepMinutesLeft.map { "Sleep timer · \($0) min" } ?? "Sleep timer", symbol: "moon.zzz", checked: false)
                    }
                    .accessibilityIdentifier("reels.menu.sleep")
                }
                if let onCopyCaption {
                    row("Copy caption", symbol: "text.quote", id: "reels.menu.copycaption", action: onCopyCaption)
                }
                if let onShareCard {
                    row("Share as card", symbol: "rectangle.portrait.on.rectangle.portrait.angled", id: "reels.menu.sharecard", action: onShareCard)
                }
                if let onRemix {
                    row("Remix or Duet", symbol: "rectangle.split.2x1", id: "reels.menu.remix", action: onRemix)
                }
                if let onAddToSeries {
                    row("Add to Series", symbol: "rectangle.stack", id: "reels.menu.series", action: onAddToSeries)
                }
                if let onInsights {
                    row("Reel insights", symbol: "chart.bar", id: "reels.menu.insights", action: onInsights)
                }
            }
            .padding(.vertical, ModulaSpacing.xxs)

            Divider().padding(.horizontal, ModulaSpacing.sm)

            VStack(spacing: 0) {
                row("Hide reel", symbol: "eye.slash", id: "reels.menu.hide", action: onHide)
                if let onReport {
                    Menu {
                        ForEach(ModulaReportCategory.allCases) { category in
                            Button(category.title, role: .destructive) { onReport(category); onDismiss() }
                        }
                    } label: {
                        rowLabel("Report reel", symbol: "flag", checked: false)
                    }
                    .accessibilityIdentifier("reels.menu.report")
                }
            }
            .padding(.vertical, ModulaSpacing.xxs)
        }
        .frame(width: 270)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false, specular: true)
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onDismiss)
    }

    private func tile(_ title: String, symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
            // Round 53: wraps instead of shrinking or cutting off (large text, long localisations).
            Text(title)
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous).fill(Color.primary.opacity(0.08)))
        .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
    }

    private func row(_ title: String, symbol: String, checked: Bool? = nil, id: String, action: @escaping () -> Void) -> some View {
        Button { action(); onDismiss() } label: {
            rowLabel(title, symbol: symbol, checked: checked == true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked == true ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// Round 53: one row label for buttons and the sleep-timer menu (it was a hand-copied twin).
    private func rowLabel(_ title: String, symbol: String, checked: Bool) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Text(title).font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if checked {
                Image(systemName: "checkmark").font(.subheadline.weight(.semibold))
            }
            Image(systemName: symbol).font(.body).frame(width: 22)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, ModulaSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: - Following / For You tabs

struct ReelFeedTabs: View {
    @Binding var tab: ReelFeedTab
    /// Compact variant for narrow phones (<388pt), where the full-size control
    /// would push the "For You" label behind Create (review, 2026-12-01).
    /// Wider phones keep the non-compact Drafts sizing (Andrei, 2026-11-30).
    var compact = false
    var body: some View {
        // Shared segmented control, forced dark so it reads over video.
        ModulaSegmentedControl("Reels feed", selection: $tab, options: ReelFeedTab.allCases, compact: compact,
                               identifier: { "reels.tab.\($0.rawValue)" }) { $0.title }
            .fixedSize()
            .environment(\.colorScheme, .dark)
    }
}

enum ReelFeedTab: String, CaseIterable, Identifiable {
    case following, forYou
    var id: Self { self }
    var title: String { self == .following ? "Following" : "For You" }
}

// MARK: - Loading shimmer

struct ReelLoadingShimmer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Color.black
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Capsule().fill(.white.opacity(0.15)).frame(width: 120, height: 14)
                        Capsule().fill(.white.opacity(0.1)).frame(width: 200, height: 12)
                        Capsule().fill(.white.opacity(0.1)).frame(width: 160, height: 12)
                    }
                    Spacer()
                    VStack(spacing: ModulaSpacing.md) {
                        Circle().fill(.white.opacity(0.15)).frame(width: 48, height: 48)
                        ForEach(0..<4, id: \.self) { _ in
                            Capsule().fill(.white.opacity(0.12)).frame(width: 36, height: 36)
                        }
                    }
                }
                .padding(ModulaSpacing.lg)
            }
        }
        .ignoresSafeArea()
        .modulaShimmer(!ModulaEffectGate.reduceMotion(reduceMotion))
        .accessibilityLabel("Loading reels")
    }
}

/// Continuous rotation that pauses in place when playback pauses.
private struct DiscSpin: ViewModifier {
    var active: Bool
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in
            let angle = (context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5)) / 5 * 360
            content.rotationEffect(.degrees(active ? angle : 0))
        }
    }
}

/// Seamless looping marquee: scrolls only when the text is wider than the box.
struct ReelMarqueeText: View {
    let text: String
    var reduceMotion: Bool
    /// Round 37 speed: only the active, playing reel scrolls.
    var active = true
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    private let gap: CGFloat = 36
    private let speed: Double = 28

    var body: some View {
        let overflow = textWidth > boxWidth && boxWidth > 0 && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !overflow || !active)) { context in
            let cycle = Double(textWidth + gap)
            let offset = overflow && active ? (context.date.timeIntervalSinceReferenceDate * speed).truncatingRemainder(dividingBy: max(cycle, 1)) : 0
            HStack(spacing: gap) {
                label
                if overflow { label }
            }
            .offset(x: -offset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
        .accessibilityLabel(text)
    }

    private var label: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
    }
}


/// Reel captions: #hashtags and @mentions in bold, so they read as tappable-looking tags over video, with a soft
/// shadow for legibility on bright frames. Cached per caption (captions re-render on every progress tick).
enum ReelCaptionStyle {
    nonisolated(unsafe) private static var cache: [String: AttributedString] = [:]
    nonisolated(unsafe) private static var tagCache: [String: [String]] = [:]
    static func hashtags(_ caption: String) -> [String] {
        // Find 253a B1: chips are tappable and read aloud ("Search #tag"),
        // so a tag inside a spoiler or details body must never become one.
        let caption = ModulaRichText.redactingHiddenContent(in: caption)
        if let hit = tagCache[caption] { return hit }
        let tags = caption.split(whereSeparator: \.isWhitespace).compactMap { token -> String? in
            let t = String(token)
            return t.hasPrefix("#") && t.count > 1 ? t : nil
        }
        if tagCache.count > 64 { tagCache.removeAll() }
        tagCache[caption] = tags
        return tags
    }
    static func styled(_ caption: String) -> AttributedString {
        if let hit = cache[caption] { return hit }
        let caption = ModulaRichText.plainText(caption)
        var out = AttributedString()
        var first = true
        for token in caption.split(separator: " ", omittingEmptySubsequences: false) {
            if !first { out += AttributedString(" ") }
            first = false
            var piece = AttributedString(String(token))
            if (token.hasPrefix("#") || token.hasPrefix("@")) && token.count > 1 {
                piece.font = .subheadline.weight(.bold)
            }
            out += piece
        }
        if cache.count > 64 { cache.removeAll() }
        cache[caption] = out
        return out
    }
}


/// Story-sized share image for a reel: creator, caption (hashtags bold), engagement and the Modula link,
/// over the reel's poster colour. Rendered on device with ImageRenderer; shared via the system sheet.
struct ReelShareCard: View {
    let reel: Reel
    var body: some View {
        let base = Color(hex: reel.posterColor ?? "#1B3A4B")
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [base, base.opacity(0.75), .black], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle.fill").font(.system(size: 30, weight: .bold))
                    Text("Reel").font(.system(size: 30, weight: .heavy, design: .rounded))
                }
                Spacer()
                Text("@\(reel.creator.handle)").font(.system(size: 34, weight: .bold))
                if let caption = reel.caption, !caption.isEmpty {
                    Text(ReelCaptionStyle.styled(String(caption.prefix(220)))).font(.system(size: 28)).lineLimit(6)
                }
                HStack(spacing: 22) {
                    Label("\(reel.engagement.likeCount)", systemImage: "heart.fill")
                    Label("\(reel.engagement.replyCount)", systemImage: "bubble.right.fill")
                }
                .font(.system(size: 24, weight: .semibold))
                Text("Watch on Modula").font(.system(size: 22, weight: .semibold)).opacity(0.8)
            }
            .foregroundStyle(.white)
            .padding(56)
        }
        .frame(width: 1080 / 2, height: 1920 / 2)
    }

    @MainActor static func render(_ reel: Reel) -> UIImage? {
        let renderer = ImageRenderer(content: ReelShareCard(reel: reel))
        renderer.scale = 2
        return renderer.uiImage
    }
}
