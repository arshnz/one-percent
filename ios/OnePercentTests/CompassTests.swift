import Foundation
import SwiftData
import Testing
@testable import One_Percent

// The one-page Compass: areas of life, Now ratings, values, goals edited
// directly, snapshots, Start fresh, the monthly nudge and the AI merge.
@MainActor struct CompassTests {
    private let container: ModelContainer
    private var ctx: ModelContext { container.mainContext }
    private let tz = "Pacific/Auckland"
    private let profile = Profile()

    init() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        profile.timezone = tz
        ctx.insert(profile)
        Compass.seedDomains(ctx)
    }

    private func domains() throws -> [LifeDomain] { Compass.active(try ctx.fetch(FetchDescriptor<LifeDomain>())) }

    private func habit(_ title: String, goal: Goal? = nil) -> Habit {
        let h = Habit(title: title, failSafeAction: "One step")
        ctx.insert(h)
        h.goal = goal
        return h
    }

    // MARK: Areas

    @Test func seedsTheFiveAreasOnceWithTheOldKeys() throws {
        Compass.seedDomains(ctx)
        #expect(try domains().map(\.uid) == ["health", "career", "relationships", "money", "mind"])
    }

    @Test func dedupeKeepsTheOriginalWhenTwoDevicesSeed() throws {
        let health = try domains().first { $0.uid == "health" }!
        health.name = "Body"
        health.createdAt = Date(timeIntervalSince1970: 0)
        // Another device seeded too, later, before sync caught up.
        let dup = LifeDomain(uid: "health", name: "Health", sortOrder: 0)
        ctx.insert(dup)
        try ctx.save()
        Dedupe.run(ctx)
        let rows = try ctx.fetch(FetchDescriptor<LifeDomain>()).filter { $0.uid == "health" }
        #expect(rows.count == 1 && rows[0].name == "Body")
    }

    @Test func archivingAnAreaShelvesItsGoalsButHabitsKeepRunning() throws {
        let g = try Compass.addGoal("Run a half", domainUid: "health", ctx: ctx)
        let h = habit("Run", goal: g)
        try Compass.archiveDomain(try domains()[0], ctx: ctx)
        #expect(g.status == "shelved")
        #expect(h.pausedAt == nil)
        #expect(Compass.unassigned([h]).contains { $0 === h })
        #expect(try !domains().contains { $0.uid == "health" })
    }

    @Test func severalGoalsPerAreaAreFine() throws {
        try Compass.addGoal("Run a half", domainUid: "health", ctx: ctx)
        try Compass.addGoal("Sleep by 10", domainUid: "health", ctx: ctx)
        #expect(try ctx.fetch(FetchDescriptor<Goal>()).filter { $0.domain == "health" && $0.status == "active" }.count == 2)
    }

    // MARK: Ratings

    @Test func aSecondRatingTheSameDayReplacesTheFirst() throws {
        let day1 = Date(timeIntervalSince1970: 1_790_000_000)
        try Compass.rate("health", score: 2, profile: profile, now: day1, tz: tz, ctx: ctx)
        try Compass.rate("health", score: 4, note: "better", profile: profile, now: day1.addingTimeInterval(60), tz: tz, ctx: ctx)
        try Compass.rate("health", score: 3, profile: profile, now: day1.addingTimeInterval(86_400), tz: tz, ctx: ctx)
        let all = try ctx.fetch(FetchDescriptor<DomainRating>())
        #expect(all.count == 2)
        #expect(Compass.latest(all)["health"]?.score == 3)
        #expect(all.contains { $0.score == 4 && $0.note == "better" })
        // The Architect's assessment now carries contentment by area.
        #expect(profile.assessment?.contains("\"domain\":\"Health\"") == true)
    }

    @Test func theNudgeIs28DaysAfterTheLatestRatingOrInstall() throws {
        let installed = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21 NZ
        #expect(Compass.nudgeDate(ratings: [], installedAt: installed, tz: tz) == LocalDate.shift(LocalDate.of(installed, tz: tz), by: 28))
        let r = DomainRating(domainUid: "mind", score: 3, date: "2026-11-01")
        #expect(Compass.nudgeDate(ratings: [r], installedAt: installed, tz: tz) == "2026-11-29")
    }

    @Test func theNudgeIsPlannedAndRespectsTheSwitch() throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let today = LocalDate.of(now, tz: tz)
        let soon = LocalDate.shift(today, by: 3)
        let plan = Reminders.plan(habits: [], checkIns: [], now: now, tz: tz, ratingNudge: soon)
        #expect(plan.contains { $0.id == "op.rating.\(soon)" })
        #expect(!Reminders.plan(habits: [], checkIns: [], now: now, tz: tz).contains { $0.id.hasPrefix("op.rating") })
        profile.ratingNudgeEnabled = false
        #expect(Compass.plannedNudge(profile: profile, ctx: ctx, tz: tz) == nil)
    }

    // MARK: Values and goals

    @Test func addingAValueTwiceBringsBackTheSameOne() throws {
        let v = try Compass.addValue("Family", ctx: ctx)!
        v.archivedAt = Date()
        let again = try Compass.addValue(" family ", ctx: ctx)!
        #expect(again === v && v.archivedAt == nil)
        #expect(try ctx.fetch(FetchDescriptor<LifeValue>()).count == 1)
    }

    @Test func unassignedLeavesOutAnchorsAndCatchesShelvedGoals() throws {
        let g = try Compass.addGoal("Write a book", domainUid: "career", ctx: ctx)
        let linked = habit("Write", goal: g)
        let loose = habit("Stretch")
        let anchor = habit("Meditate")
        anchor.isAnchor = true
        #expect(Compass.unassigned([linked, loose, anchor]).map(\.title) == ["Stretch"])
        try Compass.setStatus(g, active: false, ctx: ctx)
        #expect(Compass.unassigned([linked, loose, anchor]).map(\.title) == ["Write", "Stretch"])
    }

    // MARK: Start fresh and snapshots

    @Test func startFreshNeverPausesHabits() throws {
        try Compass.addValue("Health", ctx: ctx)
        let g = try Compass.addGoal("Run a half", domainUid: "health", ctx: ctx)
        let h = habit("Run", goal: g)
        try Compass.rate("health", score: 3, profile: profile, tz: tz, ctx: ctx)
        try Compass.reset(profile: profile, ctx: ctx)
        #expect(h.pausedAt == nil)
        #expect(g.status == "shelved")
        #expect(Compass.activeValues(try ctx.fetch(FetchDescriptor<LifeValue>())).isEmpty)
        #expect(try ctx.fetchCount(FetchDescriptor<DomainRating>()) == 1)
    }

    @Test func aSnapshotRestoresValuesAndGoals() throws {
        let family = try Compass.addValue("Family", ctx: ctx)!
        let g = try Compass.addGoal("Dinner together", domainUid: "relationships", ctx: ctx)
        g.valueUid = family.uid
        try Compass.saveHowYouWork(hours: "6–8am", sticky: [], profile: profile, ctx: ctx)
        let snap = try Compass.snapshot(label: "Before", profile: profile, ctx: ctx)

        try Compass.reset(profile: profile, ctx: ctx)
        try Compass.addGoal("Something else", domainUid: "career", ctx: ctx)
        try Compass.restore(snap, profile: profile, ctx: ctx)

        let active = try ctx.fetch(FetchDescriptor<Goal>()).filter { $0.status == "active" }
        #expect(active.map(\.title) == ["Dinner together"])
        #expect(active[0].valueUid == family.uid)
        #expect(Compass.activeValues(try ctx.fetch(FetchDescriptor<LifeValue>())).map(\.text) == ["Family"])
        #expect(Compass.load(profile).assessment.highQualityHours == "6–8am")
    }

    @Test func anOldWorksheetSnapshotStillReads() throws {
        let s = CompassSnapshot()
        s.goals = #"[{"id":"g1","title":"Run a half","domain":"health"}]"#
        s.assessment = #"{"highQualityHours":"mornings"}"#
        ctx.insert(s)
        let st = Compass.state(of: s)
        #expect(st.goals.map(\.title) == ["Run a half"] && st.goals[0].domain == "Health")
        #expect(st.highQualityHours == "mornings")
    }

    // MARK: Pulling a conversation in

    @Test func mergeDropsUnknownAreasAndNeverOverwrites() throws {
        try Compass.rate("health", score: 2, profile: profile, tz: tz, ctx: ctx)
        try Compass.addGoal("Run a half", domainUid: "health", ctx: ctx)
        try Compass.addValue("Family", ctx: ctx)

        let pull = CompassPull(
            values: ["family", "Craft"],
            ratings: [.init(domain: "Health", score: 5), .init(domain: "Mind", score: 4, note: "calm"), .init(domain: "Spirituality", score: 3)],
            goals: [.init(title: "run a half", domain: "Health"),
                    .init(title: "Ship the app", domain: "career", value: "Craft", timeframe: "by March"),
                    .init(title: "Go to church", domain: "Spirituality")]
        )
        let r = try Compass.merge(pull, profile: profile, tz: tz, ctx: ctx)
        #expect(r == .init(values: 1, ratings: 1, goals: 1, skipped: 2))

        let latest = Compass.latest(try ctx.fetch(FetchDescriptor<DomainRating>()))
        #expect(latest["health"]?.score == 2)
        #expect(latest["mind"]?.score == 4)
        let ship = try ctx.fetch(FetchDescriptor<Goal>()).first { $0.title == "Ship the app" }!
        #expect(ship.domain == "career" && ship.timeframe == "by March")
        #expect(ship.valueUid == Compass.activeValues(try ctx.fetch(FetchDescriptor<LifeValue>())).first { $0.text == "Craft" }?.uid)
        #expect(try !ctx.fetch(FetchDescriptor<Goal>()).contains { $0.domain == "health" && $0.title == "Go to church" })
    }

    @Test func packLinesOnlyAppearWhenThereIsSomethingToSay() throws {
        #expect(Compass.aiLines(ctx).isEmpty)
        try Compass.addValue("Family", ctx: ctx)
        try Compass.rate("mind", score: 4, profile: profile, tz: tz, ctx: ctx)
        #expect(Compass.aiLines(ctx) == ["Their values: Family.", "How they rate life right now: Mind 4/5."])
    }
}
