import SwiftUI

/// Round 16: Settings › Appearance › Haptics — feel each haptic Modula uses before you rely on it.
/// Tiles ripple when tapped (a still highlight with Reduce Motion). Plays through HapticEngine, so
/// the app's own haptics setting and the system switch still apply.
struct SettingsHapticsPreview: View {
    struct Sample: Identifiable, Equatable {
        let semantic: HapticSemantic
        let title: String
        let detail: String
        let symbol: String
        var id: String { semantic.rawValue }
    }

    static let samples: [Sample] = [
        Sample(semantic: .selection, title: "Tick", detail: "Pickers, tabs, chips", symbol: "hand.tap"),
        Sample(semantic: .lightImpact, title: "Tap", detail: "Pets, likes, small actions", symbol: "circle.circle"),
        Sample(semantic: .mediumImpact, title: "Thud", detail: "Drag and drop, menus", symbol: "square.stack.3d.down.forward"),
        Sample(semantic: .success, title: "Success", detail: "Sent, saved, posted", symbol: "checkmark.circle"),
        Sample(semantic: .warning, title: "Warning", detail: "Resets, careful actions", symbol: "exclamationmark.triangle"),
        Sample(semantic: .failure, title: "Error", detail: "Something didn’t work", symbol: "xmark.octagon")
    ]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppEnvironment.self) private var app
    @State private var played: String?
    @State private var ripple = 0

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Label("Haptics", systemImage: "waveform.path")
                .font(.headline)
            Text(app.appearance.haptics == .off ? "Haptics are off above, so tiles will not buzz. Turn them on to feel each one." : "Tap a tile to feel it at your \(app.appearance.haptics.rawValue) setting.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 140), spacing: ModulaSpacing.xs)],
                      spacing: ModulaSpacing.xs) {
                ForEach(Self.samples) { sample in tile(sample) }
            }
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("appearance.haptics")
    }

    private func tile(_ sample: Sample) -> some View {
        let active = played == sample.id
        return Button {
            HapticEngine.shared.play(sample.semantic)
            ripple += 1
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6)) { played = sample.id }
            let mark = ripple
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                guard mark == ripple else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { played = nil }
            }
        } label: {
            HStack(alignment: .top, spacing: ModulaSpacing.xs) {
                Image(systemName: sample.symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 24)
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : (active ? ripple : 0))
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(sample.title).font(.subheadline.weight(.semibold))
                    Text(sample.detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.primary)
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(active ? app.appearance.liveAccent.opacity(0.18) : Color.primary.opacity(0.05))
            }
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(app.appearance.liveAccent, lineWidth: 1.5)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel("\(sample.title) haptic")
        .accessibilityHint(sample.detail)
        .accessibilityIdentifier("appearance.haptics.\(sample.id)")
    }
}
