import SwiftUI

/// The `ui.canvas@1` host surface: the visual builder canvas.
///
/// The product declares the surface (a `canvas` node) and its palette
/// (ListRow children with `addBlock` actions); the host owns the editing
/// state and every interaction inside it — identity, palette, block list,
/// property editor, live preview, validation. Nothing here is
/// product-specific: kinds, labels and types all come from the product's
/// own palette rows. The product's submit button stays a normal product
/// node outside this view.
struct ProductUICanvasView: View {
    let node: JSONValue
    @Bindable var runtime: ProductUIRuntime
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var newPropKey = ""
    @State private var newPropValue = ""

    private var bindingId: String { node["binding"]?.string ?? "" }
    private var store: CanvasProjectStore { runtime.canvasStore(for: bindingId) }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            identity
            palette
            canvas
            if store.selectedBlock != nil { properties }
            preview
            validation
        }
        .accessibilityIdentifier("product-ui.canvas")
    }

    // MARK: - Identity

    private var identity: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("What are you building?").font(.headline)
            Text("Pick the type first — it drives the palette.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            let types = store.contributionTypes()
            if !types.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ModulaSpacing.xs) {
                        ForEach(types, id: \.self) { type in
                            Button(type.capitalized) {
                                runtime.canvasSetType(bindingId: bindingId, type: type)
                            }
                            .buttonStyle(.bordered)
                            .tint(store.project.contributionType == type ? app.appearance.liveAccent : nil)
                            .accessibilityIdentifier("product-ui.canvas.type.\(type)")
                        }
                    }
                }
            }
            identityField(label: "Name", field: "name", value: store.project.name, placeholder: "My contribution")
            identityField(label: "Identifier", field: "contributionId", value: store.project.contributionId, placeholder: "digital.modula.example")
            identityField(label: "Version", field: "version", value: store.project.version, placeholder: "1.0.0")
            identityField(label: "Description", field: "description", value: store.project.description, placeholder: "What it is, in one or two sentences.")
        }
    }

    private func identityField(label: String, field: String, value: String, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold))
            TextField(placeholder, text: Binding(
                get: { value },
                set: { runtime.canvasUpdateIdentity(bindingId: bindingId, field: field, value: $0) }
            ))
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel(label)
        }
    }

    // MARK: - Palette

    /// Palette rows for the project's current contribution type. A row
    /// without `types` on its `addBlock` action is available for every type.
    private var paletteRows: [JSONValue] {
        let type = store.project.contributionType
        return (node["children"]?.array ?? []).filter { row in
            guard let actionId = row["action"]?.string,
                  let action = runtime.document.action(id: actionId) else { return false }
            let types = action["input"]?["defaults"]?["types"]?.array?.compactMap { $0.string } ?? []
            return types.isEmpty || types.contains(type)
        }
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Palette — \(paletteRows.count) block kinds for a \(store.project.contributionType).")
                .font(.headline)
            if paletteRows.isEmpty {
                Text("No blocks are available for this type yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(paletteRows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .center, spacing: ModulaSpacing.sm) {
                        ProductUINode(node: row, runtime: runtime, provenance: .native)
                        Spacer(minLength: ModulaSpacing.sm)
                        if let actionId = row["action"]?.string {
                            Button("Add") { runtime.perform(actionId: actionId) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!runtime.isActionAvailable(actionId))
                                .accessibilityIdentifier("product-ui.canvas.add.\(actionId)")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Canvas

    private var canvas: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Canvas — \(store.project.blocks.count) block\(store.project.blocks.count == 1 ? "" : "s").")
                .font(.headline)
            if store.project.blocks.isEmpty {
                Text("The canvas is empty. Add a block from the palette, or ask the AI chat to build one.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(store.project.blocks.enumerated()), id: \.element.id) { index, block in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(index + 1). \(block.label)")
                                .font(.body.weight(.semibold))
                            Spacer()
                            if store.project.selectedBlockId == block.id {
                                Text("Selected").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if !block.propsSummary.isEmpty {
                            Text(block.propsSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: ModulaSpacing.xs) {
                            Button("Select") {
                                runtime.canvasSelectBlock(bindingId: bindingId, blockId: block.id)
                            }
                            Button("Up") {
                                runtime.canvasMoveBlock(bindingId: bindingId, blockId: block.id, direction: .up)
                            }
                            .disabled(index == 0)
                            Button("Down") {
                                runtime.canvasMoveBlock(bindingId: bindingId, blockId: block.id, direction: .down)
                            }
                            .disabled(index == store.project.blocks.count - 1)
                            Button("Remove", role: .destructive) {
                                runtime.canvasRemoveBlock(bindingId: bindingId, blockId: block.id)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("product-ui.canvas.block.\(block.id)")
                }
            }
        }
    }

    // MARK: - Properties

    private var properties: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if let selected = store.selectedBlock {
                Text("Properties — \(selected.label)").font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Label").font(.subheadline.weight(.semibold))
                    TextField("Label", text: Binding(
                        get: { selected.label },
                        set: { runtime.canvasUpdateBlock(bindingId: bindingId, blockId: selected.id, label: $0, props: [:]) }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
                ForEach(Array(selected.sortedProps.enumerated()), id: \.element.key) { _, prop in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(prop.key).font(.subheadline.weight(.semibold))
                        TextField(prop.key, text: Binding(
                            get: { prop.value },
                            set: { runtime.canvasUpdateBlock(bindingId: bindingId, blockId: selected.id, label: nil, props: [prop.key: $0]) }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                }
                HStack(spacing: ModulaSpacing.xs) {
                    TextField("Property", text: $newPropKey)
                        .textFieldStyle(.roundedBorder)
                    TextField("Value", text: $newPropValue)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        let key = newPropKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty else { return }
                        runtime.canvasUpdateBlock(bindingId: bindingId, blockId: selected.id, label: nil, props: [key: newPropValue])
                        newPropKey = ""
                        newPropValue = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(newPropKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Preview and validation

    private var preview: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Live preview").font(.headline)
            if store.project.blocks.isEmpty {
                Text("Nothing to preview yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.project.blocks) { block in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(block.label).font(.body.weight(.semibold))
                        if !block.propsSummary.isEmpty {
                            Text(block.propsSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var validation: some View {
        VStack(alignment: .leading, spacing: 4) {
            let errors = store.validationErrors()
            if errors.isEmpty {
                Text("Ready — submitting creates a Forge draft and hands it to the normal review flow.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(errors, id: \.self) { error in
                    Label(error, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let result = runtime.canvasDraftResult {
                Text(result)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
