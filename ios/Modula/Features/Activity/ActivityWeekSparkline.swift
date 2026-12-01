import SwiftUI

/// Round 18: "Your week" strip at the top of Activity. Seven bars, one per day, that grow in
/// one after another; tap a bar to see that day's count. Built only from the activity already loaded.
enum ActivityWeekBuckets {
    /// Oldest first; index 6 is today.
    static func counts(_ dates: [Date], now: Date = .now, calendar: Calendar = .current) -> [Int] {
        let today = calendar.startOfDay(for: now)
        var counts = Array(repeating: 0, count: 7)
        for date in dates {
            let day = calendar.startOfDay(for: date)
            guard let diff = calendar.dateComponents([.day], from: day, to: today).day, (0..<7).contains(diff) else { continue }
            counts[6 - diff] += 1
        }
        return counts
    }

    /// Worth showing once there is a little activity spread over more than one day.
    static func isWorthShowing(_ counts: [Int]) -> Bool {
        counts.reduce(0, +) >= 3 && counts.filter { $0 > 0 }.count >= 2
    }

    /// Bar height as a fraction of the tallest day, with a small floor so empty days still show a stub.
    static func fraction(_ count: Int, max top: Int) -> CGFloat {
        guard top > 0 else { return 0.06 }
        return Swift.max(0.06, CGFloat(count) / CGFloat(top))
    }
}

struct ActivityWeekSparkline: View {
    let events: [ActivityEvent]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false
    @State private var selected: Int?

    var body: some View {
        let counts = ActivityWeekBuckets.counts(events.map(\.createdAt))
        if ActivityWeekBuckets.isWorthShowing(counts) {
            let top = counts.max() ?? 0
            let days = dayLabels()
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your week").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: ModulaSpacing.xs)
                    Group {
                        if let selected {
                            Text(verbatim: "\(days[selected].long) · \(counts[selected])")
                        } else {
                            Text(verbatim: "\(counts.reduce(0, +)) this week")
                        }
                    }
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                }
                HStack(alignment: .bottom, spacing: ModulaSpacing.xs) {
                    ForEach(0..<7, id: \.self) { index in
                        Button {
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                selected = selected == index ? nil : index
                            }
                        } label: {
                            VStack(spacing: ModulaSpacing.xxs) {
                                Capsule()
                                    .fill(barFill(index: index))
                                    .frame(height: 44 * (grown ? ActivityWeekBuckets.fraction(counts[index], max: top) : 0.06))
                                    .frame(height: 44, alignment: .bottom)
                                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.72).delay(Double(index) * 0.04), value: grown)
                                Text(verbatim: days[index].short)
                                    .font(.caption2.weight(index == 6 ? .bold : .regular))
                                    .foregroundStyle(index == 6 ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(days[index].long), \(counts[index])")
                        .accessibilityAddTraits(selected == index ? .isSelected : [])
                    }
                }
            }
            .padding(ModulaSpacing.sm)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
            .padding(.vertical, ModulaSpacing.xxs)
            .onAppear { grown = true }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your week: \(counts.reduce(0, +)) notifications")
            .accessibilityIdentifier("activity.weekSparkline")
        }
    }

    private func barFill(index: Int) -> Color {
        let accent = app.appearance.liveAccent
        if let selected { return index == selected ? accent : accent.opacity(0.3) }
        return index == 6 ? accent : accent.opacity(0.55)
    }

    private func dayLabels() -> [(short: String, long: String)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<7).map { index in
            let date = calendar.date(byAdding: .day, value: index - 6, to: today) ?? today
            if index == 6 { return (date.formatted(.dateTime.weekday(.narrow)), "Today") }
            return (date.formatted(.dateTime.weekday(.narrow)), date.formatted(.dateTime.weekday(.wide)))
        }
    }
}
