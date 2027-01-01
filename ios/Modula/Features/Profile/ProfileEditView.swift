import SwiftUI

/// Edit Identity: the identity itself is the editor. The cover and image keep
/// their full-bleed stage, then the name, handle and bio are edited in place —
/// never repeated in a form underneath. Everything below is drawn from the
/// live Modula palette, and a control appears only when its change is real.
struct ProfileEditView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ModulaLivePalette private var palette
    @State private var confirmsDiscard = false
    @State private var confirmsLogOut = false
    @State private var mediaAction: ProfileMediaWorkspaceAction?
    @State private var mediaViewer: IdentityPictureViewerContext?
    /// The same server-gated history the identity screen reads
    /// (#558); unloaded while it is held, so this viewer is the
    /// production-safe one alone.
    @State private var identityMediaStore = IdentityMediaStore()
    @State private var pendingMediaAction: ProfileMediaWorkspaceAction?
    @State private var showsAvatarOverlays = false
    @State private var mediaMenu: ProfileMediaKind?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, bio, pronouns, location, website }
    private static let bioLimit = 160
    private static let nameLimit = 50

    private var editing: ProfileEditingState { app.profile.editing }
    private var draft: ProfileEditDraft? { editing.draft }
    private var liveProfile: ModulaProfile? {
        app.profile.session(for: .me, handleHint: app.auth.account?.primaryHandle).profile
    }
    private var accent: Color { app.appearance.liveAccent }
    private var motion: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    private var spring: Animation? { motion.animation(.spring(response: 0.36, dampingFraction: 0.82)) }
    private var originalDraft: ProfileEditDraft? { editing.original ?? liveProfile.map(ProfileEditDraft.from) }
    /// Only changes this screen can really save. A restored headline or a
    /// read-only accent must never light Save up for a write the API does
    /// not make, and putting every field back makes the editor clean again.
    private var changedFields: [ProfileEditField] {
        guard let draft, let originalDraft else { return [] }
        return draft.changedFields(from: originalDraft).filter { field in
            switch field {
            case .name, .bio, .pronouns, .location, .website, .visibility, .look: true
            case .headline, .accent, .featured: false
            }
        }
    }
    private var hasUnsavedChanges: Bool { !changedFields.isEmpty }
    private var nameIsEmpty: Bool {
        draft?.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
    }
    private var websiteIsValid: Bool { draft?.website == originalDraft?.website || ProfileWebsiteRule.isValid(draft?.website ?? "") }
    private var canSave: Bool {
        hasUnsavedChanges && editing.status != .saving && !nameIsEmpty && websiteIsValid
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if liveProfile == nil {
                    ModulaSkeletonProfileHeader()
                } else {
                    previewHeader
                        .disabled(editing.status == .saving)

                    VStack(alignment: .leading, spacing: 30) {
                        identityEditor
                        statusBanner
                        detailsSection
                        visibilitySection
                        lookSection
                        if !(liveProfile?.links ?? []).isEmpty {
                            linksSection
                        }
                        modulesSection
                        if let liveProfile {
                            IdentityPersonalisationSection(
                                profile: liveProfile,
                                account: app.auth.account?.primaryHandle)
                                .id(liveProfile.handle)
                        }
                        accountFooter
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                    .disabled(editing.status == .saving)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(edges: .top)
        .modulaCanvas()
        .navigationTitle("Edit Identity")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        // Legibility plate for Cancel/Save over the cover image.
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.15), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
        .toolbar(.hidden, for: .tabBar)
        .interactiveDismissDisabled(hasUnsavedChanges)
        .modulaBlocksSwipeBack(hasUnsavedChanges)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { attemptDismiss() }
                    .disabled(editing.status == .saving)
                    .tint(.primary)
                    .accessibilityIdentifier("profile.edit.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    save()
                } label: {
                    Group {
                    if editing.status == .saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Save")
                            .fontWeight(.semibold)
                            // Disabled stays legible on the glass (no grey slab).
                            .foregroundStyle(canSave ? Color.primary : Color.primary.opacity(0.45))
                    }
                    }
                    .frame(minWidth: 34)
                }
                // Plain toolbar button = system Liquid Glass, black/white like Cancel (never accent).
                .tint(.primary)
                .disabled(!canSave)
                .animation(spring, value: canSave)
                .accessibilityIdentifier("profile.edit.save")
                .accessibilityLabel(editing.status == .saving ? "Saving" : "Save")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("profile.edit.keyboardDone")
            }
        }
        .confirmationDialog(mediaMenuTitle, isPresented: mediaMenuPresented, titleVisibility: .hidden, presenting: mediaMenu) { kind in
            Button(hasMedia(kind) ? "Change \(kind == .avatar ? "Photo" : "Cover")" : "Add \(kind == .avatar ? "Photo" : "Cover")") {
                mediaAction = .pick(kind)
            }
            if hasMedia(kind) {
                Button("View") { openViewer(kind) }
                Button(kind == .avatar ? "Edit" : "Reposition") { mediaAction = .cropExisting(kind) }
                Button("Remove", role: .destructive) { mediaAction = .remove(kind) }
            }
            if kind == .avatar {
                Button("Frames & Badges") { showsAvatarOverlays = true }
            }
            Button("Cancel", role: .cancel) {}
        }
        .profileMediaWorkspace(profile: liveProfile, action: $mediaAction) { kind in
            openViewer(kind)
        }
        .fullScreenCover(item: $mediaViewer, onDismiss: {
            if let pending = pendingMediaAction {
                pendingMediaAction = nil
                mediaAction = pending
            }
        }) { context in
            IdentityPictureViewer(
                profile: context.profile, kind: context.kind,
                standing: .primaryOwner, store: identityMediaStore,
                onOwnerAction: { action in
                    pendingMediaAction = action
                    mediaViewer = nil
                }
            ) {
                mediaViewer = nil
            }
        }
        .sheet(isPresented: $showsAvatarOverlays) {
            ModulaSheet(sizing: .full) {
                ProfileAvatarOverlayEditor()
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Unsaved changes", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Save Changes") { save() }
            Button("Discard Changes", role: .destructive) {
                app.profile.discardEditing()
                app.navigation.close()
            }
            Button("Keep Editing", role: .cancel) {}
        }
        .task(id: app.auth.account?.primaryHandle) {
            // Returning from the real handle change: the own session is
            // already loaded under the old handle, so refresh it in place.
            // The draft lives in the store and is not touched.
            guard let handle = app.auth.account?.primaryHandle,
                  let liveProfile, liveProfile.handle != handle else { return }
            await app.profile.refresh(
                .me, handleHint: handle, accountHandle: handle,
                catalogue: app.catalogue.products, background: true
            )
        }
        .accessibilityIdentifier("profile.edit")
    }

    // MARK: Live preview header

    private var previewHeader: some View {
        let avatarSize = ProfileIdentityMetrics.avatarSize(sizeClass: sizeClass)
        return VStack(alignment: .leading, spacing: 0) {
            ProfileCover(
                coverURL: liveProfile?.coverURL,
                coverColour: draft != nil ? draft?.coverColour : liveProfile?.coverColour,
                tint: accentPreview,
                pocketCenterX: ModulaLayout.contentInset + avatarSize / 2,
                pocketRadius: ProfileIdentityMetrics.carveRadius(avatarSize: avatarSize),
                onTap: { openMediaMenu(.cover) }
            )
            .overlay(alignment: .bottomTrailing) {
                editBadge(systemImage: "camera.fill", label: "Edit cover") { openMediaMenu(.cover) }
                    .padding(.trailing, ModulaLayout.contentInset)
                    .padding(.bottom, 44)
            }
            if let liveProfile {
                ProfileAvatarPocket(
                    profile: liveProfile.withPreviewIdentity(
                        displayName: draft?.displayName ?? liveProfile.displayName,
                        bio: draft?.bio ?? liveProfile.bio
                    ),
                    tint: accentPreview,
                    onTap: { openMediaMenu(.avatar) }
                )
                .overlay(alignment: .bottomLeading) {
                    editBadge(systemImage: "camera.fill", label: "Edit identity image") { openMediaMenu(.avatar) }
                        .offset(x: ModulaLayout.contentInset + avatarSize - 30, y: -4)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cover and identity image")
    }

    private var accentPreview: Color? { draft?.accent?.color }

    private func editBadge(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.45), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(label)
    }

    // MARK: Identity, edited in place

    /// The name under the image is the name field; the bio under the handle
    /// is the bio field. Nothing is previewed once and formed again below.
    private var identityEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField(
                    "Name",
                    text: displayNameBinding,
                    prompt: Text("Your name").foregroundStyle(palette.tertiary)
                )
                .modulaType(.title, color: palette.primary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .name)
                .onSubmit { advanceFocus() }
                .accessibilityLabel("Name")
                .accessibilityIdentifier("profile.edit.displayName")

                if let liveProfile, liveProfile.effectiveBadge.isVerified {
                    VerificationBadgeView(badge: liveProfile.effectiveBadge, size: 20)
                        .accessibilityLabel(liveProfile.effectiveBadge.accessibilityLabel)
                }
            }
            fieldRule(.name)

            if let liveProfile {
                handleLine(liveProfile)
            }

            if let headline = liveProfile?.headline, !headline.isEmpty {
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }

            TextField(
                "Bio",
                text: bioBinding,
                prompt: Text("Add a bio — a line about you").foregroundStyle(palette.tertiary),
                axis: .vertical
            )
            .modulaType(.body, color: palette.primary)
            .lineLimit(1...8)
            .focused($focus, equals: .bio)
            .padding(.top, 8)
            .accessibilityLabel("Bio")
            .accessibilityIdentifier("profile.edit.bio")
            fieldRule(.bio)

            // Permanently reserved: the counter fades in, it never inserts
            // a row and pushes the screen around under the finger.
            HStack {
                Spacer()
                ProfileFieldCounter(count: draft?.bio.utf16.count ?? 0, limit: Self.bioLimit)
                    .opacity(focus == .bio || (draft?.bio.utf16.count ?? 0) >= Self.bioLimit - 20 ? 1 : 0)
                    .accessibilityHidden(focus != .bio && (draft?.bio.utf16.count ?? 0) < Self.bioLimit - 20)
            }
            .frame(minHeight: 16)
            .animation(spring, value: focus)

            editStatus
        }
        .id("profile.edit.identity")
    }

    /// A hairline is the whole affordance: separator at rest, accent and
    /// thicker when focused, so focus is never colour alone. The slot is
    /// always 2pt, so gaining focus moves nothing.
    private func fieldRule(_ field: Field) -> some View {
        ZStack(alignment: .top) {
            Color.clear.frame(height: 2)
            Rectangle()
                .fill(focus == field ? palette.accent : palette.separator)
                .frame(height: focus == field ? 2 : 1)
        }
        .animation(spring, value: focus)
        .accessibilityHidden(true)
    }

    private func handleLine(_ profile: ModulaProfile) -> some View {
        Button {
            focus = nil
            HapticEngine.shared.play(.selection)
            app.navigation.push(.settings(.account(.username)))
        } label: {
            HStack(spacing: 6) {
                Text("@\(profile.handle)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: ModulaSpacing.xs)
                Text("Handle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.tertiary)
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Handle @\(profile.handle)")
        .accessibilityHint("Opens the real handle change screen. Unsaved identity changes stay here.")
        .accessibilityIdentifier("profile.edit.handle")
    }

    /// One reserved line for the state of the edit: a quiet hint, the
    /// fields you can put back, or the one validation that blocks Save.
    @ViewBuilder
    private var editStatus: some View {
        Group {
            if nameIsEmpty {
                Label("Your name can’t be empty.", systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if hasUnsavedChanges, let originalDraft {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ModulaSpacing.xs) {
                        HStack(spacing: 6) {
                            Circle().fill(palette.accent).frame(width: 7, height: 7)
                            Text("Unsaved")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.accent)
                        }
                        ForEach(changedFields) { field in
                            ModulaChip(title: field.title, selected: false, symbol: "arrow.uturn.backward", size: .small) {
                                revert(field, to: originalDraft)
                            }
                            .accessibilityHint("Puts your \(field.title.lowercased()) back")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("profile.edit.changes")
            } else {
                Label("Tap your name or bio to edit", systemImage: "pencil")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
    }

    // MARK: Details Greenfield really saves

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(
                title: "About you",
                subtitle: "Optional. Location and website are public when you add them.",
                style: .compact
            )
            VStack(alignment: .leading, spacing: 0) {
                detailField(
                    title: "Pronouns", symbol: "person.crop.circle",
                    prompt: "Add pronouns", text: pronounsBinding, field: .pronouns,
                    identifier: "profile.edit.pronouns"
                )
                Divider().overlay(palette.separator).padding(.leading, 64)
                detailField(
                    title: "Location", symbol: "mappin.and.ellipse",
                    prompt: "Town or city", text: locationBinding, field: .location,
                    identifier: "profile.edit.location"
                )
                Divider().overlay(palette.separator).padding(.leading, 64)
                detailField(
                    title: "Website", symbol: "link",
                    prompt: "your.site", text: websiteBinding, field: .website,
                    identifier: "profile.edit.website", isWebsite: true
                )
            }
            .identitySurface(palette: palette, shape: app.appearance.interfaceShape)

            // Reserved whether or not it is needed, so an invalid address
            // never shoves the rest of the screen down while typing.
            Group {
                if !websiteIsValid {
                    Label("That doesn’t look like a web address.", systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.danger)
                } else {
                    Text(" ")
                        .font(.caption)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 18, alignment: .leading)
        }
    }

    private func detailField(
        title: String, symbol: String, prompt: String, text: Binding<String>,
        field: Field, identifier: String, isWebsite: Bool = false
    ) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(focus == field ? palette.accent : palette.secondary)
                .frame(width: 36, height: 36)
                .background(
                    (focus == field ? palette.accent.opacity(0.14) : palette.elevated),
                    in: Circle()
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.tertiary)
                TextField(
                    title,
                    text: text,
                    prompt: Text(prompt).foregroundStyle(palette.tertiary)
                )
                .font(.body)
                .foregroundStyle(palette.primary)
                .textInputAutocapitalization(isWebsite ? .never : .words)
                .autocorrectionDisabled(isWebsite)
                .keyboardType(isWebsite ? .URL : .default)
                .textContentType(isWebsite ? .URL : nil)
                .submitLabel(field == .website ? .done : .next)
                .focused($focus, equals: field)
                .onSubmit { advanceFocus() }
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
            }
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .animation(spring, value: focus)
    }

    // MARK: Visibility

    private var visibilitySection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(title: "Who can see your identity", style: .compact)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    visibilityControl.stacked()
                } else {
                    visibilityControl
                }
            }
            .accessibilityIdentifier("profile.edit.visibility")
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    Text(visibilityConsequence)
                } else {
                    Text(visibilityConsequence)
                        .lineLimit(2, reservesSpace: true)
                }
            }
                .font(.caption)
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(spring, value: draft?.visibility)
                .accessibilityIdentifier("profile.edit.visibilityConsequence")
        }
    }

    private var visibilityControl: ModulaSegmentedControl<ProfileVisibility> {
        ModulaSegmentedControl(
            "Visibility",
            selection: visibilityBinding,
            options: [ProfileVisibility.public, .followers, .private],
            symbol: { visibility in
                switch visibility {
                case .public: "globe"
                case .followers: "person.2"
                case .private: "lock"
                }
            }
        ) { $0.displayTitle }
    }

    /// Exactly what the server enforces for the identity itself. Posts
    /// keep their own audience, so this never promises to hide them.
    private var visibilityConsequence: String {
        switch draft?.visibility ?? .public {
        case .public:
            "Anyone on modula can view your identity. Your posts keep their own audience."
        case .followers:
            "Only people who follow you can view your identity. Your posts keep their own audience."
        case .private:
            "Only you can view your identity. Your posts keep their own audience."
        }
    }

    // MARK: Look, links and modules

    private var lookSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(title: "Your look", subtitle: "Cover and image changes apply straight away.", style: .compact)
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    focus = nil
                    showsAvatarOverlays = true
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: ModulaSpacing.md) {
                        framePreview
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Frames & badges")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(palette.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(frameSummary)
                                .font(.subheadline)
                                .foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Saved on this iPhone")
                                .font(.caption)
                                .foregroundStyle(palette.tertiary)
                        }
                        Spacer(minLength: ModulaSpacing.xs)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.tertiary)
                    }
                    .padding(ModulaSpacing.md)
                    .frame(minHeight: 76)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.edit.avatarOverlays")
                .accessibilityHint("Frames and badges are saved on this iPhone. Other people don’t see them yet.")

            }
            .identitySurface(palette: palette, shape: app.appearance.interfaceShape)
            identityColourEditor
        }
    }

    /// One free identity colour (find 409), saved to the public
    /// cover colour the server already stores. Light and dark each
    /// get their exact contrast-checked variant, shown here before
    /// saving; words stay on the viewer's palette, and no colour
    /// says anything about verification or Focus.
    private var identityColourEditor: some View {
        let chosen = draft?.coverColour?.uppercased()
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Identity colour")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.primary)
            Text("Free for everyone. Light and dark each get a readable version of your colour.")
                .font(.subheadline)
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.sm) {
                    colourSwatch(title: "None", hex: nil, selected: chosen == nil)
                    ForEach(ProfileAccent.allCases) { accent in
                        colourSwatch(title: accent.title, hex: accent.hex,
                                     selected: chosen == accent.hex.uppercased())
                    }
                }
                .padding(.vertical, 2)
            }
            .modulaHorizontalRail()
            if let colour = IdentityLookColour(hex: draft?.coverColour) {
                HStack(spacing: ModulaSpacing.sm) {
                    lookPreview(title: "Light", colour: IdentityLook.variant(colour, dark: false), dark: false)
                    lookPreview(title: "Dark", colour: IdentityLook.variant(colour, dark: true), dark: true)
                }
            }
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .identitySurface(palette: palette, shape: app.appearance.interfaceShape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.edit.identityColour")
    }

    private func colourSwatch(title: String, hex: String?, selected: Bool) -> some View {
        Button {
            focus = nil
            app.profile.updateEditingDraft { $0.coverColour = hex }
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(hex.map { Color(hex: $0) } ?? palette.elevated)
                        .frame(width: 40, height: 40)
                    if hex == nil {
                        Image(systemName: "slash.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.secondary)
                    }
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45), radius: 2)
                    }
                }
                .overlay(Circle().strokeBorder(selected ? palette.primary : palette.separator,
                                               lineWidth: selected ? 2 : 1))
                Text(title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
            }
            .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("profile.edit.identityColour.\(title.lowercased())")
    }

    private func lookPreview(title: String, colour: IdentityLookColour, dark: Bool) -> some View {
        HStack(spacing: ModulaSpacing.xs) {
            Circle().fill(colour.color).frame(width: 18, height: 18)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(dark ? Color.white : Color.black)
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .frame(minHeight: 36)
        .background(dark ? Color.black : Color.white,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(palette.separator, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) version of your identity colour")
    }

    private var framePreview: some View {
        let store = ProfileAvatarOverlayStore.shared
        return ModulaDecoratedAvatar(
            size: 52,
            frame: ProfileAvatarFrame.frame(id: store.frameID),
            presence: .offline,
            badge: store.badge,
            customBadgeLabel: store.customBadgeLabel,
            customBadgeColor: Color(hex: store.customBadgeColorHex),
            showsBadgeChip: false
        ) {
            if let liveProfile {
                ProfileAvatarContent(profile: liveProfile, size: 52)
            } else {
                Circle().fill(accent.opacity(0.3))
            }
        }
        .frame(width: 64, height: 64)
        .accessibilityHidden(true)
    }

    private var frameSummary: String {
        let store = ProfileAvatarOverlayStore.shared
        let frame = ProfileAvatarFrame.frame(id: store.frameID)
        let parts = [store.badge?.title, frame.id == ProfileAvatarFrame.none.id ? nil : frame.title].compactMap { $0 }
        return parts.isEmpty ? "No frame or badge" : parts.joined(separator: " · ")
    }

    private var linksSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(title: "Links", style: .compact)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array((liveProfile?.links ?? []).enumerated()), id: \.element.id) { index, link in
                    if index > 0 { Divider().overlay(palette.separator).padding(.leading, 52) }
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: "link")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.secondary)
                            .frame(width: 36, height: 36)
                            .background(palette.elevated, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.primary)
                            Text(link.domain ?? link.url?.host ?? "")
                                .font(.caption)
                                .foregroundStyle(palette.tertiary)
                        }
                        Spacer()
                        Text(link.visibility.displayTitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                    }
                    .frame(minHeight: 56)
                }
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, 6)
                .identitySurface(palette: palette, shape: app.appearance.interfaceShape)
        }
    }

    /// Featured modules are read-only here because Greenfield has no
    /// featured-module write yet. No plus, no disabled chip and no empty
    /// section dressed as an invitation; real featured modules keep
    /// their real artwork and order.
    @ViewBuilder
    private var modulesSection: some View {
        let featured = featuredModules
        if !featured.isEmpty {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                ModulaSectionHeader(title: "Featured modules", style: .compact)
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        ForEach(featured) { moduleTile($0, fillsWidth: true) }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                            ForEach(featured) { moduleTile($0, fillsWidth: false) }
                        }
                        .padding(.vertical, 2)
                    }
                    .modulaHorizontalRail()
                }
            }
            .accessibilityIdentifier("profile.modules.editor")
        }
    }

    private var featuredModules: [CatalogueProduct] {
        var seen = Set<String>()
        return (liveProfile?.featuredModuleIds ?? [])
            .filter { seen.insert($0).inserted }
            .compactMap { id in app.catalogue.products.first { $0.moduleId == id } }
    }

    private func moduleTile(_ product: CatalogueProduct, fillsWidth: Bool) -> some View {
        let order = (liveProfile?.featuredModuleIds ?? []).firstIndex(of: product.moduleId)
        return HStack(spacing: ModulaSpacing.sm) {
            ProductArtwork(product: product, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(product.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(order.map { "Featured \($0 + 1)" } ?? "Featured")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }
            if fillsWidth { Spacer(minLength: 0) }
        }
        .padding(ModulaSpacing.sm)
        .frame(width: fillsWidth ? nil : 190, alignment: .leading)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 72, alignment: .leading)
        .identitySurface(palette: palette, shape: app.appearance.interfaceShape)
        .accessibilityElement(children: .combine)
    }

    private var accountFooter: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Divider().overlay(palette.separator)
            Button(role: .destructive) {
                focus = nil
                confirmsLogOut = true
            } label: {
                Label("Log Out", systemImage: "rectangle.portrait.and.arrow.right")
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.danger)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.edit.logOut")
            .confirmationDialog(
                hasUnsavedChanges ? "Log out and lose unsaved changes?" : "Log out of modula?",
                isPresented: $confirmsLogOut, titleVisibility: .visible
            ) {
                Button("Log Out", role: .destructive) {
                    Task {
                        await app.performSignOut()
                        app.navigation.close()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            Text("Your account and security live in Settings. Logging out clears this iPhone’s session.")
                .font(.caption)
                .foregroundStyle(palette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if editing.status == .failed {
            ModulaNotice(
                tone: .error,
                message: editing.error ?? "Couldn’t save your identity. Try again.",
                actionTitle: "Try Again",
                action: { save() }
            )
            .accessibilityIdentifier("profile.edit.error")
            .id("profile.edit.error")
        } else if let recoveryNotice = editing.recoveryNotice {
            // The error above takes precedence while a save has failed;
            // the notice itself is still in the state and returns as soon
            // as the next edit clears the failure.
            ModulaNotice(tone: .warning, message: recoveryNotice)
                .accessibilityIdentifier("profile.edit.recovered")
                .id("profile.edit.recovered")
        }
    }

    private func revert(_ field: ProfileEditField, to original: ProfileEditDraft) {
        HapticEngine.shared.play(.selection)
        withAnimation(spring) {
            app.profile.updateEditingDraft { $0.revert(field, from: original) }
        }
        app.navigation.flash("\(field.title) put back", symbol: "arrow.uturn.backward")
    }

    // MARK: Bindings

    private var displayNameBinding: Binding<String> {
        Binding(
            get: { draft?.displayName ?? "" },
            set: { value in app.profile.updateEditingDraft { $0.displayName = Self.clamped(value, utf16Limit: Self.nameLimit) } }
        )
    }

    private var bioBinding: Binding<String> {
        Binding(
            get: { draft?.bio ?? "" },
            set: { value in
                let clamped = Self.clamped(value, utf16Limit: Self.bioLimit)
                app.profile.updateEditingDraft { $0.bio = clamped }
            }
        )
    }

    private var visibilityBinding: Binding<ProfileVisibility> {
        Binding(
            get: { draft?.visibility ?? .public },
            set: { value in app.profile.updateEditingDraft { $0.visibility = value } }
        )
    }

    private var pronounsBinding: Binding<String> {
        Binding(
            get: { draft?.pronouns ?? "" },
            set: { value in app.profile.updateEditingDraft { $0.pronouns = Self.clamped(value, utf16Limit: 80) } }
        )
    }

    private var locationBinding: Binding<String> {
        Binding(
            get: { draft?.location ?? "" },
            set: { value in app.profile.updateEditingDraft { $0.location = Self.clamped(value, utf16Limit: 120) } }
        )
    }

    private var websiteBinding: Binding<String> {
        Binding(
            get: { draft?.website ?? "" },
            set: { value in app.profile.updateEditingDraft { $0.website = Self.clamped(value, utf16Limit: 2048) } }
        )
    }

    /// Greenfield counts JavaScript string units, so an emoji-heavy bio
    /// must not pass here and fail there. Whole characters only.
    private static func clamped(_ value: String, utf16Limit: Int) -> String {
        var result = value
        while result.utf16.count > utf16Limit { result.removeLast() }
        return result
    }

    // MARK: Actions

    /// Opening the menu is the user action; the dialog clearing `mediaMenu` must not tick.
    private func openMediaMenu(_ kind: ProfileMediaKind) {
        HapticEngine.shared.play(.selection)
        mediaMenu = kind
    }

    private var mediaMenuPresented: Binding<Bool> {
        Binding(get: { mediaMenu != nil }, set: { if !$0 { mediaMenu = nil } })
    }

    private var mediaMenuTitle: String {
        mediaMenu == .cover ? "Cover photo" : "Identity image"
    }

    private func hasMedia(_ kind: ProfileMediaKind) -> Bool {
        switch kind {
        case .avatar: liveProfile?.avatarURL != nil
        case .cover: liveProfile?.coverURL != nil
        }
    }

    private func advanceFocus() {
        switch focus {
        case .name: focus = .bio
        case .bio: focus = .pronouns
        case .pronouns: focus = .location
        case .location: focus = .website
        default: focus = nil
        }
    }

    private func save() {
        focus = nil
        Task {
            if await app.profile.saveEdits() {
                app.navigation.close()
            }
        }
    }

    private func openViewer(_ kind: ProfileMediaKind) {
        guard let liveProfile, hasMedia(kind) else { return }
        mediaViewer = IdentityPictureViewerContext(
            profile: liveProfile, kind: kind, standing: .primaryOwner)
    }

    private func attemptDismiss() {
        focus = nil
        if hasUnsavedChanges {
            confirmsDiscard = true
        } else {
            app.profile.discardEditing()
            app.navigation.close()
        }
    }
}

private extension View {
    /// One opaque, theme-true surface for grouped identity content.
    /// System glass lifted every card to the same grey on charcoal and
    /// fought Midnight, Forest, Plum and Paper outright.
    func identitySurface(palette: ModulaPalette, shape: AppearanceStore.InterfaceShape) -> some View {
        let radius = shape.radius(for: .contentCard)
        return background(palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(palette.separator, lineWidth: 1)
            }
    }
}

private extension ModulaProfile {
    func withPreviewIdentity(displayName: String, bio: String) -> ModulaProfile {
        ModulaProfile(
            id: id,
            handle: handle,
            displayName: displayName,
            kind: kind,
            avatarURL: avatarURL,
            coverURL: coverURL,
            coverColour: coverColour,
            bio: bio,
            headline: headline,
            pronouns: pronouns,
            location: location,
            website: website,
            languages: languages,
            presentation: presentation,
            coverFocalPoint: coverFocalPoint,
            followerCount: followerCount,
            followingCount: followingCount,
            moduleCount: moduleCount,
            postCount: postCount,
            joinedAt: joinedAt,
            focusStatus: focusStatus,
            identityClaims: identityClaims,
            links: links,
            featuredModuleIds: featuredModuleIds,
            isFollowing: isFollowing,
            followsViewer: followsViewer,
            version: version,
            visibility: visibility,
            verification: verification
        )
    }
}
