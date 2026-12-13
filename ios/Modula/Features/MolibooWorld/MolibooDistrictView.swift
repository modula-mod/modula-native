import SwiftUI
import UIKit

// MARK: - One district (v1)
//
// The place, in the registry's own names, and the citizens who live
// there. The Personal Moliboo appears only as the visitor in the header
// chip — v1 does not composite the resident into a district scene, and
// no citizen stands on a stage as a host, because no host is canon yet.
// Citizens are static thumbs of their own figures, bare and as
// themselves; a tap meets them read-only. A district the registry does
// not call released shows nothing but its name, even if reached
// directly.

struct MolibooDistrictView: View {
    let district: MolibooDistrict
    var resident: MolibooGenesisCompanion?

    var body: some View {
        Group {
            if district.isOpen {
                ScrollView {
                    MolibooDistrictContent(district: district,
                                           personal: resident.map(MolibooPinnedPersonal.init))
                        .padding(ModulaSpacing.md)
                        .padding(.bottom, 36)
                }
            } else {
                ContentUnavailableView("Not yet open", systemImage: "map",
                                       description: Text("\(district.title) is not open yet."))
            }
        }
        .navigationTitle(district.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("world.district.screen.\(district.id)")
    }
}

/// The district itself, as content: the app wraps it in a scroll view
/// and navigation, and a render harness can show exactly the same view.
struct MolibooDistrictContent: View {
    let district: MolibooDistrict
    var personal: MolibooPinnedPersonal?

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            header
            if let personal { visitorChip(personal) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: ModulaSpacing.gutter)],
                      spacing: ModulaSpacing.gutter) {
                ForEach(district.visibleCitizens) { citizen in
                    MolibooCitizenTile(citizen: citizen)
                }
            }
            Text(truthLine)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var truthLine: String {
        district.isLegends
            ? "Legends wear their own look. Citizens are previews to meet — nothing here changes your Moliboo."
            : "Citizens are previews to meet — nothing here changes your Moliboo, their name, or their home."
    }

    private var header: some View {
        let accent = MolibooDistrictStyle.accent(district)
        return VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text(district.title)
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            Text([district.subtitle, district.rangeLabel].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(district.visibleCitizens.count) citizens")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .bottomLeading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.34),
                                                  MolibooDistrictStyle.secondary(district).opacity(0.14),
                                                  Color(uiColor: .secondarySystemGroupedBackground)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().fill(accent.opacity(0.16)).frame(width: 190, height: 190)
                    .offset(x: 160, y: -80)
                Circle().fill(accent.opacity(0.10)).frame(width: 90, height: 90)
                    .offset(x: 90, y: 60)
            }
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(accent.opacity(0.28), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The resident, visiting — never replaced by a citizen, never
    /// composited into the district's art in v1.
    private func visitorChip(_ personal: MolibooPinnedPersonal) -> some View {
        HStack(spacing: ModulaSpacing.xs) {
            if let dna = personal.dna {
                MolibooGenesisDNAFigure(dna: dna, size: 34).frame(width: 42, height: 42)
            }
            Text("Visiting with \(personal.name)")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(personal.stateLabel).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, ModulaSpacing.sm).padding(.vertical, ModulaSpacing.xxs)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("world.district.visitor")
    }
}
