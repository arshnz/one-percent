import Foundation
import SwiftData

// Short-term personal focus sprints (7 / 14 / 21 days): opt-in, max 1 active
// at a time, with forgiving finish lines (e.g. 12 of 14 days) and a daily
// text logbook for every day in the sprint.

enum SprintKind: String, CaseIterable, Identifiable {
    case habit = "habit"
    case allHabits = "all_habits"
    case custom = "custom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .habit: "One habit"
        case .allHabits: "All due habits"
        case .custom: "Custom challenge"
        }
    }

    var hint: String {
        switch self {
        case .habit: "Tracks automatically from one habit’s votes."
        case .allHabits: "Counts every day you cast all due votes."
        case .custom: "A standalone challenge with its own check button."
        }
    }
}

struct SprintDay: Identifiable, Equatable {
    let date: String
    let dayNumber: Int
    let done: Bool
    let note: String?
    let isToday: Bool
    let isFuture: Bool

    var id: String { date }
}

struct SprintProgress {
    let sprint: Sprint
    let endDate: String
    let days: [SprintDay]
    let completedCount: Int
    let targetDays: Int
    let daysElapsed: Int
    let daysRemaining: Int
    let isPastEnd: Bool
    let targetReached: Bool
    let todayDay: SprintDay?

    var entriesWithNotes: [SprintDay] {
        days.filter { !($0.note?.trimmed.isEmpty ?? true) }.reversed()
    }

    var progressRatio: Double {
        guard targetDays > 0 else { return 0 }
        return min(1, Double(completedCount) / Double(targetDays))
    }

    func day(on date: String) -> SprintDay? {
        days.first { $0.date == date }
    }
}

enum Sprints {
    enum SprintError: LocalizedError, Equatable {
        case alreadyActive, emptyTitle, missingHabit

        var errorDescription: String? {
            switch self {
            case .alreadyActive: "Finish or end your current sprint before starting another — one focus at a time."
            case .emptyTitle: "Give your sprint a short name."
            case .missingHabit: "Pick a habit to track for this sprint."
            }
        }
    }

    static let presetDurations: [(days: Int, defaultTarget: Int, label: String)] = [
        (7, 6, "7 days"),
        (14, 12, "14 days"),
        (21, 18, "21 days"),
    ]

    static func loggedSet(for sprint: Sprint) -> Set<String> {
        Set(JSONText.strings(sprint.loggedDates))
    }

    static func notesMap(for sprint: Sprint) -> [String: String] {
        JSONText.decode([String: String].self, sprint.dailyNotes, default: [:])
    }

    static func progress(for sprint: Sprint, habits: [Habit], today: String, tz: String) -> SprintProgress {
        let duration = max(1, sprint.durationDays)
        let target = max(1, min(sprint.targetDays, duration))
        let start = sprint.startDate.isEmpty ? today : sprint.startDate
        let end = LocalDate.shift(start, by: duration - 1)
        let manual = loggedSet(for: sprint)
        let notes = notesMap(for: sprint)

        // Precompute per-day completion across the sprint window.
        var doneDates = Set<String>()
        switch sprint.kind {
        case SprintKind.custom.rawValue:
            doneDates = manual
        case SprintKind.habit.rawValue:
            if let uid = sprint.habitUid, let h = habits.first(where: { $0.uid == uid }) {
                for l in (h.logs ?? []) where l.isSuccess && l.date >= start && l.date <= end {
                    doneDates.insert(l.date)
                }
            }
            doneDates.formUnion(manual)
        case SprintKind.allHabits.rawValue:
            // A day counts when at least one habit was scheduled/due AND every scheduled habit succeeded.
            var scheduledCount: [String: Int] = [:]
            var successCount: [String: Int] = [:]
            for h in habits {
                let bounds = ScheduleBounds(h, tz: tz)
                let hits = Set((h.logs ?? []).filter(\.isSuccess).map(\.date))
                let resolved = ScheduleResolver.resolveRange(Schedule(h), from: start, to: end, hitDates: hits, bounds: bounds)
                for rd in resolved where rd.scheduled {
                    scheduledCount[rd.date, default: 0] += 1
                    if hits.contains(rd.date) {
                        successCount[rd.date, default: 0] += 1
                    }
                }
            }
            for (date, due) in scheduledCount where due > 0 && (successCount[date] ?? 0) >= due {
                doneDates.insert(date)
            }
            doneDates.formUnion(manual)
        default:
            doneDates = manual
        }

        var days: [SprintDay] = []
        days.reserveCapacity(duration)
        var elapsed = 0
        var remaining = 0
        for i in 0..<duration {
            let d = LocalDate.shift(start, by: i)
            let isFuture = d > today
            if !isFuture { elapsed += 1 }
            if d >= today { remaining += 1 }
            let note = notes[d]?.trimmed.nonEmpty
            days.append(SprintDay(
                date: d,
                dayNumber: i + 1,
                done: doneDates.contains(d),
                note: note,
                isToday: d == today,
                isFuture: isFuture
            ))
        }

        let completed = days.filter(\.done).count
        return SprintProgress(
            sprint: sprint,
            endDate: end,
            days: days,
            completedCount: completed,
            targetDays: target,
            daysElapsed: elapsed,
            daysRemaining: today > end ? 0 : remaining,
            isPastEnd: today > end,
            targetReached: completed >= target,
            todayDay: days.first(where: \.isToday)
        )
    }

    @discardableResult
    static func create(
        title: String,
        kind: SprintKind,
        habitUid: String?,
        durationDays: Int,
        targetDays: Int,
        reward: String?,
        today: String,
        ctx: ModelContext
    ) throws -> Sprint {
        let active = try ctx.fetch(FetchDescriptor<Sprint>(predicate: #Predicate { $0.status == "active" }))
        guard active.isEmpty else { throw SprintError.alreadyActive }
        let cleanTitle = title.trimmed
        guard !cleanTitle.isEmpty else { throw SprintError.emptyTitle }
        if kind == .habit, habitUid?.trimmed.nonEmpty == nil {
            throw SprintError.missingHabit
        }
        let duration = max(3, min(durationDays, 90))
        let target = max(1, min(targetDays, duration))
        let s = Sprint(
            title: cleanTitle,
            kind: kind.rawValue,
            habitUid: kind == .habit ? habitUid : nil,
            startDate: today,
            durationDays: duration,
            targetDays: target,
            reward: reward?.trimmed.nonEmpty
        )
        ctx.insert(s)
        try ctx.save()
        return s
    }

    /// Toggles a manual check-off on `date` (used by custom sprints). Returns the new done state.
    @discardableResult
    static func toggleLog(_ sprint: Sprint, date: String, ctx: ModelContext) throws -> Bool {
        var set = loggedSet(for: sprint)
        let nowDone: Bool
        if set.contains(date) {
            set.remove(date)
            nowDone = false
        } else {
            set.insert(date)
            nowDone = true
        }
        sprint.loggedDates = JSONText.encode(set.sorted())
        sprint.updatedAt = Date()
        try ctx.save()
        return nowDone
    }

    /// Saves or clears a journal entry for `date` on any sprint.
    static func setNote(_ sprint: Sprint, date: String, text: String, ctx: ModelContext) throws {
        var map = notesMap(for: sprint)
        if let clean = text.trimmed.nonEmpty {
            map[date] = clean
        } else {
            map.removeValue(forKey: date)
        }
        sprint.dailyNotes = JSONText.encode(map)
        sprint.updatedAt = Date()
        try ctx.save()
    }

    /// Marks the sprint completed or ended early, storing an optional closing reflection.
    static func finish(_ sprint: Sprint, completed: Bool, closingNote: String?, ctx: ModelContext) throws {
        sprint.status = completed ? "completed" : "ended"
        sprint.completedAt = Date()
        sprint.closingNote = closingNote?.trimmed.nonEmpty
        sprint.updatedAt = Date()
        try ctx.save()
    }

    static func delete(_ sprint: Sprint, ctx: ModelContext) throws {
        ctx.delete(sprint)
        try ctx.save()
    }
}
