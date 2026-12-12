import SwiftUI

// Round 39: Moliboo marketplace cards (2D) + composer media picker.
// - Card state is a tinted Liquid Glass chip; names and titles wrap instead of truncating.
// - Speed: a card resolves its state once per render. `MolibooPackageManager.updates` and
//   `installedVersions` are computed properties (they rebuild from the catalogue every read), and the
//   card's label and symbol each read them, so a grid of N cards rebuilt them about 4N times per render.

enum MolibooMarketCardState: Equatable {
    case update(String)
    case installed
    case owned
    case locked

    static func resolve(updateVersion: String?, installed: Bool, owned: Bool) -> MolibooMarketCardState {
        if let updateVersion { return .update(updateVersion) }
        if installed { return .installed }
        return owned ? .owned : .locked
    }

    var label: String {
        switch self {
        case .update(let v): "Update \(v)"
        case .installed: "Installed"
        case .owned: "Owned · ready to install"
        case .locked: "Preview · not owned"
        }
    }

    var symbol: String {
        switch self {
        case .update: "arrow.triangle.2.circlepath"
        case .installed: "checkmark.circle.fill"
        case .owned: "arrow.down.circle"
        case .locked: "lock"
        }
    }
}

/// The card's state chip: glass capsule tinted with the family colour. Wraps rather than truncates.
struct MolibooMarketStateChip: View {
    let state: MolibooMarketCardState
    let tint: Color

    var body: some View {
        Label(state.label, systemImage: state.symbol)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, ModulaSpacing.xs)
            .padding(.vertical, ModulaSpacing.xxs)
            .modulaGlass(in: Capsule(), interactive: false, tint: tint.opacity(0.14))
            .padding(.top, ModulaSpacing.xxs)
    }
}

/// Composer media picker: "n/max" counter shown beside Add while picking several items.
enum ComposeSelectionCounter {
    static func text(count: Int, max: Int) -> String? {
        guard max > 1, count > 0 else { return nil }
        return "\(count)/\(max)"
    }
}

// MARK: - Round 45: marketplace sort

enum MolibooMarketSort: String, CaseIterable, Identifiable, Sendable {
    case number, name, family
    var id: String { rawValue }

    var title: String {
        switch self {
        case .number: "Number"
        case .name: "Name"
        case .family: "Family"
        }
    }

    var symbol: String {
        switch self {
        case .number: "number"
        case .name: "textformat"
        case .family: "square.grid.2x2"
        }
    }

    func apply(_ characters: [MolibooRegistryCharacter]) -> [MolibooRegistryCharacter] {
        switch self {
        case .number:
            return characters.sorted { $0.number < $1.number }
        case .name:
            return characters.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.number < $1.number : order == .orderedAscending
            }
        case .family:
            return characters.sorted { ($0.familyId, $0.number) < ($1.familyId, $1.number) }
        }
    }
}
