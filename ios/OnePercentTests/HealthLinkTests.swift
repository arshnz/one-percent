import Foundation
import SwiftData
import Testing
@testable import One_Percent

// Health-linked habits: which days Health may tick, and that an undone tick
// stays undone.

struct HealthTickTests {
    // 2026-11-02 is a Monday.
    private let today = "2026-11-02"
    private let every = Schedule.days(Schedule.allDays)
    private let open = ScheduleBounds(createdOn: "2026-01-01")

    @Test func ticksOnlyDaysThatMetTheLine() {
        let days = HealthTick.days(
            readings: ["2026-11-02": 12, "2026-11-01": 9.5, "2026-10-31": 10],
            threshold: 10, today: today, logged: [], declined: [], schedule: every, bounds: open
        )
        // Today met the line too, but today is left for you to tick by hand.
        #expect(days == ["2026-10-31"])
    }

    @Test func todayIsOnlyAHint() {
        let readings = ["2026-11-02": 12.0]
        #expect(HealthTick.metToday(readings: readings, threshold: 10, today: today, logged: [], schedule: every, bounds: open))
        #expect(!HealthTick.metToday(readings: readings, threshold: 10, today: today, logged: [today], schedule: every, bounds: open))
        #expect(!HealthTick.metToday(readings: readings, threshold: 15, today: today, logged: [], schedule: every, bounds: open))
    }

    @Test func neverTouchesALoggedOrUndoneDay() {
        let days = HealthTick.days(
            readings: ["2026-11-01": 20, "2026-10-31": 20, "2026-10-30": 20],
            threshold: 10, today: today, logged: ["2026-11-01"], declined: ["2026-10-31"], schedule: every, bounds: open
        )
        #expect(days == ["2026-10-30"])
    }

    @Test func staysInsideTheWeekAndTheHabitsLife() {
        let days = HealthTick.days(
            readings: ["2026-11-03": 20, "2026-10-27": 20, "2026-10-26": 20, "2026-10-28": 20],
            threshold: 10, today: today, logged: [], declined: [], schedule: every,
            bounds: ScheduleBounds(createdOn: "2026-10-28")
        )
        // Tomorrow, a week ago, and before the habit existed are all out.
        #expect(days == ["2026-10-28"])
    }

    @Test func respectsFixedDaysButNotAWeeklyQuota() {
        let readings = ["2026-10-30": 20.0, "2026-11-01": 20]  // Fri, Sun
        let weekdays = HealthTick.days(readings: readings, threshold: 10, today: today, logged: [], declined: [],
                                       schedule: .days([1, 2, 3, 4, 5]), bounds: open)
        #expect(weekdays == ["2026-10-30"])
        let quota = HealthTick.days(readings: readings, threshold: 10, today: today, logged: [], declined: [],
                                    schedule: .weekly(quota: 3), bounds: open)
        #expect(quota == ["2026-10-30", "2026-11-01"])
    }

    @Test func emptyReadingsTickNothing() {
        #expect(HealthTick.days(readings: [:], threshold: 10, today: today, logged: [], declined: [], schedule: every, bounds: open).isEmpty)
    }
}

@MainActor
struct HealthLogTests {
    /// One per test (Swift Testing makes a fresh instance each time), held for
    /// the whole test so the context never outlives its store.
    private let container: ModelContainer
    private var ctx: ModelContext { container.mainContext }

    init() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.models),
            // No CloudKit: the host app's iCloud entitlement would otherwise try to
            // mirror this throwaway store, and fail without an account.
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    @Test func undoingAHealthTickRemembersTheDay() throws {
        let h = Habit(title: "Meditate", failSafeAction: "One breath")
        h.healthMetric = HealthMetric.mindful.rawValue
        ctx.insert(h)
        let p = Phase(phaseNumber: 1, targetText: "10 minutes")
        ctx.insert(p)
        p.habit = h

        let today = "2026-11-02"
        let r = try DailyLoop.vote(h, status: "target", date: today, source: "health", today: today, ctx: ctx)
        #expect(r.log.source == "health")

        // A Goldilocks rating keeps it Health's; it's still undoable as a Health tick.
        try DailyLoop.vote(h, status: "target", goldilocks: "just_right", date: today, today: today, ctx: ctx)
        #expect(DailyLoop.log(on: h, date: today)?.source == "health")

        try DailyLoop.clear(h, date: today, today: today, ctx: ctx)
        #expect(JSONText.strings(h.healthDeclined) == [today])

        // A hand-logged day cleared later isn't Health's business.
        try DailyLoop.vote(h, status: "target", date: "2026-11-01", today: today, ctx: ctx)
        try DailyLoop.clear(h, date: "2026-11-01", today: today, ctx: ctx)
        #expect(JSONText.strings(h.healthDeclined) == [today])
    }

    @Test func changingTheStatusByHandMakesItYours() throws {
        let h = Habit(title: "Walk", failSafeAction: "To the letterbox")
        ctx.insert(h)
        let today = "2026-11-02"
        try DailyLoop.vote(h, status: "target", source: "health", today: today, ctx: ctx)
        try DailyLoop.vote(h, status: "failsafe", today: today, ctx: ctx)
        #expect(DailyLoop.log(on: h, date: today)?.source == nil)
    }
}
