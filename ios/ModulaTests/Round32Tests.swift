import XCTest
import SwiftUI
@testable import Modula

@MainActor
final class Round32Tests: XCTestCase {
    func testWallpaperOptionsCoverEveryStyle() {
        let ids = BoardWallpaperOption.all.map(\.id)
        XCTAssertEqual(ids.first, "spectral")
        XCTAssertEqual(ids.last, "none")
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.count, 2 + ModulaMeshPalette.allCases.count + NatureWallpaperView.Kind.allCases.count)
        // 2026-12-14: no swatch gradients. Every name resolves through
        // the one Board resolver, in both schemes, and the tiles draw
        // the real wallpaper from it.
        for scheme in [ColorScheme.light, .dark] {
            let context = BoardWallpaperContext(selection: .standard, scheme: scheme)
            for id in ids {
                let resolved = BoardWallpaperPaletteResolver.resolve(id, context: context)
                XCTAssertTrue(resolved.isKnown, id)
                XCTAssertTrue(id == "none" ? resolved.baseStops.isEmpty : !resolved.baseStops.isEmpty, id)
            }
        }
    }

    func testCategoryCountsMatchFilter() {
        for c in BoardWidgetCategory.allCases {
            let expected = c == .all ? BoardWidgetKind.galleryOrder.count : BoardWidgetKind.galleryOrder.filter { $0.category == c }.count
            XCTAssertEqual(BoardGalleryFacts.categoryCounts[c] ?? 0, expected, c.rawValue)
        }
    }

    func testOnBoardCount() {
        let layout = BoardLayout(pages: [
            BoardPage(name: "One", widgets: [BoardWidget(kind: .clock, size: .small), BoardWidget(kind: .notes, size: .small)]),
            BoardPage(name: "Two", widgets: [BoardWidget(kind: .clock, size: .medium)]),
        ])
        XCTAssertEqual(BoardGalleryFacts.onBoardCount(.clock, in: layout), 2)
        XCTAssertEqual(BoardGalleryFacts.onBoardCount(.notes, in: layout), 1)
        XCTAssertEqual(BoardGalleryFacts.onBoardCount(.water, in: layout), 0)
    }

    // MARK: - Board overhaul, 2026-12-14 (Part A)

    private func context(_ scheme: ColorScheme,
                         light: AppearanceStore.LightStyle = .standard,
                         dark: AppearanceStore.DarkStyle = .standard) -> BoardWallpaperContext {
        BoardWallpaperContext(
            selection: ModulaPaletteSelection(light: light, dark: dark,
                                              accent: GeneratedDesignContract.accentDefaultColor),
            scheme: scheme)
    }

    func testJiggleIsCalmBoundedAndFadesBothWays() {
        XCTAssertEqual(BoardJiggleMath.period, 0.40, accuracy: 0.0001)
        XCTAssertEqual(BoardJiggleMath.framesPerSecond, 60)
        XCTAssertEqual(BoardJiggleMath.amplitude(.small), 0.55)
        XCTAssertEqual(BoardJiggleMath.amplitude(.circle), 0.55)
        XCTAssertEqual(BoardJiggleMath.amplitude(.medium), 0.35)
        XCTAssertEqual(BoardJiggleMath.amplitude(.pill), 0.35)
        XCTAssertEqual(BoardJiggleMath.amplitude(.tall), 0.30)
        XCTAssertEqual(BoardJiggleMath.amplitude(.large), 0.25)
        XCTAssertEqual(BoardJiggleMath.amplitude(.extraLarge), 0.20)
        for size in BoardWidgetSize.allCases {
            let travel = BoardJiggleMath.cornerTravel(size)
            XCTAssertLessThanOrEqual(travel, 1.3, "\(size) corner travel")
            XCTAssertGreaterThan(travel, 0.9, "\(size) still visibly rocks")
            for step in 0...80 {
                let angle = BoardJiggleMath.angle(size: size, seed: "widget-\(step % 5)",
                                                  elapsed: Double(step) / 40)
                XCTAssertLessThanOrEqual(abs(angle), BoardJiggleMath.amplitude(size) + 0.0001)
            }
            XCTAssertEqual(BoardJiggleMath.angle(size: size, seed: "a", elapsed: 1, reduceMotion: true), 0,
                           "Reduce Motion is still")
        }
        // Smoothstep envelope: nothing at the start, full by 0.16 s, and
        // a real fade-out from wherever it had reached.
        XCTAssertEqual(BoardJiggleMath.envelope(elapsed: 0), 0)
        XCTAssertEqual(BoardJiggleMath.envelope(elapsed: BoardJiggleMath.envelopeDuration), 1, accuracy: 0.0001)
        XCTAssertEqual(BoardJiggleMath.envelope(elapsed: 2, stoppedAt: 2), 1, accuracy: 0.0001)
        let halfway = BoardJiggleMath.envelope(elapsed: 2 + BoardJiggleMath.envelopeDuration / 2, stoppedAt: 2)
        XCTAssertGreaterThan(halfway, 0.2)
        XCTAssertLessThan(halfway, 0.8)
        XCTAssertEqual(BoardJiggleMath.envelope(elapsed: 2 + BoardJiggleMath.envelopeDuration, stoppedAt: 2), 0, accuracy: 0.0001)
        XCTAssertNotEqual(BoardJiggleMath.phase(seed: "one"), BoardJiggleMath.phase(seed: "two"))
    }

    func testGridSlotsMatchTheCanvasOnEveryPhoneAndThePillFills() {
        for width in [CGFloat(320), 393, 402, 430] {
            let grid = BoardGridGeometry(containerWidth: width)
            XCTAssertEqual(grid.availableWidth, width - ModulaLayout.contentInset * 2, accuracy: 0.001)
            for size in BoardWidgetSize.allCases {
                let slot = BoardGridPacker.Slot(x: 0, y: 0, w: size.span.w, h: size.span.h)
                let frame = grid.frame(slot)
                let canvas = BoardMetrics.canvas(size)
                XCTAssertEqual(frame.width / frame.height, canvas.width / canvas.height, accuracy: 0.0001,
                               "\(size) at \(width)")
            }
            // The old bug: a pill fitted into a label-tall slot shrank to
            // about 317 of 366 points. It fills the row now.
            let pill = grid.frame(BoardGridPacker.Slot(x: 0, y: 0, w: 4, h: 1))
            XCTAssertEqual(pill.width, grid.availableWidth, accuracy: 0.001)
            XCTAssertEqual(grid.contentHeight(rows: 0), 0)
            XCTAssertEqual(grid.contentHeight(rows: 2), grid.cell * 2 + grid.gap, accuracy: 0.001)
        }
        // The dashed add slot is packing only: the page is untouched.
        let widgets = [BoardWidget(kind: .clock, size: .small)]
        let grid = BoardGridGeometry(containerWidth: 393)
        let next = grid.nextSlot(after: widgets)
        XCTAssertEqual(widgets.count, 1)
        XCTAssertEqual(next?.frame.minX ?? 0, grid.cell * 2 + grid.gap * 2, accuracy: 0.001)
        XCTAssertEqual(next?.frame.minY ?? -1, 0, accuracy: 0.001)
    }

    func testPreviewKeepsTheCanvasAspectAndNeverStretches() {
        for size in BoardWidgetSize.allCases {
            let canvas = BoardMetrics.canvas(size)
            for width in [CGFloat(260), 325, 380] {
                let fitted = BoardPreviewGeometry.fitted(size, availableWidth: width, maximumHeight: 340)
                XCTAssertEqual(fitted.width / fitted.height, canvas.width / canvas.height, accuracy: 0.0001,
                               "\(size) at \(width)")
                XCTAssertLessThanOrEqual(fitted.width, width + 0.001)
                XCTAssertLessThanOrEqual(fitted.height, 340.001)
                XCTAssertLessThanOrEqual(fitted.width, canvas.width + 0.001, "never scaled up")
            }
        }
        XCTAssertEqual(BoardPreviewGeometry.fitted(.small, availableWidth: 380, maximumHeight: 340),
                       BoardMetrics.canvas(.small))
    }

    func testExactlyOneStyleIsEverChecked() {
        for stored in BoardTint.allCases.map(\.rawValue) + ["", "no-such-style"] {
            let checked = BoardTint.allCases.filter { BoardTint.selected(stored) == $0 }
            XCTAssertEqual(checked.count, 1, stored)
        }
        XCTAssertEqual(BoardTint.selected("no-such-style"), .glass)
    }

    func testWallpaperNamesAreExactlyTheStoredSeventeen() {
        XCTAssertEqual(BoardWallpaperPaletteResolver.storedIDs,
                       ["spectral", "mesh.lagoon", "mesh.nebula", "mesh.lava", "mesh.sorbet",
                        "mesh.midnight", "mesh.citrus", "aurora", "waves", "forest", "rain",
                        "snow", "starry", "sunset", "fireflies", "sakura", "none"])
        XCTAssertEqual(BoardWallpaperOption.all.map(\.id), BoardWallpaperPaletteResolver.storedIDs)
        XCTAssertEqual(BoardWallpaperOption.sections.map(\.title), ["Signature", "Mesh", "Nature", "Plain"])
        XCTAssertEqual(BoardWallpaperOption.sections.flatMap { $0.options.map(\.id) },
                       BoardWallpaperPaletteResolver.storedIDs, "every wallpaper in exactly one section")
        for scheme in [ColorScheme.light, .dark] {
            let context = context(scheme)
            for id in BoardWallpaperPaletteResolver.storedIDs {
                let resolved = BoardWallpaperPaletteResolver.resolve(id, context: context)
                if id.hasPrefix("mesh.") { XCTAssertEqual(resolved.baseStops.count, 9, id) }
                if NatureWallpaperView.Kind(rawValue: id) != nil {
                    XCTAssertEqual(resolved.baseStops.count, 3, id)
                    XCTAssertEqual(resolved.veilOpacity, scheme == .dark ? 0.14 : 0.08, accuracy: 0.0001, id)
                }
                if id == "spectral" {
                    XCTAssertEqual(resolved.baseStops.count, 2)
                    XCTAssertEqual(resolved.blooms.count, 2)
                    XCTAssertEqual(resolved.vignetteOpacity, scheme == .dark ? 0.55 : 0.40, accuracy: 0.0001)
                }
            }
        }
    }

    func testAllEightCanvasesAreExactAndNoneIsTheCanvas() {
        let canvases: [(BoardWallpaperContext, String)] = [
            (context(.light), "#F6F8FA"),
            (context(.light, light: .paper), "#FAF6EE"),
            (context(.dark), "#16181D"),
            (context(.dark, dark: .dim), "#1D242E"),
            (context(.dark, dark: .oled), "#000000"),
            (context(.dark, dark: .midnight), "#0B1220"),
            (context(.dark, dark: .forest), "#0D1712"),
            (context(.dark, dark: .plum), "#191118"),
        ]
        for (context, hex) in canvases {
            XCTAssertEqual(context.canvasColour.hex, hex)
            // The colour drawn is the live palette's own canvas, and the
            // numbers above are that same colour.
            XCTAssertEqual(context.canvas, context.canvasColour.color, hex)
            let plain = BoardWallpaperPaletteResolver.resolve("none", context: context)
            XCTAssertEqual(plain.kind, .plain)
            XCTAssertNil(plain.edge)
            XCTAssertTrue(plain.isKnown)
            // Unknown: the exact canvas too, never black, never rewritten.
            let unknown = BoardWallpaperPaletteResolver.resolve("wallpaper-from-the-future", context: context)
            XCTAssertEqual(unknown.kind, .plain)
            XCTAssertNil(unknown.edge)
            XCTAssertFalse(unknown.isKnown)
            XCTAssertNil(BoardWallpaper.edgeTint("wallpaper-from-the-future", context: context))
        }
    }

    func testWallpapersAreLuminousAndTextKeepsItsContrast() {
        let contexts = [context(.light), context(.light, light: .paper), context(.dark),
                        context(.dark, dark: .dim), context(.dark, dark: .oled),
                        context(.dark, dark: .midnight), context(.dark, dark: .forest),
                        context(.dark, dark: .plum)]
        for context in contexts {
            for id in BoardWallpaperPaletteResolver.storedIDs where id != "none" {
                let resolved = BoardWallpaperPaletteResolver.resolve(id, context: context)
                let text = context.dark ? BoardWallpaperColour.white : BoardWallpaperColour.black
                for stop in resolved.baseStops {
                    XCTAssertGreaterThanOrEqual(stop.contrastRatio(to: text), 4.5,
                                                "\(id) \(stop.hex) on \(context.canvasColour.hex)")
                }
                XCTAssertEqual(BoardWallpaper.edgeTint(id, context: context), resolved.edge?.color, id)
            }
        }
        // Not the chat near-blacks: every dark wallpaper has real light
        // in it, and every light one stays light.
        for id in BoardWallpaperPaletteResolver.storedIDs where id != "none" {
            let dark = BoardWallpaperPaletteResolver.resolve(id, context: context(.dark))
            XCTAssertGreaterThan(dark.baseStops.map(\.relativeLuminance).max() ?? 0, 0.01, id)
            let light = BoardWallpaperPaletteResolver.resolve(id, context: context(.light))
            XCTAssertGreaterThan(light.baseStops.map(\.relativeLuminance).min() ?? 0, 0.45, id)
            XCTAssertNotEqual(dark.baseStops, light.baseStops, id)
        }
    }

    func testCanvasFlavourPaperDimOLEDAndTheUntouched() {
        func stops(_ id: String, _ context: BoardWallpaperContext) -> [BoardWallpaperColour] {
            BoardWallpaperPaletteResolver.resolve(id, context: context).baseStops
        }
        // OLED: Deep sinks toward black, Glow (the mesh centre) untouched.
        let standard = stops("mesh.lagoon", context(.dark))
        let oled = stops("mesh.lagoon", context(.dark, dark: .oled))
        XCTAssertLessThan(oled[0].relativeLuminance, standard[0].relativeLuminance)
        XCTAssertEqual(oled[4], standard[4])
        // Dim lifts Deep.
        XCTAssertGreaterThan(stops("mesh.lagoon", context(.dark, dark: .dim))[0].relativeLuminance,
                             standard[0].relativeLuminance)
        // Paper warms the light anchors toward the page.
        let paper = stops("mesh.lagoon", context(.light, light: .paper))
        let light = stops("mesh.lagoon", context(.light))
        XCTAssertNotEqual(paper, light)
        XCTAssertEqual(paper[4], light[4].mixed(toward: BoardWallpaperColour(hex: 0xFAF6EE), amount: 0.12))
        // Midnight, Forest and Plum take the dark anchors as they are.
        for style in [AppearanceStore.DarkStyle.midnight, .forest, .plum] {
            XCTAssertEqual(stops("mesh.lagoon", context(.dark, dark: style)), standard)
            XCTAssertEqual(stops("aurora", context(.dark, dark: style)), stops("aurora", context(.dark)))
        }
        // Nature on OLED keeps its middle light.
        let aurora = stops("aurora", context(.dark))
        let auroraOLED = stops("aurora", context(.dark, dark: .oled))
        XCTAssertEqual(auroraOLED[1], aurora[1])
        XCTAssertLessThan(auroraOLED[0].relativeLuminance, aurora[0].relativeLuminance)
    }
}

/// Board overhaul Part B (2026-12-14): real widgets, honest states,
/// app-level time in Modula, and a rail that sees every size.
@MainActor
final class BoardWidgets1214Tests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeStore() -> (BoardStore, UserDefaults, String) {
        let suite = "BoardWidgets1214Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (BoardStore(defaults: defaults, calendar: calendar), defaults, suite)
    }

    func testScreenTimeSplitsAtMidnightAndRefusesBackwardsIntervals() {
        let allocations = BoardScreenTime.allocations(
            start: date(2026, 12, 13, 23, 30), end: date(2026, 12, 14, 0, 45), calendar: calendar)
        XCTAssertEqual(allocations["2026-12-13"], 1_800)
        XCTAssertEqual(allocations["2026-12-14"], 2_700)
        XCTAssertTrue(BoardScreenTime.allocations(
            start: date(2026, 12, 14, 12), end: date(2026, 12, 14, 11), calendar: calendar).isEmpty)
        XCTAssertTrue(BoardScreenTime.allocations(
            start: date(2026, 12, 14), end: date(2026, 12, 14), calendar: calendar).isEmpty)
    }

    func testTimeInModulaAccumulatesAcrossSessionsAndActiveIsIdempotent() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.appBecameActive(now: date(2026, 12, 14, 9))
        // Launch and the scene phase both say "active"; the second must
        // not restart the interval the way entering the Board used to.
        store.appBecameActive(now: date(2026, 12, 14, 9, 20))
        XCTAssertEqual(store.activeSince, date(2026, 12, 14, 9))
        XCTAssertEqual(store.minutesToday(now: date(2026, 12, 14, 9, 30)), 30)
        store.appResigned(now: date(2026, 12, 14, 10))
        XCTAssertNil(store.activeSince)
        store.appBecameActive(now: date(2026, 12, 14, 11))
        store.checkpoint(now: date(2026, 12, 14, 11, 15))
        store.appResigned(now: date(2026, 12, 14, 11, 30))
        XCTAssertEqual(store.minutesToday(now: date(2026, 12, 14, 12)), 90)
        XCTAssertEqual(store.recordedDays, ["2026-12-14"])
    }

    func testTimeInModulaBanksYesterdaySeparately() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.appBecameActive(now: date(2026, 12, 13, 23))
        store.appResigned(now: date(2026, 12, 14, 1))
        XCTAssertEqual(store.minutes(daysAgo: 1, now: date(2026, 12, 14, 12)), 60)
        XCTAssertEqual(store.minutesToday(now: date(2026, 12, 14, 12)), 60)
    }

    func testStreakLightsOnlyRecordedDaysAndKeepsALegacyCount() {
        let days: Set<String> = ["2026-12-11", "2026-12-13", "2026-12-14"]
        XCTAssertEqual(BoardScreenTime.recordedStreak(days: days, today: date(2026, 12, 14), calendar: calendar), 2)
        XCTAssertEqual(BoardScreenTime.recordedWeek(days: days, today: date(2026, 12, 14), calendar: calendar).map { $0.recorded },
                       [false, false, false, true, false, true, true])
        XCTAssertEqual(BoardScreenTime.recordedStreak(days: [], today: date(2026, 12, 14), calendar: calendar), 0)

        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(store.streakCount(now: date(2026, 12, 14)), 0, "never a flattering 1")
        defaults.set(9, forKey: "board.streak.count")
        defaults.set("2026-12-14", forKey: "board.streak.last")
        XCTAssertEqual(store.streakCount(now: date(2026, 12, 14)), 9, "the count survives, with no weekdays invented")
        XCTAssertTrue(store.recordedDays.isEmpty)
        XCTAssertEqual(store.streakCount(now: date(2026, 12, 20)), 0, "a stale run is over")
    }

    func testUnloadedIsNotEmptyAndFailedIsNotZero() {
        XCTAssertEqual(BoardLoadPresentation.resolve(loaded: false, failed: false, hasContent: false), .loading)
        XCTAssertEqual(BoardLoadPresentation.resolve(loaded: false, failed: true, hasContent: false), .failed)
        XCTAssertEqual(BoardLoadPresentation.resolve(loaded: true, failed: false, hasContent: false), .empty)
        XCTAssertEqual(BoardLoadPresentation.resolve(loaded: true, failed: false, hasContent: true), .content)
        XCTAssertEqual(BoardLoadPresentation.resolve(loaded: false, failed: true, hasContent: true), .content,
                       "rows already on screen stay on screen")
    }

    func testResetClearsStopwatchesUndoAndTheOpenInterval() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let widget = store.layout.pages[0].widgets[0]
        store.setStopwatch(widget.id, BoardStopwatchState(started: nil, elapsed: 42, laps: [10]))
        store.remove(store.layout.pages[0].widgets[1].id)
        store.appBecameActive(now: date(2026, 12, 14, 9))
        XCTAssertFalse(store.stopwatches.isEmpty)
        XCTAssertNotNil(store.lastRemoved)
        store.reset()
        XCTAssertTrue(store.stopwatches.isEmpty)
        XCTAssertNil(defaults.object(forKey: "board.stopwatch.v1"))
        XCTAssertNil(store.lastRemoved)
        XCTAssertNil(store.activeSince)
        XCTAssertEqual(store.minutesToday(now: date(2026, 12, 14, 12)), 0, "dropped, never banked")
    }

    func testConverterChoicesArePurgedWithTheAccount() {
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeyPrefixes.contains("board.converter."))
        let suite = "BoardWidgets1214Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("km,mi", forKey: BoardConverterFace.unitsKey(widgetID: "w1", category: "length"))
        defaults.set("device", forKey: "settings.language")
        AccountScopedDefaultsPurge.purge(defaults: defaults, widgetDefaults: nil, diskDirectories: [],
                                         spotlightPurge: {}, dimonWalletPurge: {})
        XCTAssertNil(defaults.object(forKey: BoardConverterFace.unitsKey(widgetID: "w1", category: "length")))
        XCTAssertEqual(defaults.string(forKey: "settings.language"), "device")
    }

    func testHomeRailSeesMediumWidgetsOnAnyPage() {
        let layout = BoardLayout(pages: [
            BoardPage(name: "One", widgets: [BoardWidget(kind: .notifications, size: .medium),
                                             BoardWidget(kind: .drafts, size: .medium)]),
            BoardPage(name: "Two", widgets: [BoardWidget(kind: .stopwatch, size: .pill)])
        ])
        XCTAssertEqual(BoardRailFacts.widgets(in: layout).map(\.kind), [.notifications, .drafts, .stopwatch])
        XCTAssertEqual(BoardRailFacts.total(in: layout), 3)
        XCTAssertTrue(BoardRailFacts.widgets(in: BoardLayout(pages: [BoardPage(name: "Empty", widgets: [])])).isEmpty)
        for size in BoardWidgetSize.allCases {
            let frame = BoardRailFacts.frame(size)
            let canvas = BoardMetrics.canvas(size)
            XCTAssertEqual(frame.width / frame.height, canvas.width / canvas.height, accuracy: 0.001, "\(size) keeps its aspect")
            XCTAssertLessThanOrEqual(frame.height, BoardRailFacts.height + 0.001)
            XCTAssertLessThanOrEqual(frame.width, BoardRailFacts.maximumWidth + 0.001)
        }
        XCTAssertGreaterThan(BoardRailFacts.frame(.medium).width, BoardRailFacts.frame(.small).width)
    }

    func testGalleryOffersNoFakesAndPutsModulaFirst() {
        XCTAssertFalse(BoardWidgetKind.galleryOrder.contains(.weather))
        XCTAssertFalse(BoardWidgetKind.galleryOrder.contains(.connectNumber))
        XCTAssertEqual(Set(BoardWidgetKind.galleryOrder), Set(BoardWidgetKind.allCases.filter { !$0.isGated }))
        XCTAssertEqual(BoardWidgetKind.galleryOrder.count, Set(BoardWidgetKind.galleryOrder).count)
        XCTAssertEqual(BoardWidgetKind.galleryOrder.first, .notifications)
        XCTAssertEqual(BoardWidgetCategory.allCases.first, .modula)
        let order = BoardWidgetKind.galleryOrder
        for kind in [BoardWidgetKind.notifications, .messages, .inMail, .drafts, .scheduled, .modules, .molibooCare] {
            XCTAssertLessThan(order.firstIndex(of: kind)!, order.firstIndex(of: .clock)!, "\(kind) before clocks")
            XCTAssertEqual(kind.category, .modula)
        }
        for kind in [BoardWidgetKind.month, .weekend, .dayLeft, .weekNumber, .yearProgress, .daysSince] {
            XCTAssertGreaterThan(order.firstIndex(of: kind)!, order.firstIndex(of: .clock)!, "\(kind) demoted")
        }
    }

    func testNewKindsAreRegisteredWithSizesAndStableIDs() {
        XCTAssertEqual(BoardWidgetKind.notifications.sizes, [.medium, .small, .large, .pill])
        XCTAssertEqual(BoardWidgetKind.inMail.sizes, [.medium, .small, .large, .pill])
        XCTAssertEqual(BoardWidgetKind.scheduled.sizes, [.medium, .small, .large])
        XCTAssertEqual(BoardWidgetKind.recents.sizes, [.medium, .large, .small])
        XCTAssertEqual(BoardWidgetKind.stories.sizes, [.medium, .small, .large, .pill])
        for kind in [BoardWidgetKind.notifications, .inMail, .scheduled, .recents, .stories] {
            XCTAssertEqual(kind.category, .modula)
            XCTAssertEqual(BoardWidgetKind(rawValue: kind.rawValue), kind)
            XCTAssertFalse(kind.sizes.isEmpty)
        }
        XCTAssertEqual(BoardWidgetKind.activity.rawValue, "activity", "the stored id never moves")
        XCTAssertEqual(BoardWidgetKind.activity.title, "Time in Modula")
        // Home sections joined the same catalogue as the original 49 widgets.
        let sections: [BoardWidgetKind] = [.greeting, .composer, .connect, .reels]
        XCTAssertEqual(sections.map(\.rawValue), ["greeting", "composer", "connect", "reels"])
        XCTAssertTrue(sections.allSatisfy { !$0.sizes.isEmpty })
        XCTAssertEqual(BoardWidgetKind.allCases.count, 49 + sections.count)
    }

    func testDefaultBoardIsModulaFirstAndSavedBoardsAreUntouched() throws {
        XCTAssertEqual(BoardLayout.default.pages[0].widgets.map(\.kind),
                       [.notifications, .messages, .molibooCare, .drafts, .scheduled, .nextEvent, .modules])
        XCTAssertFalse(BoardLayout.default.pages.flatMap(\.widgets).contains { $0.kind.isGated })

        let suite = "BoardWidgets1214Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = BoardLayout(pages: [BoardPage(name: "Mine", widgets: [BoardWidget(kind: .clock, size: .circle)])])
        defaults.set(try JSONEncoder().encode(saved), forKey: "board.layout.v1")
        let store = BoardStore(defaults: defaults, calendar: calendar)
        XCTAssertEqual(store.layout.pages.map(\.name), ["Mine"])
        XCTAssertEqual(store.layout.pages[0].widgets.map(\.kind), [.clock], "never topped up or rearranged")
    }

    func testPrivateTilesPauseWhileActingAndDeviceTilesDoNot() {
        for kind in [BoardWidgetKind.notifications, .messages, .inMail, .scheduled, .drafts, .modules,
                     .moliboo, .molibooCare, .stories, .recents, .trending, .callsFavourites] {
            XCTAssertTrue(kind.pausesWhileActing, "\(kind)")
        }
        for kind in [BoardWidgetKind.clock, .notes, .activity, .nextEvent, .photos, .battery, .quickActions] {
            XCTAssertFalse(kind.pausesWhileActing, "\(kind)")
        }
    }

    func testScheduledBoardReadNeverClobbersTheDraftsFilter() async {
        let repository = FakeScheduledRepository(
            pending: [post("p2", hours: 5), post("p1", hours: 2)],
            failed: [post("f1", hours: -3, state: .failed)])
        let store = ScheduledPostsStore(repository: repository)
        store.filter = .sent
        await store.loadBoardSnapshotIfNeeded()
        XCTAssertEqual(store.filter, .sent)
        XCTAssertTrue(store.items.isEmpty, "the Drafts list is not the widget's to move")
        XCTAssertEqual(store.boardSnapshot?.pending.map(\.id), ["p1", "p2"])
        XCTAssertEqual(store.boardSnapshot?.next?.id, "p1")
        XCTAssertEqual(store.boardSnapshot?.failed.map(\.id), ["f1"])
        store.resetForAccountChange()
        XCTAssertNil(store.boardSnapshot)
    }

    // MARK: - Review 6331424453 blockers: Board tiles own their reads

    func testNotificationsBoardReadIgnoresTheActivityFilter() async {
        let repository = FakeBoardActivityRepository()
        repository.unfiltered = [event("n1"), event("n2", kind: .comment)]
        repository.filtered = []   // the Reactions subset is empty
        let store = ActivityStore(repository: repository)
        await store.setFilter(.reactions, mode: .all, signedIn: true)
        XCTAssertTrue(store.state(for: .all).events.isEmpty, "the screen shows its subset")
        await store.loadBoardSnapshotIfNeeded(signedIn: true)
        XCTAssertEqual(store.boardSnapshot?.events.map(\.id), ["board-n1", "board-n2"],
                       "never Nothing new from a filtered subset")
        XCTAssertEqual(store.state(for: .all).filter, .reactions, "the screen's filter is not the tile's to move")
        XCTAssertEqual(repository.requestedFilters.last ?? .reactions, nil, "the Board fetch carries no filter")
        store.resetForAccountChange()
        XCTAssertNil(store.boardSnapshot)
    }

    func testInMailBoardReadUnionsCategoriesAndIgnoresScreenFilters() async {
        let repository = FakeBoardInMailRepository()
        repository.byCategory[.primary] = InMailPage(
            items: [thread("p1", hours: -1, category: .primary)], nextCursor: nil, hasMore: false)
        repository.byCategory[.promotions] = InMailPage(
            items: [thread("m1", hours: -2, category: .promotions)], nextCursor: "more", hasMore: true)
        repository.folderList = InMailFolderList(
            folders: [], system: [.inbox: InMailFolderCounts(total: 9, unread: 4)])
        let store = InMailStore(repository: repository)
        // The screen sits on Social + Important + Unread + Groups: an
        // empty subset that must not become the tile's inbox.
        let screen = InMailListFilter(folder: .system(.inbox), category: .social,
                                      importantOnly: true, unreadOnly: true, groupsOnly: true)
        await store.applyFilter(screen)
        XCTAssertTrue(store.threads.isEmpty)
        repository.requested = []
        await store.loadBoardSnapshotIfNeeded()
        XCTAssertEqual(store.boardSnapshot?.threads.map(\.id), ["p1", "m1"],
                       "every category, not Primary and not the screen subset")
        XCTAssertEqual(store.boardSnapshot?.hasMore, true)
        XCTAssertEqual(store.boardSnapshot?.counts, InMailFolderCounts(total: 9, unread: 4))
        XCTAssertEqual(store.filter, screen, "the inbox screen is not the tile's to move")
        let asked = repository.requested.compactMap { $0 }
        XCTAssertEqual(Set(asked.compactMap(\.category)), Set(InMailCategory.allCases))
        XCTAssertTrue(asked.allSatisfy { $0.folder.isInbox && !$0.importantOnly && !$0.unreadOnly && !$0.groupsOnly })
        store.resetForAccountChange()
        XCTAssertNil(store.boardSnapshot)
    }

    func testInMailBoardReadFoldersOffNeverClaimsClearFromAPage() async {
        let repository = FakeBoardInMailRepository()
        repository.foldersError = APIError.rejected(403, "CAPABILITY_DISABLED")
        // First plain page holds only Sent, with more behind it.
        repository.plain = InMailPage(items: [thread("s1", hours: -1, folder: "sent")],
                                      nextCursor: "more", hasMore: true)
        let store = InMailStore(repository: repository)
        await store.loadBoardSnapshotIfNeeded()
        XCTAssertEqual(store.boardSnapshot?.threads, [])
        XCTAssertEqual(store.boardSnapshot?.hasMore, true,
                       "hasMore travels, so the tile cannot claim clear")
        XCTAssertNil(store.boardSnapshot?.counts)
    }

    func testScheduledBoardCountsCarryTheCursor() async {
        let store = ScheduledPostsStore(repository: FakeScheduledRepository(
            pending: [post("p1", hours: 2), post("p2", hours: 5)],
            failed: [post("f1", hours: -3, state: .failed)],
            pendingCursor: "next", failedCursor: "next"))
        await store.loadBoardSnapshotIfNeeded()
        XCTAssertEqual(store.boardSnapshot?.pendingCountText, "2+", "a page is not a total")
        XCTAssertEqual(store.boardSnapshot?.failedCountText, "1+")
        let exact = ScheduledPostsStore(repository: FakeScheduledRepository(
            pending: [post("p1", hours: 2)], failed: []))
        await exact.loadBoardSnapshotIfNeeded()
        XCTAssertEqual(exact.boardSnapshot?.pendingCountText, "1")
    }

    func testGallerySearchCrossesCategories() {
        XCTAssertTrue(BoardGalleryFacts.kinds(category: .modula, query: "Clock").contains(.clock),
                      "the gallery opens on Modula; search still finds the clock")
        XCTAssertFalse(BoardGalleryFacts.kinds(category: .modula, query: "").contains(.clock))
        XCTAssertEqual(BoardGalleryFacts.kinds(category: .all, query: "  "),
                       BoardWidgetKind.galleryOrder)
    }

    private func event(_ id: String, kind: ActivityEventKind = .like) -> ActivityEvent {
        ActivityEvent(id: "board-\(id)", kind: kind, actor: nil, actors: [],
                      createdAt: date(2026, 12, 14), isRead: false, subject: nil, preview: nil,
                      destination: .none, descriptionText: "did something",
                      groupHint: nil, requestID: nil)
    }

    private func thread(_ id: String, hours: Double, category: InMailCategory? = nil,
                        folder: String? = "inbox") -> InMailThread {
        InMailThread(id: id, subject: "Mail \(id)", participants: [], preview: "",
                     unread: true, updatedAt: date(2026, 12, 14).addingTimeInterval(hours * 3_600),
                     folder: folder, category: category)
    }

    private func post(_ id: String, hours: Double, state: ScheduledPostState = .pending) -> ScheduledPost {
        ScheduledPost(id: id, text: "Post \(id)", publishAt: date(2026, 12, 14).addingTimeInterval(hours * 3_600),
                      state: state, version: 1, publishedPostId: nil, failureReason: nil, attempts: 0,
                      feed: nil, audience: nil, replyPermission: nil, publishToAtproto: false)
    }
}

private struct FakeScheduledRepository: ScheduledPostRepository {
    var pending: [ScheduledPost]
    var failed: [ScheduledPost]
    var pendingCursor: String?
    var failedCursor: String?

    func list(state: ScheduledPostState?, cursor: String?) async throws -> ScheduledPostPage {
        state == .failed
            ? ScheduledPostPage(items: failed, nextCursor: failedCursor)
            : ScheduledPostPage(items: pending, nextCursor: pendingCursor)
    }
    func fetch(id: String) async throws -> ScheduledPost { pending[0] }
    func cancel(id: String, version: Int) async throws -> ScheduledPost { pending[0] }
    func update(id: String, expectedVersion: Int, publishAt: Date?, text: String?) async throws -> ScheduledPost { pending[0] }
    func sendNow(id: String) async throws -> ScheduledPost { pending[0] }
    func retry(id: String, expectedVersion: Int, publishAt: Date?) async throws -> ScheduledPost { pending[0] }
}

@MainActor
private final class FakeBoardActivityRepository: ActivityRepository {
    var unfiltered: [ActivityEvent] = []
    var filtered: [ActivityEvent] = []
    var requestedFilters: [ActivityFilter?] = []

    func page(mode: ActivityMode, cursor: String?, filter: ActivityFilter?) async throws -> ActivityPage {
        requestedFilters.append(filter)
        let events = filter == nil ? unfiltered : filtered
        return ActivityPage(events: events, nextCursor: nil,
                            unreadCount: events.filter { !$0.isRead }.count)
    }
    func markRead(_ id: ActivityEventID) async throws {}
    func markRead(_ ids: [ActivityEventID]) async throws {}
    func markAllRead(mode: ActivityMode?) async throws {}
    func acceptRequest(event: ActivityEvent) async throws {}
    func declineRequest(event: ActivityEvent) async throws {}
}

@MainActor
private final class FakeBoardInMailRepository: InMailRepository {
    var byCategory: [InMailCategory: InMailPage] = [:]
    var plain = InMailPage(items: [], nextCursor: nil, hasMore: false)
    var folderList = InMailFolderList()
    var foldersError: Error?
    var requested: [InMailListFilter?] = []

    func cached() async -> InMailPage? { nil }
    func threads(cursor: String?, filter: InMailListFilter?) async throws -> InMailPage {
        requested.append(filter)
        guard let filter else { return plain }
        if let foldersError { throw foldersError }
        // A narrowed screen request answers its subset; the plain
        // category pages are the Board's.
        if filter.importantOnly || filter.unreadOnly {
            return InMailPage(items: [], nextCursor: nil, hasMore: false)
        }
        return filter.category.flatMap { byCategory[$0] }
            ?? InMailPage(items: [], nextCursor: nil, hasMore: false)
    }
    func folders() async throws -> InMailFolderList {
        if let foldersError { throw foldersError }
        return folderList
    }
    func thread(_ id: InMailThreadID) async throws -> (InMailThread, [InMailMessage]) { throw APIError.invalidResponse }
    func send(_ draft: InMailDraft) async throws -> InMailThread { throw APIError.invalidResponse }
    func reply(thread: InMailThreadID, body: String, idempotencyKey: String) async throws -> InMailMessage { throw APIError.invalidResponse }
    func createFolder(name: String, parentId: InMailFolderID?, colour: String?) async throws -> InMailFolder { throw APIError.invalidResponse }
    func updateFolder(_ id: InMailFolderID, name: String?, parentId: InMailFolderParentChange, colour: String?) async throws -> InMailFolder { throw APIError.invalidResponse }
    func deleteFolder(_ id: InMailFolderID) async throws -> Int { throw APIError.invalidResponse }
    func move(thread id: InMailThreadID, to folder: InMailFolderFilter, category: InMailCategory?) async throws -> InMailThreadFolderState { throw APIError.invalidResponse }
    func setImportant(thread id: InMailThreadID, important: Bool) async throws -> Bool { throw APIError.invalidResponse }
    func markRead(thread id: InMailThreadID) async throws {}
    func markUnread(thread id: InMailThreadID, unread: Bool) async throws -> Bool { throw APIError.invalidResponse }
    func mailIdentity() async throws -> InMailMailIdentity? { nil }
}

/// Finds 446 and 447: the private day grid over the real banked
/// aggregates, and the in-app audio dock's arithmetic and identity fence.
/// AVPlayer itself is not exercised (no simulator, no network); what is
/// pinned is that blank days stay blank, future days carry nothing, and
/// no dock exists without an identity.
@MainActor
final class Finds446And447Tests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testLevelsAreFixedAndARecordedDayAlwaysCounts() {
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 0, recorded: false), 0)
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 20, recorded: true), 1, "under a minute is still a day you were here")
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 4 * 60, recorded: false), 1, "legacy seconds without a recorded day still count")
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 5 * 60, recorded: true), 2)
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 15 * 60, recorded: true), 3)
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 30 * 60, recorded: true), 4)
        XCTAssertEqual(BoardDayHeatmap.level(seconds: 9 * 3_600, recorded: true), 4, "no busier-day rescaling")
    }

    func testWeeksEndWithThisWeekAndFutureDaysCarryNothing() {
        let seconds: [String: TimeInterval] = [
            "2026-12-13": 60, "2026-12-14": 1_800, "2026-12-15": 9_999, "2026-11-30": 600,
        ]
        let weeks = BoardDayHeatmap.weeks(
            count: 3, now: date(2026, 12, 14), calendar: calendar,
            recorded: ["2026-11-30", "2026-12-12", "2026-12-14", "2026-12-15"]) { seconds[$0] ?? 0 }
        XCTAssertEqual(weeks.count, 3)
        XCTAssertEqual(weeks.flatMap { $0 }.count, 21)
        // Monday 2026-12-14 opens the last column.
        XCTAssertEqual(weeks.last?.first?.date, calendar.startOfDay(for: date(2026, 12, 14)))
        XCTAssertEqual(weeks.first?.first?.date, calendar.startOfDay(for: date(2026, 11, 30)))
        let days = weeks.flatMap { $0 }
        XCTAssertEqual(days.filter(\.isFuture).count, 6)
        XCTAssertTrue(days.filter(\.isFuture).allSatisfy { $0.seconds == 0 && !$0.recorded && $0.level == 0 },
                      "a clock change cannot light tomorrow")
        // 30 Nov, 12 Dec (recorded, no minutes), 13 Dec (seconds), 14 Dec.
        XCTAssertEqual(BoardDayHeatmap.activeDays(days), 4)
        XCTAssertEqual(BoardDayHeatmap.minutes(days), 41)
    }

    func testMonthsInWordsAndANeutralSummary() {
        let seconds: [String: TimeInterval] = ["2026-11-30": 600, "2026-12-14": 1_800]
        let days = BoardDayHeatmap.weeks(
            count: 3, now: date(2026, 12, 14), calendar: calendar,
            recorded: ["2026-11-30", "2026-12-14"]) { seconds[$0] ?? 0 }.flatMap { $0 }
        let months = BoardDayHeatmap.months(days: days, calendar: calendar)
        XCTAssertEqual(months.map(\.activeDays), [1, 1])
        XCTAssertEqual(months.map(\.minutes), [10, 30])
        let summary = BoardDayHeatmap.summary(days: days, weeks: 3)
        XCTAssertTrue(summary.contains("2 days"), summary)
        for shaming in ["streak", "lost", "missed", "broken", "failed", "behind"] {
            XCTAssertFalse(summary.lowercased().contains(shaming), summary)
        }
        XCTAssertEqual(BoardDayHeatmap.summary(days: [], weeks: 26),
                       "No days recorded yet on this iPhone.")
    }

    func testStoreGridReadsBankedSecondsAndTheOpenInterval() {
        let suite = "Finds446And447Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BoardStore(defaults: defaults, calendar: calendar)
        store.appBecameActive(now: date(2026, 12, 13, 9))
        store.appResigned(now: date(2026, 12, 13, 10))
        store.appBecameActive(now: date(2026, 12, 14, 11))
        let days = store.dayHeatmap(weeks: 2, now: date(2026, 12, 14, 12)).flatMap { $0 }
        XCTAssertEqual(BoardDayHeatmap.activeDays(days), 2)
        XCTAssertEqual(BoardDayHeatmap.minutes(days), 120, "the open hour is true now, not at the next checkpoint")
        store.appResigned(now: date(2026, 12, 14, 12))
    }

    func testDayHeatmapKindIsOptInPrivateAndRegisteredOnce() {
        XCTAssertEqual(BoardWidgetKind.dayHeatmap.sizes, [.medium, .large])
        XCTAssertEqual(BoardWidgetKind.dayHeatmap.rawValue, "dayHeatmap")
        XCTAssertEqual(BoardWidgetKind.galleryOrder.filter { $0 == .dayHeatmap }.count, 1)
        XCTAssertTrue(BoardWidgetKind.dayHeatmap.pausesWhileActing,
                      "the main account's days never show under another identity")
        XCTAssertFalse(BoardLayout.default.pages.flatMap(\.widgets).contains { $0.kind == .dayHeatmap },
                       "offered in the gallery, never inserted")
    }

    func testMonthsInWordsNeverShowWhileActingAsAnotherIdentity() {
        XCTAssertTrue(BoardDayHeatmap.monthsInWordsVisible(hidden: false, isActingAsNonPrimary: false))
        XCTAssertFalse(BoardDayHeatmap.monthsInWordsVisible(hidden: false, isActingAsNonPrimary: true),
                       "a paused tile opens its settings, so the settings must not leak the main account's days")
        XCTAssertFalse(BoardDayHeatmap.monthsInWordsVisible(hidden: true, isActingAsNonPrimary: false))
        XCTAssertFalse(BoardDayHeatmap.monthsInWordsVisible(hidden: true, isActingAsNonPrimary: true))
    }

    func testAudioDockArithmeticNeverInventsADuration() {
        XCTAssertEqual(ModulaAudioDockLogic.progress(elapsed: 30, duration: 120), 0.25)
        XCTAssertEqual(ModulaAudioDockLogic.progress(elapsed: 30, duration: 0), 0)
        XCTAssertEqual(ModulaAudioDockLogic.progress(elapsed: 30, duration: .infinity), 0)
        XCTAssertEqual(ModulaAudioDockLogic.progress(elapsed: 999, duration: 120), 1)
        XCTAssertEqual(ModulaAudioDockLogic.seekSeconds(fraction: 0.5, duration: 120), 60)
        XCTAssertEqual(ModulaAudioDockLogic.seekSeconds(fraction: 2, duration: 120), 120)
        XCTAssertEqual(ModulaAudioDockLogic.seekSeconds(fraction: 0.5, duration: 0), 0)
        XCTAssertEqual(ModulaAudioDockLogic.skipped(elapsed: 5, by: -15, duration: 120), 0)
        XCTAssertEqual(ModulaAudioDockLogic.skipped(elapsed: 115, by: 15, duration: 120), 120)
        XCTAssertEqual(ModulaAudioDockLogic.clock(0), "0:00")
        XCTAssertEqual(ModulaAudioDockLogic.clock(75), "1:15")
    }

    func testAudioDockRefusesWithoutAnIdentity() {
        let dock = ModulaAudioDock.shared
        dock.close()
        let url = URL(string: "https://api.modula.digital/media/voice.m4a")!
        XCTAssertFalse(dock.play(url: url, title: "Voice note", subtitle: "Channel",
                                 durationHint: 60, startAt: 0, identityKey: nil))
        XCTAssertFalse(dock.play(url: url, title: "Voice note", subtitle: "Channel",
                                 durationHint: 60, startAt: 0, identityKey: ""))
        XCTAssertNil(dock.item)
        XCTAssertFalse(dock.isPlaying)
        dock.identityChanged(to: nil)
        XCTAssertNil(dock.item)
    }
}


// MARK: - Widget overhaul (2026-12-17)

final class WidgetOverhaulTests: XCTestCase {
    func testNewSectionWidgetsAreOfferedOnce() {
        for kind in [BoardWidgetKind.greeting, .composer, .connect, .reels] {
            XCTAssertEqual(BoardWidgetKind.galleryOrder.filter { $0 == kind }.count, 1, "\(kind) must appear once in the gallery")
            XCTAssertEqual(kind.category, .modula)
            XCTAssertFalse(kind.sizes.isEmpty)
            XCTAssertTrue(kind.sizes.contains(kind.defaultSize))
            XCTAssertFalse(kind.isGated)
        }
        // The Round 32 pin, restated with the new kinds in the set: the
        // gallery is every non-gated kind, once.
        XCTAssertEqual(Set(BoardWidgetKind.galleryOrder), Set(BoardWidgetKind.allCases.filter { !$0.isGated }))
        XCTAssertEqual(BoardWidgetKind.galleryOrder.count, Set(BoardWidgetKind.galleryOrder).count)
    }

    func testTonesCoverEveryKindAndStoriesStaysNeutral() {
        for kind in BoardWidgetKind.allCases {
            _ = BoardTone(kind: kind) // must not trap on any kind
        }
        XCTAssertEqual(BoardTone(kind: .stories), .neutral, "Stories is out of scope: its tile renders exactly as before")
        XCTAssertEqual(BoardTone(kind: .clock), .sky)
        XCTAssertEqual(BoardTone(kind: .messages), .mint)
        XCTAssertEqual(BoardTone(kind: .notifications), .rose)
        XCTAssertEqual(BoardTone(kind: .greeting), .violet)
    }

    func testWeekMathFindsTheCurrentWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // Monday
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        // Thursday 17 December 2026, midday.
        let thursday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let week = BoardWeekMath.week(containing: thursday, calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertTrue(week.contains { calendar.isDate($0, inSameDayAs: thursday) })
        XCTAssertEqual(calendar.component(.weekday, from: week[0]), 2, "the week starts on the calendar's first weekday")
        XCTAssertEqual(calendar.component(.day, from: week[0]), 14)
        XCTAssertEqual(calendar.component(.day, from: week[6]), 20)
    }

    func testDayProgressIsZeroAtMidnightAndHalfAtMidday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 0))!
        let midday = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!
        XCTAssertEqual(BoardWeekMath.dayProgress(start, calendar: calendar), 0, accuracy: 0.001)
        XCTAssertEqual(BoardWeekMath.dayProgress(midday, calendar: calendar), 0.5, accuracy: 0.001)
    }

    func testGallerySizeMemoryRoundTripsAndDropsTheUnknown() {
        let map: [BoardWidgetKind: BoardWidgetSize] = [.clock: .large, .messages: .pill]
        XCTAssertEqual(BoardGallerySizeMemory.decode(BoardGallerySizeMemory.encode(map)), map)
        // A size the kind does not offer (Clock has no Tall) and a kind
        // that does not exist are dropped on read — never guessed at.
        XCTAssertEqual(BoardGallerySizeMemory.decode("clock=tall;nope=small"), [:])
        XCTAssertEqual(BoardGallerySizeMemory.decode(""), [:])
        XCTAssertEqual(BoardGallerySizeMemory.decode("clock=large"), [.clock: .large])
    }
}
