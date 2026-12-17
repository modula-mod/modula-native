import SwiftUI

// MARK: - Home sections as Board widgets (2026-12-17 widget overhaul)
//
// Home grew a second, parallel system next to the Board: sections
// (Greeting, What's on your mind?, modula Connect, Reels) that the Board
// could not show, while the Board had widgets Home could not. The
// direction is one widget system: these faces give the sections Board
// forms with the same real data and the same behaviour, drawn as tiles.
// (Quick Actions and Modules already had widget kinds; their faces now
// read the same sources as the sections — see BoardQuickActions and
// BoardModulesFace. Stories is excluded by Andrei's word and untouched.)

/// The Greeting section as a widget: the time-of-day line, your name,
/// the date and the streak — the same facts the hero card shows, from
/// the same sources (`HomeGreeting`, the profile, the Mascot streak),
/// without the hero's scenic artwork, which belongs to the hero.
/// The minute tick is scoped to this face, like the hero's own.
struct BoardGreetingFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            content(now: ctx.date)
        }
    }

    private func content(now: Date) -> some View {
        let name = HomeGreeting.name(
            displayName: app?.profile.ownProfile?.displayName,
            handle: app?.profile.ownProfile?.handle ?? app?.auth.account?.primaryHandle)
        let streak = MascotProgressStore.shared.streak
        let hour = Calendar.current.component(.hour, from: now)
        return Button {
            guard let app else { return }
            app.navigation.open(app.navigation.root(for: .profile))
            HapticEngine.shared.play(.navigation)
        } label: {
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        Image(systemName: HomeGreeting.symbol(for: now))
                            .font(.system(size: 20, weight: .semibold))
                            .symbolRenderingMode(.multicolor)
                        Text(HomeGreeting.line(for: now))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(name)
                            .font(.system(size: 17, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        Text(HomeGreeting.dateChip(now))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 24)
                case .round:
                    VStack(spacing: 4) {
                        Image(systemName: HomeGreeting.symbol(for: now))
                            .font(.system(size: 24, weight: .semibold))
                            .symbolRenderingMode(.multicolor)
                        Text(HomeGreeting.line(for: now))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(name)
                            .font(.system(size: 24, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(26)
                case .square, .tall:
                    VStack(alignment: .leading, spacing: 4) {
                        Label(HomeGreeting.line(for: now), systemImage: HomeGreeting.symbol(for: now))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .symbolRenderingMode(.multicolor)
                        Text(name)
                            .font(.system(size: 32, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                        Spacer(minLength: 0)
                        Text(HomeGreeting.dateChip(now))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if streak > 1 { streakLabel(streak) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(BoardMetrics.padding)
                case .wide, .big:
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(HomeGreeting.line(for: now), systemImage: HomeGreeting.symbol(for: now))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .symbolRenderingMode(.multicolor)
                            Text(name)
                                .font(.system(size: size == .medium ? 34 : 40, weight: .heavy, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                            HStack(spacing: 10) {
                                Text(HomeGreeting.dateChip(now))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                if streak > 1 { streakLabel(streak) }
                            }
                        }
                        Spacer(minLength: 0)
                        Image(HomeMolibooGreeting.sprout(hour: hour))
                            .resizable()
                            .scaledToFit()
                            .frame(width: size == .medium ? 54 : 72, height: size == .medium ? 54 : 72)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(BoardMetrics.padding)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .accessibilityLabel("\(HomeGreeting.line(for: now)) \(name)")
        .accessibilityHint("Opens your identity")
    }

    private func streakLabel(_ streak: Int) -> some View {
        Label("\(streak)-day streak", systemImage: "flame.fill")
            .font(.system(size: 12, weight: .bold))
            .symbolRenderingMode(.multicolor)
    }
}

/// The "What's on your mind?" section as a widget: your avatar, the
/// prompt, and the same doors the section offers — post, photo, video,
/// article — opening the same composers. (The section's hero morph is
/// Home-page machinery and stays there; the widget opens plainly.)
/// Signed out it says so, like the section, which is not mounted at all.
struct BoardComposerFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @State private var showsArticleEditor = false

    var body: some View {
        Group {
            if let app, app.auth.isSignedIn {
                row(app)
            } else {
                BoardStatusFace(size: size, title: "What's on your mind?", symbol: "square.and.pencil",
                                message: "Sign in to post.")
            }
        }
        .fullScreenCover(isPresented: $showsArticleEditor) {
            if let app {
                ArticleEditorView(client: app.client, capabilities: app.postActions.capabilities)
            }
        }
    }

    private func row(_ app: AppEnvironment) -> some View {
        HStack(spacing: 10) {
            ModulaAvatar(
                initials: ProfileTabAvatarRenderer.initials(profile: app.profile.ownProfile, account: app.auth.account),
                url: app.profile.ownProfile?.avatarURL,
                size: size == .pill ? 32 : 38,
                name: app.profile.ownProfile?.displayName)
                .accessibilityHidden(true)
            Button {
                app.navigation.open(.compose(.post))
                HapticEngine.shared.play(.navigation)
            } label: {
                Text("What's on your mind?")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("What's on your mind?")
            icon("photo.on.rectangle", "Photo", .photo, app)
            if size != .pill {
                icon("video", "Video", .video, app)
                Button {
                    showsArticleEditor = true
                } label: {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                .accessibilityLabel("Write an article")
            }
        }
        .padding(.horizontal, size == .pill ? 18 : BoardMetrics.padding)
        .frame(maxHeight: .infinity)
    }

    private func icon(_ symbol: String, _ label: String, _ route: ComposeRoute, _ app: AppEnvironment) -> some View {
        Button {
            app.navigation.open(.compose(route))
            HapticEngine.shared.play(.navigation)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(label)
    }
}

/// The modula Connect section as a widget — the same honest preview
/// card the section shows (`ConnectPromoCard`): a look at phone numbers
/// inside modula, no numbers available yet, opening the Connect preview
/// module. This is not the Modula Number widget, which stays gated: no
/// number has been issued to anyone.
struct BoardConnectFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Button {
            app?.navigation.open(.module(ConnectPreview.moduleID, localPath: nil))
            HapticEngine.shared.play(.selection)
        } label: {
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        ModulaConnectMark(size: 28)
                        Text("modula Connect preview")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        chevron
                    }
                    .padding(.horizontal, 24)
                case .round, .square:
                    VStack(spacing: 8) {
                        ModulaConnectMark(size: 44)
                        Text("modula Connect")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Preview — no numbers are available yet.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(size == .circle ? 26 : BoardMetrics.padding)
                case .wide, .big, .tall:
                    HStack(spacing: 14) {
                        ModulaConnectMark(size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("modula Connect preview")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("A look at phone numbers inside modula. No numbers are available yet.")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        chevron
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(BoardMetrics.padding)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .accessibilityLabel("modula Connect preview. A look at phone numbers inside modula. No numbers are available yet.")
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.tertiary)
    }
}

/// The Reels section as a widget: a door to Reels, honestly drawn as
/// one — the same play mark, words and destination as the section, and
/// no stand-in thumbnails for videos that are not these videos.
struct BoardReelsFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Button {
            app?.navigation.push(.reels(.feed))
            HapticEngine.shared.play(.navigation)
        } label: {
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 22, weight: .semibold))
                        Text("Reels")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 4)
                        chevron
                    }
                    .padding(.horizontal, 24)
                case .round, .square:
                    VStack(spacing: 8) {
                        badge(46)
                        Text("Reels")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Short videos in modula")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(size == .circle ? 26 : BoardMetrics.padding)
                case .wide, .big, .tall:
                    HStack(spacing: 12) {
                        badge(44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Reels")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("Short videos in modula")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        chevron
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(BoardMetrics.padding)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .accessibilityLabel("Watch Reels")
    }

    private func badge(_ diameter: CGFloat) -> some View {
        Image(systemName: "play.rectangle.fill")
            .font(.system(size: diameter * 0.48, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: diameter, height: diameter)
            .background(RoundedRectangle(cornerRadius: diameter * 0.28, style: .continuous)
                .fill(Color.primary.opacity(0.08)))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.tertiary)
    }
}
