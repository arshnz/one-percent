import Foundation
import SwiftData
#if os(iOS)
import HealthKit

// Ticks Health-linked habits from what Apple Health recorded. Runs whenever
// the app comes to the front and after a link is saved; the rules for which
// days get ticked are HealthTick's (Domain/HealthLink.swift). Health only ever
// adds votes — see the note there.
@MainActor
enum HealthHabits {
    private static var running = false

    /// Read the last week for every linked habit and vote the past days that
    /// met their line and you didn't log. Today is never ticked — it only
    /// lights a hint on the card. Returns the titles of habits backfilled.
    @discardableResult
    static func run(_ ctx: ModelContext, now: Date = Date()) async -> [String] {
        guard HealthSync.isAvailable, !running else { return [] }
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.archivedAt == nil && $0.pausedAt == nil && $0.healthMetric != nil }))) ?? []
        let linked = habits.filter { $0.kind == "build" }
        guard !linked.isEmpty else { HealthHints.shared.metToday = []; return [] }
        running = true
        defer { running = false }

        let tz = (try? ctx.fetch(FetchDescriptor<Profile>()))?.first?.timezone ?? TimeZone.current.identifier
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz) ?? .current
        let today = LocalDate.today(tz: tz, now: now)
        let start = cal.startOfDay(for: now.addingTimeInterval(-6 * 86_400))

        var backfilled: [String] = []
        var metToday: Set<String> = []
        for h in linked {
            guard let metric = h.healthMetric.flatMap(HealthMetric.init(rawValue:)) else { continue }
            // One metric failing (access never granted, say) doesn't stop the rest.
            guard let readings = try? await readings(metric, workoutType: h.healthWorkoutType, from: start, to: now, tz: tz, cal: cal) else { continue }
            let threshold = h.healthThreshold ?? metric.defaultThreshold
            let logged = Set((h.logs ?? []).map(\.date))
            let days = HealthTick.days(
                readings: readings, threshold: threshold, today: today,
                logged: logged, declined: Set(JSONText.strings(h.healthDeclined)),
                schedule: Schedule(h), bounds: ScheduleBounds(h, tz: tz)
            )
            var ticked = false
            for day in days where (try? DailyLoop.vote(h, status: "target", date: day, source: "health", today: today, now: now, ctx: ctx)) != nil {
                ticked = true
            }
            if ticked { backfilled.append(h.action?.trimmed.nonEmpty ?? TodayState.shortName(h.title)) }
            if HealthTick.metToday(readings: readings, threshold: threshold, today: today, logged: logged, schedule: Schedule(h), bounds: ScheduleBounds(h, tz: tz)) {
                metToday.insert(h.uid)
            }
        }
        HealthHints.shared.metToday = metToday
        return backfilled
    }

    /// Per local date, the day's total in the metric's unit.
    private static func readings(_ m: HealthMetric, workoutType: String?, from start: Date, to end: Date, tz: String, cal: Calendar) async throws -> [String: Double] {
        switch m {
        case .steps: return try await HealthSync.daily(.stepCount, .cumulativeSum, .count(), start, end, cal)
        case .exercise: return try await HealthSync.daily(.appleExerciseTime, .cumulativeSum, .minute(), start, end, cal)
        case .energy: return try await HealthSync.daily(.activeEnergyBurned, .cumulativeSum, .kilocalorie(), start, end, cal)
        case .water: return try await HealthSync.daily(.dietaryWater, .cumulativeSum, .literUnit(with: .milli), start, end, cal)
        case .weighIn: return try await HealthSync.daily(.bodyMass, .discreteAverage, .gramUnit(with: .kilo), start, end, cal).mapValues { _ in 1 }
        case .sleep:
            // Credited to the morning it ends, so "slept 7h" lands on the day after the night.
            return try await HealthSync.sleepNights(from: start.addingTimeInterval(-86_400), to: end, tz: tz).mapValues { Double($0.asleep) / 60 }
        case .mindful:
            return try await categoryTotals(.mindfulSession, from: start, to: end, tz: tz) { $0.endDate.timeIntervalSince($0.startDate) / 60 }
        case .stand:
            return try await categoryTotals(.appleStandHour, from: start, to: end, tz: tz) {
                $0.value == HKCategoryValueAppleStandHour.stood.rawValue ? 1 : 0
            }
        case .workout:
            var out: [String: Double] = [:]
            for w in try await HealthSync.workoutsBetween(start, end) {
                if let t = workoutType, HealthSync.typeName(w.workoutActivityType) != t { continue }
                out[LocalDate.of(w.startDate, tz: tz), default: 0] += w.duration / 60
            }
            return out
        }
    }

    private static func categoryTotals(_ id: HKCategoryTypeIdentifier, from start: Date, to end: Date, tz: String,
                                       value: (HKCategorySample) -> Double) async throws -> [String: Double] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(id), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: []
        )
        var out: [String: Double] = [:]
        for s in try await descriptor.result(for: HealthSync.store) {
            out[LocalDate.of(s.startDate, tz: tz), default: 0] += value(s)
        }
        return out
    }
}
#endif
