import Foundation
import SwiftData
import Testing
@testable import One_Percent

// The Hall of Fame: a mastered habit leaves Today and frees its slot, keeps
// its history, and can come back only when there's room.
@MainActor struct HallOfFameTests {
    private let container: ModelContainer
    private var ctx: ModelContext { container.mainContext }
    private let tz = "Pacific/Auckland"

    init() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    private func habit(_ title: String) -> Habit {
        let h = Habit(title: title, failSafeAction: "")
        h.createdAt = Date().addingTimeInterval(-86_400 * 30)
        ctx.insert(h)
        return h
    }

    private func liveCount() throws -> Int {
        try ctx.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.archivedAt == nil })).count
    }

    @Test func inductingLeavesTodayAndFreesTheSlot() throws {
        let read = habit("a reader")
        let walk = habit("an active person")
        let log = HabitLog(date: LocalDate.of(Date(), tz: tz), status: "target")
        ctx.insert(log)
        log.habit = read
        try ctx.save()

        try DailyLoop.induct(read, ctx: ctx)

        #expect(read.masteredAt != nil)
        #expect(try liveCount() == 1)
        #expect(TodayState.build([read, walk], now: Date(), tz: tz).habits.map(\.habit.title) == ["an active person"])
        // History stays.
        #expect((read.logs ?? []).count == 1)
    }

    @Test func bringingBackRestoresIt() throws {
        let read = habit("a reader")
        try DailyLoop.induct(read, ctx: ctx)
        try DailyLoop.bringBack(read, ctx: ctx)
        #expect(read.masteredAt == nil)
        #expect(read.archivedAt == nil)
        #expect(try liveCount() == 1)
    }

    @Test func bringingBackNeedsAFreeSlot() throws {
        let read = habit("a reader")
        try DailyLoop.induct(read, ctx: ctx)
        for i in 0..<HabitDesign.maxHabits { _ = habit("habit \(i)") }
        try ctx.save()

        #expect(throws: HabitDesign.DesignError.atCap) { try DailyLoop.bringBack(read, ctx: ctx) }
        #expect(read.masteredAt != nil)
    }
}
