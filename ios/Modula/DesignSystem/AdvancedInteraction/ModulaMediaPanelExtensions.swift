import SwiftUI

/// A tab a module can contribute to the composer media panel (the + in the tab row).
/// The panel reads the registry when it renders; no manifest or contribution plumbing
/// exists yet — that is the later piece, and this type is its seam: when modules can
/// declare panel tabs, the registry is fed from the manifest instead of by hand.
/// Registration is in-memory only and happens on the main actor (typically at module
/// load); an extension registered while the panel is open appears the next time it opens.
struct ModulaMediaPanelExtension: Hashable {
    let id: String
    let title: String
    let systemImage: String
    let content: () -> AnyView

    /// Equality and hashing are by id only: re-registering an extension (e.g. after a
    /// module update) replaces it without breaking a selected tab.
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// The in-memory registry of panel tabs contributed by modules. Nothing is registered
/// in the app today — the + opens an honest empty state until a module registers one.
@MainActor
enum ModulaMediaPanelExtensionRegistry {
    private static var registered: [ModulaMediaPanelExtension] = []

    static var extensions: [ModulaMediaPanelExtension] { registered }

    /// Registers an extension, replacing any previous registration with the same id.
    static func register(_ ext: ModulaMediaPanelExtension) {
        if let index = registered.firstIndex(where: { $0.id == ext.id }) {
            registered[index] = ext
        } else {
            registered.append(ext)
        }
    }

    static func unregister(id: String) {
        registered.removeAll { $0.id == id }
    }
}

/// The sheet behind the panel's + button: the registered extension tabs, or the honest
/// empty state while none are registered. The empty state speaks the panel's own
/// language — glass disc icon, headline, supporting copy, capsule Done — centred in a
/// medium detent, instead of a bare list lost in a tall white sheet.
struct ModulaMediaPanelExtensionsSheet: View {
    var onSelect: (ModulaComposerMediaPanel.PanelTab) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            if ModulaMediaPanelExtensionRegistry.extensions.isEmpty {
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, height: 60)
                        .modulaGlass(in: Circle(), interactive: false, specular: true)
                    Text("Panel extensions")
                        .font(.headline)
                    Text("No extensions yet — modules can add tabs to this panel.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                }
                Spacer(minLength: 0)
            } else {
                Text("Panel extensions")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(ModulaMediaPanelExtensionRegistry.extensions, id: \.id) { ext in
                            Button {
                                onSelect(.extensionTab(ext))
                            } label: {
                                Label(ext.title, systemImage: ext.systemImage)
                                    .font(.callout.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("composer.panel.extension.\(ext.id)")
                        }
                    }
                }
            }
            Button("Done") { dismiss() }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, ModulaSpacing.md)
                .frame(height: 36)
                .modulaGlass(in: Capsule())
                .accessibilityIdentifier("composer.panel.extensions.done")
        }
        .padding(ModulaSpacing.md)
        .presentationDetents([.medium])
    }
}
