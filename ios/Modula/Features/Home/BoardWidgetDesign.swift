import SwiftUI

// MARK: - Widget overhaul design foundation (2026-12-17)
//
// One design language for every Board widget, instead of 49 faces that
// each invented their own spacing, type and background over a wallpaper:
//
// - `BoardTone` — a quiet two-stop tonal gradient per widget kind, drawn
//   by the shared chrome under the default glass tint. Subtle on purpose:
//   ambience lives in the tiles themselves, never in a loud wallpaper
//   behind them (Andrei: "delete the wallpapers and use tiles, but not so
//   obvious wallpapers").
// - `BoardText` — the type scale every face draws from.
// - `BoardChatRow` — the one list row for conversations, shared by the
//   Messages widget (and matching Home's Recent chats section).
// - `boardInPreview` — how the gallery and settings previews tell faces
//   to render one honest frame instead of running live timelines.
// - `BoardFormatters` / `BoardWeekMath` / `BoardGallerySizeMemory` — the
//   repeated work, computed once and shared (the speed half of the
//   overhaul), kept pure so it is unit-tested without a view.

/// A widget kind's quiet tonal identity. `.neutral` draws nothing: the
/// tile keeps the plain glass it has always had. Stories is neutral on
/// purpose — its widget is out of scope for this overhaul and must
/// render exactly as it did.
enum BoardTone: Equatable, Sendable {
    case neutral, sky, mint, rose, amber, violet, slate

    init(kind: BoardWidgetKind) {
        switch kind {
        case .clock, .worldClock, .today, .month, .weekNumber, .dayLeft,
             .daysSince, .weekend, .countdown, .stopwatch, .moonPhase,
             .nextEvent, .water, .breathe:
            self = .sky
        case .messages, .inMail, .recents, .scheduled, .drafts, .notes,
             .sticky, .checklist, .tally, .habit:
            self = .mint
        case .notifications, .activity, .streak, .trending, .dayHeatmap,
             .moliboo, .molibooCare, .mood:
            self = .rose
        case .quote, .yearProgress, .photos, .photoFrame, .nowPlaying,
             .dice, .decide:
            self = .amber
        case .greeting, .composer, .connect, .reels, .modules,
             .quickActions, .callsFavourites, .focus, .connectNumber:
            self = .violet
        case .battery, .calculator, .converter, .weather:
            self = .slate
        case .stories:
            self = .neutral
        }
    }

    /// Two stops, top-leading to bottom-trailing, at opacities low enough
    /// to sit under text in either scheme: a tint you sense, not a colour
    /// you read.
    func gradient(colorScheme: ColorScheme) -> some View {
        let top: Double = colorScheme == .dark ? 0.20 : 0.15
        let bottom: Double = colorScheme == .dark ? 0.05 : 0.03
        let colors: [Color] = switch self {
        case .neutral: [.clear, .clear]
        case .sky: [Color.blue.opacity(top), Color.cyan.opacity(bottom)]
        case .mint: [Color.green.opacity(top), Color.teal.opacity(bottom)]
        case .rose: [Color.pink.opacity(top), Color.red.opacity(bottom)]
        case .amber: [Color.orange.opacity(top), Color.yellow.opacity(bottom)]
        case .violet: [Color.purple.opacity(top), Color.indigo.opacity(bottom)]
        case .slate: [Color.gray.opacity(top), Color.gray.opacity(bottom)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The type scale every face draws from, so a header is the same header
/// on every tile and a value is the same value.
enum BoardText {
    static let header = Font.system(size: 13, weight: .semibold)
    static let headerSymbol = Font.system(size: 12, weight: .bold)
    static let title = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 15, weight: .medium)
    static let caption = Font.system(size: 12, weight: .medium)
    static let value = Font.system(size: 34, weight: .bold, design: .rounded)
}

/// True while a face is being drawn as a preview (the Add Widget gallery
/// and the settings sheet's stage). A preview is a still: the clock does
/// not tick once a second, a running stopwatch does not redraw ten times
/// a second, and forty-odd live timelines do not run under a scrolling
/// gallery. The Board itself and Home's rail never set this.
private struct BoardInPreviewKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var boardInPreview: Bool {
        get { self[BoardInPreviewKey.self] }
        set { self[BoardInPreviewKey.self] = newValue }
    }
}

/// Formatters the faces used to rebuild per render. A
/// `RelativeDateTimeFormatter` is an ICU-backed object; one shared
/// instance replaces a fresh one for every chat row on every Board pass.
enum BoardFormatters {
    nonisolated(unsafe) static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    /// Today reads as a time of day ("14:20"); anything older reads as a
    /// relative span ("2h ago", "3d ago") — the way the inbox itself
    /// labels its rows.
    static func relativeTime(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return relative.localizedString(for: date, relativeTo: now)
    }
}

/// The current week and the day's progress, as numbers. Today used to
/// draw a strip of the three days either side of today; the strip is the
/// week you are actually in, aligned to the calendar's first weekday.
enum BoardWeekMath {
    /// The seven days of the week containing `date`, starting on the
    /// calendar's first weekday.
    static func week(containing date: Date, calendar: Calendar = .current) -> [Date] {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: startOfDay) ?? startOfDay
        return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: first) ?? first }
    }

    /// How much of today has gone, 0...1.
    static func dayProgress(_ date: Date, calendar: Calendar = .current) -> Double {
        let elapsed = date.timeIntervalSince(calendar.startOfDay(for: date))
        return min(1, max(0, elapsed / 86_400))
    }
}

/// The gallery remembers the size you last picked for each widget,
/// instead of resetting every card to its default on every visit.
/// Stored as one `kind=size;kind=size` string; anything unknown — a kind
/// or size from another version, or a size the kind does not offer — is
/// dropped on read, never guessed at.
enum BoardGallerySizeMemory {
    static func decode(_ raw: String) -> [BoardWidgetKind: BoardWidgetSize] {
        var result: [BoardWidgetKind: BoardWidgetSize] = [:]
        for pair in raw.split(separator: ";") {
            let parts = pair.split(separator: "=")
            guard parts.count == 2,
                  let kind = BoardWidgetKind(rawValue: String(parts[0])),
                  let size = BoardWidgetSize(rawValue: String(parts[1])),
                  kind.sizes.contains(size) else { continue }
            result[kind] = size
        }
        return result
    }

    static func encode(_ map: [BoardWidgetKind: BoardWidgetSize]) -> String {
        map.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue)=\($0.value.rawValue)" }
            .joined(separator: ";")
    }
}

/// One conversation row, shared by the Messages widget at its list
/// sizes: avatar, title, the real last-message snippet, the real time,
/// and the unread count where there is one. The old rows showed a title
/// and a dot, so the widget said less than the section it mirrors.
struct BoardChatRow: View {
    let conversation: Conversation
    let app: AppEnvironment?

    var body: some View {
        Button {
            app?.navigation.push(.messages(.conversation(conversation.id)))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(spacing: 10) {
                let participant = conversation.participants.first
                ModulaAvatar(initials: participant?.initials ?? "?", url: participant?.avatarURL,
                             size: 38, name: conversation.title)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(conversation.title)
                            .font(.system(size: 15, weight: conversation.isUnread ? .bold : .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text(BoardFormatters.relativeTime(conversation.updatedAt))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    HStack(spacing: 6) {
                        if let snippet {
                            Text(snippet)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if conversation.isUnread && !conversation.isMuted {
                            if conversation.unreadCount > 1 {
                                Text("\(conversation.unreadCount)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color.modulaOnPrimary)
                                    .padding(.horizontal, 6)
                                    .frame(height: 18)
                                    .background(Capsule().fill(Color.modulaPrimaryFill))
                            } else {
                                Circle().fill(Color.primary).frame(width: 8, height: 8)
                            }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .accessibilityLabel(accessibilityText)
    }

    /// The last message as the inbox shows it: an attachment summary
    /// ("Photo", "3 photos") when the payload named one, else the text.
    private var snippet: String? {
        guard let last = conversation.lastMessage else { return nil }
        if let summary = last.attachmentSummary, !summary.isEmpty { return summary }
        let body = last.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    private var accessibilityText: String {
        var parts = [conversation.title]
        if conversation.isUnread { parts.append("unread") }
        if let snippet { parts.append(snippet) }
        return parts.joined(separator: ", ")
    }
}
