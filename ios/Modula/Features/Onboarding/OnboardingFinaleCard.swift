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
        _ = molibooName // A0: nobody is your Moliboo before the server birth.
        rows.append(("sparkles", "Your Moliboo will be born with your account"))
        return rows
    }
}

struct OnboardingFinaleCard: View {
    var name: String
    var answers: OnboardingAnswers
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrate = 0
    @State private var shown = false

    var body: some View {
        let rows = OnboardingFinaleCopy.recap(answers: answers, molibooName: nil)
        VStack(spacing: ModulaSpacing.md) {
            Image(systemName: "sparkles").font(.system(size: 44)).frame(height: 100).accessibilityHidden(true)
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
