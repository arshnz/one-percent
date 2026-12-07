import Foundation
import SwiftData
import Testing
@testable import One_Percent

// Anchor habits: pinned to the top of Today, capped by the profile's limit.
@MainActor struct AnchorTests {
    private let container: ModelContainer
    private var ctx: ModelContext { container.mainContext }
    private let tz = "Pacific/Auckland"

    init() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    private func habit(_ title: String, created: Date, days: [Int] = Schedule.allDays) -> Habit {
        let h = Habit(title: title, failSafeAction: "One step")
        h.createdAt = created
        h.scheduleDays = JSONText.encode(days)
        ctx.insert(h)
        return h
    }

    @Test func anchorsSitAboveEverythingTodayAsksFor() throws {
        let now = Date()
        let t0 = now.addingTimeInterval(-86_400 * 10)
        let a = habit("Read", created: t0)
        let b = habit("Walk", created: t0.addingTimeInterval(60))
        let c = habit("Meditate", created: t0.addingTimeInterval(120))
        c.isAnchor = true

        let p = TodayState.build([a, b, c], now: now, tz: tz)
        #expect(TodayState.sorted(p).map(\.habit.title) == ["Meditate", "Read", "Walk"])
    }

    @Test func anAnchorOnItsRestDaySinks() throws {
        let now = Date()
        let today = LocalDate.weekday(LocalDate.of(now, tz: tz))
        let t0 = now.addingTimeInterval(-86_400 * 10)
        let a = habit("Read", created: t0)
        let rest = habit("Long run", created: t0.addingTimeInterval(60), days: [(today + 1) % 7])
        rest.isAnchor = true

        let p = TodayState.build([a, rest], now: now, tz: tz)
        #expect(TodayState.sorted(p).map(\.habit.title) == ["Read", "Long run"])
        #expect(!TodayState.pinned(TodayState.sorted(p)[1], weekday: p.weekday))
    }

    @Test func theCapStopsNewAnchorsButNeverStripsOldOnes() throws {
        let profile = Profile()
        profile.anchorLimit = 2
        ctx.insert(profile)
        let hs = (0..<3).map { habit("H\($0)", created: Date().addingTimeInterval(Double($0))) }

        #expect(try DailyLoop.setAnchor(hs[0], true, ctx: ctx) == .set)
        #expect(try DailyLoop.setAnchor(hs[1], true, ctx: ctx) == .set)
        #expect(try DailyLoop.setAnchor(hs[2], true, ctx: ctx) == .full(limit: 2))
        #expect(!hs[2].isAnchor)

        // Lowering the limit leaves both in place; unpinning always works.
        profile.anchorLimit = 1
        #expect(hs[0].isAnchor && hs[1].isAnchor)
        #expect(try DailyLoop.setAnchor(hs[1], false, ctx: ctx) == .cleared)
        #expect(try DailyLoop.setAnchor(hs[2], true, ctx: ctx) == .full(limit: 1))
    }

    @Test func archivedAnchorsDontCountTowardTheCap() throws {
        let profile = Profile()
        profile.anchorLimit = 1
        ctx.insert(profile)
        let old = habit("Old", created: Date())
        old.isAnchor = true
        old.archivedAt = Date()
        let fresh = habit("New", created: Date())
        #expect(try DailyLoop.setAnchor(fresh, true, ctx: ctx) == .set)
    }

    @Test func pausedHabitsFreeAnchorAndHabitSlots() throws {
        let profile = Profile()
        profile.anchorLimit = 1
        ctx.insert(profile)
        let first = habit("First", created: Date())
        first.isAnchor = true
        try DailyLoop.setPaused(first, true, ctx: ctx)

        // Paused anchor no longer consumes the anchor slot.
        let second = habit("Second", created: Date())
        #expect(try DailyLoop.setAnchor(second, true, ctx: ctx) == .set)

        // Fill all 6 active slots (second + 5 more).
        for i in 0..<5 { _ = habit("Active \(i)", created: Date()) }
        try ctx.save()

        // Resuming the paused habit is blocked while 6 active habits exist.
        #expect(throws: HabitDesign.DesignError.atCap) {
            try DailyLoop.setPaused(first, false, ctx: ctx)
        }
    }

    @Test func goldilocksRatingPreservesTaperQuantity() throws {
        let h = habit("Phone scroll", created: Date())
        h.kind = "break"
        h.breakMode = "taper"
        let p = Phase(phaseNumber: 1, targetText: "≤2 a day")
        p.dailyLimit = 2
        p.targetCount = 14
        p.status = "active"
        ctx.insert(p)
        p.habit = h
        try ctx.save()

        let today = LocalDate.of(Date(), tz: tz)
        _ = try DailyLoop.vote(h, quantity: 1, today: today, ctx: ctx)
        _ = try DailyLoop.vote(h, status: "target", goldilocks: "just_right", today: today, ctx: ctx)
        let log = DailyLoop.log(on: h, date: today)
        #expect(log?.quantity == 1)
        #expect(log?.goldilocks == "just_right")
    }

    @Test func remindersReadNaturallyForSentenceHabitsAndReadyPhases() throws {
        let h = habit("someone who prioritises mental health", created: Date())
        h.action = "Meditate"
        h.failSafeAction = ""
        h.cueType = "habit_stack"
        h.anchorRoutine = "brush my teeth"
        let p = Phase(phaseNumber: 1, targetText: "8 minutes")
        p.status = "ready"
        ctx.insert(p)
        p.habit = h
        try ctx.save()

        #expect(Reminders.text(for: h).0 == "Time to meditate for 8 minutes")
        #expect(Reminders.intentionLine(for: h) == "After I brush my teeth, I will meditate for 8 minutes")

        let windDown = habit("someone who prioritises sleep", created: Date())
        windDown.action = "Start my wind-down routine"
        windDown.failSafeAction = ""
        windDown.cueType = "time"
        windDown.cueTime = "21:00"
        let wp = Phase(phaseNumber: 1, targetText: "Start my wind-down routine")
        wp.status = "active"
        ctx.insert(wp)
        wp.habit = windDown
        try ctx.save()

        #expect(Reminders.text(for: windDown).0 == "Time to start my wind-down routine")
        #expect(Reminders.intentionLine(for: windDown) == "At 9 PM, I will start my wind-down routine")
    }

    @Test func shortNameDropsIdentityPrefix() {
        #expect(TodayState.shortName("I am someone who meditates daily.") == "Meditates daily")
        #expect(TodayState.shortName("I'm a runner") == "Runner")
        #expect(TodayState.shortName("Read 10 pages") == "Read 10 pages")
    }

    @Test func widgetToggleFlipsVoteAndSkipsTaper() {
        let now = Date()
        let tz = "Pacific/Auckland"
        let today = WidgetSnapshot.iso(now, tz: TimeZone(identifier: tz)!)
        let snap = WidgetSnapshot(
            date: today,
            timezone: tz,
            rows: [
                .init(uid: "h1", title: "Meditate", action: "10m", accent: 0x6B8F71, isAnchor: true, status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
                .init(uid: "h2", title: "Phone", action: "≤2", accent: 0x5C6BC0, isAnchor: false, isTaper: true, status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            ]
        )

        let (voted, v1) = snap.toggling(uid: "h1", now: now)
        #expect(v1?.status == "target")
        #expect(voted.rows[0].done)

        let (undone, v2) = voted.toggling(uid: "h1", now: now)
        #expect(v2?.status == nil)
        #expect(!undone.rows[0].done)

        let (_, vTaper) = snap.toggling(uid: "h2", now: now)
        #expect(vTaper == nil)
    }

    @Test func widgetDaySortsOpenHabitsBeforeDoneHabits() {
        let now = Date()
        let tz = "Pacific/Auckland"
        let today = WidgetSnapshot.iso(now, tz: TimeZone(identifier: tz)!)
        let snap = WidgetSnapshot(
            date: today,
            timezone: tz,
            rows: [
                .init(uid: "a", title: "Done 1", action: "10m", accent: 0x6B8F71, isAnchor: true, status: "target", days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
                .init(uid: "m", title: "Skipped 1", action: "10m", accent: 0x9B7EA4, isAnchor: false, status: "miss", days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
                .init(uid: "b", title: "Open 1", action: "10m", accent: 0x5B7F95, isAnchor: false, status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
                .init(uid: "c", title: "Open 2", action: "10m", accent: 0xC2855A, isAnchor: false, status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            ]
        )
        let day = snap.day(at: now)
        #expect(day.rows.map(\.uid) == ["b", "c", "a", "m"])
        #expect(day.votesLeft == 2)
        #expect(!day.allCast)
    }

    @Test func notTodaySuppressesLaterReminderForThatDay() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz)!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 0))!
        let today = LocalDate.of(morning, tz: tz)
        let tomorrow = LocalDate.shift(today, by: 1)

        let h = habit("Read", created: morning.addingTimeInterval(-86_400 * 3))
        h.reminderEnabled = true
        h.reminderTime = "21:00"
        try DailyLoop.vote(h, status: "miss", today: today, now: morning, ctx: ctx)

        let plan = Reminders.plan(habits: [h], checkIns: [], now: morning, tz: tz)
        #expect(!plan.contains { $0.id == "op.\(h.uid).\(today)" })
        #expect(plan.contains { $0.id == "op.\(h.uid).\(tomorrow)" })
    }

    @Test func sleepAggregationHandlesMidnightCrossingAndOverlaps() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz)!
        let d = { (day: Int, h: Int, m: Int) in
            cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
        }
        // Watch sleep stages crossing midnight (23:00 Dec 5 -> 06:30 Dec 6 = 7h30m = 450m)
        // PLUS overlapping third-party sample (23:00 Dec 5 -> 06:30 Dec 6) that must not double-count.
        let samples: [HealthSync.RawSleepSample] = [
            .init(start: d(5, 23, 0), end: d(5, 23, 45), kind: .otherAsleep),
            .init(start: d(5, 23, 45), end: d(6, 1, 15), kind: .deep),
            .init(start: d(6, 1, 15), end: d(6, 6, 30), kind: .rem),
            .init(start: d(5, 23, 0), end: d(6, 6, 30), kind: .otherAsleep),
        ]
        let nights = HealthSync.aggregateSleep(samples, tz: tz)
        #expect(nights.count == 1)
        let dec6 = try #require(nights["2026-12-06"])
        #expect(dec6.asleep == 450)
        #expect(dec6.deep == 90)
        #expect(dec6.rem == 315)
        #expect(dec6.startMin == 23 * 60)
        #expect(dec6.endMin == 6 * 60 + 30)
    }

    @Test func insightsParserKeepsNumbersAndPeriods() {
        let raw = """
        1. 82% of morning habits stuck.
        - Your weekly rating averaged 7.5.
        • 3 of 4 anchor days hit
        """
        #expect(InsightsCardView.parseLines(raw) == [
            "82% of morning habits stuck.",
            "Your weekly rating averaged 7.5.",
            "3 of 4 anchor days hit",
        ])
    }

    @Test func backupRoundTripPreservesActionMasteryAndPrefs() throws {
        let p = Profile()
        p.timezone = tz
        p.anchorLimit = 2
        p.digestTime = "07:15"
        p.lifePurpose = "Be present for my family and keep growing."
        ctx.insert(p)

        let h = habit("someone who meditates", created: Date().addingTimeInterval(-86_400 * 20))
        h.action = "Meditate"
        h.masteredAt = Date()
        h.archivedAt = h.masteredAt
        try ctx.save()

        let data = try Exporter.run(ctx)
        try Importer.eraseAll(ctx)
        _ = try Importer.run(data, into: ctx)

        let restoredProfile = try #require(try ctx.fetch(FetchDescriptor<Profile>()).first)
        let restoredHabit = try #require(try ctx.fetch(FetchDescriptor<Habit>()).first)
        #expect(restoredProfile.anchorLimit == 2)
        #expect(restoredProfile.digestTime == "07:15")
        #expect(restoredProfile.lifePurpose == "Be present for my family and keep growing.")
        #expect(restoredHabit.action == "Meditate")
        #expect(restoredHabit.masteredAt != nil)
    }

    @Test func pastedJSONAndChatPromptHandleEdgeCases() throws {
        let prose = """
        Here is {your} plan:
        ```json
        {"action": "Meditate", "why": "", "phases": []}
        ```
        Hope {that} helps!
        """
        let parsed = try #require(PastedHabitDesign.parse(prose))
        var d = HabitDraft()
        d.whyText = "Stay grounded"
        d.extraPhases = [LadderStep(targetText: "15 minutes", targetCount: 21)]
        parsed.apply(to: &d)
        #expect(d.action == "Meditate")
        #expect(d.whyText == "Stay grounded")
        #expect(d.extraPhases.count == 1)

        let modelLast = [ChatMessage(role: "model", text: "How did the week feel?")]
        let prompt = AIEngine.chatPrompt(modelLast, modelName: "Companion", budget: 5000)
        #expect(!prompt.contains("USER: How did the week feel?"))
        #expect(prompt.contains("COMPANION: How did the week feel?"))
    }

    @Test func checkInOnlyDueOnSundayWithEstablishedHabit() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz)!
        // 2026-12-06 is Sunday; 2026-12-07 is Monday.
        let sunday = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 17))!
        let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!
        let old = habit("Meditate", created: sunday.addingTimeInterval(-86_400 * 3))
        let brandNew = habit("Read", created: sunday)

        #expect(CheckInPack.current(habits: [old], checkIns: [], goals: [], now: sunday, tz: tz).isDue)
        #expect(!CheckInPack.current(habits: [old], checkIns: [], goals: [], now: monday, tz: tz).isDue)
        #expect(!CheckInPack.current(habits: [brandNew], checkIns: [], goals: [], now: sunday, tz: tz).isDue)
    }

    @Test func todaySortsByAlarmAndCueTimeOfDay() {
        let now = Date()
        let t0 = now.addingTimeInterval(-86_400 * 5)
        let windDown = habit("Wind-down", created: t0)
        windDown.isAnchor = true
        windDown.cueType = "time"
        windDown.cueTime = "21:00"

        let untimed = habit("Stretch", created: t0.addingTimeInterval(30))
        untimed.isAnchor = true

        let meditate = habit("Meditate", created: t0.addingTimeInterval(60))
        meditate.isAnchor = true
        meditate.reminderEnabled = true
        meditate.reminderTime = "06:30"

        let p = TodayState.build([windDown, untimed, meditate], now: now, tz: tz)
        #expect(TodayState.sorted(p).map(\.habit.title) == ["Meditate", "Wind-down", "Stretch"])
    }

    @Test func editingTargetCountSyncsPhaseReadyStatus() throws {
        let h = habit("Meditate", created: Date().addingTimeInterval(-86_400 * 20))
        h.cueType = "time"
        h.cueTime = "07:00"
        h.reminderEnabled = true
        h.reminderTime = "07:00"
        let p = Phase(phaseNumber: 1, targetText: "8 minutes")
        p.targetCount = 2
        p.status = "ready"
        ctx.insert(p)
        p.habit = h
        for i in 0..<2 {
            let l = HabitLog(date: LocalDate.shift(LocalDate.of(Date(), tz: tz), by: -i), status: "target")
            ctx.insert(l)
            l.habit = h
            l.phase = p
        }
        try ctx.save()

        // Raising targetCount above completedReps moves ready -> active; changing cueTime follows reminderTime.
        var d = HabitDraft(h)
        #expect(d.reminderTime == "")
        d.cueTime = "19:00"
        d.targetCount = 14
        try HabitDesign.update(h, with: d, removedPhaseUids: [], ctx: ctx)
        #expect(p.status == "active")
        #expect(h.reminderTime == "19:00")

        // Lowering targetCount to completedReps promotes active -> ready.
        d.targetCount = 2
        try HabitDesign.update(h, with: d, removedPhaseUids: [], ctx: ctx)
        #expect(p.status == "ready")
    }

    @Test func bookFallbackAndBodyInsightsCopy() {
        let fallback = BookIndex.fallbackPassages(for: "I keep breaking my streak and missing twice", k: 3, budget: 3000)
        #expect(!fallback.isEmpty)
        #expect(fallback.contains("[Framework 1:"))

        #expect(BodyInsights.fmtMetric(.sleepMinutes, 59.6, legacyCopy: false) == "1h 00m")
        #expect(BodyInsights.fmtMetric(.restingHr, 2.5, legacyCopy: false) == "2.5 bpm")
        #expect(BodyInsights.fmtMetric(.hrvNight, 42.0, legacyCopy: false) == "42.0 ms")
    }

    @Test func widgetV2CueLabelsProgressAndMidnightOrder() {
        let now = Date()
        let early = habit("Meditate", created: now)
        early.reminderEnabled = true
        early.reminderTime = "06:30"
        let evening = habit("Wind-down", created: now)
        evening.isAnchor = true
        evening.cueType = "time"
        evening.cueTime = "21:00"
        let untimed = habit("Stretch", created: now)

        #expect(WidgetBridge.cueLabel(for: early) == "6:30 am")
        #expect(WidgetBridge.cueLabel(for: evening) == "9 pm")
        #expect(WidgetBridge.cueLabel(for: untimed) == nil)

        let tomorrow = now.addingTimeInterval(86_400)
        let tzId = "Pacific/Auckland"
        let today = WidgetSnapshot.iso(now, tz: TimeZone(identifier: tzId)!)
        let snap = WidgetSnapshot(
            date: today,
            timezone: tzId,
            rows: [
                .init(uid: "early", title: "Meditate", action: "10m", cueLabel: "6:30 am", accent: 0x6B8F71, isAnchor: false, status: "target", days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
                .init(uid: "late", title: "Wind-down", action: "15m", cueLabel: "9 pm", accent: 0x5B7F95, isAnchor: true, status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            ]
        )

        let todayView = snap.day(at: now)
        #expect(todayView.progress.done == 1)
        #expect(todayView.progress.total == 2)
        #expect(todayView.nextOpen?.uid == "late")

        // Across midnight, chronological order is preserved (early stays before late even though late is an anchor).
        let nextDay = snap.day(at: tomorrow)
        #expect(nextDay.rows.map(\.uid) == ["early", "late"])
        #expect(nextDay.progress.done == 0)
        #expect(nextDay.progress.total == 2)
        #expect(nextDay.nextOpen?.uid == "early")
    }

    @Test func customAccentColorFlowsToWidgetAndBackup() throws {
        let now = Date()
        let h1 = habit("Meditate", created: now)
        h1.accentColor = "slate"
        let h2 = habit("Read", created: now)
        h2.accentColor = "rose"
        try ctx.save()

        // Widget uses the explicit curated swatch hex instead of hashing uid.
        #expect(WidgetSnapshot.accentHex(uid: h2.uid, isBreak: false, accentColor: h2.accentColor) == 0xA86B74)
        // Auto-picker avoids colours already taken by live habits.
        let picked = Theme.nextUnusedSwatch(avoiding: [h1, h2])
        #expect(picked != "slate" && picked != "rose")

        // Round-trip through JSON backup preserves accentColor.
        let exported = try Exporter.run(ctx)
        let container2 = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        _ = try Importer.run(exported, into: container2.mainContext)
        let restored = try container2.mainContext.fetch(FetchDescriptor<Habit>())
        #expect(restored.first { $0.title == "Read" }?.accentColor == "rose")
    }
}
