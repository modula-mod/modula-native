import SwiftUI

// MARK: - Identity marks and kind surfaces (Andrei, 2026-12-14 10:03)
//
// Same Modula design language throughout -- palette tokens in all
// eight themes, glass, the shared post shelf, en-GB identity language
// -- with the difference carried by architecture, silhouette, section
// order and verbs, never by a new palette per kind and never by
// invented data. A person keeps the circle in its cover notch and the
// established surface untouched; an organisation is a headquarters
// (architectural band, squircle monogram seal on a plinth line), a
// team is people-forward (clustered mark, name beside it), a page is
// a masthead whose category sets the emphasis. The monogram is
// first-class: no server write path can save a secondary identity a
// logo or cover today, so the seal is the brand mark, and a real image
// simply takes the seal's shape when one can exist.

/// The identity's own colour: its chosen look when the DTO carried
/// one, else material seeded by its handle. Never the viewer's grey
/// accent, which made every team and organisation the same bland
/// tile on Andrei's phone (2026-12-16).
func identityArtColour(chosen: Color?, handle: String, name: String, dark: Bool) -> Color {
    chosen ?? Color(hue: IdentityArtSeed.hue(handle: handle, name: name),
                    saturation: dark ? 0.52 : 0.58,
                    brightness: dark ? 0.72 : 0.52)
}

/// The monogram's ground and ink together, never white ink assumed:
/// a chosen colour is only moved far enough to clear 3:1 against the
/// scheme's ground, so a pale choice in the dark (and a bright seeded
/// hue) swallowed a white monogram whole. The shared contrast palette
/// is opaque -- no fade over an unknown canvas -- and picks the ink by
/// WCAG luminance, deepening the ground only as far as 4.5:1 needs or
/// keeping a light colour light under black ink.
func identityMarkPalette(chosen: Color?, handle: String, name: String, dark: Bool)
    -> SettingsHeroContrast.Palette {
    SettingsHeroContrast.palette(
        for: identityArtColour(chosen: chosen, handle: handle, name: name, dark: dark))
}

/// The identity's mark at any size: seal, cluster, circle or plain
/// tile, from a real image when there is one and the struck monogram
/// when there is not.
struct IdentityMarkView: View {
    let shape: IdentityMarkShape
    let name: String
    var handle: String = ""
    var imageURL: URL? = nil
    var size: CGFloat = 44
    @ModulaLivePalette private var palette
    @Environment(\.profileAccentColor) private var chosenColour
    @Environment(\.colorScheme) private var scheme

    private var art: Color {
        identityArtColour(chosen: chosenColour, handle: handle, name: name, dark: scheme == .dark)
    }
    private var artPalette: SettingsHeroContrast.Palette {
        identityMarkPalette(chosen: chosenColour, handle: handle, name: name, dark: scheme == .dark)
    }
    private var corner: CGFloat { size * 0.30 }
    private var squircle: RoundedRectangle {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
    }

    var body: some View {
        Group {
            switch shape {
            case .circle:
                ModulaAvatar(initials: IdentityMonogram.initials(name: name, handle: handle),
                             url: imageURL, size: size, name: name)
            case .seal:
                seal
            case .cluster:
                // The seal with its unit dots in orbit: one name, more
                // than one person behind it -- without claiming to know
                // who, or how many.
                ZStack {
                    seal
                        .frame(width: size * 0.84, height: size * 0.84)
                        .offset(x: -size * 0.06, y: size * 0.06)
                    dot(diameter: size * 0.24)
                        .offset(x: size * 0.36, y: -size * 0.34)
                    dot(diameter: size * 0.15)
                        .offset(x: size * 0.42, y: -size * 0.02)
                    dot(diameter: size * 0.11)
                        .offset(x: size * 0.16, y: -size * 0.44)
                }
                .frame(width: size, height: size)
            case .plain:
                tile(fill: palette.surface, ring: nil)
            }
        }
        .accessibilityHidden(true)
    }

    private func dot(diameter: CGFloat) -> some View {
        Circle()
            .fill(art.opacity(0.85))
            .overlay(Circle().strokeBorder(palette.canvas, lineWidth: max(1, size * 0.03)))
            .frame(width: diameter, height: diameter)
    }

    private var seal: some View {
        tile(fill: nil, ring: artPalette.glyph.color.opacity(0.45))
    }

    @ViewBuilder
    private func tile(fill: Color?, ring: Color?) -> some View {
        let base = Group {
            if let imageURL {
                ModulaRemoteImage(url: imageURL, cacheKey: "avatar:\(imageURL.path)",
                                  maximumPixelSize: max(160, size * 3)) { phase in
                    switch phase {
                    case .success(let image):
                        Image(uiImage: image).resizable().scaledToFill()
                    case .loading, .failure:
                        monogram(fill: fill)
                    }
                }
            } else {
                monogram(fill: fill)
            }
        }
        base
            .frame(width: size, height: size)
            .clipShape(squircle)
            .overlay {
                squircle.strokeBorder(art.opacity(0.55), lineWidth: 1)
            }
            .overlay {
                // The engraved inner ring, only where it can be read.
                if let ring, size >= 36, imageURL == nil {
                    RoundedRectangle(cornerRadius: corner * 0.82, style: .continuous)
                        .strokeBorder(ring, lineWidth: 1)
                        .padding(size * 0.07)
                }
            }
    }

    private func monogram(fill: Color?) -> some View {
        ZStack {
            if let fill {
                fill
            } else {
                LinearGradient(
                    colors: [artPalette.top.color, artPalette.bottom.color],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Text(IdentityMonogram.initials(name: name, handle: handle))
                .font(.system(size: max(9, size * 0.34), weight: .bold, design: .rounded))
                .foregroundStyle(fill == nil ? artPalette.glyph.color : palette.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(size * 0.12)
        }
    }
}

// MARK: - Header

/// The kind header, shared by the surface and the founding preview so
/// what a person previews is what the surface renders. `topInset` is
/// the band's reach into the safe area on the full-bleed surface; a
/// preview card passes none.
struct IdentityKindHeader: View {
    let presentation: IdentityPresentation
    let name: String
    let handle: String
    var bio: String = ""
    var verifiedOrganisation: Bool = false
    var imageURL: URL? = nil
    var coverURL: URL? = nil
    var badges: [ProfileBadge] = []
    var topInset: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    var isPreview: Bool = false
    @ModulaLivePalette private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.profileAccentColor) private var chosenColour
    @Environment(\.colorScheme) private var scheme

    private var art: Color {
        identityArtColour(chosen: chosenColour, handle: handle, name: name, dark: scheme == .dark)
    }
    private var isPublication: Bool {
        if case .page(_, .publication) = presentation { return true }
        return false
    }
    private var isTeamShaped: Bool { presentation.markShape == .cluster }
    private var markSize: CGFloat { isPreview ? 62 : 78 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            band
            content
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.leading, leadingInset)
                .padding(.trailing, trailingInset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("identity.kind.header")
    }

    // The band: architecture, not decoration. Columns for an
    // organisation, a gathered field of dots for a team or community,
    // masthead rules for a page -- all palette and accent, so every
    // theme keeps its own canvas. A real cover, when one can exist,
    // takes the band whole.
    private var band: some View {
        ZStack {
            LinearGradient(
                colors: [art.opacity(scheme == .dark ? 0.78 : 0.88), art.opacity(0.45), palette.surface],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if let coverURL {
                ModulaRemoteImage(url: coverURL, cacheKey: "cover:\(coverURL.path)") { phase in
                    if case .success(let image) = phase {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
            } else {
                bandPattern
                // Typographic material, not a fake logo: the same
                // monogram the seal is struck with, large and quiet.
                Text(IdentityMonogram.initials(name: name, handle: handle))
                    .font(.system(size: 92, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.20))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 14)
                    .offset(y: 18)
            }
            VStack(spacing: 3) {
                Spacer()
                Rectangle().fill(palette.primary.opacity(isPublication ? 0.55 : 0.16))
                    .frame(height: isPublication ? 2 : 1)
                if case .page = presentation {
                    Rectangle().fill(palette.primary.opacity(0.22)).frame(height: 1)
                }
            }
        }
        .frame(height: topInset + (isPreview ? 84 : 104))
        .clipped()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var bandPattern: some View {
        switch presentation {
        case .team, .page(_, .community):
            // A gathered field: rows of quiet dots, denser to one side.
            GeometryReader { proxy in
                let columns = max(6, Int(proxy.size.width / 34))
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: 22) {
                            ForEach(0..<columns, id: \.self) { column in
                                Circle()
                                    .fill(Color.white.opacity((row + column) % 3 == 0 ? 0.55 : 0.25))
                                    .frame(width: (row + column) % 3 == 0 ? 7 : 5,
                                           height: (row + column) % 3 == 0 ? 7 : 5)
                            }
                        }
                        .offset(x: row % 2 == 0 ? 0 : 14)
                    }
                }
                .padding(.top, topInset + 14)
                .padding(.leading, 18)
            }
        case .unknown, .personal:
            EmptyView()
        default:
            // Columns: straight bays across the band, the headquarters
            // read at a glance.
            GeometryReader { proxy in
                let bays = max(4, Int(proxy.size.width / 72))
                HStack(spacing: 0) {
                    ForEach(0..<bays, id: \.self) { bay in
                        Rectangle()
                            .fill(Color.white.opacity(bay % 2 == 0 ? 0.10 : 0.0))
                            .overlay(alignment: .trailing) {
                                Rectangle().fill(Color.white.opacity(0.28)).frame(width: 1)
                            }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isPublication && !typeSize.isAccessibilitySize {
            // The masthead proper: centred, ruled, typographic.
            VStack(spacing: 8) {
                mark.padding(.top, -markSize * 0.38)
                eyebrow
                nameBlock(alignment: .center)
                if !bio.isEmpty {
                    Text(bio)
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                ProfileBadgeChipsRow(badges: badges)
            }
            .frame(maxWidth: .infinity)
        } else if isTeamShaped && !typeSize.isAccessibilitySize {
            // People-forward: the cluster and the name side by side,
            // warmer and lower than a headquarters.
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 14) {
                    mark
                    VStack(alignment: .leading, spacing: 3) {
                        eyebrow
                        nameBlock(alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, -markSize * 0.30)
                bioAndBadges
            }
        } else {
            // Headquarters and the other pages: seal seated on the
            // plinth line, eyebrow, name large, handle quiet.
            VStack(alignment: .leading, spacing: 8) {
                mark.padding(.top, -markSize * 0.42)
                eyebrow
                nameBlock(alignment: .leading)
                bioAndBadges
            }
        }
    }

    private var mark: some View {
        IdentityMarkView(shape: presentation.markShape, name: name, handle: handle,
                         imageURL: imageURL, size: markSize)
            .padding(3)
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: markSize * 0.34, style: .continuous))
    }

    @ViewBuilder
    private var eyebrow: some View {
        if let word = presentation.eyebrow {
            Text(word.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.6)
                .foregroundStyle(palette.accent)
                .accessibilityLabel(presentation.kindLabel)
        }
    }

    private func nameBlock(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ModulaText(text: name.isEmpty ? "Name" : name, role: .title)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                if presentation.showsVerifiedOrganisation(pageVerifiedOrganisation: verifiedOrganisation) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(palette.accent)
                        .accessibilityLabel("Verified organisation")
                }
            }
            Text(handleLine)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var handleLine: String {
        let at = handle.isEmpty ? "@handle" : "@\(handle)"
        if let kind = presentation.pageKindLabel { return "\(at) · \(kind)" }
        return at
    }

    @ViewBuilder
    private var bioAndBadges: some View {
        if !bio.isEmpty {
            Text(bio)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        ProfileBadgeChipsRow(badges: badges)
    }
}

// MARK: - Surface

/// One non-person identity, whole: header, facts, actions by standing,
/// then the sections its architecture orders around the real data.
/// The posts shelf is the profile's own, handed in, so post cells,
/// loading and pagination stay one implementation.
struct IdentityKindSurface<Posts: View>: View {
    let profile: ModulaProfile
    let presentation: IdentityPresentation
    let standing: IdentityStanding
    let isActing: Bool
    var followBusy: Bool = false
    var topInset: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    let onFollow: () -> Void
    let onShare: () -> Void
    let onActAs: () -> Void
    let onActAsYourself: () -> Void
    let onCreatePage: () -> Void
    let onEditPage: () -> Void
    let onManage: () -> Void
    let onPageTeam: () -> Void
    let onFollowers: () -> Void
    let onPosts: () -> Void
    var onFollowing: () -> Void = {}
    var onAboutIdentity: () -> Void = {}
    @ViewBuilder let posts: Posts

    @Environment(AppEnvironment.self) private var app
    @ModulaLivePalette private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ownedSections: PageOwnedSections?
    @State private var aboutExpanded = false
    @State private var showsAffiliationRequest = false
    /// Setup cards dismissed, per identity, on this iPhone.
    @AppStorage("identity.setupDismissed.v1") private var setupDismissedRaw = ""

    /// Gated once, here: every page fact below -- Details, links,
    /// About, hours, people, the verified claim, the owned-sections
    /// read -- goes through this, so an unknown identity carrying a
    /// page block stays a plain identity.
    private var page: ProfilePageBlock? { presentation.gatedPageBlock(profile.page) }
    private var actions: IdentitySurfaceActions {
        presentation.actions(standing: standing, isActing: isActing)
    }
    private var publicCommunities: [PageCommunityRef] {
        IdentityPresentation.publicCommunities(ownedSections?.communities ?? [])
    }
    private var channels: [PageChannelRef] { ownedSections?.broadcastChannels ?? [] }
    private var setupDismissed: Bool {
        guard let actorID = profile.actorID else { return false }
        return setupDismissedRaw.split(separator: ",").contains(Substring(actorID))
    }

    /// Real DTO details a team or organisation may carry with or
    /// without a page. Focus is deliberately absent: a secondary's
    /// Focus is a creation default, not a fact about it.
    private var detailRows: [(symbol: String, label: String, value: String)] {
        var rows: [(String, String, String)] = []
        if let page {
            rows.append(("tag", "Category", PageCategory.label(for: page.category)))
            if page.verifiedOrganisation {
                rows.append(("checkmark.seal.fill", "Organisation", "Verified organisation"))
            }
        }
        if let headline = profile.headline?.trimmingCharacters(in: .whitespacesAndNewlines),
           !headline.isEmpty {
            rows.append(("text.alignleft", "Headline", headline))
        }
        if let location = profile.location?.label, !location.isEmpty,
           ProfileFieldPrivacy.isPublic(profile.location?.visibility) {
            rows.append(("mappin.and.ellipse", "Location", location))
        }
        if !profile.languages.isEmpty {
            rows.append(("globe", "Languages", profile.languages.joined(separator: ", ")))
        }
        if let visibility = profile.visibility, visibility != .public {
            rows.append(("lock.fill", "Visibility",
                         visibility == .followers ? "Followers only" : visibility.displayTitle))
        }
        return rows
    }

    /// Page links and the identity's own public links, one list,
    /// deduplicated by address. A plain team used to hide its
    /// website entirely because only page links rendered.
    private var surfaceLinks: [PageLinkItem] {
        var seen: Set<String> = []
        var links: [PageLinkItem] = []
        for link in page?.links ?? []
        where IdentitySurfaceLinkPolicy.webURL(link.url) != nil
            && seen.insert(link.url.lowercased()).inserted {
            links.append(link)
        }
        for link in profile.publicLinks {
            guard let url = link.url, IdentitySurfaceLinkPolicy.isWeb(url),
                  seen.insert(url.absoluteString.lowercased()).inserted else { continue }
            links.append(PageLinkItem(label: link.label.isEmpty ? (link.domain ?? url.host ?? "Link") : link.label,
                                      url: url.absoluteString))
        }
        return links
    }

    private var facts: IdentitySurfaceFacts {
        IdentitySurfaceFacts(
            hasDetails: !detailRows.isEmpty,
            hasAbout: !(page?.about ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            hasLinks: !surfaceLinks.isEmpty,
            teamCount: page?.teamCount ?? 0,
            hasAffiliations: !profile.affiliations.isEmpty,
            hasPublicCommunitiesOrChannels: !publicCommunities.isEmpty || !channels.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            IdentityKindHeader(
                presentation: presentation,
                name: profile.displayName,
                handle: profile.handle,
                bio: profile.bio,
                verifiedOrganisation: page?.verifiedOrganisation ?? false,
                imageURL: profile.avatarURL,
                coverURL: profile.coverURL,
                badges: profile.badges,
                topInset: topInset,
                leadingInset: leadingInset,
                trailingInset: trailingInset)

            VStack(alignment: .leading, spacing: 18) {
                factRow
                if let page, page.hours != nil { PageHoursSurface(page: page) }
                if isActing { actingState }
                actionRows
                ForEach(presentation.sections(facts: facts, standing: standing)) { section in
                    sectionView(section)
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .padding(.bottom, 14)
        }
        .task(id: profile.actorID) {
            // Page-owned communities and channels, the one extra read;
            // private rows are filtered at render, fail-closed.
            guard page != nil, let actorID = profile.actorID else { return }
            ownedSections = await app.companyPages.loadOwnedSections(pageActorId: actorID)
        }
        .sheet(isPresented: $showsAffiliationRequest) {
            Group {
                ModulaSheet(sizing: .form) {
                    NavigationStack { RequestAffiliationView(presetHandle: profile.handle) }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("identity.kind.surface")
    }

    // Real facts only: live counts and the DTO's joined date.
    // Following stands only when the server counts some (no write
    // path fills it today, so zero is not dressed as a feature);
    // its shelf follows the same gate. No people count here.
    private var factRow: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            factButton(profile.followerCount,
                       profile.followerCount == 1 ? "follower" : "followers", action: onFollowers)
            if profile.followingCount > 0 {
                factButton(profile.followingCount, "following", action: onFollowing)
            }
            factButton(profile.postCount,
                       profile.postCount == 1 ? "post" : "posts", action: onPosts)
            if let joined = profile.joinedAt {
                Label("Joined \(joined.formatted(.dateTime.month(.abbreviated).year()))",
                      systemImage: "calendar")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("identity.kind.facts")
    }

    private func factButton(_ value: Int, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 0) {
                Text(ModulaCountFormat.compact(value) ?? "0")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                Text(" \(label)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary.opacity(0.72))
            }
            .monospacedDigit()
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .accessibilityLabel("\(value) \(label)")
    }

    private var actingState: some View {
        HStack(spacing: 10) {
            IdentityMarkView(shape: presentation.markShape, name: profile.displayName,
                             handle: profile.handle, imageURL: profile.avatarURL, size: 28)
            Text("You're acting as this identity. Posts and comments will carry this name.")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .accessibilityIdentifier("identity.kind.acting")
    }

    @ViewBuilder
    private var actionRows: some View {
        let offered = actions
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if offered.follow {
                    Button(action: onFollow) {
                        HStack(spacing: 6) {
                            if followBusy {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: profile.isFollowing ? "checkmark" : "plus")
                                    .font(.subheadline.weight(.bold))
                            }
                            Text(profile.followState.title)
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(profile.isFollowing ? Color.primary : Color.modulaOnPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                    .modifier(IdentityPillSurface(prominent: !profile.isFollowing))
                    .disabled(followBusy)
                    .accessibilityIdentifier("profile.follow.cta")
                }
                if offered.actAs {
                    pill("Act as \(profile.displayName)", symbol: "person.crop.circle.badge.checkmark",
                         prominent: true, identifier: "identity.kind.actAs", action: onActAs)
                }
                if offered.actAsYourself {
                    pill("Act as yourself", symbol: "person.crop.circle",
                         prominent: false, identifier: "identity.kind.actAsYourself", action: onActAsYourself)
                }
                if offered.share {
                    Button {
                        HapticEngine.shared.play(.selection)
                        onShare()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .contentShape(Circle())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                    .modulaGlass(in: Circle(), interactive: false)
                    .accessibilityLabel("Share identity")
                    .accessibilityIdentifier("profile.share")
                }
            }
            // Every other real option, by standing: the controls
            // the server will actually accept, and no others. Two
            // to a row so an owner's full set never squeezes into
            // unreadable slivers; one to a row at accessibility sizes.
            let options: [(title: String, symbol: String, id: String, action: () -> Void)] = {
                var rows: [(String, String, String, () -> Void)] = []
                if offered.createPage {
                    rows.append(("Create page", "doc.text.image", "identity.kind.createPage", onCreatePage))
                }
                if offered.editPage {
                    rows.append(("Edit page", "pencil", "identity.kind.editPage", onEditPage))
                }
                if offered.pageTeam {
                    rows.append(("Team and people", "person.2.badge.gearshape", "identity.kind.pageTeam", onPageTeam))
                }
                if offered.manageIdentity {
                    rows.append(("Manage identity", "gearshape", "identity.kind.manage", onManage))
                }
                if offered.requestAffiliation {
                    rows.append(("Request affiliation", "person.badge.plus",
                                 "identity.kind.requestAffiliation", { showsAffiliationRequest = true }))
                }
                if offered.aboutIdentity {
                    rows.append(("About this identity", "info.circle",
                                 "identity.kind.about", onAboutIdentity))
                }
                return rows
            }()
            if !options.isEmpty {
                LazyVGrid(
                    columns: typeSize.isAccessibilitySize
                        ? [GridItem(.flexible(), spacing: 10)]
                        : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        pill(option.title, symbol: option.symbol, prominent: false,
                             identifier: option.id, action: option.action)
                    }
                }
                .accessibilityIdentifier("identity.kind.options")
            }
        }
    }

    private func pill(_ title: String, symbol: String, prominent: Bool,
                      identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.lightImpact)
            action()
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(prominent ? Color.modulaOnPrimary : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .modifier(IdentityPillSurface(prominent: prominent))
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func sectionView(_ section: IdentitySurfaceSection) -> some View {
        switch section {
        case .setup:
            if !setupDismissed { setupCard }
        case .details:
            detailsSection
        case .about:
            if let about = page?.about { aboutSection(about) }
        case .links:
            linksSection
        case .people:
            peopleSection
        case .affiliations:
            affiliationsSection
        case .communities:
            communitiesSection
        case .posts:
            posts
        }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(presentation == .team ? "This team has no page yet" : "This organisation has no page yet")
                        .font(.headline)
                    Text(presentation == .team
                         ? "Add a page to invite admins, editors and the people shown with this team."
                         : "A page adds a category, an About section, public links, a team and people.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    if let actorID = profile.actorID {
                        setupDismissedRaw = setupDismissedRaw.isEmpty ? actorID : "\(setupDismissedRaw),\(actorID)"
                    }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            pill("Create page", symbol: "doc.text.image", prominent: true,
                 identifier: "identity.kind.setup.createPage", action: onCreatePage)
        }
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
        .accessibilityIdentifier("identity.kind.setup")
    }

    private func aboutSection(_ about: String) -> some View {
        let isLong = about.count > 420 || about.filter { $0 == "\n" }.count >= 6
        return sectionBlock("About") {
            Text(about)
                .font(.body)
                .lineLimit(aboutExpanded ? nil : 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if isLong {
                Button(aboutExpanded ? "Show less" : "Read more") {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { aboutExpanded.toggle() }
                    HapticEngine.shared.play(.selection)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
        }
    }

    private var detailsSection: some View {
        sectionBlock("Details") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(detailRows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: row.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 28, height: 28)
                            .background(palette.accent.opacity(0.12), in: Circle())
                            .accessibilityHidden(true)
                        Text(row.label)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(row.value)
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Only rows the server already passed through the full public
    /// display rule (dual consent and the verification gate); a row
    /// here is permission to render it, and nothing private rides it.
    private var affiliationsSection: some View {
        sectionBlock("Affiliated with") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(profile.affiliations) { row in
                    Button {
                        HapticEngine.shared.play(.navigation)
                        app.navigation.open(.profile(row.pageHandle, .overview))
                    } label: {
                        HStack(spacing: 10) {
                            // The affiliated page's own seed, never the
                            // profile on show's chosen colour.
                            IdentityMarkView(shape: .seal, name: row.pageDisplayName,
                                             handle: row.pageHandle, size: 36)
                                .environment(\.profileAccentColor, nil)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.pageDisplayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(row.title.isEmpty ? "@\(row.pageHandle)" : "\(row.title) · @\(row.pageHandle)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("identity.kind.affiliation.\(row.pageHandle)")
                }
            }
        }
    }

    private var linksSection: some View {
        sectionBlock("Links") {
            VStack(spacing: 0) {
                ForEach(surfaceLinks) { link in
                    if let url = IdentitySurfaceLinkPolicy.webURL(link.url) {
                        Link(destination: url) {
                            HStack(spacing: 10) {
                                Image(systemName: "link")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 28, height: 28)
                                    .background(palette.accent.opacity(0.12), in: Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(link.label)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if let host = url.host {
                                        Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.forward")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Link: \(link.label)")
                        if link.id != surfaceLinks.last?.id { Divider().padding(.leading, 38) }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
        }
    }

    // The count alone: the DTO carries no public roster rows, and the
    // managers' private roster must not dress the public surface --
    // the owner has to be able to see what the public sees.
    private var peopleSection: some View {
        sectionBlock("People") {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill")
                    .foregroundStyle(palette.accent)
                    .frame(width: 32, height: 32)
                    .background(palette.accent.opacity(0.12), in: Circle())
                Text("\(page?.teamCount ?? 0) \((page?.teamCount ?? 0) == 1 ? "person" : "people")")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if actions.manageIdentity || actions.pageTeam {
                    Button("Manage people") {
                        HapticEngine.shared.play(.navigation)
                        if actions.manageIdentity { onManage() } else { onPageTeam() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                }
            }
        }
    }

    private var communitiesSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !publicCommunities.isEmpty {
                sectionBlock("Communities") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(publicCommunities) { community in
                            plainRow(symbol: "person.3.fill", title: community.name,
                                     detail: community.description)
                        }
                    }
                }
            }
            if !channels.isEmpty {
                sectionBlock("Channels") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(channels) { channel in
                            channelRow(channel)
                        }
                    }
                }
            }
        }
    }

    /// A page-owned channel carries its real channel id, so the row opens
    /// the real channel page — with the same generated art it has there,
    /// seeded by that id. No counts are shown: this DTO does not send any.
    private func channelRow(_ channel: PageChannelRef) -> some View {
        Button {
            app.navigation.open(.channel(.channel(channel.channelId)))
        } label: {
            HStack(spacing: 12) {
                ChannelArtTile(
                    identity: ChannelArtIdentity.make(id: channel.channelId, title: channel.title),
                    side: 44
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(channel.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let detail = channel.description, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(channel.title)
        .accessibilityHint("Opens the channel")
        .accessibilityIdentifier("identity.kind.channel.\(channel.channelId)")
    }

    /// A plain row, never a dead button: no route to a page-owned
    /// community is proven from this DTO.
    private func plainRow(symbol: String, title: String, detail: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(palette.accent)
                .frame(width: 32, height: 32)
                .background(palette.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func sectionBlock<Content: View>(_ title: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("identity.kind.section.\(title.lowercased())")
    }
}

/// The hero pill surface, shared with the founding flow: prominent is
/// the accent CTA, quiet is glass.
struct IdentityPillSurface: ViewModifier {
    let prominent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if prominent {
            content.modulaPrimaryCTA()
        } else {
            content.modulaGlass(in: Capsule(), interactive: false)
        }
    }
}

/// Find 453: published hours on a Company/Page identity. Open-now is
/// the server's derived claim; the next change is a UTC instant shown
/// in the visitor's own time, beside the week in the page's zone. The
/// away line appears only while closed, labelled as the page's own
/// words — nothing was sent to anyone.
struct PageHoursSurface: View {
    let page: ProfilePageBlock
    @ModulaLivePalette private var palette

    private func instant(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        // Batch P: fractional then plain is the shared cached pair,
        // not a fresh formatter (two on a plain date) per render.
        return ModulaISODate.parse(raw)
    }

    var body: some View {
        if let hours = page.hours {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "clock")
                        .foregroundStyle(palette.accent)
                    // No derived claim from the server, no invented state.
                    Text(page.openNow == true ? "Open now" : page.openNow == false ? "Closed" : "Opening hours")
                        .font(.subheadline.weight(.semibold))
                    if page.openNow == true, let closes = instant(page.closesAt) {
                        Text("Closes \(closes.formatted(date: .omitted, time: .shortened)) your time")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if page.openNow == false, let opens = instant(page.opensAt) {
                        Text("Opens \(opens.formatted(.dateTime.weekday(.abbreviated).hour().minute())) your time")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if page.openNow == false, let away = page.awayMessage, !away.isEmpty {
                    Text(away).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup("Opening hours (\(hours.timeZone))") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(PageOpeningHours.days, id: \.self) { day in
                            HStack {
                                Text(PageOpeningHours.dayLabel(day)).frame(width: 110, alignment: .leading)
                                Text((hours.weekly[day] ?? []).isEmpty
                                     ? "Closed"
                                     : (hours.weekly[day] ?? []).map { "\($0.opens)-\($0.closes)" }.joined(separator: ", "))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                        ForEach(hours.overrides, id: \.date) { override in
                            HStack {
                                Text(override.date).frame(width: 110, alignment: .leading)
                                Text(override.intervals.isEmpty
                                     ? "Closed"
                                     : override.intervals.map { "\($0.opens)-\($0.closes)" }.joined(separator: ", "))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("identity.kind.hours")
        }
    }
}
