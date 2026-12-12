import Foundation
import SwiftUI

/// Find 241 — a user-set reminder after one continuous stretch in Modula.
///
/// Deliberately not screen-time tracking: elapsed time exists only in
/// memory in `BreakReminderStretch`, and the only persisted values are
/// the person's own on/off choice and interval in local defaults. There
/// is no daily total, history, aggregate, notification, server record,
/// or Family Centre input. The server is contacted only if the person
/// explicitly chooses Do Not Disturb in the reminder sheet.
enum BreakReminderSettings {
    static let enabledKey = "settings.breakReminder.enabled"
    static let intervalMinutesKey = "settings.breakReminder.intervalMinutes"
    static let defaultIntervalMinutes = 30
    static let intervalChoices = [15, 30, 45, 60, 90]

    /// A stored value outside the offered choices (an old build, a hand
    /// edit) falls back to the default rather than inventing an interval
    /// the picker cannot show.
    static func validatedIntervalMinutes(_ minutes: Int) -> Int {
        intervalChoices.contains(minutes) ? minutes : defaultIntervalMinutes
    }

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? false
    }
}

/// The pure continuous-use state machine.
///
/// Time counts only while the host reports the app eligible: active in
/// the foreground, signed in, and through the launch gate unlocked.
/// Ineligible time pauses the stretch without counting; an absence of
/// five minutes or more resets it, including a reminder that was due
/// but deferred. A due reminder stays due (once) while a call or a
/// navigation sheet blocks presentation, and is offered when the block
/// clears. Nothing here is persisted.
struct BreakReminderStretch: Equatable, Sendable {
    static let absenceReset: TimeInterval = 5 * 60

    private(set) var accrued: TimeInterval = 0
    private(set) var countingSince: Date?
    private(set) var absentSince: Date?
    private(set) var isDue = false

    mutating func reset() {
        accrued = 0
        countingSince = nil
        absentSince = nil
        isDue = false
    }

    /// Advances the stretch to `now` and reports whether the one calm
    /// sheet may be presented at this instant.
    @discardableResult
    mutating func evaluate(
        now: Date,
        enabled: Bool,
        interval: TimeInterval,
        eligible: Bool,
        blocked: Bool
    ) -> Bool {
        guard enabled, interval > 0 else {
            reset()
            return false
        }

        if eligible {
            if let absentSince {
                if now.timeIntervalSince(absentSince) >= Self.absenceReset {
                    reset()
                } else {
                    self.absentSince = nil
                }
            }
            // Lengthening the interval while a reminder was deferred
            // means the stretch is no longer at the chosen length.
            if isDue, accrued < interval { isDue = false }
            if !isDue {
                if let countingSince {
                    accrued += max(0, now.timeIntervalSince(countingSince))
                }
                countingSince = now
                if accrued >= interval {
                    accrued = interval
                    countingSince = nil
                    isDue = true
                }
            }
        } else {
            if let countingSince {
                accrued += max(0, now.timeIntervalSince(countingSince))
                self.countingSince = nil
                if accrued >= interval {
                    accrued = interval
                    isDue = true
                }
            }
            if let absentSince {
                if now.timeIntervalSince(absentSince) >= Self.absenceReset {
                    reset()
                    self.absentSince = now
                }
            } else {
                absentSince = now
            }
        }

        return isDue && eligible && !blocked
    }
}

/// Root host: feeds scene, gate, account, call and presentation state
/// into the pure stretch, and owns the one dismissible sheet.
///
/// `RootView` stays mounted under the lock screen, so eligibility
/// explicitly requires the gate to be ready and App Lock not to require
/// unlock — presentation state alone does not cover locked time. A
/// periodic in-memory check is used instead of a notification; while
/// the app is suspended nothing fires, and the return transition
/// applies the short-absence / five-minute rule.
struct BreakReminderHost: View {
    let scenePhase: ScenePhase

    @Environment(AppEnvironment.self) private var app
    @AppStorage(BreakReminderSettings.enabledKey) private var enabled = false
    @AppStorage(BreakReminderSettings.intervalMinutesKey)
    private var storedIntervalMinutes = BreakReminderSettings.defaultIntervalMinutes

    @State private var stretch = BreakReminderStretch()
    @State private var showing = false
    /// Hiding the sheet because a call, another sheet, lock or
    /// backgrounding arrived is suppression, not the person's dismissal:
    /// the stretch must survive it (subject to the absence rule).
    @State private var dismissalIsSuppression = false
    @State private var focusSession = FocusSession()

    private var intervalMinutes: Int {
        BreakReminderSettings.validatedIntervalMinutes(storedIntervalMinutes)
    }

    private var eligible: Bool {
        scenePhase == .active
            && app.auth.isSignedIn
            && app.gate.state == .ready
            && !app.appLock.requiresUnlock
    }

    private var blocked: Bool {
        app.calls.session != nil || app.navigation.presented != nil
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .sheet(isPresented: $showing, onDismiss: sheetDismissed) {
                // Shared sheet: short confirmation, but the error line and
                // accessibility text sizes can outgrow a .card cap, so it
                // is measured content rather than a fixed detent.
                ModulaSheet(sizing: .content()) {
                    reminderSheet
                }
                .modulaSheetStyle()
            }
            .task(id: app.auth.account?.accountId) {
                // Device settings survive an account change; the stretch
                // and any server-confirmed Focus state never do.
                stretch.reset()
                if showing {
                    dismissalIsSuppression = true
                    showing = false
                }
                focusSession.reset()
                if app.auth.isSignedIn {
                    let client = app.client
                    focusSession.transport = { @MainActor (method, path, body) in
                        try await client.authenticatedJSON(method, path: path, body: body)
                    }
                }
                evaluate()
            }
            .task {
                while !Task.isCancelled {
                    evaluate()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
            .onChange(of: scenePhase) { _, _ in evaluate() }
            .onChange(of: app.gate.state) { _, _ in evaluate() }
            .onChange(of: app.appLock.requiresUnlock) { _, _ in evaluate() }
            .onChange(of: app.calls.session) { _, _ in evaluate() }
            .onChange(of: app.navigation.presented) { _, _ in evaluate() }
            .onChange(of: enabled) { _, _ in evaluate() }
            .onChange(of: storedIntervalMinutes) { _, _ in evaluate() }
    }

    private func evaluate() {
        let mayPresent = stretch.evaluate(
            now: Date(),
            enabled: enabled,
            interval: TimeInterval(intervalMinutes * 60),
            eligible: eligible,
            blocked: blocked
        )
        if mayPresent, !showing {
            focusSession.applyError = nil
            showing = true
        } else if showing, !mayPresent {
            dismissalIsSuppression = true
            showing = false
        }
    }

    private func sheetDismissed() {
        if dismissalIsSuppression {
            dismissalIsSuppression = false
            return
        }
        // Continue, a confirmed Do Not Disturb, and a plain swipe away
        // all end this stretch. No nagging loop.
        stretch.reset()
        focusSession.applyError = nil
        evaluate()
    }

    private var reminderSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.title2)
                .accessibilityHidden(true)
            Text("Time for a break?")
                .font(.title3.weight(.semibold))
            Text("You asked Modula to check in after \(intervalMinutes) minutes of continuous use. This was counted on this device only and is not kept as history.")
                .foregroundStyle(.secondary)
            if let error = focusSession.applyError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("breakReminder.dndError")
            }
            Button {
                showing = false
            } label: {
                Text("Continue")
            }
            .buttonStyle(.modulaPrimaryWide)
            .accessibilityIdentifier("breakReminder.continue")
            Button {
                focusSession.applyError = nil
                Task {
                    let until = ModulaFocus.manualUntil(for: .oneHour)
                    if await focusSession.applyDoNotDisturb(until: until) {
                        showing = false
                    }
                    // On failure the sheet stays open and FocusSession's
                    // error is shown above; nothing is pretended.
                }
            } label: {
                Text(focusSession.applying
                     ? "Turning on Do Not Disturb…"
                     : "Turn on Do Not Disturb for 1 hour")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(focusSession.applying)
            .accessibilityIdentifier("breakReminder.doNotDisturb")
        }
        .padding(24)
        .accessibilityIdentifier("breakReminder.sheet")
    }
}
