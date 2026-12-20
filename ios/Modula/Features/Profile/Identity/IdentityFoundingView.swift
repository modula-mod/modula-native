import SwiftUI

// MARK: - Founding an identity (Andrei, 2026-12-14 10:03)
//
// Creation should feel like founding something, and look different
// for what is being founded. This replaces the segmented settings
// form -- and the second, disconnected page form elsewhere -- with
// one stepped flow: choose what you are founding (two cards, each in
// its own silhouette), name it with a live handle check and the real
// header previewing as you type, give it a public face if you want
// one, review, create, and land on the new identity's own surface.
//
// A person is not part of it: registration makes the personal
// identity, and no card here fakes one. No logo or cover step either,
// until the server can save one -- nothing is collected that cannot
// be stored. The caps are the tighter honest numbers, the ten-
// secondary limit is stated before the form rather than after it,
// and identity-then-page partial failure keeps the identity and
// retries the page alone.

struct CreateIdentityView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @ModulaLivePalette private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Int, CaseIterable {
        case kind, name, page, review, done
        var title: String {
            switch self {
            case .kind: "What you're founding"
            case .name: "Name it"
            case .page: "A public face"
            case .review: "Review"
            case .done: "Founded"
            }
        }
    }

    @State private var step: Step = .kind
    @State private var draft = IdentityFoundingDraft()
    @State private var progress: IdentityFoundingProgress = .editing
    @State private var error: String?
    /// The live availability answer, bound to the handle it was asked
    /// about so it can never be read as an answer for other text.
    @State private var availability: UsernameAvailability?
    @State private var checkingHandle: String?

    private var store: IdentityStore { app.identities }
    /// Every non-primary actor, bots included: the server's own
    /// count -- nil until the identities have actually loaded, so a
    /// failed load never asserts 0 of 10.
    private var knownSecondaryCount: Int? {
        IdentityFoundingDraft.knownSecondaryCount(in: store.identities)
    }
    private var atLimit: Bool {
        knownSecondaryCount.map { $0 >= IdentityFoundingDraft.secondaryLimit } ?? false
    }
    private var limitLine: String {
        if let knownSecondaryCount {
            return "Owned by this account and transferable later. \(knownSecondaryCount) of \(IdentityFoundingDraft.secondaryLimit) secondary identities used; service identities count towards the limit."
        }
        return "Owned by this account and transferable later. Up to \(IdentityFoundingDraft.secondaryLimit) secondary identities per account; service identities count towards the limit. The current count is not shown until your identities have loaded."
    }
    private var reviewLimit: String {
        guard let knownSecondaryCount else {
            return "Up to \(IdentityFoundingDraft.secondaryLimit) secondary identities"
        }
        return "\(knownSecondaryCount + 1) of \(IdentityFoundingDraft.secondaryLimit) secondary identities"
    }
    private var shownAvailability: UsernameAvailability? {
        guard let availability, availability.handle == draft.handle else { return nil }
        return availability
    }
    private var working: Bool { progress.isWorking }

    var body: some View {
        SettingsScrollCanvas {
            if step != .done { stepIndicator }
            switch step {
            case .kind: kindStep
            case .name: nameStep
            case .page: pageStep
            case .review: reviewStep
            case .done: doneStep
            }
            if let error {
                Text(error)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("identity.founding.error")
            }
        }
        .navigationTitle("New Identity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(step == .done ? "Done" : "Cancel") { dismiss() }
                    .disabled(working)
            }
        }
        .task { await store.loadIfNeeded() }
        .onAppear { store.clearActionError() }
        .accessibilityIdentifier("identity.founding")
    }

    private var stepIndicator: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Step.allCases.filter { $0 != .done }, id: \.rawValue) { item in
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? palette.accent : palette.primary.opacity(0.14))
                        .frame(height: 4)
                }
            }
            Text("Step \(step.rawValue + 1) of 4 · \(step.title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Step 1 -- what you're founding

    @ViewBuilder
    private var kindStep: some View {
        SettingsHeroBanner(
            title: "New Identity",
            subtitle: "An organisation or a team this account owns, with its own handle, followers and posts. Your personal identity stays you.",
            symbol: "building.2")

        if atLimit, let knownSecondaryCount {
            SettingsGroup(title: "Limit reached") {
                Text("This account already holds \(knownSecondaryCount) of \(IdentityFoundingDraft.secondaryLimit) secondary identities, which is the limit. Service identities count towards it too.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }
        } else {
            ForEach(IdentitySecondaryKind.allCases) { kind in
                kindCard(kind)
            }
            Text(limitLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
            continueButton("Continue", enabled: draft.kind != nil) { step = .name }
        }
    }

    private func kindCard(_ kind: IdentitySecondaryKind) -> some View {
        let selected = draft.kind == kind
        return Button {
            draft.kind = kind
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                IdentityKindHeader(
                    presentation: kind == .organisation ? .organisation : .team,
                    name: kind == .organisation ? "Your organisation" : "Your team",
                    handle: "handle",
                    isPreview: true)
                HStack(alignment: .top, spacing: 10) {
                    Text(kind.foundingLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? palette.accent : Color.secondary)
                        .font(.title3)
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                    .strokeBorder(selected ? palette.accent : palette.separator, lineWidth: selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(kind.label). \(kind.foundingLine)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("identity.founding.kind.\(kind.rawValue)")
    }

    // MARK: Step 2 -- name it

    @ViewBuilder
    private var nameStep: some View {
        previewCard(presentation: draft.kind == .team ? .team : .organisation)

        SettingsGroup(title: "Identity") {
            VStack(alignment: .leading, spacing: 14) {
                field("Name", counter: "\(draft.trimmedName.count)/\(IdentityFoundingDraft.nameLimit)",
                      over: draft.trimmedName.count > IdentityFoundingDraft.nameLimit) {
                    TextField(draft.kind == .team ? "Team name" : "Organisation name", text: $draft.displayName)
                        .modulaTextFieldStyle(.plain)
                }
                field("Handle", counter: nil, over: false) {
                    HStack(spacing: 2) {
                        Text("@").foregroundStyle(.secondary)
                        TextField("handle", text: $draft.handle)
                            .modulaTextFieldStyle(.plain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: draft.handle) { _, value in
                                let cleaned = UsernameRules.sanitize(value)
                                if cleaned != value { draft.handle = cleaned }
                                availability = nil
                                error = nil
                            }
                            .task(id: draft.handle) { await checkAvailability() }
                    }
                }
                handleAnswer
                field("Bio (optional)", counter: "\(draft.trimmedBio.count)/\(IdentityFoundingDraft.bioLimit)",
                      over: draft.trimmedBio.count > IdentityFoundingDraft.bioLimit) {
                    TextField("One line about it", text: $draft.bio, axis: .vertical)
                        .modulaTextFieldStyle(.plain)
                        .lineLimit(2...4)
                }
                Text("Modula cannot edit a secondary identity's name or bio yet, so check them here. The monogram seal is its mark until logos can be saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
        }

        navigationButtons(back: .kind, title: "Continue",
                          enabled: draft.nameStepIsValid(handleAvailable: shownAvailability?.isAvailable)) {
            step = .page
        }
    }

    @ViewBuilder
    private var handleAnswer: some View {
        if let problem = UsernameRules.problem(draft.handle), !draft.handle.isEmpty {
            Label(problem, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if checkingHandle == draft.handle, !draft.handle.isEmpty {
            Label("Checking @\(draft.handle)…", systemImage: "hourglass")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
        } else if let shownAvailability {
            Label(shownAvailability.isAvailable
                  ? "@\(draft.handle) is available"
                  : "@\(draft.handle) isn't available",
                  systemImage: shownAvailability.isAvailable ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(shownAvailability.isAvailable ? Color.green : Color.red)
                .accessibilityIdentifier("identity.founding.availability")
        }
    }

    /// The same live check the username screen runs, against the same
    /// deployed read (`GET /v1/accounts/handles/:handle/availability`:
    /// `{handle, available, reason?}`, reserved and taken alike simply
    /// unavailable). A failed check answers nothing; creation remains
    /// the server's word.
    private func checkAvailability() async {
        let candidate = draft.handle
        guard !candidate.isEmpty, UsernameRules.problem(candidate) == nil else { return }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled, candidate == draft.handle else { return }
        checkingHandle = candidate
        defer { if checkingHandle == candidate { checkingHandle = nil } }
        let escaped = candidate.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? candidate
        guard let value = try? await app.client.json("GET", path: "/v1/accounts/handles/\(escaped)/availability"),
              !Task.isCancelled, candidate == draft.handle else { return }
        availability = UsernameAvailability.parse(response: value, candidate: candidate)
    }

    // MARK: Step 3 -- a public face, if you want one

    @ViewBuilder
    private var pageStep: some View {
        previewCard(presentation: draft.presentation)

        SettingsGroup(title: "Page", subtitle: "A page adds a category, an About section, public links, a team and people. A plain \(draft.kind?.label.lowercased() ?? "identity") is a real end state too -- the page can come later.") {
            VStack(alignment: .leading, spacing: 0) {
                categoryRow(title: "Not now", line: "No page yet", symbol: "circle.slash",
                            selected: !draft.wantsPage, identifier: "identity.founding.page.none") {
                    draft.wantsPage = false
                    draft.category = nil
                }
                ForEach(PageCategory.allCases) { category in
                    SettingsDivider()
                    categoryRow(title: category.label, line: Self.categoryLine(category),
                                symbol: Self.categorySymbol(category),
                                selected: draft.wantsPage && draft.category == category,
                                identifier: "identity.founding.page.\(category.rawValue)") {
                        draft.wantsPage = true
                        draft.category = category
                    }
                }
            }
            .padding(.vertical, 4)
        }

        if draft.wantsPage {
            SettingsGroup(title: "About", subtitle: "The long-form About section on the page. The short bio stays on the identity itself.") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("About (optional)", text: $draft.about, axis: .vertical)
                        .modulaTextFieldStyle(.plain)
                        .lineLimit(3...8)
                    Text("\(draft.trimmedAbout.count)/\(IdentityFoundingDraft.aboutLimit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(draft.trimmedAbout.count > IdentityFoundingDraft.aboutLimit ? Color.red : Color.secondary)
                }
                .padding(.vertical, 8)
            }
            SettingsGroup(title: "Links", subtitle: "Public links the page chooses to publish -- at most \(IdentityFoundingDraft.linkLimit), http or https.") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(draft.links.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Label, e.g. Website", text: $draft.links[index].label)
                                .modulaTextFieldStyle(.plain)
                            HStack(spacing: 8) {
                                TextField("https://…", text: $draft.links[index].url)
                                    .modulaTextFieldStyle(.plain)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.URL)
                                Button(role: .destructive) {
                                    draft.links.remove(at: index)
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Remove link")
                            }
                        }
                        if index != draft.links.indices.last { Divider() }
                    }
                    if draft.links.count < IdentityFoundingDraft.linkLimit {
                        Button {
                            draft.links.append(PageLinkItem(label: "", url: ""))
                        } label: {
                            Label("Add Link", systemImage: "plus.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: ModulaLayout.minimumTouch)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }

        navigationButtons(back: .name, title: "Review", enabled: draft.pageStepIsValid) {
            step = .review
        }
    }

    private func categoryRow(title: String, line: String, symbol: String, selected: Bool,
                             identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(palette.accent)
                    .frame(width: 34, height: 34)
                    .background(palette.accent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(line).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? palette.accent : Color.secondary)
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    /// What each category's page leads with -- the order the surface
    /// really renders, said before it is chosen.
    static func categoryLine(_ category: PageCategory) -> String {
        switch category {
        case .company: "Headquarters: About, links and people first"
        case .brand: "Showcase: media first"
        case .publication: "Masthead: the latest first"
        case .community: "Commons: communities and channels first"
        case .creator: "Studio: the work first"
        }
    }

    static func categorySymbol(_ category: PageCategory) -> String {
        switch category {
        case .company: "building.2.fill"
        case .brand: "sparkles"
        case .publication: "newspaper.fill"
        case .community: "person.3.fill"
        case .creator: "paintpalette.fill"
        }
    }

    // MARK: Step 4 -- review and create

    @ViewBuilder
    private var reviewStep: some View {
        previewCard(presentation: draft.presentation)

        if let identity = progress.identityAwaitingPage {
            SettingsGroup(title: "The identity exists; the page does not") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(progress.pageFailureMessage.map {
                        "@\(identity.handle) was created. The page was refused: \($0)"
                    } ?? "@\(identity.handle) was created. Its page is being created now.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("The page is sent alone. The identity is never created twice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            continueButton(working ? "Creating page…" : "Retry Page", enabled: !working) {
                claimAndSubmit()
            }
            quietButton("View \(identity.displayName)") { land(on: identity) }
                .disabled(working)
        } else {
            SettingsGroup(title: "What will exist") {
                VStack(alignment: .leading, spacing: 10) {
                    factLine("Kind", draft.kind?.label ?? "")
                    factLine("Handle", "@\(draft.handle)")
                    factLine("Page", draft.wantsPage
                             ? "\(draft.category?.label ?? "") page"
                             : "None yet")
                    factLine("Owned by", "This account, transferable later")
                    factLine("Limit", reviewLimit)
                    Text("Its name and bio cannot be edited yet, and it carries its monogram seal until logos can be saved. Page fields can be edited at any time.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
            }
            navigationButtons(back: .page,
                              title: working ? "Creating…" : "Create \(draft.kind?.label ?? "Identity")",
                              enabled: !working && draft.isValid(handleAvailable: shownAvailability?.isAvailable)) {
                claimAndSubmit()
            }
        }
    }

    private func factLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Done

    @ViewBuilder
    private var doneStep: some View {
        if case .done(let identity, let pageCreated) = progress {
            SettingsHeroBanner(
                title: "\(identity.displayName) exists",
                subtitle: pageCreated
                    ? "Its \(draft.category?.label.lowercased() ?? "") page is up. Act as it to post and comment under its name."
                    : "Act as it to post and comment under its name. A page can be added from its own surface.",
                symbol: "checkmark.seal.fill")
            previewCard(presentation: draft.presentation)
            continueButton("View \(identity.displayName)", enabled: true) {
                land(on: identity)
            }
            quietButton("Act as \(identity.displayName) and view it") {
                Task {
                    await app.actingActor.setActingActor(actorId: identity.actorId, handle: identity.handle)
                    land(on: identity)
                }
            }
        }
    }

    /// Land on the new identity's own surface, not back in Settings:
    /// the first sight of the different layout is the point.
    private func land(on identity: OwnedIdentity) {
        dismiss()
        app.navigation.open(.profile(identity.handle, .overview))
        HapticEngine.shared.play(.navigation)
    }

    // MARK: Shared pieces

    private func previewCard(presentation: IdentityPresentation) -> some View {
        IdentityKindHeader(
            presentation: presentation,
            name: draft.trimmedName,
            handle: draft.handle,
            bio: draft.trimmedBio,
            isPreview: true)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                    .strokeBorder(palette.separator, lineWidth: 1)
            }
            .accessibilityIdentifier("identity.founding.preview")
    }

    private func field<Content: View>(_ title: String, counter: String?, over: Bool,
                                      @ViewBuilder content: () -> Content) -> some View {
        ModulaLabeledField(title: title, style: .plain, counter: counter, counterIsOver: over) { content() }
    }

    private func continueButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled else { return }
            HapticEngine.shared.play(.lightImpact)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { action() }
        } label: {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .modulaPrimaryCTA()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .modulaGlass(in: Capsule(), interactive: false)
    }

    private func navigationButtons(back: Step, title: String, enabled: Bool,
                                   action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            continueButton(title, enabled: enabled, action: action)
            quietButton("Back") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { step = back }
            }
            .disabled(working)
        }
    }

    // MARK: Creating

    /// Claim the submit synchronously in the button action, before
    /// the Task exists -- setting `working` inside the Task let a
    /// second tap fire a duplicate create before the first Task ran,
    /// and the refusal landing after the success could blank the
    /// Founded step. The claim carries the page-failed identity
    /// through, so a retry still sends the page alone.
    private func claimAndSubmit() {
        let claim = progress.claimingSubmit(wantsPage: draft.wantsPage)
        switch claim.target {
        case .none:
            return
        case .identityOnly, .identityThenPage:
            guard draft.kind != nil else { return }
        case .pageOnly:
            break
        }
        progress = claim.progress
        error = nil
        let snapshot = draft
        let target = claim.target
        Task { await submit(target: target, snapshot: snapshot) }
    }

    private func submit(target: IdentityFoundingProgress.SubmitTarget,
                        snapshot: IdentityFoundingDraft) async {
        switch target {
        case .none:
            return
        case .pageOnly(let identity):
            await createPage(for: identity, snapshot: snapshot)
        case .identityOnly, .identityThenPage:
            guard let kind = snapshot.kind else {
                progress = .editing
                return
            }
            let created = await store.createIdentity(
                kind: kind.rawValue,
                handle: snapshot.handle,
                displayName: snapshot.trimmedName,
                bio: snapshot.trimmedBio.isEmpty ? nil : snapshot.trimmedBio)
            guard let created else {
                // The server's refusal in plain words -- a taken handle,
                // the limit, an account that may not found one.
                progress = .editing
                error = store.actionError ?? "Unable to create that identity."
                HapticEngine.shared.play(.failure)
                return
            }
            if target == .identityThenPage {
                // The identity exists from here on, whatever the page
                // does -- keep it in the working state, never drop it.
                progress = .working(createdIdentity: created)
                await createPage(for: created, snapshot: snapshot)
            } else {
                progress = .done(identity: created, pageCreated: false)
                step = .done
                HapticEngine.shared.play(.success)
            }
        }
    }

    private func createPage(for identity: OwnedIdentity, snapshot: IdentityFoundingDraft) async {
        guard let category = snapshot.category else {
            progress = .pageFailed(identity: identity, message: "No category was chosen.")
            return
        }
        let ok = await app.companyPages.createPage(
            actorId: identity.actorId,
            handle: identity.handle,
            category: category.rawValue,
            about: snapshot.trimmedAbout.isEmpty ? nil : snapshot.trimmedAbout,
            links: snapshot.enteredLinks)
        if ok {
            await app.actingActor.loadPages()
            progress = .done(identity: identity, pageCreated: true)
            step = .done
            HapticEngine.shared.play(.success)
        } else {
            progress = .pageFailed(
                identity: identity,
                message: app.companyPages.actionError ?? "Unable to create the page.")
            HapticEngine.shared.play(.failure)
        }
    }
}
