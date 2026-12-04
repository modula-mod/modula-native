import SwiftUI

/// Renders one module's declared settings generically (Settings Step M).
///
/// This view is Form content: `InstalledModuleSettings` embeds it in its
/// Form for the `.settings` section. It is only ever reached when
/// `manifest.declaresSettings` is true — the general section's Settings row
/// and the toolbar entry are gated on it, so a module with no settings has
/// no route here. Reaching it without declared settings (e.g. a deep link)
/// shows the honest "doesn't declare any settings" line, never an empty
/// form.
///
/// Values live per account, per module in the module's own data area
/// (`ModuleSettingsStore`). A stored value that no longer matches the
/// declared schema is a load error, not a silent default: the form shows
/// the honest error state with a retry, never fake toggles.
struct ModuleSettingsForm: View {
    let moduleID: String
    let manifest: ModuleManifest
    let accountID: String?

    @Environment(AppEnvironment.self) private var app

    @State private var loadState: LoadState = .loading
    @State private var values: [String: ModuleSettingValue] = [:]
    @State private var saveFailed = false

    private enum LoadState: Equatable {
        case loading
        case loaded
        case failed(ModuleSettingsStoreError)
        case noAccount
    }

    private var store: ModuleSettingsStore { ModuleSettingsStore() }

    /// en-GB possessive: "Vault Notes' settings", not "Vault Notes's settings".
    private var possessiveName: String {
        manifest.name.hasSuffix("s") ? "\(manifest.name)'" : "\(manifest.name)'s"
    }

    var body: some View {
        Group {
            switch loadState {
            case .loading:
                ProgressView()
            case .loaded:
                loadedRows
            case .failed:
                Text("Couldn't load \(possessiveName) settings.")
                Text("The stored settings couldn't be read. Nothing was changed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Try again") { Task { await load() } }
            case .noAccount:
                Text("Sign in to change this module's settings.")
                    .foregroundStyle(.secondary)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var loadedRows: some View {
        if manifest.validSettings.isEmpty, manifest.settingsEntry == nil {
            Text("This module doesn't declare any settings.")
                .foregroundStyle(.secondary)
        } else {
            if !manifest.validSettings.isEmpty {
                Section {
                    ForEach(manifest.validSettings, id: \.id) { declaration in
                        settingRow(for: declaration)
                    }
                } footer: {
                    if saveFailed {
                        Text("Couldn't save that change. Try again.")
                    }
                }
            }
            if let settingsEntry = manifest.settingsEntry, !settingsEntry.isEmpty {
                Section {
                    Button {
                        app.navigation.open(.module(moduleID, localPath: settingsEntry))
                    } label: {
                        HStack {
                            Text("More settings")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Opens \(possessiveName) own settings inside the module.")
                }
            }
        }
    }

    @ViewBuilder
    private func settingRow(for declaration: ModuleSettingDeclaration) -> some View {
        switch declaration.type {
        case .toggle:
            Toggle(isOn: boolBinding(for: declaration)) {
                settingLabel(for: declaration)
            }
            .accessibilityIdentifier("settings.module.settings.\(declaration.id)")
        case .picker:
            Picker(selection: stringBinding(for: declaration)) {
                ForEach(declaration.options ?? [], id: \.id) { option in
                    Text(option.title).tag(option.id)
                }
            } label: {
                settingLabel(for: declaration)
            }
            .accessibilityIdentifier("settings.module.settings.\(declaration.id)")
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                Text(declaration.title)
                TextField(declaration.title, text: stringBinding(for: declaration))
                    .accessibilityIdentifier("settings.module.settings.\(declaration.id)")
                if let description = declaration.description, !description.isEmpty {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func settingLabel(for declaration: ModuleSettingDeclaration) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(declaration.title)
            if let description = declaration.description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func boolBinding(for declaration: ModuleSettingDeclaration) -> Binding<Bool> {
        Binding(
            get: { values[declaration.id]?.boolValue ?? declaration.`default`.boolValue ?? false },
            set: { newValue in update(declaration, to: .bool(newValue)) }
        )
    }

    private func stringBinding(for declaration: ModuleSettingDeclaration) -> Binding<String> {
        Binding(
            get: { values[declaration.id]?.stringValue ?? declaration.`default`.stringValue ?? "" },
            set: { newValue in update(declaration, to: .string(newValue)) }
        )
    }

    private func update(_ declaration: ModuleSettingDeclaration, to value: ModuleSettingValue) {
        values[declaration.id] = value
        guard let accountID else { return }
        do {
            try store.save(values, accountID: accountID, moduleId: moduleID)
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }

    @MainActor
    private func load() async {
        guard let accountID else {
            loadState = .noAccount
            return
        }
        do {
            let stored = try store.load(accountID: accountID, moduleId: moduleID, declarations: manifest.validSettings)
            // Materialise the full effective set (stored values over
            // declared defaults) so a later save writes complete values.
            values = Dictionary(uniqueKeysWithValues: manifest.validSettings.map { declaration in
                (declaration.id, store.value(for: declaration, in: stored))
            })
            loadState = .loaded
        } catch let error as ModuleSettingsStoreError {
            loadState = .failed(error)
        } catch {
            loadState = .failed(.corruptStore)
        }
    }
}
