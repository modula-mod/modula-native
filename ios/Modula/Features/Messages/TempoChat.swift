import Foundation
import SwiftUI

// MARK: - Tempo Chat (spec v1, 2026-12-19)
//
// A one-to-one chat with a lifetime. When the time runs out the whole
// conversation is deleted for BOTH parties, server copy included.
// The four product decisions live in the spec; this file is the native
// foundation for them:
//
//   1. Lifetime 1h / 3h / 24h, picked at creation; a countdown ring in
//      the chat list and the chat header — both sides see the clock.
//   2. A five-minute warning (island toast + in-chat banner), then the
//      chat is gone. No grace copy anywhere.
//   3. Keep takes two: either person can ask; the chat becomes a
//      normal chat only when the other confirms.
//   4. Media is viewable inside a tempo chat, never saveable to the
//      library while the chat is temporary.
//
// Everything here is driven by the server's record (kind=tempo +
// expires_at). A tempo record without an expires_at draws NO timer:
// an honest absence beats a fake live countdown.

// MARK: Model

/// The three lifetimes a Tempo Chat can be created with.
enum TempoDuration: Int, CaseIterable, Identifiable, Sendable {
    case oneHour = 3_600
    case threeHours = 10_800
    case twentyFourHours = 86_400

    var id: Int { rawValue }
    var seconds: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .oneHour: "1h"
        case .threeHours: "3h"
        case .twentyFourHours: "24h"
        }
    }

    var label: String {
        switch self {
        case .oneHour: "1 hour"
        case .threeHours: "3 hours"
        case .twentyFourHours: "24 hours"
        }
    }

    init?(seconds: Int) { self.init(rawValue: seconds) }
}

/// Pure countdown maths over a real expires_at. `lifetime` is the
/// duration the chat was created with, when the server says; without
/// it the remaining time is still exact, only the ring's fraction is
/// unknown — the ring then draws full rather than inventing one.
struct TempoClock: Hashable, Sendable {
    let expiresAt: Date
    let lifetime: TimeInterval?

    /// The warning window: inside the last five minutes the chat is
    /// about to die and says so, loudly (spec decision 2).
    static let warningWindow: TimeInterval = 300

    func remaining(at now: Date) -> TimeInterval {
        expiresAt.timeIntervalSince(now)
    }

    func fractionRemaining(at now: Date) -> Double? {
        guard let lifetime, lifetime > 0 else { return nil }
        return min(1, max(0, remaining(at: now) / lifetime))
    }

    func isWarning(at now: Date) -> Bool {
        let r = remaining(at: now)
        return r > 0 && r <= Self.warningWindow
    }

    func isEnded(at now: Date) -> Bool { remaining(at: now) <= 0 }

    func remainingText(at now: Date) -> String {
        Self.format(remaining: remaining(at: now))
    }

    /// Seconds-precise text for the warning banner, where "4m 32s"
    /// matters more than "5m".
    func preciseRemainingText(at now: Date) -> String {
        let r = remaining(at: now)
        if r <= 0 { return "Ended" }
        let total = Int(r.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m \(String(format: "%02d", seconds))s"
    }

    static func format(remaining: TimeInterval) -> String {
        if remaining <= 0 { return "Ended" }
        let total = Int(remaining.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(seconds)s"
    }
}

/// Where a conversation stands as a Tempo Chat. One value the list,
/// the header and the thread all render from, so the three surfaces
/// can never disagree about whether the chat is alive, dying, being
/// kept, or gone.
enum TempoPhase: Equatable, Sendable {
    case notTempo
    case active
    case warning
    case keepRequestedByMe
    case keepRequestedByPeer
    case ended

    static func resolve(kind: ConversationKind, expiresAt: Date?,
                        keepRequestedBy: String?, viewerID: String?,
                        now: Date) -> TempoPhase {
        // A converted chat comes back from the server as a normal
        // kind with no expiry — notTempo is its converted state.
        guard kind == .tempo, let expiresAt else { return .notTempo }
        if now >= expiresAt { return .ended }
        if let keepRequestedBy, !keepRequestedBy.isEmpty {
            return keepRequestedBy == viewerID ? .keepRequestedByMe : .keepRequestedByPeer
        }
        let clock = TempoClock(expiresAt: expiresAt, lifetime: nil)
        return clock.isWarning(at: now) ? .warning : .active
    }
}

extension Conversation {
    var isTempo: Bool { kind == .tempo }

    /// The countdown for this chat, when the server's record carries
    /// a real expiry. Nil — no ring, no timer — on anything else.
    var tempoClock: TempoClock? {
        guard kind == .tempo, let tempoExpiresAt else { return nil }
        return TempoClock(expiresAt: tempoExpiresAt,
                          lifetime: tempoLifetimeSeconds.map { TimeInterval($0) })
    }

    func tempoPhase(viewerID: String?, now: Date) -> TempoPhase {
        TempoPhase.resolve(kind: kind, expiresAt: tempoExpiresAt,
                           keepRequestedBy: tempoKeepRequestedBy,
                           viewerID: viewerID, now: now)
    }
}

// MARK: Media restriction

/// True inside a tempo chat's subtree: media may be viewed, never
/// saved to the library (spec decision 4). The image viewer reads
/// this and simply has no save action. Screenshots can't be
/// prevented and nothing here pretends otherwise.
private struct ModulaTempoMediaRestrictedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var modulaTempoMediaRestricted: Bool {
        get { self[ModulaTempoMediaRestrictedKey.self] }
        set { self[ModulaTempoMediaRestrictedKey.self] = newValue }
    }
}

// MARK: Countdown ring

/// The ring that wraps a tempo chat's avatar, in the list and in the
/// header. It drains with the clock and turns orange inside the
/// warning window. Driven by the record's real expires_at through a
/// TimelineView, so it stays true while the surface sits open.
struct TempoCountdownRing: View {
    let clock: TempoClock
    var lineWidth: CGFloat = 2.5

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let warning = clock.isWarning(at: context.date)
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.15), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.03, clock.fractionRemaining(at: context.date) ?? 1)))
                    .stroke(warning ? Color.orange : Color.accentColor,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Creation stage (gesture surface)

/// The Tempo Chat creation stage at the top of the new-chat flow —
/// Andrei's gesture design (spec v1):
///
///   - Swiping down plays the draw tease: the ring sketches itself
///     under your finger.
///   - Swiping up plays the opening: the ring draws, blooms into the
///     compose glyph in its filled circle, "Tempo Chat" fades in —
///     and the stage is armed. Tap someone below to start.
///   - Swiping further up raises the rail: the duration (1h / 3h /
///     24h) and the keep / media settings.
///
/// Reduced motion gets the same states with calm crossfades — no
/// drawing, no bloom. A plain tap also opens, so the gesture is never
/// the only way in. The choreography is a first draft; it gets tuned
/// in the redesign rounds like every other surface.
struct TempoCreationStage: View {
    /// The armed lifetime, owned by the picker: non-nil means tapping
    /// a person starts a tempo chat at this duration.
    @Binding var armedDuration: TempoDuration?

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private enum Phase { case idle, opening, armed }
    @State private var phase: Phase = .idle
    @State private var ringTrim: CGFloat = 0
    @State private var bloom: CGFloat = 0
    @State private var labelIn: CGFloat = 1
    @State private var railRaised = false
    @State private var selectedDuration: TempoDuration = .oneHour

    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var accent: Color { app.appearance.liveAccent }

    var body: some View {
        VStack(spacing: 14) {
            mark
            label
            if phase == .armed {
                armedStrip
                    .transition(.opacity)
            }
            if railRaised {
                rail
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.new.tempoStage")
    }

    // The ring that draws itself, then blooms into the compose glyph.
    private var mark: some View {
        ZStack {
            Circle()
                .stroke(accent.opacity(0.22), lineWidth: 3)
                .frame(width: 72, height: 72)
            Circle()
                .trim(from: 0, to: ringTrim)
                .stroke(accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .frame(width: 72, height: 72)
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(accent)
                .frame(width: 72, height: 72)
                .scaleEffect(max(0.001, bloom))
            Image(systemName: "square.and.pencil")
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .opacity(Double(bloom))
                .scaleEffect(0.55 + 0.45 * bloom)
        }
        .frame(width: 76, height: 76)
        .contentShape(Circle())
        .onTapGesture { if phase == .idle { open(raiseRail: false) } }
        .accessibilityHidden(true)
    }

    private var label: some View {
        VStack(spacing: 3) {
            Text("Tempo Chat")
                .font(.system(.title3, design: .rounded).weight(.bold))
            Text(phase == .armed
                 ? "Tap someone below to start. When the time runs out, the chat is deleted for both of you."
                 : "A chat with a lifetime. Swipe up to open one — swipe down to watch it draw.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .opacity(Double(labelIn))
        .accessibilityElement(children: .combine)
    }

    private var armedStrip: some View {
        HStack(spacing: 10) {
            Label("Tempo · \(selectedDuration.shortLabel)", systemImage: "timer")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            Spacer()
            Button("Cancel") { disarm() }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: The rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How long should it live?")
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                ForEach(TempoDuration.allCases) { duration in
                    Button {
                        selectedDuration = duration
                        if phase == .armed { armedDuration = duration }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Text(duration.shortLabel)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(duration == selectedDuration
                                                       ? accent
                                                       : Color.secondary.opacity(0.15)))
                            .foregroundStyle(duration == selectedDuration
                                             ? Color.modulaOnPrimary
                                             : Color.primary)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                    .accessibilityLabel("Lifetime \(duration.label)")
                    .accessibilityAddTraits(duration == selectedDuration ? [.isSelected] : [])
                }
            }
            railRow(symbol: "timer",
                    title: "Deletes itself",
                    detail: "When the time runs out, the whole chat is deleted for both of you. No copy is kept.")
            railRow(symbol: "bookmark",
                    title: "Keeping takes two",
                    detail: "Either of you can ask to keep the chat. It only becomes a normal chat if you both agree.")
            railRow(symbol: "photo",
                    title: "View-only media",
                    detail: "Photos and videos can be viewed in the chat, but not saved to your library.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }

    private func railRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 30, height: 30)
                .background(accent.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Gesture + choreography

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                // The tease: in the resting state the ring sketches
                // itself under the finger, either direction.
                guard phase == .idle else { return }
                ringTrim = min(0.92, abs(value.translation.height) / 110)
            }
            .onEnded { value in
                let dy = value.translation.height
                switch phase {
                case .idle:
                    if dy < -140 {
                        open(raiseRail: true)
                    } else if dy < -55 {
                        open(raiseRail: false)
                    } else {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8)) {
                            ringTrim = 0
                        }
                    }
                case .armed:
                    if dy < -55 {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) {
                            railRaised = true
                        }
                    } else if dy > 55 {
                        if railRaised {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) {
                                railRaised = false
                            }
                        } else {
                            disarm()
                        }
                    }
                case .opening:
                    break
                }
            }
    }

    /// The opening: ring draws → blooms into the glyph → the words
    /// arrive. Reduced motion: one calm crossfade to the same state.
    private func open(raiseRail: Bool) {
        guard phase == .idle else { return }
        phase = .opening
        HapticEngine.shared.play(.lightImpact)
        if reduceMotion {
            ringTrim = 1
            bloom = 1
            labelIn = 1
            phase = .armed
            armedDuration = selectedDuration
            railRaised = raiseRail
            return
        }
        withAnimation(.easeOut(duration: 0.18)) { labelIn = 0 }
        withAnimation(.easeInOut(duration: 0.55)) { ringTrim = 1 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(480))
            withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { bloom = 1 }
            try? await Task.sleep(for: .milliseconds(280))
            withAnimation(.easeOut(duration: 0.3)) { labelIn = 1 }
            phase = .armed
            armedDuration = selectedDuration
            if raiseRail {
                try? await Task.sleep(for: .milliseconds(220))
                withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { railRaised = true }
            }
        }
    }

    private func disarm() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85)) {
            phase = .idle
            railRaised = false
            bloom = 0
            ringTrim = 0
            labelIn = 1
        }
        armedDuration = nil
    }
}

// MARK: Thread chrome (bar, warning, keep, ended)

/// The strip under a tempo chat's header: the remaining time and the
/// Keep button while the chat is alive; the keep prompt when the
/// other person has asked; the warning when the end is close. It
/// re-reads the phase on its own clock so what it says is never
/// stale, and it renders nothing at all once the chat has ended —
/// the ended state replaces the whole thread instead.
struct TempoThreadBar: View {
    let conversation: Conversation
    let peerName: String
    let viewerID: String?
    var onKeep: () -> Void
    var onConfirmKeep: () -> Void
    var onDeclineKeep: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            content(now: context.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        switch conversation.tempoPhase(viewerID: viewerID, now: now) {
        case .keepRequestedByPeer:
            keepPrompt
        case .keepRequestedByMe:
            waitingRow(now: now)
        case .warning:
            warningRow(now: now)
        case .active:
            activeRow(now: now)
        case .ended, .notTempo:
            EmptyView()
        }
    }

    private func activeRow(now: Date) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "timer")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Tempo · \(conversation.tempoClock?.remainingText(at: now) ?? "") left")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            keepButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.conversation.tempoBar")
    }

    private func warningRow(now: Date) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "timer")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("Ends in \(conversation.tempoClock?.preciseRemainingText(at: now) ?? "") — everything here is deleted for both of you.")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            keepButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.conversation.tempoWarning")
    }

    private func waitingRow(now: Date) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "bookmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("You asked to keep this chat — waiting for \(peerName) to agree. \(conversation.tempoClock?.remainingText(at: now) ?? "") left.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.conversation.tempoKeepWaiting")
    }

    private var keepPrompt: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "bookmark.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("\(peerName) wants to keep this chat. If you agree, it becomes a normal chat and the timer stops.")
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("Keep it", action: onConfirmKeep)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
                    .accessibilityIdentifier("messages.conversation.tempoKeepConfirm")
                Button("No thanks", action: onDeclineKeep)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
                    .accessibilityIdentifier("messages.conversation.tempoKeepDecline")
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.conversation.tempoKeepPrompt")
    }

    private var keepButton: some View {
        Button("Keep this chat", action: onKeep)
            .font(.subheadline.weight(.semibold))
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: .selection))
            .accessibilityIdentifier("messages.conversation.tempoKeep")
    }
}

/// What a tempo chat shows when its time has run out: the end,
/// stated plainly. No message, no media, no composer — nothing of
/// the conversation survives on screen.
struct TempoEndedView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "timer.slash")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("This Tempo Chat has ended")
                .font(.system(.headline, design: .rounded))
            Text("Everything in it has been deleted — for both of you. There's no copy to recover.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("messages.conversation.tempoEnded")
    }
}


// MARK: - In-Chat Bottom Pull-Up Liquid Glass Tempo Gesture & Duration Slider

/// Two-stage elastic pull-up state from the bottom of a 1:1 chat thread:
///   - 0..<10pt: idle
///   - 10..<64pt: drawing(progress 0...1) — clockwise circular ring fills inside Liquid Glass pill
///   - 64..<118pt: tempoReady — snaps into solid accent circle with luminous glow (release starts 1h Tempo)
///   - >=118pt: sliderReady — deeper pull arms the bottom Liquid Glass duration slider picker
enum TempoPullStage: Equatable, Sendable {
    case idle
    case drawing(progress: CGFloat)
    case tempoReady
    case sliderReady

    static let startThreshold: CGFloat = 8
    static let stageOneThreshold: CGFloat = 44
    static let stageTwoThreshold: CGFloat = 88

    static func resolve(pull: CGFloat) -> TempoPullStage {
        guard pull >= startThreshold else { return .idle }
        if pull >= stageTwoThreshold { return .sliderReady }
        if pull >= stageOneThreshold { return .tempoReady }
        let span = max(1, stageOneThreshold - startThreshold)
        let p = min(1, max(0, (pull - startThreshold) / span))
        let quantized = (p * 50).rounded() / 50
        return .drawing(progress: quantized)
    }

    var isSnapped: Bool {
        self == .tempoReady || self == .sliderReady
    }
}

/// Stepped stops for the Tempo duration slider picker.
/// Server-backed lifetimes map directly to TempoDuration; onLeave honestly notes
/// that server-side delete-when-both-leave is pending and falls back to 1h Tempo.
enum TempoSliderStop: Int, CaseIterable, Identifiable, Sendable {
    case onLeave = 0
    case oneHour = 1
    case threeHours = 2
    case twentyFourHours = 3

    var id: Int { rawValue }

    var tickLabel: String {
        switch self {
        case .onLeave: "On leave"
        case .oneHour: "1h"
        case .threeHours: "3h"
        case .twentyFourHours: "24h"
        }
    }

    var headline: String {
        switch self {
        case .onLeave: "When both leave"
        case .oneHour: "1 hour"
        case .threeHours: "3 hours"
        case .twentyFourHours: "24 hours"
        }
    }

    var detail: String {
        switch self {
        case .onLeave:
            "Deletes forever once both of you leave. Server on-leave delete is coming soon — starts a 1h Tempo chat for now."
        case .oneHour:
            "When 1 hour runs out, the whole chat is deleted for both of you."
        case .threeHours:
            "When 3 hours run out, the whole chat is deleted for both of you."
        case .twentyFourHours:
            "When 24 hours run out, the whole chat is deleted for both of you."
        }
    }

    var serverDuration: TempoDuration {
        switch self {
        case .onLeave, .oneHour: .oneHour
        case .threeHours: .threeHours
        case .twentyFourHours: .twentyFourHours
        }
    }
}

/// Sleek Liquid Glass capsule indicator floating just above the composer while
/// pulling up past the bottom of a chat.
struct TempoPullIndicator: View {
    let stage: TempoPullStage
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var accent: Color { app.appearance.liveAccent }

    private var progress: CGFloat {
        switch stage {
        case .idle: 0
        case .drawing(let p): p
        case .tempoReady, .sliderReady: 1
        }
    }

    var body: some View {
        let snapped = stage.isSnapped
        let isSlider = stage == .sliderReady
        HStack(spacing: 12) {
            ZStack {
                if isSlider {
                    Circle()
                        .stroke(accent.opacity(0.38), lineWidth: 2)
                        .frame(width: 46, height: 46)
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                }
                Circle()
                    .stroke(accent.opacity(0.20), lineWidth: 2.8)
                    .frame(width: 38, height: 38)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(accent, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                    .frame(width: 38, height: 38)
                    .rotationEffect(.degrees(-90))
                Circle()
                    .fill(accent)
                    .frame(width: 38, height: 38)
                    .scaleEffect(snapped ? 1.0 : 0.001)
                    .opacity(snapped ? 1.0 : 0.0)
                    .shadow(color: snapped ? accent.opacity(0.50) : .clear, radius: snapped ? 10 : 0)
                Image(systemName: isSlider ? "slider.horizontal.3" : (snapped ? "timer" : "chevron.up"))
                    .font(.system(size: isSlider ? 16 : 17, weight: .semibold))
                    .foregroundStyle(snapped ? Color.modulaOnPrimary : accent.opacity(0.55 + 0.45 * progress))
                    .scaleEffect(snapped ? 1.0 : 0.84 + 0.16 * progress)
            }
            .frame(width: 46, height: 46)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.68), value: snapped)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.74), value: isSlider)

            VStack(alignment: .leading, spacing: 2) {
                Text(primaryTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(snapped ? .primary : .secondary)
                if let subtitle = secondarySubtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .padding(.trailing, 6)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.vertical, 7)
        .modulaGlass(in: Capsule(), interactive: false, specular: true)
        .shadow(color: snapped ? accent.opacity(0.24) : .black.opacity(0.16), radius: snapped ? 16 : 12, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("messages.conversation.tempoPullIndicator")
    }

    private var primaryTitle: String {
        switch stage {
        case .idle, .drawing: "Pull up for Tempo"
        case .tempoReady: "Release for 1h Tempo"
        case .sliderReady: "Release to pick time"
        }
    }

    private var secondarySubtitle: String? {
        switch stage {
        case .idle, .drawing: nil
        case .tempoReady: "Pull higher for timer"
        case .sliderReady: "On leave · 1h · 3h · 24h"
        }
    }
}

/// Bottom-anchored Liquid Glass duration slider picker presented after a deep Stage 2
/// bottom pull-up (or from the chat options menu) so the user can scrub the Tempo lifetime.
struct TempoDurationSliderOverlay: View {
    let peerName: String
    let isStarting: Bool
    let onStart: (TempoSliderStop) -> Void
    let onCancel: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var sliderValue: Double = Double(TempoSliderStop.oneHour.rawValue)

    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var accent: Color { app.appearance.liveAccent }
    private var selectedStop: TempoSliderStop {
        TempoSliderStop(rawValue: Int(sliderValue.rounded())) ?? .oneHour
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { if !isStarting { onCancel() } }

            ModulaGlassGroup(spacing: 10) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.18))
                                .frame(width: 38, height: 38)
                            Image(systemName: "timer")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Tempo chat")
                                .font(.headline)
                            Text("Private with \(peerName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button {
                            if !isStarting { onCancel() }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 30, height: 30)
                                .modulaGlass(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cancel Tempo chat")
                        .accessibilityIdentifier("messages.tempoSlider.cancel")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(selectedStop.headline)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .foregroundStyle(accent)
                            .contentTransition(.numericText())
                        Text(selectedStop.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        Slider(
                            value: $sliderValue,
                            in: 0...Double(TempoSliderStop.allCases.count - 1),
                            step: 1
                        )
                        .tint(accent)
                        .accessibilityLabel("Tempo chat duration")
                        .accessibilityValue(selectedStop.headline)
                        .accessibilityIdentifier("messages.tempoSlider.control")
                        .onChange(of: selectedStop) { _, _ in
                            HapticEngine.shared.play(.selection)
                        }

                        HStack(spacing: 6) {
                            ForEach(TempoSliderStop.allCases) { stop in
                                let active = stop == selectedStop
                                Button {
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                        sliderValue = Double(stop.rawValue)
                                    }
                                } label: {
                                    Text(stop.tickLabel)
                                        .font(.caption2.weight(active ? .bold : .medium))
                                        .foregroundStyle(active ? accent : .secondary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule().fill(active ? accent.opacity(0.14) : Color.primary.opacity(0.05))
                                        )
                                }
                                .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                                .accessibilityIdentifier("messages.tempoSlider.stop.\(stop.rawValue)")
                            }
                        }
                    }

                    Button {
                        onStart(selectedStop)
                    } label: {
                        HStack(spacing: 8) {
                            if isStarting {
                                ProgressView()
                                    .tint(Color.modulaOnPrimary)
                                    .scaleEffect(0.85)
                            } else {
                                Image(systemName: "timer")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(isStarting ? "Starting Tempo…" : "Start Tempo · \(selectedStop.tickLabel)")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(Color.modulaOnPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(accent))
                        .shadow(color: accent.opacity(0.32), radius: 10, y: 4)
                    }
                    .disabled(isStarting)
                    .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .selection))
                    .accessibilityIdentifier("messages.tempoSlider.start")
                }
                .padding(20)
                .modulaChromePanel(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.26), radius: 26, y: 8)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("messages.tempoSlider.card")
            }
        }
    }
}
