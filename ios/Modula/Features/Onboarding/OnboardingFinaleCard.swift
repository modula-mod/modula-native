import SwiftUI

/// Round 18: the onboarding finale stops being an empty page. Your picked Moliboo (2D) celebrates
/// with a confetti burst, greets you by name, and a short glass recap shows what you chose.
enum OnboardingFinaleCopy {
    static func greeting(name: String?) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Welcome to Modula!" : "Welcome, \(trimmed)!"
    }

    /// Recap rows, skipping anything you left blank.
    static func recap(answers: OnboardingAnswers, molibooName: String?) -> [(symbol: String, text: String)] {
        var rows: [(symbol: String, text: String)] = []
        if let molibooName, !molibooName.isEmpty { rows.append(("sparkles", "\(molibooName) is your Moliboo")) }
        if let age = answers.ageRange, !age.isEmpty { rows.append(("person.crop.circle", "Age \(age)")) }
        if let source = answers.source, !source.isEmpty { rows.append(("megaphone", "Found us on \(source)")) }
        return rows
    }
}

struct OnboardingFinaleCard: View {
    var name: String
    var answers: OnboardingAnswers
    @AppStorage(ModulaMascotSettings.kindKey) private var kindRaw = ModulaMascotKind.pip.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrate = 0
    @State private var shown = false

    var body: some View {
        let kind = ModulaMascotKind(rawValue: kindRaw)
        let rows = OnboardingFinaleCopy.recap(answers: answers, molibooName: kind?.name)
        VStack(spacing: ModulaSpacing.md) {
            if let kind {
                MolibooEmptyArt(kind: kind, mood: .celebrate, size: 44, animated: true)
                    .frame(height: 100)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                    .opacity(shown ? 1 : 0)
                    .modulaBurst(trigger: celebrate, style: .confetti)
                    .accessibilityHidden(true)
            }
            Text(verbatim: OnboardingFinaleCopy.greeting(name: name))
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        Label {
                            Text(verbatim: row.text).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: row.symbol)
                        }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modulaAppear(delay: reduceMotion ? 0 : 0.25 + Double(index) * 0.08)
                    }
                }
                .padding(ModulaSpacing.md)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, ModulaSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.finale.card")
        .task {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.6)) { shown = true }
            try? await Task.sleep(for: .milliseconds(250))
            celebrate += 1
        }
    }
}
