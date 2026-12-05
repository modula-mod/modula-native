import Foundation
import SwiftUI

/// P13 — scheduled posts.
///
/// Assumed server contract (P13 server PR, migration 151 — the sibling server agent
/// builds it in parallel; align at review if it differs):
/// - `POST /v1/posts` accepts an optional `scheduledAt` (ISO 8601). The response is
///   the post with `status: "scheduled"` and `scheduledAt`. The worker publishes it
///   at that time. If the server answers without a scheduled post (field unknown),
///   `GreenfieldPublishingRepository.schedule` treats it as a failure and the draft
///   is kept — a schedule never silently becomes an immediate post.
/// - `GET /v1/posts/scheduled` lists the account's pending scheduled posts
///   (`{ items: [...] }`).
/// - `DELETE /v1/posts/scheduled/:id` cancels one before it publishes.
struct ScheduledPost: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var text: String
    var scheduledAt: Date
    var status: String
    var audience: String?

    var preview: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Scheduled post" : String(trimmed.prefix(80))
    }

    var isPending: Bool { status.lowercased() == "scheduled" }

    /// Tolerates the post envelope (`{ post: {...} }`) as well as a bare object.
    static func decode(_ value: JSONValue) -> ScheduledPost? {
        let payload = value["post"] ?? value["scheduledPost"] ?? value
        guard let id = payload["id"]?.string,
              let scheduledAt = SocialPayloadDecoder.decodeDate(payload["scheduledAt"]?.string) else {
            return nil
        }
        return ScheduledPost(
            id: id,
            text: payload["text"]?.string ?? payload["caption"]?.string ?? "",
            scheduledAt: scheduledAt,
            status: payload["status"]?.string ?? "scheduled",
            audience: payload["audience"]?.string
        )
    }
}

/// Read/cancel side of scheduling. Creating a scheduled post goes through
/// `PublishingRepository.schedule` (it shares the publish path and its media upload).
protocol ScheduledPostRepository: Sendable {
    func list() async throws -> [ScheduledPost]
    func cancel(id: String) async throws
}

struct GreenfieldScheduledPostRepository: ScheduledPostRepository {
    var client: GreenfieldClient

    func list() async throws -> [ScheduledPost] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/posts/scheduled")
        let items = value["items"]?.array ?? value.array ?? []
        return items.compactMap(ScheduledPost.decode)
    }

    func cancel(id: String) async throws {
        let escaped = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/posts/scheduled/\(escaped)",
            body: nil
        )
    }
}

/// In-memory list behind the Drafts library's Scheduled section. The server is the
/// source of truth; `noteScheduled` only avoids a refetch right after scheduling.
@MainActor @Observable
final class ScheduledPostsStore {
    private(set) var items: [ScheduledPost] = []
    private(set) var isLoading = false
    private(set) var loadError: String?

    private let repository: any ScheduledPostRepository

    init(repository: any ScheduledPostRepository) {
        self.repository = repository
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await repository.list().sorted { $0.scheduledAt < $1.scheduledAt }
            loadError = nil
        } catch {
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t load scheduled posts."
        }
    }

    func noteScheduled(_ post: ScheduledPost) {
        items.removeAll { $0.id == post.id }
        items.append(post)
        items.sort { $0.scheduledAt < $1.scheduledAt }
    }

    func cancel(id: String) async -> Bool {
        do {
            try await repository.cancel(id: id)
            items.removeAll { $0.id == id }
            loadError = nil
            HapticEngine.shared.play(.success)
            return true
        } catch {
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn’t cancel that scheduled post."
            HapticEngine.shared.play(.failure)
            return false
        }
    }
}

// MARK: - Schedule picker

/// Date/time picker for the composer. The range is clamped to the schedule policy
/// (at least 5 minutes out, at most 30 days out); the validator re-checks on save,
/// so a draft restored after its time passed cannot be scheduled in the past.
struct PostScheduleSheet: View {
    var initial: Date?
    var onSave: (Date) -> Void
    var onClear: () -> Void
    var onCancel: () -> Void

    @State private var selection: Date

    init(initial: Date?, onSave: @escaping (Date) -> Void, onClear: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial
        self.onSave = onSave
        self.onClear = onClear
        self.onCancel = onCancel
        _selection = State(initialValue: initial ?? Self.defaultDate())
    }

    /// Tomorrow at 09:00 — a useful default that is always inside the policy window.
    static func defaultDate(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            return nine
        }
        return now.addingTimeInterval(3_600)
    }

    private var isValid: Bool { PostSchedulePolicy.isValid(selection) }

    var body: some View {
        Form {
            Section {
                DatePicker(
                    "Date and time",
                    selection: $selection,
                    in: PostSchedulePolicy.earliest()...PostSchedulePolicy.latest(),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.graphical)
                .accessibilityIdentifier("compose.schedule.date")
                if !isValid {
                    Text("Choose a time at least 5 minutes from now, and no more than 30 days ahead.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Quick times") {
                ForEach(presets, id: \.title) { preset in
                    Button {
                        selection = preset.date
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack {
                            Text(preset.title)
                            Spacer()
                            Text(preset.date.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("compose.schedule.preset.\(preset.title)")
                }
            }

            Section {
                Text("Your post publishes automatically at the scheduled time. You can cancel it from Drafts until then.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Schedule post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button("Schedule post", action: { onSave(selection) })
                    .buttonStyle(.modulaPrimary)
                    .frame(maxWidth: .infinity)
                    .disabled(!isValid)
                    .accessibilityIdentifier("compose.schedule.save")
                if initial != nil {
                    Button("Remove schedule", role: .destructive, action: onClear)
                        .accessibilityIdentifier("compose.schedule.clear")
                }
            }
            .padding()
        }
    }

    private struct Preset {
        var title: String
        var date: Date
    }

    private var presets: [Preset] {
        let now = Date()
        let calendar = Calendar.current
        var result: [Preset] = [Preset(title: "In 1 hour", date: now.addingTimeInterval(3_600))]
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            result.append(Preset(title: "Tomorrow, 09:00", date: nine))
        }
        if let monday = calendar.nextDate(
            after: now,
            matching: DateComponents(weekday: 2, hour: 9, minute: 0),
            matchingPolicy: .nextTime
        ) {
            result.append(Preset(title: "Next Monday, 09:00", date: monday))
        }
        return result.filter { PostSchedulePolicy.isValid($0.date, now: now) }
    }
}
