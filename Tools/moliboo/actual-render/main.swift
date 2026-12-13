import AppKit
import SwiftUI

// Actual-code renders, not mock-ups: this file contains sample data,
// framing and PNG writing only. Every character, wearable and wardrobe
// pixel comes from the app sources compiled beside it, the bundled rig
// JSON and the bundled scene assets. Mac-rendered, not a phone screenshot:
// no iOS chrome, navigation, scroll or status bar is shown or faked.

func dna(_ body: String, _ primary: String, _ secondary: String, _ accent: String,
         silhouette: String = "round", eyes: String = "sparkle") -> MolibooGenesisDNA {
    MolibooGenesisDNA(body: body, silhouette: silhouette, eyes: eyes,
                      paletteName: "sample", palettePrimary: primary,
                      paletteSecondary: secondary, paletteAccent: accent,
                      aptitudes: [])
}

let green = dna("puff", "#69C98A", "#2E7D5B", "#FFD45C")
let greenOutfit = ResidentOutfit(items: [
    .head: "mosslight-flower-crown", .neck: "teal-explorer-scarf",
    .satchel: "compass-satchel", .hand: "warm-hand-lantern", .aura: "firefly-aura"])

struct Home: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geo in
                ShellSceneImage(scene: .studio).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
            }
            MolibooGenesisDNAFigure(dna: green, size: 310, outfit: greenOutfit,
                                    expressionClip: "smile")
                .padding(.bottom, 26)
        }
        .frame(width: 440, height: 560)
    }
}

struct Meadow: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geo in
                ShellSceneImage(scene: .meadow).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height).clipped()
            }
            MolibooGenesisDNAFigure(dna: green, size: 310, outfit: greenOutfit,
                                    expressionClip: "laugh")
                .padding(.bottom, 30)
        }
        .frame(width: 440, height: 560)
    }
}

struct Wardrobe: View {
    var body: some View {
        MolibooResidentWardrobeContent(
            companion: MolibooGenesisCompanion(
                registryID: "SAMPLE", transferable: false, dna: green),
            outfit: greenOutfit, scene: .studio, forceReduceMotion: true)
            .padding(20)
            .frame(width: 430)
            .background(Color(red: 0.99, green: 0.98, blue: 0.96))
    }
}

struct Cell: View {
    var label: String
    var sample: MolibooGenesisDNA
    var outfit: ResidentOutfit
    var clip: String?
    var body: some View {
        VStack(spacing: 2) {
            MolibooGenesisDNAFigure(dna: sample, size: 168, outfit: outfit, expressionClip: clip)
                .frame(height: 206)
            Text(label).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.25, green: 0.22, blue: 0.20))
        }
        .frame(width: 226)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 22))
    }
}

struct ContactSheet: View {
    var body: some View {
        let wisp = dna("wisp", "#8FC7E8", "#4A6FB5", "#C9B8FF")
        let sprite = dna("sprite", "#F2B8C6", "#C96F8E", "#FFE3A3")
        let cub = dna("cub", "#E8B87D", "#A96F3E", "#7FB069", eyes: "round")
        let violet = dna("orb", "#9B7EDE", "#5B4B9E", "#FFD45C", silhouette: "wide")
        let cells: [Cell] = [
            Cell(label: "Floating · crown, scarf, satchel, lantern", sample: green,
                 outfit: greenOutfit, clip: "smile"),
            Cell(label: "Floating · circlet, cape, glasses", sample: violet,
                 outfit: .init(items: [.head: "lantern-moon-circlet", .back: "starlight-cape",
                                       .face: "round-brass-glasses", .aura: "firefly-aura"]), clip: "laugh"),
            Cell(label: "Wisp · legless, no hands", sample: wisp,
                 outfit: .init(items: [.head: "lantern-moon-circlet", .face: "round-brass-glasses",
                                       .aura: "firefly-aura"]), clip: "smile"),
            Cell(label: "Wisp · crown, sleepy", sample: wisp,
                 outfit: .init(items: [.head: "mosslight-flower-crown", .aura: "firefly-aura"]), clip: "sleepy"),
            Cell(label: "Sprite · wings uncovered", sample: sprite,
                 outfit: .init(items: [.head: "mosslight-flower-crown", .body: "cream-capelet",
                                       .hand: "warm-hand-lantern", .aura: "firefly-aura"]), clip: "laugh"),
            Cell(label: "Sprite · scarf and satchel", sample: sprite,
                 outfit: .init(items: [.neck: "teal-explorer-scarf", .satchel: "compass-satchel",
                                       .face: "round-brass-glasses"]), clip: "tease"),
            Cell(label: "Cub · real boots, cape", sample: cub,
                 outfit: .init(items: [.feet: "cub-explorer-boots", .back: "starlight-cape",
                                       .neck: "teal-explorer-scarf", .hand: "warm-hand-lantern"]), clip: "smile"),
            Cell(label: "Cub · capelet, satchel, crown", sample: cub,
                 outfit: .init(items: [.head: "mosslight-flower-crown", .body: "cream-capelet",
                                       .satchel: "compass-satchel", .feet: "cub-explorer-boots"]), clip: "laugh"),
            Cell(label: "Bare floating · exact original", sample: green, outfit: .bare, clip: "smile"),
            Cell(label: "Bare wisp", sample: wisp, outfit: .bare, clip: "smile"),
            Cell(label: "Bare sprite", sample: sprite, outfit: .bare, clip: "smile"),
            Cell(label: "Bare cub", sample: cub, outfit: .bare, clip: "smile"),
        ]
        return VStack(alignment: .leading, spacing: 14) {
            Text("Actual app code · sample DNA · Mac-rendered, not a phone screenshot")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color(red: 0.22, green: 0.20, blue: 0.18))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(226), spacing: 14), count: 4),
                      spacing: 14) {
                ForEach(Array(cells.enumerated()), id: \.offset) { $0.element }
            }
            HStack(spacing: 18) {
                Text("Small:").font(.system(size: 13, weight: .semibold))
                MolibooGenesisDNAFigure(dna: green, size: 44, outfit: greenOutfit, expressionClip: "smile")
                MolibooGenesisDNAFigure(dna: cub, size: 44,
                                        outfit: .init(items: [.feet: "cub-explorer-boots",
                                                              .neck: "teal-explorer-scarf"]), expressionClip: "smile")
                MolibooGenesisDNAFigure(dna: green, size: 27, outfit: greenOutfit, expressionClip: "smile")
            }
        }
        .padding(24)
        .background(Color(red: 0.96, green: 0.93, blue: 0.87))
    }
}

@main
struct ActualRender {
    @MainActor static func main() {
        let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
        for sample in [green] {
            precondition(AliveMolibooResidentFigure.resolve(dna: sample) != nil,
                         "rig did not resolve from the harness bundle")
        }
        render(Home(), to: "\(out)/01-dressed-green-studio.png")
        render(Meadow(), to: "\(out)/02-dressed-green-meadow.png")
        render(Wardrobe(), to: "\(out)/03-wardrobe-content.png")
        render(ContactSheet(), to: "\(out)/04-family-contact-sheet.png")
        if CommandLine.arguments.contains("generator") {
            GeneratorSheets.run(out) { render($0, to: $1) }
        }
    }

    @MainActor static func render(_ view: some View, to path: String) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.cgImage else { fatalError("nil render: \(path)") }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            fatalError("nil png: \(path)")
        }
        try! data.write(to: URL(fileURLWithPath: path))
        print("\(path) \(image.width)x\(image.height) \(data.count) bytes")
    }
}
