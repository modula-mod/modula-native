import SwiftUI

// The resident wardrobe's real content (wearables V2A, 2026-12-13).
// SwiftUI only, explicit values in and callbacks out: the app wraps this
// in its scrolling Studio screen with navigation and the certificate, and
// the Mac actual-render harness renders this identical view. No store,
// account, haptics or UIKit is read here.
//
// Fitting items only, ever: a wisp never sees boots or a hand lantern, a
// sprite never sees a cape over its wings, a floater never sees feet.
// Every card previews the piece on this Moliboo through the same rig
// renderer, not a floating icon that can drift from what is worn. All ten
// pieces are free and cosmetic; there is no shop, price, rarity or stat.

struct MolibooResidentWardrobeContent: View {
    let companion: MolibooGenesisCompanion
    var outfit: ResidentOutfit
    var scene: ShellScene
    var forceReduceMotion = false
    var bounceToken = 0
    var onToggle: (ResidentWearableItem) -> Void = { _ in }
    var onScene: (ShellScene) -> Void = { _ in }
    var onNatural: () -> Void = {}
    var onSeeItMove: () -> Void = {}

    @State private var category: ResidentWardrobeCategory?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { systemReduceMotion || forceReduceMotion }

    private var figure: AliveMolibooResidentFigure? {
        AliveMolibooResidentFigure.resolve(dna: companion.dna)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let figure, let dna = companion.dna {
                preview(figure: figure)
                nameRow
                chips(family: figure.rig.family)
                if figure.rig.family == ResidentWearablesCatalogue.wisp {
                    Text("Made for a body that floats — no boots, no hands, nothing invented.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if figure.rig.family == ResidentWearablesCatalogue.sprite {
                    Text("Wings stay uncovered, so there is no cape here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(visibleCategories(family: figure.rig.family)) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.title).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)],
                                  alignment: .leading, spacing: 12) {
                            ForEach(ResidentWearablesCatalogue.items(
                                category: section, family: figure.rig.family)) { item in
                                card(item, dna: dna)
                            }
                        }
                    }
                }
                sceneRow
                Text("Free, cosmetic, and saved on this iPhone for now. Signing in as someone else clears the look. Removing everything returns your Moliboo exactly as they were born.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if let dna = companion.dna {
                    MolibooGenesisDNAFigure(dna: dna, size: 180).frame(height: 220)
                        .frame(maxWidth: .infinity)
                }
                nameRow
                Text("This body does not have an alive rig to dress yet, so nothing is put on them and no other Moliboo's body is borrowed.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func visibleCategories(family: String) -> [ResidentWardrobeCategory] {
        let all = ResidentWearablesCatalogue.categories(family: family)
        return category.map { all.contains($0) ? [$0] : all } ?? all
    }

    private var nameRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(companion.displayName).font(.title3.weight(.bold))
            Text(companion.isNamed ? "Yours · bonded" : "Not named yet · yours · bonded")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func preview(figure: AliveMolibooResidentFigure) -> some View {
        let shape = RoundedRectangle(cornerRadius: 36, style: .continuous)
        return ZStack(alignment: .top) {
            GeometryReader { geo in
                ShellSceneImage(scene: scene)
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            AliveMolibooResidentView(companion: companion, compact: true,
                                     forceReduceMotion: forceReduceMotion,
                                     bounceToken: bounceToken,
                                     outfit: outfit, ambientLife: false)
                .frame(maxWidth: .infinity).frame(height: 264).padding(.top, 30)
                .allowsHitTesting(false)
            HStack {
                if !reduceMotion {
                    Button { onSeeItMove() } label: {
                        Label("See it move", systemImage: "hand.tap")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("world.wardrobe.move")
                }
                Spacer()
                if !outfit.sanitised(family: figure.rig.family).isBare {
                    Button { onNatural() } label: {
                        Text("Back to natural")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(.thinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("world.wardrobe.natural")
                }
            }
            .padding(14)
        }
        .frame(height: 300)
        .clipShape(shape)
        .accessibilityIdentifier("world.wardrobe.preview")
    }

    private func chips(family: String) -> some View {
        // Wrapped, not a horizontal scroll: every category stays visible.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)],
                  alignment: .leading, spacing: 8) {
            chip("All", selected: category == nil) { category = nil }
            ForEach(ResidentWearablesCatalogue.categories(family: family)) { item in
                chip(item.title, selected: category == item) { category = item }
                    .accessibilityIdentifier("world.wardrobe.slot.\(item.rawValue)")
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(minHeight: 40)
                .padding(.horizontal, 8)
                .background(selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06),
                            in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.accentColor : Color.primary.opacity(0.10),
                                          lineWidth: selected ? 1.6 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func card(_ item: ResidentWearableItem, dna: MolibooGenesisDNA) -> some View {
        let worn = outfit.items[item.slot] == item.id
        return Button { onToggle(item) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.97, green: 0.94, blue: 0.88),
                                     Color(red: 0.91, green: 0.93, blue: 0.89)],
                            startPoint: .top, endPoint: .bottom))
                    // The piece on this being, same renderer and rig.
                    MolibooGenesisDNAFigure(
                        dna: dna, size: 104,
                        outfit: ResidentOutfit(items: [item.slot: item.id]))
                        .frame(height: 128)
                }
                .frame(height: 132)
                HStack(spacing: 6) {
                    Text(item.name).font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary).lineLimit(2)
                    Spacer(minLength: 0)
                    if worn {
                        Label("Worn", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.bold)).foregroundStyle(Color.accentColor)
                            .labelStyle(.titleAndIcon)
                    }
                }
                Text(item.plainSentence)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(worn ? Color.accentColor : Color.primary.opacity(0.08),
                        lineWidth: worn ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name), \(worn ? "worn" : "not worn")")
        .accessibilityHint(worn ? "Tap to remove" : "Tap to wear")
        .accessibilityIdentifier("world.wardrobe.item.\(item.id)")
    }

    private var sceneRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scene").font(.headline)
            HStack(spacing: 12) {
                ForEach([ShellScene.studio, .meadow, .library]) { choice in
                    Button { onScene(choice) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            GeometryReader { geo in
                                ShellSceneImage(scene: choice).scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height).clipped()
                            }
                            .frame(height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(scene == choice ? Color.accentColor : .clear, lineWidth: 2.4))
                            Text(choice.title).font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("world.wardrobe.scene.\(choice.rawValue)")
                    .accessibilityAddTraits(scene == choice ? [.isSelected] : [])
                }
            }
        }
    }
}
