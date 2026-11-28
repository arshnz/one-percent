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
}
