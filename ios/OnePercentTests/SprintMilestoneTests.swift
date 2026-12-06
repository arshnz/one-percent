import Foundation
import SwiftData
import Testing
@testable import One_Percent

@MainActor struct SprintMilestoneTests {
    private let container: ModelContainer
    private var ctx: ModelContext { container.mainContext }
    private let tz = "Pacific/Auckland"

    init() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    private func makeHabit(_ title: String, action: String? = nil, created: Date) -> Habit {
        let h = Habit(title: title, failSafeAction: "One step")
        h.action = action
        h.createdAt = created
        h.scheduleDays = JSONText.encode(Schedule.allDays)
        ctx.insert(h)
        return h
    }

    @Test func customSprintLifecycleLoggingAndJournal() throws {
        let start = "2026-12-01"
        let today = "2026-12-04"
        let s = try Sprints.create(
            title: "7-day No Sugar",
            kind: .custom,
            habitUid: nil,
            durationDays: 7,
            targetDays: 6,
            reward: "Fancy coffee",
            today: start,
            ctx: ctx
        )

        // Second concurrent active sprint is blocked.
        #expect(throws: Sprints.SprintError.alreadyActive) {
            try Sprints.create(title: "Another", kind: .custom, habitUid: nil, durationDays: 7, targetDays: 6, reward: nil, today: start, ctx: ctx)
        }

        // Toggle logs and write daily journal entries.
        #expect(try Sprints.toggleLog(s, date: "2026-12-01", ctx: ctx) == true)
        #expect(try Sprints.toggleLog(s, date: "2026-12-02", ctx: ctx) == true)
        #expect(try Sprints.toggleLog(s, date: "2026-12-02", ctx: ctx) == false)
        #expect(try Sprints.toggleLog(s, date: "2026-12-04", ctx: ctx) == true)
        try Sprints.setNote(s, date: "2026-12-01", text: "Easy start after lunch.", ctx: ctx)
        try Sprints.setNote(s, date: "2026-12-04", text: "Cravings at 3pm, took a walk instead.", ctx: ctx)

        let p = Sprints.progress(for: s, habits: [], today: today, tz: tz)
        #expect(p.completedCount == 2)
        #expect(p.daysRemaining == 4) // Dec 4, 5, 6, 7
        #expect(p.todayDay?.done == true)
        #expect(p.entriesWithNotes.count == 2)
        #expect(p.entriesWithNotes.first?.date == "2026-12-04")

        // Clearing a note removes it from entriesWithNotes.
        try Sprints.setNote(s, date: "2026-12-01", text: "   ", ctx: ctx)
        let p2 = Sprints.progress(for: s, habits: [], today: today, tz: tz)
        #expect(p2.entriesWithNotes.count == 1)

        // Finish sprint allows starting a new one.
        try Sprints.finish(s, completed: true, closingNote: "Felt clearer every afternoon.", ctx: ctx)
        #expect(s.status == "completed")
        #expect(s.closingNote == "Felt clearer every afternoon.")
        _ = try Sprints.create(title: "Next Sprint", kind: .custom, habitUid: nil, durationDays: 7, targetDays: 5, reward: nil, today: today, ctx: ctx)
    }

    @Test func habitAndAllHabitsSprintsAutoTrackVotes() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz)!
        let created = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 9))!

        let h1 = makeHabit("a mindful person", action: "meditate", created: created)
        let h2 = makeHabit("a reader", action: "read", created: created)
        let l1 = HabitLog(date: "2026-12-01", status: "target")
        let l2 = HabitLog(date: "2026-12-01", status: "target")
        let l3 = HabitLog(date: "2026-12-02", status: "failsafe")
        ctx.insert(l1); l1.habit = h1
        ctx.insert(l2); l2.habit = h2
        ctx.insert(l3); l3.habit = h1
        try ctx.save()

        let single = try Sprints.create(title: "7-day Meditate", kind: .habit, habitUid: h1.uid, durationDays: 7, targetDays: 6, reward: nil, today: "2026-12-01", ctx: ctx)
        let sp1 = Sprints.progress(for: single, habits: [h1, h2], today: "2026-12-02", tz: tz)
        #expect(sp1.completedCount == 2) // Dec 1 target + Dec 2 failsafe

        try Sprints.finish(single, completed: false, closingNote: nil, ctx: ctx)

        let all = try Sprints.create(title: "7-day Clean Sweep", kind: .allHabits, habitUid: nil, durationDays: 7, targetDays: 6, reward: nil, today: "2026-12-01", ctx: ctx)
        let spAll = Sprints.progress(for: all, habits: [h1, h2], today: "2026-12-02", tz: tz)
        #expect(spAll.completedCount == 1) // Only Dec 1 had BOTH habits done
    }

    @Test func milestonesSeedSilentlyThenCelebrateNewlyCrossedAndBackupRoundTrips() throws {
        let profile = Profile()
        profile.timezone = tz
        ctx.insert(profile)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
        let created = now.addingTimeInterval(-86_400 * 30)
        let h = makeHabit("a mindful person", action: "meditate", created: created)
        let today = LocalDate.of(now, tz: tz)

        // Seed 10 existing votes -> crosses the 10-vote milestone.
        for i in 1...10 {
            let l = HabitLog(date: LocalDate.shift(today, by: -i), status: "target")
            ctx.insert(l)
            l.habit = h
        }
        try ctx.save()

        let data1 = Momentum.compute(habits: [h], checkIns: [], now: now, tz: tz, includeUnloggedToday: false)
        let res1 = Milestones.compute(habits: [h], data: data1)
        #expect(res1.earned.contains { $0.id == "habit:\(h.uid):votes:10" })
        #expect(res1.nextUp.contains { $0.milestone.id == "habit:\(h.uid):votes:25" })

        // First call seeds silently without flooding the user.
        let initialFresh = Milestones.checkNewlyEarned(profile: profile, earned: res1.earned, ctx: ctx)
        #expect(initialFresh.isEmpty)

        // Cast 15 more votes -> crosses 25-vote milestone -> celebrated once!
        for i in 11...25 {
            let l = HabitLog(date: LocalDate.shift(today, by: -i), status: "target")
            ctx.insert(l)
            l.habit = h
        }
        try ctx.save()

        let data2 = Momentum.compute(habits: [h], checkIns: [], now: now, tz: tz, includeUnloggedToday: false)
        let res2 = Milestones.compute(habits: [h], data: data2)
        let newlyEarned = Milestones.checkNewlyEarned(profile: profile, earned: res2.earned, ctx: ctx)
        #expect(newlyEarned.contains { $0.id == "habit:\(h.uid):votes:25" })

        let perHabit = Milestones.forHabit(h)
        #expect(perHabit.totalVotes == 25)
        #expect(perHabit.earned.map(\.count) == [10, 25])
        #expect(perHabit.next?.count == 50)
        #expect(perHabit.next?.remaining == 25)
        #expect(perHabit.upcoming.map(\.count) == [50, 100, 250, 365])
        #expect(res2.nextUp.count == 10)

        // Checking again does not re-celebrate.
        #expect(Milestones.checkNewlyEarned(profile: profile, earned: res2.earned, ctx: ctx).isEmpty)

        // Also create a sprint with a journal note and verify full backup round-trip.
        let s = try Sprints.create(title: "14-day Focus", kind: .custom, habitUid: nil, durationDays: 14, targetDays: 12, reward: "Dinner", today: today, ctx: ctx)
        _ = try Sprints.toggleLog(s, date: today, ctx: ctx)
        try Sprints.setNote(s, date: today, text: "Great start!", ctx: ctx)

        let exported = try Exporter.run(ctx)
        let container2 = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        _ = try Importer.run(exported, into: container2.mainContext)
        let restoredSprints = try container2.mainContext.fetch(FetchDescriptor<Sprint>())
        let restoredProfiles = try container2.mainContext.fetch(FetchDescriptor<Profile>())
        #expect(restoredSprints.count == 1)
        #expect(restoredSprints[0].title == "14-day Focus")
        #expect(Sprints.notesMap(for: restoredSprints[0])[today] == "Great start!")
        let celebrated = JSONText.strings(restoredProfiles.first?.celebratedMilestones)
        #expect(celebrated.contains("habit:\(h.uid):votes:25"))
    }

    @Test func habitOutputAndRealConsistencyCalculateAccurately() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz)!
        // Sunday Dec 6, 2026 (Mon–Sun week is Nov 30 – Dec 6)
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 10))!
        let today = LocalDate.of(now, tz: tz)
        let created = now.addingTimeInterval(-86_400 * 70)

        // Habit 1: Phase 1 = "5 minutes" (4 days), Phase 2 = "10 minutes" (4 days) + 1 failsafe ("2 minutes") = 62m = "1h 2m"
        let med = makeHabit("a mindful person", action: "meditate", created: created)
        med.failSafeAction = "2 minutes of breathing"
        let p1 = Phase(phaseNumber: 1, targetText: "5 minutes")
        p1.status = "graduated"
        let p2 = Phase(phaseNumber: 2, targetText: "10 minutes")
        p2.status = "active"
        ctx.insert(p1); p1.habit = med
        ctx.insert(p2); p2.habit = med

        for i in 1...4 {
            let l = HabitLog(date: LocalDate.shift(today, by: -i), status: "target")
            ctx.insert(l); l.habit = med; l.phase = p2
        }
        for i in 5...8 {
            let l = HabitLog(date: LocalDate.shift(today, by: -i), status: "target")
            ctx.insert(l); l.habit = med; l.phase = p1
        }
        let fs = HabitLog(date: LocalDate.shift(today, by: -9), status: "failsafe")
        ctx.insert(fs); fs.habit = med; fs.phase = p1

        // Habit 2: Non-measurable habit ("Wind-down routine") -> returns nil
        let windDown = makeHabit("well rested", action: "wind-down routine", created: created)
        let wp = Phase(phaseNumber: 1, targetText: "Wind-down routine")
        ctx.insert(wp); wp.habit = windDown
        let wl = HabitLog(date: LocalDate.shift(today, by: -1), status: "target")
        ctx.insert(wl); wl.habit = windDown; wl.phase = wp

        // Habit 3: Taper habit -> daily average
        let coffee = makeHabit("calm", action: "limit coffee", created: created)
        coffee.kind = "break"; coffee.breakMode = "taper"
        let c1 = HabitLog(date: LocalDate.shift(today, by: -2), status: "target"); c1.quantity = 1
        let c2 = HabitLog(date: LocalDate.shift(today, by: -1), status: "target"); c2.quantity = 2
        ctx.insert(c1); c1.habit = coffee
        ctx.insert(c2); c2.habit = coffee
        try ctx.save()

        #expect(HabitOutput.summary(for: med) == "1h 2m")
        #expect(HabitOutput.summary(for: windDown) == nil)
        #expect(HabitOutput.summary(for: coffee) == "avg 1.5/day")

        // RealConsistency: med is daily (7 due this Mon-Sun week, 6 logged Mon..Sat; Sun unlogged today excluded from 30d denom)
        let summary = RealConsistency.summary(habits: [med], now: now, tz: tz)
        #expect(summary.weekTarget == 7)
        #expect(summary.weekDone == 6)
        #expect(summary.weekRemaining == 1)
        #expect(summary.last30Done == 9)
        #expect(summary.last30Scheduled == 29) // 30 days minus unlogged today
        #expect(summary.last30Pct == 31)

        // TrajectoryForecast: reading 10 pages/day at ~50% pace vs +1 day/wk shows books and pulls milestone ETA forward.
        let read = makeHabit("a reader", action: "read", created: created)
        let rp = Phase(phaseNumber: 1, targetText: "10 pages")
        ctx.insert(rp); rp.habit = read
        // 15 of last 29 days logged (~3.62 days/wk -> ~188 sessions/yr -> 1,880 pages (~8 books))
        for i in 1...15 {
            let l = HabitLog(date: LocalDate.shift(today, by: -i), status: "target")
            ctx.insert(l); l.habit = read; l.phase = rp
        }
        try ctx.save()

        let fCur = TrajectoryForecast.build(habits: [read], now: now, tz: tz, pace: .current)
        let fPlus = TrajectoryForecast.build(habits: [read], now: now, tz: tz, pace: .plusOne)
        #expect(fCur.habits.count == 1)
        #expect(fCur.habits[0].headlineOutput.contains("pages"))
        #expect(fCur.habits[0].headlineOutput.contains("books"))
        #expect(fCur.habits[0].upsideText == nil)
        #expect(fPlus.habits[0].projectedYearSessions > fCur.habits[0].projectedYearSessions)
        #expect(fPlus.habits[0].upsideText != nil)
        #expect(fPlus.milestoneETAs.first?.milestoneCount == 25)
        #expect((fPlus.milestoneETAs.first?.daysSooner ?? 0) > 0)
    }
}
