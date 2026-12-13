import SwiftUI

// Generator sheets from the app's own catalogues. Sample JSON, framing and
// labels only: every character pixel is MolibooGenesisDNAFigure decoded
// through the real MolibooGenesisDNA(json:) path. Synthetic controls are
// nobody's Moliboo; server Slice B has not claimed any birth here.

enum GeneratorSheets {
    static func traits(_ family: String) -> [String: String] {
        ["motif": "petal",
         "body_shape": MolibooDNAV2Catalogue.bodyShapes.first { $0.family == family }!.id,
         "eye_set": "eye_01_classic_bead", "mouth_set": "mouth_02_classic",
         "cheek_set": "cheek_01_soft_round", "face_marking": "face_01_clean",
         "brow_style": "brow_02_long_arc", "ramp": "mosslight",
         "pattern": "plain_belly", "texture": "gouache", "posture": "attentive"]
    }

    static func dna(_ family: String, _ changes: [String: String] = [:],
                    steps: (Int, Int) = (0, 0)) -> MolibooGenesisDNA {
        var t = traits(family); for (k, v) in changes { t[k] = v }
        let traitJSON = t.map { "\"\($0.key)\":\"\($0.value)\"" }.joined(separator: ",")
        let json = """
        {"version":2,"appearance":{"body":"\(family)","silhouette":"round","eyes":"round",
        "palette":{"name":"synthetic","primary":"#6FA287","secondary":"#596C62","accent":"#E9B44C"},
        "traits":{\(traitJSON),"width_step":\(steps.0),"height_step":\(steps.1)}},
        "temperament":{"curiosity":50,"energy":50,"sociability":50},"aptitudes":[]}
        """
        let value = try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let decoded = MolibooGenesisDNA(json: value)
        precondition(AliveMolibooResidentFigure.resolve(dna: decoded)?.style.identity != nil,
                     "v2 sheet cell did not resolve: \(family) \(changes)")
        return decoded
    }

    struct SheetCell {
        var label: String; var sample: MolibooGenesisDNA
        var outfit: ResidentOutfit = .bare; var clip: String? = nil
    }

    struct Sheet: View {
        var title: String; var cells: [SheetCell]; var dark = false
        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 20, weight: .bold))
                Text("Actual app code · synthetic DNA through the real decoder · Mac-rendered, not a phone screenshot · not real births (server Slice B pending)")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(252), spacing: 12), count: 4), spacing: 12) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        VStack(spacing: 2) {
                            MolibooGenesisDNAFigure(dna: cell.sample, size: 172, outfit: cell.outfit,
                                                    expressionClip: cell.clip).frame(height: 216)
                            HStack(spacing: 10) {
                                MolibooGenesisDNAFigure(dna: cell.sample, size: 45, outfit: cell.outfit, expressionClip: cell.clip)
                                MolibooGenesisDNAFigure(dna: cell.sample, size: 27, outfit: cell.outfit, expressionClip: cell.clip)
                            }.frame(height: 58)
                            Text(cell.label).font(.system(size: 13.5, weight: .semibold))
                                .multilineTextAlignment(.center).lineLimit(2)
                        }
                        .frame(width: 252).padding(.vertical, 8)
                        .background((dark ? Color(red: 0.16, green: 0.15, blue: 0.20) : .white.opacity(0.78)),
                                    in: RoundedRectangle(cornerRadius: 20))
                        .foregroundStyle(dark ? .white : .black)
                    }
                }
            }
            .padding(22)
            .background(dark ? Color(red: 0.10, green: 0.09, blue: 0.13)
                             : Color(red: 0.96, green: 0.93, blue: 0.87))
            .foregroundStyle(dark ? .white : .black)
        }
    }

    @MainActor static func run(_ out: String, render: (AnyView, String) -> Void) {
        var manifest: [String] = []
        func sheets(_ name: String, _ title: String, _ cells: [SheetCell], dark: Bool = false) {
            let pages = stride(from: 0, to: max(cells.count, 1), by: 12).map {
                Array(cells[$0..<min($0 + 12, cells.count)])
            }
            for (i, page) in pages.enumerated() {
                let file = pages.count > 1 ? "\(name)-\(i + 1).png" : "\(name).png"
                render(AnyView(Sheet(title: "\(title) · sheet \(i + 1) of \(pages.count)", cells: page, dark: dark)),
                       "\(out)/\(file)")
                manifest.append("\(file)\t\(title)\t\(page.count) cells\t\(page.map(\.label).joined(separator: ", "))")
            }
        }
        let families = ["puff", "orb", "wisp", "sprite", "cub"]
        for family in families {
            sheets("bodies-\(family)", "Body shapes · \(family)",
                   MolibooDNAV2Catalogue.bodyShapes.filter { $0.family == family }.map {
                       .init(label: $0.id, sample: dna(family, ["body_shape": $0.id]))
                   } + [(-2, -2), (2, 2), (-2, 2), (2, -2)].map {
                       .init(label: "steps w\($0.0) h\($0.1)", sample: dna(family, steps: $0))
                   })
        }
        sheets("eyes", "Eye sets · 24", MolibooDNAV2Catalogue.eyes.map {
            .init(label: $0.id, sample: dna("puff", ["eye_set": $0.id])) })
        sheets("mouths", "Mouth sets · 24", MolibooDNAV2Catalogue.mouths.map {
            .init(label: $0.id, sample: dna("puff", ["mouth_set": $0.id])) })
        sheets("cheeks", "Cheeks · 18", MolibooDNAV2Catalogue.cheeks.map {
            .init(label: $0.id, sample: dna("puff", ["cheek_set": $0.id])) })
        sheets("face-markings", "Face markings · 12", MolibooDNAV2Catalogue.faceMarkings.map {
            .init(label: $0.id, sample: dna("puff", ["face_marking": $0.id])) })
        sheets("brows-tease", "Brows in tease · 10 (expression only)", MolibooDNAV2Catalogue.brows.map {
            .init(label: $0, sample: dna("puff", ["brow_style": $0]), clip: "tease") })
        sheets("motifs", "Motifs · 6", MolibooDNAV2Catalogue.motifs.map {
            .init(label: $0, sample: dna("puff", ["motif": $0, "pattern": "glyph_scatter",
                                                  "cheek_set": "cheek_12_motif_glyph"])) })
        sheets("patterns", "Patterns · 26", MolibooDNAV2Catalogue.patterns.map {
            .init(label: $0, sample: dna("puff", ["pattern": $0])) })
        sheets("patterns-dark", "Patterns on dark · 26", MolibooDNAV2Catalogue.patterns.map {
            .init(label: $0, sample: dna("puff", ["pattern": $0])) }, dark: true)
        sheets("ramps", "Colour ramps · 28", MolibooDNAV2Catalogue.ramps.map {
            .init(label: $0.id, sample: dna("puff", ["ramp": $0.id])) })
        sheets("ramps-dark", "Colour ramps on dark · 28", MolibooDNAV2Catalogue.ramps.map {
            .init(label: $0.id, sample: dna("puff", ["ramp": $0.id])) }, dark: true)
        sheets("textures", "Textures · 22 (legal family shown)", MolibooDNAV2Catalogue.textures.map {
            .init(label: "\($0.id) · \($0.families[0])",
                  sample: dna($0.families[0], ["texture": $0.id, "ramp": "tidepool"])) })
        sheets("postures", "Resting postures · 12", MolibooDNAV2Catalogue.postures.map {
            .init(label: $0.id, sample: dna("cub", ["posture": $0.id])) })

        let bodyFor = ["floatingBlob": "puff", "spriteWinged": "sprite", "wispDrop": "wisp", "cub": "cub"]
        var wearableCells: [SheetCell] = []
        for item in ResidentWearablesCatalogue.items {
            for family in ["floatingBlob", "spriteWinged", "wispDrop", "cub"] where item.fits.contains(family) {
                wearableCells.append(.init(label: "\(item.id) · \(bodyFor[family]!)",
                                           sample: dna(bodyFor[family]!),
                                           outfit: .init(items: [item.slot: item.id])))
            }
        }
        sheets("wearables-existing", "Existing wearables · \(ResidentWearablesCatalogue.items.count) items, every fitting family",
               wearableCells)

        // 24 synthetic combinations, catalogue indices only; not births.
        var crowd: [SheetCell] = []
        for i in 0..<24 {
            let family = families[i % 5]
            let shapes = MolibooDNAV2Catalogue.bodyShapes.filter { $0.family == family }
            let textures = MolibooDNAV2Catalogue.textures.filter { $0.families.contains(family) && $0.id != "bubble_glass" }
            crowd.append(.init(label: "SYN-\(i + 1) · \(family)", sample: dna(family, [
                "motif": MolibooDNAV2Catalogue.motifs[i % 6],
                "body_shape": shapes[(i * 2 + 1) % shapes.count].id,
                "eye_set": MolibooDNAV2Catalogue.eyes[(i * 5 + 2) % 24].id,
                "mouth_set": MolibooDNAV2Catalogue.mouths[(i * 7 + 1) % 24].id,
                "cheek_set": MolibooDNAV2Catalogue.cheeks[(i * 3) % 18].id,
                "face_marking": MolibooDNAV2Catalogue.faceMarkings[(i * 5) % 12].id,
                "ramp": MolibooDNAV2Catalogue.ramps[(i * 11 + 3) % 28].id,
                "pattern": "plain_belly",
                "texture": textures[i % textures.count].id,
                "posture": MolibooDNAV2Catalogue.postures[i % 12].id],
                steps: (i % 5 - 2, (i * 2) % 5 - 2))))
        }
        // Patterns rotate on a second crowd so texture exclusions stay honest.
        for i in crowd.indices where i % 2 == 0 {
            let family = families[i % 5]
            crowd[i].sample = dna(family, [
                "motif": MolibooDNAV2Catalogue.motifs[i % 6],
                "body_shape": MolibooDNAV2Catalogue.bodyShapes.filter { $0.family == family }[(i + 2) % 5].id,
                "eye_set": MolibooDNAV2Catalogue.eyes[(i * 5 + 2) % 24].id,
                "mouth_set": MolibooDNAV2Catalogue.mouths[(i * 7 + 1) % 24].id,
                "cheek_set": MolibooDNAV2Catalogue.cheeks[(i * 3) % 18].id,
                "ramp": MolibooDNAV2Catalogue.ramps[(i * 11 + 3) % 28].id,
                "pattern": MolibooDNAV2Catalogue.patterns[(i * 7 + 4) % 26],
                "texture": "gouache", "posture": MolibooDNAV2Catalogue.postures[i % 12].id])
        }
        sheets("synthetic-crowd", "24 synthetic combinations (not births)", crowd)

        let heroes: [(String, MolibooGenesisDNA, ResidentOutfit, String)] = [
            ("1", dna("cub", ["motif": "sprout", "body_shape": "cub_pear", "eye_set": "eye_07_grand",
                              "mouth_set": "mouth_09_omega_wide", "cheek_set": "cheek_05_two_lobe",
                              "face_marking": "face_02_cream_muzzle", "ramp": "honeycomb",
                              "pattern": "saddle", "texture": "short_fur", "posture": "curious"]),
             .init(items: [.neck: "teal-explorer-scarf", .satchel: "compass-satchel",
                           .feet: "cub-explorer-boots", .hand: "warm-hand-lantern"]),
             "cub_pear · sprout · grand eyes · omega · cream muzzle · honeycomb · saddle · short_fur · curious"),
            ("2", dna("sprite", ["motif": "petal", "body_shape": "sprite_seed", "eye_set": "eye_19_twin_lash",
                                 "mouth_set": "mouth_17_open_d", "cheek_set": "cheek_12_motif_glyph",
                                 "face_marking": "face_01_clean", "ramp": "rosehip",
                                 "pattern": "glyph_arc", "texture": "feather", "posture": "perky"]),
             .init(items: [.head: "mosslight-flower-crown", .body: "cream-capelet", .aura: "firefly-aura"]),
             "sprite_seed · petal · twin lash · open D · glyph cheeks · rosehip · glyph_arc · feather · perky"),
            ("3", dna("wisp", ["motif": "crescent", "body_shape": "wisp_bell", "eye_set": "eye_24_sparkle",
                               "mouth_set": "mouth_07_wonder", "cheek_set": "cheek_15_diffuse",
                               "face_marking": "face_09_constellation", "ramp": "violet_dusk",
                               "pattern": "constellation", "texture": "jelly", "posture": "drifter"]),
             .init(items: [.head: "lantern-moon-circlet", .aura: "firefly-aura"]),
             "wisp_bell · crescent · sparkle · wonder · constellation · violet_dusk · jelly · drifter · legless"),
        ]
        for (n, sample, outfit, traits) in heroes {
            render(AnyView(VStack(alignment: .leading, spacing: 10) {
                Text("Synthetic generated example \(n) — not a real birth until server Slice B")
                    .font(.system(size: 22, weight: .bold))
                Text(traits).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    VStack { MolibooGenesisDNAFigure(dna: sample, size: 380)
                        Text("Undressed").font(.headline) }
                    VStack { MolibooGenesisDNAFigure(dna: sample, size: 380, outfit: outfit, expressionClip: "smile")
                        Text("Dressed · existing wearables").font(.headline) }
                }
            }.padding(24).background(Color(red: 0.96, green: 0.93, blue: 0.87))),
                   "\(out)/synthetic-example-\(n).png")
            manifest.append("synthetic-example-\(n).png\t\(traits)")
        }
        try! manifest.joined(separator: "\n").write(toFile: "\(out)/MANIFEST.tsv", atomically: true, encoding: .utf8)
    }
}
