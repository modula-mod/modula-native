import SwiftUI
import Photos
import EventKit
import MediaPlayer

// Round 19: Board edges, page dots, labels, and four widgets that are new or now real
// (Sticky, Next Event, Memories, Now Playing).

// MARK: - Wallpaper tone for the edge blur

extension BoardWallpaper {
    /// The colour the Board's top and bottom edge blur settles into, from
    /// the same resolver that draws the wallpaper — in the scheme and
    /// canvas actually chosen, never a dark-only guess. Nil for "None"
    /// and for an unknown stored name, whose blur is the canvas itself.
    static func edgeTint(_ name: String, context: BoardWallpaperContext) -> Color? {
        BoardWallpaperPaletteResolver.resolve(name, context: context).edge?.color
    }
}

enum BoardEdges {
    /// Blur height below the navigation bar (the blur also runs up behind the bar and status bar).
    static let topBlurHeight: CGFloat = 30
    /// Blur height above the tab bar (it also runs down behind the tab bar and home indicator).
    static let bottomBlurHeight: CGFloat = 64
    /// Room kept free under the last widget row so labels never sit under the page dots.
    static func bottomClearance(safeBottom: CGFloat, pages: Int) -> CGFloat {
        safeBottom + (pages > 1 ? 76 : 44)
    }
}

// MARK: - Page dots

/// Glass pill of page dots. Even spacing, and each dot has a 28 pt tap target without the pill growing.
struct BoardPageDots: View {
    let count: Int
    @Binding var page: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(index == page ? 0.95 : 0.35))
                    .frame(width: index == page ? 20 : 7, height: 7)
                    .frame(width: index == page ? 30 : 17, height: 28)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard index != page else { return }
                        withAnimation(reduceMotion ? nil : .snappy) { page = index }
                    }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .modulaGlass(in: Capsule(), interactive: false)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if page + 1 < count { page += 1 }
            case .decrement: if page > 0 { page -= 1 }
            @unknown default: break
            }
        }
        .accessibilityIdentifier("board.pageDots")
    }
}

// MARK: - Widget label

/// A widget's name under its tile: a small glass chip that reads on light and dark wallpapers and on
/// "None" in light mode, where the old white-with-shadow text nearly vanished. Shrinks rather than truncating.
struct BoardWidgetLabel: View {
    let title: String
    var height: CGFloat

    var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.horizontal, 8)
            .frame(height: max(14, height))
            .modulaGlass(in: Capsule(), interactive: false)
            .accessibilityHidden(true)
    }
}

// MARK: - Sticky note

enum BoardStickyPaper: String, CaseIterable, Identifiable {
    case lemon, peach, mint, sky, lilac
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .lemon: Color(hex: "#FFE98A")
        case .peach: Color(hex: "#FFC6A8")
        case .mint: Color(hex: "#BFF0D4")
        case .sky: Color(hex: "#BFE0FF")
        case .lilac: Color(hex: "#DCCBFF")
        }
    }
    /// Little tilt so a few stickies on a page look hand-placed (stable per widget).
    static func tilt(for id: String) -> Double {
        let sum = id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Double(sum % 5 - 2) * 0.8
    }
}

struct BoardStickyFace: View {
    let size: BoardWidgetSize
    let widgetID: String
    var text: String
    var paper: BoardStickyPaper
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let compact = BoardFamily(size) == .inline || BoardFamily(size) == .round
        ZStack(alignment: .topLeading) {
            paper.color
            // Folded corner, bottom right.
            Path { p in
                p.move(to: CGPoint(x: 26, y: 0)); p.addLine(to: CGPoint(x: 26, y: 26)); p.addLine(to: CGPoint(x: 0, y: 26)); p.closeSubpath()
            }
            .fill(Color.black.opacity(0.1))
            .frame(width: 26, height: 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            Text(text.isEmpty ? "Tap to write a sticky note" : text)
                .font(.system(size: compact ? 15 : 18, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.black.opacity(text.isEmpty ? 0.45 : 0.85))
                .multilineTextAlignment(.leading)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
                .padding(compact ? 18 : BoardMetrics.padding + 2)
        }
        .rotationEffect(.degrees(reduceMotion ? 0 : BoardStickyPaper.tilt(for: widgetID)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.isEmpty ? "Empty sticky note" : "Sticky note: \(text)")
    }
}

// MARK: - Next event (EventKit, on device)

@MainActor @Observable
final class BoardCalendarModel {
    static let shared = BoardCalendarModel()
    enum Access: Equatable { case unknown, granted, denied }
    struct Upcoming: Equatable {
        var title: String
        var start: Date
        var end: Date
        var isAllDay: Bool
        var calendarColor: Color
        var location: String?
    }

    private(set) var access: Access = .unknown
    private(set) var next: Upcoming?
    private let store = EKEventStore()

    init() { refreshAccess() }

    func refreshAccess() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: access = .granted
        case .denied, .restricted, .writeOnly: access = .denied
        case .notDetermined: access = .unknown
        @unknown default: access = .unknown
        }
    }

    /// Account change: the next event's title, place and time leave
    /// memory. Permission is the iPhone's and is re-read, not forgotten.
    func resetForAccountChange() {
        next = nil
        refreshAccess()
    }

    /// Only called from the widget's own button, never on Board appear.
    func requestAccess() async {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        access = granted ? .granted : .denied
        if granted { reload() }
    }

    func reload(now: Date = .now) {
        guard access == .granted else { next = nil; return }
        let end = now.addingTimeInterval(7 * 86_400)
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-3_600), end: end, calendars: nil)
        let events = store.events(matching: predicate)
        next = BoardCalendarModel.pickNext(events.map { event in
            Upcoming(title: event.title ?? "Untitled event", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                     calendarColor: event.calendar.map { Color(cgColor: $0.cgColor) } ?? .accentColor,
                     location: event.location)
        }, now: now)
    }

    /// The event happening now or starting soonest; all-day events only when nothing timed is left today.
    nonisolated static func pickNext(_ events: [Upcoming], now: Date) -> Upcoming? {
        let live = events.filter { $0.end > now }
        let timed = live.filter { !$0.isAllDay }.sorted { $0.start < $1.start }
        if let first = timed.first, Calendar.current.isDate(first.start, inSameDayAs: now) || first.start < now { return first }
        if let allDay = live.filter(\.isAllDay).sorted(by: { $0.start < $1.start }).first, allDay.start <= now { return allDay }
        return timed.first ?? live.sorted { $0.start < $1.start }.first
    }

    /// "Now", "in 25 min", "in 3 h", "Tomorrow 09:00", "Fri 14:30".
    nonisolated static func relative(_ upcoming: Upcoming, now: Date, calendar: Calendar = .current) -> String {
        if upcoming.start <= now { return upcoming.isAllDay ? "Today" : "Now" }
        let minutes = Int(upcoming.start.timeIntervalSince(now) / 60)
        if minutes < 60 { return "in \(max(1, minutes)) min" }
        if minutes < 6 * 60 && calendar.isDate(upcoming.start, inSameDayAs: now) { return "in \(minutes / 60) h" }
        let time = upcoming.isAllDay ? "" : " " + upcoming.start.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(upcoming.start, inSameDayAs: now) { return "Today" + time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(upcoming.start, inSameDayAs: tomorrow) {
            return "Tomorrow" + time
        }
        return upcoming.start.formatted(.dateTime.weekday(.abbreviated)) + time
    }
}

struct BoardNextEventFace: View {
    let size: BoardWidgetSize
    private var model: BoardCalendarModel { .shared }
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
        .task(id: phase == .active) {
            model.refreshAccess()
            model.reload()
            // The minute timeline only re-renders; it never re-read
            // EventKit, so an event that ended (or was added) while
            // the Board stayed open read "Now" until the next
            // background/foreground cycle. Re-read once a minute
            // while active -- the same cadence the face displays.
            guard phase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                model.refreshAccess()
                model.reload()
            }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let family = BoardFamily(size)
        switch model.access {
        case .granted:
            if let next = model.next {
                eventView(next, now: now, family: family)
            } else {
                emptyView(family: family, symbol: "calendar.badge.checkmark", title: "Nothing coming up", detail: "Your next 7 days are free")
            }
        case .denied:
            emptyView(family: family, symbol: "calendar.badge.exclamationmark", title: "Calendar is off", detail: "Allow it in Settings › Modula")
        case .unknown:
            VStack(spacing: 10) {
                Image(systemName: "calendar").font(.system(size: family == .inline ? 20 : 30, weight: .semibold))
                if family != .round && family != .inline {
                    Text("See your next event").font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
                }
                Button { Task { await model.requestAccess() } } label: {
                    Text("Allow").font(.system(size: 14, weight: .semibold))
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityHint("Asks to read your calendar on this iPhone. Nothing is uploaded.")
            }
            .padding(BoardMetrics.padding)
        }
    }

    private func eventView(_ next: BoardCalendarModel.Upcoming, now: Date, family: BoardFamily) -> some View {
        let when = BoardCalendarModel.relative(next, now: now)
        return HStack(alignment: .top, spacing: 10) {
            Capsule().fill(next.calendarColor).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                if family != .inline {
                    BoardFaceHeader(title: "Next", symbol: "calendar")
                }
                Text(next.title)
                    .font(.system(size: family == .square || family == .round ? 16 : 19, weight: .bold))
                    .lineLimit(family == .inline ? 1 : 3)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: family != .inline)
                Text(verbatim: when)
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(next.start <= now ? AnyShapeStyle(next.calendarColor) : AnyShapeStyle(.secondary))
                if family == .big || family == .tall || family == .wide, let location = next.location, !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
        .padding(family == .inline ? 14 : BoardMetrics.padding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next event: \(next.title), \(when)")
    }

    private func emptyView(family: BoardFamily, symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: family == .inline ? 20 : 28, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
            if family != .inline && family != .round {
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .minimumScaleFactor(0.7)
        .padding(BoardMetrics.padding)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Memories (Photos, on device)

enum BoardMemories {
    /// Picks the photo for "On this day": the same month/day in an earlier year first,
    /// then the same week; returns the index into `dates` and how many years ago it was.
    static func pick(_ dates: [Date], now: Date = .now, calendar: Calendar = .current) -> (index: Int, yearsAgo: Int, distance: Int)? {
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        var best: (index: Int, yearsAgo: Int, distance: Int)?
        for (index, date) in dates.enumerated() {
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            guard let year = c.year, let nowYear = today.year, year < nowYear else { continue }
            guard let shifted = calendar.date(from: DateComponents(year: nowYear, month: c.month, day: c.day)),
                  let todayDate = calendar.date(from: today) else { continue }
            let distance = abs(calendar.dateComponents([.day], from: todayDate, to: shifted).day ?? 99)
            guard distance <= 3 else { continue }
            let candidate = (index, nowYear - year, distance)
            if best == nil || distance < best!.distance || (distance == best!.distance && candidate.1 > best!.yearsAgo) { best = candidate }
        }
        return best.map { ($0.index, $0.yearsAgo, $0.distance) }
    }

    /// "On this day" only when it is: the pick allows three days
    /// either way, and those photos used to carry the exact-day
    /// heading anyway.
    static func heading(distance: Int) -> String { distance == 0 ? "On this day" : "This week" }

    static func caption(yearsAgo: Int) -> String {
        yearsAgo == 1 ? "1 year ago" : "\(yearsAgo) years ago"
    }
}

@MainActor @Observable
final class BoardMemoriesModel {
    static let shared = BoardMemoriesModel()
    nonisolated enum Access: Equatable, Sendable { case unknown, granted, denied }
    private(set) var access: Access = .unknown
    private(set) var image: UIImage?
    private(set) var caption: String?
    private(set) var heading: String?
    private(set) var loadedDay: String?
    /// Moved by account change, so a photo request already in flight
    /// cannot land in memory after the purge.
    private var generation = 0

    func resetForAccountChange() {
        generation += 1
        image = nil
        caption = nil
        heading = nil
        loadedDay = nil
        refreshAccess()
    }

    init() { refreshAccess() }

    func refreshAccess() {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: access = .granted
        case .denied, .restricted: access = .denied
        case .notDetermined: access = .unknown
        @unknown default: access = .unknown
        }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        access = (status == .authorized || status == .limited) ? .granted : .denied
        await load(force: true)
    }

    /// Fetches once per day: photos within ±3 days of today in earlier years.
    func load(force: Bool = false) async {
        guard access == .granted else { return }
        let generation = generation
        let day = Date.now.formatted(.iso8601.year().month().day())
        guard force || loadedDay != day else { return }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 4000
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        var dates: [Date] = []
        result.enumerateObjects { asset, _, _ in
            if let date = asset.creationDate { assets.append(asset); dates.append(date) }
        }
        guard let pick = BoardMemories.pick(dates) else {
            image = nil; caption = nil; heading = nil; loadedDay = day; return
        }
        // loadedDay is set only on a real answer. It used to be set
        // before the fetch, so one failed (often iCloud) image
        // request meant "No memories today" for the rest of the day
        // with no retry on reappear.
        guard let fetched = await Self.requestImage(assets[pick.index], side: 700),
              generation == self.generation else { return }
        caption = BoardMemories.caption(yearsAgo: pick.yearsAgo)
        heading = BoardMemories.heading(distance: pick.distance)
        image = fetched
        loadedDay = day
    }

    private static func requestImage(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        // One callback only (opportunistic delivery would call back twice and resume twice).
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFill, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

struct BoardMemoriesFace: View {
    let size: BoardWidgetSize
    private var model: BoardMemoriesModel { .shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom = false

    var body: some View {
        Group {
            switch model.access {
            case .granted:
                if let image = model.image {
                    ZStack(alignment: .bottomLeading) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(zoom ? 1.08 : 1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                        // A slow Ken Burns drift (still with Reduce Motion).
                        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                        if size != .circle, let caption = model.caption {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.heading ?? "This week").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                                Text(verbatim: caption).font(.system(size: size == .small ? 16 : 19, weight: .bold)).foregroundStyle(.white)
                            }
                            .padding(BoardMetrics.padding)
                        }
                    }
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) { zoom = true }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Memory from \(model.caption ?? "an earlier year")")
                } else {
                    placeholder(symbol: "photo.on.rectangle", title: "No memories today", detail: "Photos from this week in past years show here")
                }
            case .denied:
                placeholder(symbol: "photo.badge.exclamationmark", title: "Photos are off", detail: "Allow access in Settings › Modula")
            case .unknown:
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle").font(.system(size: 28, weight: .semibold))
                    if size != .circle && size != .pill {
                        Text("On this day").font(.system(size: 14, weight: .semibold))
                    }
                    Button { Task { await model.requestAccess() } } label: {
                        Text("Show").font(.system(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityHint("Asks to see your photo library. Photos stay on this iPhone.")
                }
                .padding(BoardMetrics.padding)
            }
        }
        .task { model.refreshAccess(); await model.load() }
    }

    private func placeholder(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 28, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
            if size != .circle && size != .pill {
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .minimumScaleFactor(0.7)
        .padding(BoardMetrics.padding)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Now Playing (Apple Music app, on device)

@MainActor @Observable
final class BoardNowPlayingModel {
    static let shared = BoardNowPlayingModel()
    private(set) var title: String?
    private(set) var artist: String?
    private(set) var artwork: UIImage?
    private(set) var isPlaying = false
    nonisolated enum Access: Equatable, Sendable { case unknown, granted, denied }
    private(set) var access: Access = BoardNowPlayingModel.access(for: MPMediaLibrary.authorizationStatus())
    nonisolated static func access(for status: MPMediaLibraryAuthorizationStatus) -> Access {
        switch status {
        case .authorized: .granted
        case .denied, .restricted: .denied
        case .notDetermined: .unknown
        @unknown default: .unknown
        }
    }
    private var observing = false
    /// True from an account change until the widget is shown again: the
    /// playback observers stay registered, and without this a track
    /// change while signed out would refill the memory the purge emptied.
    private var suspended = false

    func resetForAccountChange() {
        suspended = true
        title = nil
        artist = nil
        artwork = nil
        isPlaying = false
    }
    private let player = MPMusicPlayerController.systemMusicPlayer

    func requestAccess() async {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<MPMediaLibraryAuthorizationStatus, Never>) in
            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0) }
        }
        access = Self.access(for: status)
        start()
    }

    func start() {
        suspended = false
        // Re-read: permission may have changed in Settings while
        // this singleton was alive.
        access = Self.access(for: MPMediaLibrary.authorizationStatus())
        guard access == .granted else { return }
        if !observing {
            observing = true
            player.beginGeneratingPlaybackNotifications()
            let center = NotificationCenter.default
            for name in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] {
                center.addObserver(forName: name, object: player, queue: .main) { _ in
                    MainActor.assumeIsolated { BoardNowPlayingModel.shared.refresh() }
                }
            }
        }
        refresh()
    }

    func refresh() {
        guard !suspended else { return }
        let item = player.nowPlayingItem
        title = item?.title
        artist = item?.artist
        artwork = item?.artwork?.image(at: CGSize(width: 300, height: 300))
        isPlaying = player.playbackState == .playing
    }

    func togglePlay() {
        if player.playbackState == .playing { player.pause() } else { player.play() }
        HapticEngine.shared.play(.lightImpact)
        refresh()
    }

    func skip(forward: Bool) {
        if forward { player.skipToNextItem() } else { player.skipToPreviousItem() }
        HapticEngine.shared.play(.selection)
    }
}

struct BoardNowPlayingFace: View {
    let size: BoardWidgetSize
    private var model: BoardNowPlayingModel { .shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let family = BoardFamily(size)
        Group {
            if model.access == .denied {
                // A refused permission cannot be re-asked in app: the
                // old face kept offering Allow, which silently did
                // nothing for ever.
                VStack(spacing: 6) {
                    Image(systemName: "music.note").font(.system(size: 28, weight: .semibold))
                    Text("Music is off").font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
                    if family != .round && family != .inline {
                        Text("Allow it in Settings › Modula").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding(BoardMetrics.padding)
                .accessibilityElement(children: .combine)
            } else if model.access == .unknown {
                VStack(spacing: 10) {
                    Image(systemName: "music.note").font(.system(size: 28, weight: .semibold))
                    if family != .round && family != .inline {
                        Text("Control Apple Music").font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
                    }
                    Button { Task { await model.requestAccess() } } label: {
                        Text("Allow").font(.system(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.modulaPrimary)
                }
                .padding(BoardMetrics.padding)
            } else {
                player(family: family)
            }
        }
        .task { model.start() }
    }

    @ViewBuilder
    private func player(family: BoardFamily) -> some View {
        let art = ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.12))
            if let artwork = model.artwork {
                Image(uiImage: artwork).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: 22, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        switch family {
        case .round, .inline, .square:
            VStack(spacing: 8) {
                if family == .square {
                    art.frame(width: 64, height: 64)
                    Text(model.title ?? "Not playing").font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                }
                controls(compact: true)
            }
            .padding(family == .inline ? 8 : BoardMetrics.padding)
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    art.frame(width: family == .wide ? 72 : 96, height: family == .wide ? 72 : 96)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.title ?? "Not playing").font(.system(size: 17, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                        Text(model.artist ?? "Apple Music").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        if model.isPlaying {
                            BoardEqualizer(animated: !reduceMotion).frame(width: 22, height: 14).padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                controls(compact: false)
            }
            .padding(BoardMetrics.padding)
        }
    }

    private func controls(compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 22) {
            Button { model.skip(forward: false) } label: {
                Image(systemName: "backward.fill").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous")
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(Color.modulaOnPrimary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.modulaPrimaryFill))
            }
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            Button { model.skip(forward: true) } label: {
                Image(systemName: "forward.fill").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Next")
        }
        .font(.system(size: 16, weight: .bold))
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
        .frame(maxWidth: .infinity)
    }
}

/// Three bouncing bars while music plays (still bars with Reduce Motion).
struct BoardEqualizer: View {
    var animated: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 12, paused: !animated)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = animated ? (sin(t * (5 + Double(index) * 1.7)) + 1) / 2 : 0.6
                    Capsule().fill(Color.primary.opacity(0.8)).frame(width: 4).frame(height: 4 + 10 * phase)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}
