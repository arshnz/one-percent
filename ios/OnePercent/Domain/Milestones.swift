import Foundation
import SwiftData

// Quiet Identity Milestones: rare, meaningful crossings computed directly from
// your habits, compound curve, and bounce-back recoveries — no fragile streaks,
// no XP grind, no noisy badges.

struct Milestone: Identifiable, Equatable, Hashable {
    enum Category: String, Hashable {
        case habitVotes
        case compound
        case resilience
    }

    let id: String
    let category: Category
    let title: String
    let subtitle: String
    let icon: String
    /// Local "YYYY-MM-DD" when this milestone was crossed (nil if not yet earned).
    let achievedDate: String?
    /// Habit uid for per-habit milestones so the UI can subtly echo its accent colour.
    let habitUid: String?
}

struct UpcomingMilestone: Identifiable, Equatable {
    let milestone: Milestone
    let progress: Double
    let remainingText: String

    var id: String { milestone.id }
}

struct HabitMilestoneStatus {
    struct Earned: Identifiable, Equatable {
        let count: Int
        let note: String
        let icon: String
        let date: String
        var id: Int { count }
    }

    struct Next: Identifiable, Equatable {
        let count: Int
        let note: String
        let icon: String
        let remaining: Int
        let progress: Double
        var id: Int { count }
    }

    let totalVotes: Int
    let earned: [Earned]
    let upcoming: [Next]
    var next: Next? { upcoming.first }
}

enum Milestones {
    static let seededSentinel = "__seeded__"

    private static let voteLevels: [(count: Int, note: String, icon: String)] = [
        (10, "Taking root", "leaf"),
        (25, "Becoming familiar", "sparkles"),
        (50, "Part of who you are", "flame"),
        (100, "A hundred votes cast", "star.fill"),
        (250, "Deeply wired", "crown"),
        (365, "A full year of votes", "trophy.fill"),
    ]

    /// Per-habit milestone breakdown: every vote threshold gained so far (with date)
    /// and all upcoming vote thresholds with progress.
    static func forHabit(_ h: Habit) -> HabitMilestoneStatus {
        let dates = Array(Set((h.logs ?? []).filter(\.isSuccess).map(\.date))).sorted()
        let total = dates.count
        var earned: [HabitMilestoneStatus.Earned] = []
        var upcoming: [HabitMilestoneStatus.Next] = []
        for level in voteLevels {
            if total >= level.count {
                earned.append(.init(count: level.count, note: level.note, icon: level.icon, date: dates[level.count - 1]))
            } else {
                upcoming.append(.init(
                    count: level.count,
                    note: level.note,
                    icon: level.icon,
                    remaining: level.count - total,
                    progress: min(1, Double(total) / Double(level.count))
                ))
            }
        }
        return HabitMilestoneStatus(totalVotes: total, earned: earned, upcoming: upcoming)
    }

    private static let compoundLevels: [(value: Double, label: String, note: String)] = [
        (1.5, "1.5× compound", "Compounding is visibly underway"),
        (2.0, "2× compound", "Twice the person you started as"),
        (3.0, "3× compound", "Momentum is doing the heavy lifting"),
        (5.0, "5× compound", "Quiet consistency, unmistakable results"),
        (10.0, "10× compound", "An order of magnitude of showing up"),
        (20.0, "20× compound", "Rare discipline, zero streaks required"),
        (37.8, "37.8× compound", "The full 1.01^365 year — lived"),
    ]

    private static let bounceLevels: [(count: Int, note: String)] = [
        (3, "Never missed twice, three times over"),
        (5, "Resilience is becoming your default"),
        (10, "Ten comebacks — bad days don’t stop you"),
        (25, "Twenty-five bounce-backs — unshakeable"),
        (50, "Fifty recoveries — proof of identity"),
    ]

    static func compute(habits: [Habit], data: MomentumData, upcomingLimit: Int = 10) -> (earned: [Milestone], nextUp: [UpcomingMilestone]) {
        var earned: [Milestone] = []
        var candidates: [(sortGap: Double, item: UpcomingMilestone)] = []

        // 1. Per-habit vote milestones (counts distinct dates with a successful vote).
        for h in habits where h.archivedAt == nil || h.masteredAt != nil {
            let name = h.action?.trimmed.nonEmpty.map { $0.prefix(1).uppercased() + $0.dropFirst() }
                ?? TodayState.shortName(h.title)
            let dates = Array(Set((h.logs ?? []).filter(\.isSuccess).map(\.date))).sorted()
            let total = dates.count
            var addedForHabit = 0
            for level in voteLevels {
                let m = Milestone(
                    id: "habit:\(h.uid):votes:\(level.count)",
                    category: .habitVotes,
                    title: "\(level.count) votes · \(name)",
                    subtitle: level.note,
                    icon: level.icon,
                    achievedDate: total >= level.count ? dates[level.count - 1] : nil,
                    habitUid: h.uid
                )
                if total >= level.count {
                    earned.append(m)
                } else if h.archivedAt == nil && h.pausedAt == nil && addedForHabit < 2 {
                    let gap = level.count - total
                    let item = UpcomingMilestone(
                        milestone: m,
                        progress: Double(total) / Double(level.count),
                        remainingText: "\(gap) \(gap == 1 ? "vote" : "votes") to go"
                    )
                    candidates.append((Double(gap), item))
                    addedForHabit += 1
                }
            }
        }

        // 2. Compound curve milestones (collect all upcoming levels so the top 10 stays full).
        let series = Compound.progressSeries(data.curveHabits).actual
        let currentMultiplier = series.last?.value ?? 1.0
        for level in compoundLevels {
            if let hit = series.first(where: { $0.value >= level.value }) {
                earned.append(Milestone(
                    id: "compound:\(level.label)",
                    category: .compound,
                    title: level.label,
                    subtitle: level.note,
                    icon: "chart.line.uptrend.xyaxis",
                    achievedDate: hit.date,
                    habitUid: nil
                ))
            } else {
                let diff = max(0.01, level.value - currentMultiplier)
                let progress = min(1, max(0, (currentMultiplier - 1.0) / max(0.01, level.value - 1.0)))
                // Estimate remaining active days using log(target/current)/log(1.01) for fair sorting alongside vote gaps.
                let approxDays = max(1, log(level.value / max(1.0, currentMultiplier)) / log(1.01))
                let item = UpcomingMilestone(
                    milestone: Milestone(
                        id: "compound:\(level.label)",
                        category: .compound,
                        title: level.label,
                        subtitle: level.note,
                        icon: "chart.line.uptrend.xyaxis",
                        achievedDate: nil,
                        habitUid: nil
                    ),
                    progress: progress,
                    remainingText: "\(String(format: "%.1f×", diff)) away"
                )
                candidates.append((approxDays, item))
            }
        }

        // 3. Resilience ("Never missed twice" bounce-back) milestones.
        let recoveryDates = data.trajectory
            .flatMap { $0.contributions.filter(\.wasSavedMiss).map(\.date) }
            .sorted()
        let totalRecoveries = max(data.totalRecoveries, recoveryDates.count)
        for level in bounceLevels {
            let date: String? = {
                guard totalRecoveries >= level.count else { return nil }
                if recoveryDates.count >= level.count { return recoveryDates[level.count - 1] }
                return recoveryDates.last
            }()
            let m = Milestone(
                id: "resilience:\(level.count)",
                category: .resilience,
                title: "\(level.count) bounce-backs",
                subtitle: level.note,
                icon: "shield.checkered",
                achievedDate: date,
                habitUid: nil
            )
            if totalRecoveries >= level.count {
                earned.append(m)
            } else {
                let gap = level.count - totalRecoveries
                let item = UpcomingMilestone(
                    milestone: m,
                    progress: Double(totalRecoveries) / Double(level.count),
                    remainingText: "\(gap) more \(gap == 1 ? "recovery" : "recoveries")"
                )
                // Scale bounce-back gap slightly so 1–2 recoveries away appear near the top.
                candidates.append((Double(gap) * 3.0, item))
            }
        }

        // Newest achieved milestones first; upcoming sorted closest-to-crossing first, capped at 10.
        earned.sort { ($0.achievedDate ?? "") > ($1.achievedDate ?? "") }
        let nextUp = candidates
            .sorted { a, b in
                if abs(a.item.progress - b.item.progress) > 0.15 { return a.item.progress > b.item.progress }
                if a.sortGap != b.sortGap { return a.sortGap < b.sortGap }
                return a.item.milestone.title < b.item.milestone.title
            }
            .prefix(upcomingLimit)
            .map(\.item)
        return (earned, Array(nextUp))
    }

    /// Returns any milestones newly crossed since the last check, marking them
    /// celebrated on `profile`. On the very first check, pre-existing historical
    /// milestones are silently seeded so the user isn't flooded on day one.
    static func checkNewlyEarned(profile: Profile?, earned: [Milestone], ctx: ModelContext) -> [Milestone] {
        guard let profile else { return [] }
        var seen = Set(JSONText.strings(profile.celebratedMilestones))
        if !seen.contains(seededSentinel) {
            seen.insert(seededSentinel)
            for m in earned { seen.insert(m.id) }
            profile.celebratedMilestones = JSONText.encode(seen.sorted())
            try? ctx.save()
            return []
        }
        let fresh = earned.filter { !seen.contains($0.id) }
        guard !fresh.isEmpty else { return [] }
        for m in fresh { seen.insert(m.id) }
        profile.celebratedMilestones = JSONText.encode(seen.sorted())
        try? ctx.save()
        return fresh
    }
}
