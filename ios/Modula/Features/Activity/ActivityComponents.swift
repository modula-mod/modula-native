import SwiftUI

struct ActivityRelativeTime {
    /// Cached: building a RelativeDateTimeFormatter per row is expensive in
    /// long feeds. Formatting is read-only after configuration.
    private nonisolated(unsafe) static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    static func string(from date: Date, now: Date = Date()) -> String {
        // Settings → Time & Units: absolute timestamps (12/24-hour) when relative is off.
        guard ModulaPreferences.relativeTimestamps else { return ModulaTimeFormat.absolute(date, now: now) }
        // Avoid "in 0 sec" / tiny future values from clock skew.
        if abs(now.timeIntervalSince(date)) < 45 { return String(localized: "now") }
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

struct ActivityUnreadIndicator: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    var body: some View {
        let accent = app.appearance.liveAccent
        Circle()
            .fill(accent)
            .frame(width: 7, height: 7)
            .shadow(color: accent.opacity(0.7), radius: 4)
            .background {
                if !ModulaEffectGate.reduceMotion(systemReduceMotion) {
                    Circle()
                        .fill(accent.opacity(0.35))
                        .phaseAnimator([false, true]) { view, phase in
                            view.scaleEffect(phase ? 2.4 : 1).opacity(phase ? 0 : 0.8)
                        } animation: { phase in
                            phase ? .easeOut(duration: 1.4) : .linear(duration: 0.01).delay(0.6)
                        }
                }
            }
            .accessibilityHidden(true)
    }
}

/// Small glass-rimmed glyph on the actor avatar saying what happened.
struct ActivityKindBadge: View {
    let kind: ActivityEventKind
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let style = Self.style(for: kind, accent: app.appearance.liveAccent)
        Image(systemName: style.symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 19, height: 19)
            .background(
                Circle().fill(LinearGradient(colors: [style.tint, style.tint.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(Circle().stroke(ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas, lineWidth: 2))
            .shadow(color: style.tint.opacity(0.45), radius: 3, y: 1)
            .accessibilityHidden(true)
    }

    static func style(for kind: ActivityEventKind, accent: Color) -> (symbol: String, tint: Color) {
        switch kind {
        case .reaction: ("face.smiling.inverse", .orange)
        case .like: ("heart.fill", .pink)
        case .comment: ("bubble.left.fill", .blue)
        case .mention: ("at", .purple)
        case .repost: ("arrow.2.squarepath", .green)
        case .share: ("paperplane.fill", .teal)
        case .follow: ("person.fill.badge.plus", accent)
        case .followAccepted: ("person.fill.checkmark", accent)
        case .followRequest: ("person.crop.circle.badge.questionmark", .indigo)
        case .teamInvite: ("person.3.fill", .indigo)
        case .moduleEvent: ("shippingbox.fill", .mint)
        case .moduleUpdate: ("arrow.down.circle.fill", .mint)
        case .moliboo: ("pawprint.fill", .orange)
        case .system, .unknown: ("bell.fill", .gray)
        }
    }
}

struct ActivityActorStack: View {
    let actors: [ActivityActor]
    var size: CGFloat = 40
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: -10) {
            ForEach(Array(actors.prefix(3).enumerated()), id: \.element.id) { index, actor in
                ModulaAvatar(initials: actor.initials, size: size)
                    .overlay(Circle().stroke(ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas, lineWidth: 1.5))
                    .zIndex(Double(3 - index))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        let names = actors.prefix(3).map(\.accessibilityName)
        if actors.count > 3 {
            return names.joined(separator: ", ") + ", and \(actors.count - 3) others"
        }
        return names.joined(separator: ", ")
    }
}

struct ActivitySubjectPreview: View {
    let preview: ActivityPreview
    var body: some View {
        Group {
            if let url = preview.thumbnailURL {
                ModulaDownsampledImage(url: url, pointSize: 52)
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            } else if let text = preview.text, !text.isEmpty {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(width: 72, alignment: .trailing)
            }
        }
        .accessibilityHidden(true)
    }
}

struct ActivityRequestActions: View {
    let busy: Bool
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        HStack(spacing: GeneratedDesignContract.Spacing.xs) {
            Button(action: onAccept) {
                Text("Accept")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, GeneratedDesignContract.Spacing.md)
                    .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                    .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            .modulaPrimaryCTA()
            .disabled(busy)
            .accessibilityIdentifier("activity.request.accept")
            // Secondary action stays quiet (glass, no fill) so Accept is the one obvious choice.
            Button(role: .destructive, action: onDecline) {
                Text("Decline")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, GeneratedDesignContract.Spacing.md)
                    .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                    .contentShape(Capsule())
                    .modulaGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            .disabled(busy)
                .accessibilityIdentifier("activity.request.decline")
        }
    }
}
