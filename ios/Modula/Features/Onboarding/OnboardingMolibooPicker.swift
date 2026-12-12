import SwiftUI

/// A0: onboarding offers NO starter identity. A Moliboo is born on the
/// server at registration, unnamed, with DNA and a certificate; the
/// birth reveal (MolibooGenesisRevealView) is where you meet them.
/// Nothing here writes `composer.mascot.kind` or shows a catalogue
/// character as if it were yours.
struct OnboardingMolibooBirthPromise: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 54))
                .foregroundStyle(app.appearance.liveAccent)
                .accessibilityHidden(true)
            Text("One Moliboo, born to you")
                .font(.title3.weight(.bold))
            Text("When your account is created, your Moliboo is born with their own DNA and birth certificate. You cannot choose your Moliboo — and nobody names them but you. First naming is free, and you can skip it for later.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.moliboo.birth")
    }
}
