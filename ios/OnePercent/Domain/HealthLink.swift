import Observation
import Foundation

// Habits Apple Health can tick for you — "Meditate" linked to mindful minutes,
// "Walk" to steps. Only where Health genuinely records the behaviour; reading,
// journalling and the like stay hand-logged.
//
// The rule that matters: Health can only ever ADD a vote. A day with no
// reading, or one under the line, is left open — Health data lands late (the
// Watch syncs hours after) and some days the watch is on the charger, so an
// empty reading isn't evidence of a miss. You can still tick it yourself.
//
// The HealthKit side lives in Health/HealthHabits.swift (iPhone only); this
// file is the pure part, shared with the Mac so linked habits edit cleanly
// there.

nonisolated enum HealthMetric: String, CaseIterable, Identifiable, Sendable {
    case mindful, steps, exercise, workout, sleep, water, stand, energy, weighIn

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mindful: "Mindful minutes"
        case .steps: "Steps"
        case .exercise: "Exercise minutes"
        case .workout: "A workout"
        case .sleep: "Sleep"
        case .water: "Water"
        case .stand: "Stand hours"
        case .energy: "Active energy"
        case .weighIn: "A weigh-in"
        }
    }

    var icon: String {
        switch self {
        case .mindful: "brain.head.profile"
        case .steps: "figure.walk"
        case .exercise: "flame"
        case .workout: "dumbbell"
        case .sleep: "bed.double"
        case .water: "drop"
        case .stand: "figure.stand"
        case .energy: "bolt.heart"
        case .weighIn: "scalemass"
        }
    }

    var unit: String {
        switch self {
        case .mindful, .exercise, .workout: "min"
        case .steps: "steps"
        case .sleep: "h"
        case .water: "mL"
        case .stand: "h"
        case .energy: "kcal"
        case .weighIn: ""
        }
    }

    /// False for a weigh-in: any reading at all is the vote.
    var hasThreshold: Bool { self != .weighIn }

    var defaultThreshold: Double {
        switch self {
        case .mindful: 10
        case .steps: 8000
        case .exercise: 30
        case .workout: 20
        case .sleep: 7
        case .water: 2000
        case .stand: 10
        case .energy: 500
        case .weighIn: 1
        }
    }

    var step: Double {
        switch self {
        case .mindful, .stand, .weighIn: 1
        case .steps: 500
        case .exercise, .workout: 5
        case .sleep: 0.5
        case .water: 250
        case .energy: 50
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .mindful: 1...120
        case .steps: 500...40_000
        case .exercise: 5...180
        case .workout: 5...240
        case .sleep: 4...10
        case .water: 250...5000
        case .stand: 1...16
        case .energy: 50...2000
        case .weighIn: 1...1
        }
    }

    /// Workout types offered for a workout link — BodyActivity's type names.
    static let workoutTypes: [(key: String, label: String)] = [
        ("running", "Run"), ("walking", "Walk"), ("hiking", "Hike"), ("cycling", "Ride"),
        ("lap_swimming", "Swim"), ("strength_training", "Strength"), ("hiit", "HIIT"),
        ("yoga", "Yoga"), ("breathwork", "Mind & body"), ("rowing", "Row"),
    ]

    /// "10 min", "8,000 steps", "7.5 h".
    func format(_ v: Double) -> String {
        let n = v == v.rounded() ? Int(v).formatted() : v.formatted(.number.precision(.fractionLength(1)))
        return unit.isEmpty ? n : "\(n) \(unit)"
    }

    /// The line the habit card and editor show: "Health backs you up at 10 min of mindful minutes".
    func rule(_ threshold: Double, workoutType: String?) -> String {
        switch self {
        case .weighIn: return "Health backs you up when it records a weigh-in"
        case .workout:
            let kind = workoutType.flatMap { t in Self.workoutTypes.first { $0.key == t }?.label.lowercased() }
            return "Health backs you up after a \(format(threshold)) \(kind ?? "workout")"
        case .sleep: return "Health backs you up after \(format(threshold)) asleep"
        default: return "Health backs you up at \(format(threshold)) of \(label.lowercased())"
        }
    }
}

nonisolated enum HealthTick {
    /// The days Health should tick: met the threshold, inside the 7-day edit
    /// window, a day the schedule asks for, with nothing logged yet (hand-logged
    /// days, misses included, are never overwritten) and not one the person
    /// already undid. Never today: today is yours to tick by hand, for the
    /// pleasure of it. Health is the backstop — it fills a day in only once the
    /// day is over and you didn't.
    static func days(
        readings: [String: Double], threshold: Double, today: String,
        logged: Set<String>, declined: Set<String>, schedule: Schedule, bounds: ScheduleBounds
    ) -> [String] {
        readings.compactMap { date, value -> String? in
            guard value >= threshold,
                  date < today, date >= LocalDate.shift(today, by: -6),
                  !logged.contains(date), !declined.contains(date),
                  bounds.eligible(date) else { return nil }
            // A weekly quota takes reps on any day; fixed days only on those days.
            if case .days(let days) = schedule, !days.contains(LocalDate.weekday(date)) { return nil }
            return date
        }
        .sorted()
    }

    /// Health already shows today's line met, but it's left for you to tick.
    static func metToday(
        readings: [String: Double], threshold: Double, today: String,
        logged: Set<String>, schedule: Schedule, bounds: ScheduleBounds
    ) -> Bool {
        guard let v = readings[today], v >= threshold, !logged.contains(today), bounds.eligible(today) else { return false }
        if case .days(let days) = schedule, !days.contains(LocalDate.weekday(today)) { return false }
        return true
    }
}

/// Which habits Health says are already done today — so Today can nudge you to
/// tick them yourself. Refreshed each time HealthHabits runs.
@MainActor @Observable
final class HealthHints {
    static let shared = HealthHints()
    var metToday: Set<String> = []
}
