import Foundation

// Momentum aggregates — a port of GET /momentum in server/src/routes/momentum.ts.
// No streaks, ever.

struct MomentumData {
    struct Consistency: Equatable {
        let rhythm: Int
        let anchoring: Int?
        let consistency: Int
    }

    struct Cell: Equatable {
        let date: String
        let count: Int
        let wasSavedMiss: Bool
        let status: String?
        let scheduled: Bool
        let missReasons: [String]?
    }

    struct Obstacle: Equatable, Hashable {
        let reason: String
        let count: Int
    }

    struct PhaseStep: Equatable {
        let phaseNumber: Int
        let targetCount: Int
        let status: String
        let graduatedAt: Date?
    }

    struct HabitTrajectory: Identifiable {
        let habit: Habit
        let consistency: Consistency
        let contributions: [Cell]
        let topObstacles: [Obstacle]
        let missPattern: String?
        let setbackObstacles: [String]
        let phases: [PhaseStep]

        var id: String { habit.uid }
        var paused: Bool { habit.pausedAt != nil }

        var curveHabit: Compound.CurveHabit {
            Compound.CurveHabit(
                contributions: contributions.map { Compound.GridCell(date: $0.date, count: $0.count, scheduled: $0.scheduled) },
                createdAt: habit.createdAt, pausedAt: habit.pausedAt, archivedAt: habit.archivedAt
            )
        }
    }

    struct AutomaticityPoint: Equatable {
        let habitUid: String
        let mean: Double
        let passed: Bool
        let createdAt: Date
    }

    let totalVotes: Int
    let totalRecoveries: Int
    let consistency: Consistency
    let automaticity: [AutomaticityPoint]
    let weeklyRatings: [(weekOf: String, rating: Int)]
    let ratio: (successes: Int, expected: Int, pct: Int, windowDays: Int)
    /// A year of workspace-wide vote counts per day.
    let contributions: [(date: String, count: Int)]
    let trajectory: [HabitTrajectory]
    /// Archived habits feed the curve only — their earned days are permanent.
    let archived: [Compound.CurveHabit]
    let habitCount: Int
    let topObstacle: Obstacle?

    /// The compound curve's input: live and archived habits alike.
    var curveHabits: [Compound.CurveHabit] { trajectory.map(\.curveHabit) + archived }

    var scheduleSummaries: [Compound.ScheduleSummary] {
        trajectory.map { .init(paused: $0.paused, schedule: Schedule($0.habit)) }
    }
}

enum Momentum {
    static let window = 30
    static let gridDays = 365
    static let rhythmHalfLife = 14.0
    static let rhythmLookback = 60
    private static let day: TimeInterval = 86_400
    private static let weekdayPlural = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]

    /// Time of day as a 0–1 fraction in the user's time zone.
    static func hourFraction(_ d: Date, tz: String) -> Double {
        // (h + m/60) / 24, in that order, so the float matches the web's bit for bit.
        let mins = LocalDate.minutesOfDay(d, tz: tz)
        return (Double(mins / 60) + Double(mins % 60) / 60) / 24
    }

    /// Recency-weighted adherence to scheduled days (half-life 14 days), 0–100.
    /// Pass `includeUnloggedToday: false` for live UI so an unlogged morning
    /// doesn't immediately depress the user's score before they've had a chance to act.
    static func rhythm(scheduledOn: [String: Bool], hits: Set<String>, tz: String, now: Date, includeUnloggedToday: Bool = true) -> Int {
        var wsum = 0.0, hit = 0.0
        for i in 0..<rhythmLookback {
            let ds = LocalDate.of(now.addingTimeInterval(-Double(i) * day), tz: tz)
            guard scheduledOn[ds] == true else { continue }
            if i == 0 && !includeUnloggedToday && !hits.contains(ds) { continue }
            let w = pow(0.5, Double(i) / rhythmHalfLife)
            wsum += w
            if hits.contains(ds) { hit += w }
        }
        return wsum > 0 ? Int((hit / wsum * 100).rounded()) : 0
    }

    /// How tightly reps cluster at one time of day: the mean resultant length
    /// of the circular distribution (handles the midnight wrap). Nil under 3 reps.
    static func anchoring(_ fractions: [Double]) -> Int? {
        guard fractions.count >= 3 else { return nil }
        var sx = 0.0, sy = 0.0
        for f in fractions {
            sx += cos(f * 2 * .pi)
            sy += sin(f * 2 * .pi)
        }
        return Int((sqrt(sx * sx + sy * sy) / Double(fractions.count) * 100).rounded())
    }

    /// Most frequent first; ties keep first-seen order, as JS's stable sort did.
    private static func countTop(_ order: [String], _ counts: [String: Int], _ top: Int) -> [MomentumData.Obstacle] {
        order.enumerated()
            .sorted { a, b in counts[a.element]! != counts[b.element]! ? counts[a.element]! > counts[b.element]! : a.offset < b.offset }
            .prefix(top)
            .map { MomentumData.Obstacle(reason: $0.element, count: counts[$0.element]!) }
    }

    static func compute(habits all: [Habit], checkIns: [CheckIn], now: Date, tz: String, includeUnloggedToday: Bool = true) -> MomentumData {
        let habits = all.filter { $0.archivedAt == nil }.sorted { $0.createdAt < $1.createdAt }
        let logsOf = { (h: Habit) in (h.logs ?? []).sorted { $0.date != $1.date ? $0.date < $1.date : $0.createdAt < $1.createdAt } }

        var totalVotes = 0
        var countsByDate: [String: Int] = [:]
        for h in habits {
            for l in logsOf(h) where l.isSuccess {
                totalVotes += 1
                countsByDate[l.date, default: 0] += 1
            }
        }
        // A habit in the Hall of Fame still earned every one of its votes.
        for h in all where h.masteredAt != nil {
            totalVotes += (h.logs ?? []).filter(\.isSuccess).count
        }

        let windowDates = (0..<window).map { LocalDate.of(now.addingTimeInterval(-Double($0) * day), tz: tz) }
        let windowSet = Set(windowDates)
        let windowSuccesses = habits.flatMap(logsOf).filter { $0.isSuccess && windowSet.contains($0.date) }.count
        let contributions = (0..<gridDays).reversed().map { i -> (date: String, count: Int) in
            let ds = LocalDate.of(now.addingTimeInterval(-Double(i) * day), tz: tz)
            return (ds, countsByDate[ds] ?? 0)
        }

        let day90 = LocalDate.of(now.addingTimeInterval(-90 * day), tz: tz)
        let day30 = LocalDate.of(now.addingTimeInterval(-30 * day), tz: tz)
        let endStr = LocalDate.of(now, tz: tz)
        let yearAgo = LocalDate.of(now.addingTimeInterval(-Double(gridDays - 1) * day), tz: tz)

        var workspaceOrder: [String] = []
        var workspaceCounts: [String: Int] = [:]
        var expected = 0
        var totalRecoveries = 0
        var trajectory: [MomentumData.HabitTrajectory] = []

        for h in habits {
            let logs = logsOf(h)
            let sched = Schedule(h)
            let created = LocalDate.of(h.createdAt, tz: tz)
            let success = logs.filter(\.isSuccess)
            let hits = Set(success.map(\.date))
            var statusOn: [String: String] = [:]
            for l in success { statusOn[l.date] = l.status }

            // "What got in the way" — miss days with recorded reasons.
            var reasonByDate: [String: [String]] = [:]
            var reasonDates: [String] = []
            for l in logs where l.status == "miss" {
                let reasons = JSONText.strings(l.missReasons)
                guard !reasons.isEmpty else { continue }
                if reasonByDate[l.date] == nil { reasonDates.append(l.date) }
                reasonByDate[l.date] = reasons
                if l.date >= day30 {
                    for r in reasons {
                        if workspaceCounts[r] == nil { workspaceOrder.append(r) }
                        workspaceCounts[r, default: 0] += 1
                    }
                }
            }

            let bounds = ScheduleBounds(createdOn: created, pausedOn: h.pausedAt.map { LocalDate.of($0, tz: tz) })
            let resolved = ScheduleResolver.resolveRange(sched, from: min(created, yearAgo), to: endStr, hitDates: hits, bounds: bounds)
            let scheduledOn = Dictionary(resolved.map { ($0.date, $0.scheduled) }, uniquingKeysWith: { a, _ in a })
            expected += windowDates.filter { scheduledOn[$0] == true }.count

            let r = rhythm(scheduledOn: scheduledOn, hits: hits, tz: tz, now: now, includeUnloggedToday: includeUnloggedToday)
            let a = anchoring(success.map { hourFraction($0.createdAt, tz: tz) })
            let consistency = MomentumData.Consistency(
                rhythm: r, anchoring: a, consistency: a.map { Int((0.6 * Double(r) + 0.4 * Double($0)).rounded()) } ?? r
            )

            // Saved miss: a scheduled day you skipped but came back to on the
            // very next one you owed.
            let scheduledDates = resolved.filter(\.scheduled).map(\.date)
            var saved = Set<String>()
            for (curr, next) in zip(scheduledDates, scheduledDates.dropFirst()) where !hits.contains(curr) && hits.contains(next) {
                saved.insert(curr)
                totalRecoveries += 1
            }

            var obstacleOrder: [String] = []
            var obstacleCounts: [String: Int] = [:]
            for ds in reasonDates where ds >= day90 {
                for reason in reasonByDate[ds]! {
                    if obstacleCounts[reason] == nil { obstacleOrder.append(reason) }
                    obstacleCounts[reason, default: 0] += 1
                }
            }

            // Name a weekday that carries at least half the misses (min 3).
            // Skipped for weekly quotas: the tail rule would always "find" Sunday.
            var missPattern: String?
            if case .days = sched {
                var order: [Int] = []
                var byWeekday: [Int: Int] = [:]
                var total = 0
                for ds in scheduledDates where ds >= day90 && ds < endStr && !hits.contains(ds) {
                    let wd = LocalDate.weekday(ds)
                    if byWeekday[wd] == nil { order.append(wd) }
                    byWeekday[wd, default: 0] += 1
                    total += 1
                }
                if total >= 3 {
                    let top = order.enumerated().sorted { x, y in
                        byWeekday[x.element]! != byWeekday[y.element]! ? byWeekday[x.element]! > byWeekday[y.element]! : x.offset < y.offset
                    }[0].element
                    if Double(byWeekday[top]!) / Double(total) >= 0.5 {
                        missPattern = "Most misses land on \(weekdayPlural[top])."
                    }
                }
            }

            trajectory.append(MomentumData.HabitTrajectory(
                habit: h,
                consistency: consistency,
                contributions: resolved.map {
                    MomentumData.Cell(
                        date: $0.date, count: hits.contains($0.date) ? 1 : 0, wasSavedMiss: saved.contains($0.date),
                        status: statusOn[$0.date], scheduled: $0.scheduled, missReasons: reasonByDate[$0.date]
                    )
                },
                topObstacles: countTop(obstacleOrder, obstacleCounts, 4),
                missPattern: missPattern,
                setbackObstacles: h.setbackPlanList.map(\.obstacle).filter { !$0.isEmpty },
                phases: h.sortedPhases.map {
                    MomentumData.PhaseStep(phaseNumber: $0.phaseNumber, targetCount: $0.targetCount, status: $0.status, graduatedAt: $0.graduatedAt)
                }
            ))
        }

        // Paused habits are resting — they stay out of the headline average.
        let running = trajectory.filter { !$0.paused }.map(\.consistency)
        let mean = { (xs: [Int]) in Int((Double(xs.reduce(0, +)) / Double(xs.count)).rounded()) }
        let anchored = running.compactMap(\.anchoring)
        let overall = running.isEmpty
            ? MomentumData.Consistency(rhythm: 0, anchoring: nil, consistency: 0)
            : MomentumData.Consistency(rhythm: mean(running.map(\.rhythm)), anchoring: anchored.isEmpty ? nil : mean(anchored), consistency: mean(running.map(\.consistency)))

        let liveUids = Set(habits.map(\.uid))
        let automaticity = habits.flatMap { $0.checks ?? [] }
            .filter { $0.habit.map { liveUids.contains($0.uid) } ?? false }
            .sorted { $0.createdAt < $1.createdAt }
            .map { MomentumData.AutomaticityPoint(habitUid: $0.habit!.uid, mean: $0.mean, passed: $0.passed, createdAt: $0.createdAt) }

        let ratings = checkIns.compactMap { c in c.rating.map { (weekOf: c.weekOf, rating: $0) } }
            .sorted { $0.weekOf > $1.weekOf }.prefix(26).reversed()

        let archived = all.filter { $0.archivedAt != nil }.sorted { $0.createdAt < $1.createdAt }.map { h -> Compound.CurveHabit in
            let created = LocalDate.of(h.createdAt, tz: tz)
            let archivedOn = LocalDate.of(h.archivedAt!, tz: tz)
            let hits = Set((h.logs ?? []).filter(\.isSuccess).map(\.date))
            let bounds = ScheduleBounds(createdOn: created, pausedOn: h.pausedAt.map { LocalDate.of($0, tz: tz) }, archivedOn: archivedOn)
            let grid = ScheduleResolver.resolveRange(Schedule(h), from: created, to: archivedOn, hitDates: hits, bounds: bounds).map {
                Compound.GridCell(date: $0.date, count: hits.contains($0.date) ? 1 : 0, scheduled: $0.scheduled)
            }
            return Compound.CurveHabit(contributions: grid, createdAt: h.createdAt, pausedAt: h.pausedAt, archivedAt: h.archivedAt)
        }

        return MomentumData(
            totalVotes: totalVotes,
            totalRecoveries: totalRecoveries,
            consistency: overall,
            automaticity: automaticity,
            weeklyRatings: Array(ratings),
            ratio: (windowSuccesses, expected, expected > 0 ? Int((Double(min(windowSuccesses, expected)) / Double(expected) * 100).rounded()) : 0, window),
            contributions: contributions,
            trajectory: trajectory,
            archived: archived,
            habitCount: habits.count,
            topObstacle: countTop(workspaceOrder, workspaceCounts, 1).first
        )
    }
}

// MARK: - Objective Consistency & Real Cumulative Output

struct RealConsistencySummary: Equatable {
    let weekDone: Int
    let weekTarget: Int
    let last30Done: Int
    let last30Scheduled: Int
    let last30Pct: Int?
    /// Plain percentage-point delta vs. the prior 30-day window (days 31–60 ago), when enough prior data exists.
    let delta30Pct: Int?

    var weekRemaining: Int { max(0, weekTarget - weekDone) }
}

enum RealConsistency {
    /// Objective, verifiable consistency across active (non-paused, non-archived) habits:
    /// - Current Mon–Sun week done vs. full week target
    /// - Plain last-30-days hit rate (done ÷ scheduled, excluding unlogged today) + delta vs. prior 30 days.
    static func summary(habits all: [Habit], now: Date, tz: String) -> RealConsistencySummary {
        let active = all.filter { $0.archivedAt == nil && $0.pausedAt == nil }
        let today = LocalDate.of(now, tz: tz)
        let weekDates = ScheduleResolver.weekDates(of: today)
        let d30From = LocalDate.shift(today, by: -29)
        let d60From = LocalDate.shift(today, by: -59)
        let d31To = LocalDate.shift(today, by: -30)

        var weekDone = 0, weekTarget = 0
        var last30Done = 0, last30Scheduled = 0
        var prior30Done = 0, prior30Scheduled = 0

        for h in active {
            let sched = Schedule(h)
            let bounds = ScheduleBounds(h, tz: tz)
            let logs = h.logs ?? []
            let hits = Set(logs.filter(\.isSuccess).map(\.date))
            let loggedToday = logs.contains { $0.date == today }

            // 1. This week (Mon–Sun)
            switch sched {
            case .weekly(let rawQuota):
                let eligible = weekDates.filter(bounds.eligible)
                let target = min(rawQuota, eligible.count)
                let done = eligible.filter(hits.contains).count
                weekTarget += target
                weekDone += min(done, target)
            case .days(let days):
                for d in weekDates where bounds.eligible(d) && days.contains(LocalDate.weekday(d)) {
                    weekTarget += 1
                    if hits.contains(d) { weekDone += 1 }
                }
            }

            // 2. Last 30 days (plain done ÷ scheduled, skipping unlogged today)
            let recent = ScheduleResolver.resolveRange(sched, from: d30From, to: today, hitDates: hits, bounds: bounds)
            for rd in recent where rd.scheduled {
                if rd.date == today && !loggedToday { continue }
                last30Scheduled += 1
                if hits.contains(rd.date) { last30Done += 1 }
            }

            // 3. Prior 30 days (days -59...-30) for honest trend comparison
            let prior = ScheduleResolver.resolveRange(sched, from: d60From, to: d31To, hitDates: hits, bounds: bounds)
            for rd in prior where rd.scheduled {
                prior30Scheduled += 1
                if hits.contains(rd.date) { prior30Done += 1 }
            }
        }

        let last30Pct = last30Scheduled > 0
            ? Int((Double(min(last30Done, last30Scheduled)) / Double(last30Scheduled) * 100).rounded())
            : nil
        let prior30Pct = prior30Scheduled >= 5
            ? Int((Double(min(prior30Done, prior30Scheduled)) / Double(prior30Scheduled) * 100).rounded())
            : nil
        let delta = (last30Pct != nil && prior30Pct != nil) ? (last30Pct! - prior30Pct!) : nil

        return RealConsistencySummary(
            weekDone: weekDone,
            weekTarget: weekTarget,
            last30Done: last30Done,
            last30Scheduled: last30Scheduled,
            last30Pct: last30Pct,
            delta30Pct: delta
        )
    }

    /// Plain hit rate (done ÷ scheduled) for a habit's displayed heatmap slice, skipping unlogged today.
    static func rangeRate(cells: [MomentumData.Cell], today: String) -> (done: Int, scheduled: Int, pct: Int?) {
        var done = 0, scheduled = 0
        for c in cells {
            let isUnloggedToday = c.date == today && c.count == 0 && c.status == nil
            if c.scheduled && !isUnloggedToday { scheduled += 1 }
            if c.count > 0 { done += 1 }
        }
        let pct = scheduled > 0 ? Int((Double(min(done, scheduled)) / Double(scheduled) * 100).rounded()) : nil
        return (done, scheduled, pct)
    }
}

/// Calculates real cumulative output banked from logged votes (e.g. "4h 20m", "240 pages",
/// "42 km", or "avg 1.2/day" for taper habits) using each log's active phase target.
enum HabitOutput {
    enum Kind: Equatable {
        case minutes
        case km
        case miles
        case meters
        case pages
        case steps
        case reps
        case words
        case glasses
        case litres
        case custom(String)

        var canonicalKey: String {
            switch self {
            case .minutes: "minutes"
            case .km: "km"
            case .miles: "miles"
            case .meters: "meters"
            case .pages: "pages"
            case .steps: "steps"
            case .reps: "reps"
            case .words: "words"
            case .glasses: "glasses"
            case .litres: "litres"
            case .custom(let s): "custom:\(s)"
            }
        }
    }

    struct ParsedAmount: Equatable {
        let value: Double
        let kind: Kind
    }

    /// Extracts a measurable quantity + unit from a phase target or fail-safe action string.
    static func parse(_ text: String) -> ParsedAmount? {
        let s = text.trimmed.lowercased()
        guard !s.isEmpty else { return nil }
        // Match a number followed by optional whitespace and a unit word (e.g. "10 minutes", "1.5h", "3 km", "20 push-ups").
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|[^0-9.])(\d+(?:\.\d+)?)\s*([a-zA-Z][a-zA-Z\-]*)"#),
              let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let numRange = Range(match.range(at: 1), in: s),
              let unitRange = Range(match.range(at: 2), in: s),
              let rawNum = Double(s[numRange]), rawNum > 0
        else { return nil }

        let unit = String(s[unitRange])
        switch unit {
        case "h", "hr", "hrs", "hour", "hours":
            return ParsedAmount(value: rawNum * 60.0, kind: .minutes)
        case "m", "min", "mins", "minute", "minutes":
            return ParsedAmount(value: rawNum, kind: .minutes)
        case "km", "kms", "kilometer", "kilometers", "kilometre", "kilometres":
            return ParsedAmount(value: rawNum, kind: .km)
        case "mi", "mile", "miles":
            return ParsedAmount(value: rawNum, kind: .miles)
        case "meter", "meters", "metre", "metres":
            return ParsedAmount(value: rawNum, kind: .meters)
        case "page", "pages", "pg", "pgs":
            return ParsedAmount(value: rawNum, kind: .pages)
        case "step", "steps":
            return ParsedAmount(value: rawNum, kind: .steps)
        case "rep", "reps":
            return ParsedAmount(value: rawNum, kind: .reps)
        case "word", "words":
            return ParsedAmount(value: rawNum, kind: .words)
        case "glass", "glasses", "cup", "cups":
            return ParsedAmount(value: rawNum, kind: .glasses)
        case "l", "liter", "liters", "litre", "litres":
            return ParsedAmount(value: rawNum, kind: .litres)
        case "pushup", "pushups", "push-up", "push-ups",
             "pullup", "pullups", "pull-up", "pull-ups",
             "squat", "squats", "chapter", "chapters", "set", "sets",
             "lap", "laps", "round", "rounds", "breath", "breaths":
            let stem = unit.hasSuffix("s") ? unit : unit + "s"
            return ParsedAmount(value: rawNum, kind: .custom(stem))
        default:
            return nil
        }
    }

    static func format(_ total: Double, kind: Kind) -> String {
        switch kind {
        case .minutes:
            let mins = Int(total.rounded())
            if mins < 60 { return "\(mins)m" }
            let h = mins / 60, m = mins % 60
            return m == 0 ? "\(h)h" : "\(h)h \(m)m"
        case .km:
            return "\(formatNumber(total)) km"
        case .miles:
            return "\(formatNumber(total)) mi"
        case .meters:
            if total >= 1000 { return "\(formatNumber(total / 1000)) km" }
            return "\(Int(total.rounded())) m"
        case .pages:
            return "\(Int(total.rounded())) \(Int(total.rounded()) == 1 ? "page" : "pages")"
        case .steps:
            let n = Int(total.rounded())
            if n >= 10_000 { return String(format: "%.1fk steps", Double(n) / 1000.0) }
            return "\(n.formatted()) steps"
        case .reps:
            return "\(Int(total.rounded())) reps"
        case .words:
            let n = Int(total.rounded())
            if n >= 10_000 { return String(format: "%.1fk words", Double(n) / 1000.0) }
            return "\(n.formatted()) words"
        case .glasses:
            return "\(Int(total.rounded())) glasses"
        case .litres:
            return "\(formatNumber(total)) L"
        case .custom(let unit):
            return "\(Int(total.rounded())) \(unit)"
        }
    }

    private static func formatNumber(_ v: Double) -> String {
        let rounded = (v * 10).rounded() / 10
        return rounded.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(rounded))" : String(format: "%.1f", rounded)
    }

    /// Real cumulative output for `habit` across optional inclusive `[from...to]` dates.
    /// Returns `nil` when the habit has no measurable numeric unit (e.g. "Wind-down routine").
    static func summary(for habit: Habit, from: String? = nil, to: String? = nil) -> String? {
        let allLogs = (habit.logs ?? []).filter { l in
            if let from, l.date < from { return false }
            if let to, l.date > to { return false }
            return true
        }

        // Taper habits: show actual daily average logged instead of a sum.
        if habit.kind == "break" && habit.breakMode == "taper" {
            let counts = allLogs.compactMap(\.quantity)
            guard counts.count >= 2 else { return nil }
            let avg = Double(counts.reduce(0, +)) / Double(counts.count)
            return "avg \(formatNumber(avg))/day"
        }

        // Deduplicate by date (prefer "target" over "failsafe").
        var byDate: [String: HabitLog] = [:]
        for l in allLogs where l.isSuccess {
            if let existing = byDate[l.date], existing.status == "target" { continue }
            byDate[l.date] = l
        }

        let fallbackTarget = habit.activePhase?.targetText ?? habit.sortedPhases.last?.targetText ?? ""
        var totalsByKind: [String: (kind: Kind, sum: Double, count: Int)] = [:]

        for l in byDate.values {
            let text = l.status == "failsafe" ? habit.failSafeAction : (l.phase?.targetText ?? fallbackTarget)
            guard let parsed = parse(text) else { continue }
            let key = parsed.kind.canonicalKey
            var cur = totalsByKind[key] ?? (parsed.kind, 0, 0)
            cur.sum += parsed.value
            cur.count += 1
            totalsByKind[key] = cur
        }

        guard let best = totalsByKind.values.max(by: { $0.count < $1.count }), best.sum > 0 else {
            return nil
        }
        return format(best.sum, kind: best.kind)
    }
}

// MARK: - Real-World 12-Month Trajectory & Milestone ETAs

enum ForecastPace: String, CaseIterable, Identifiable {
    case current = "current"
    case plusOne = "plus_one"
    case ideal = "ideal"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .current: "Current pace"
        case .plusOne: "+1 day / wk"
        case .ideal: "Every due day"
        }
    }
}

struct HabitForecastRow: Identifiable {
    let habit: Habit
    let title: String
    let breaking: Bool
    let scheduledPerWeek: Double
    let currentDaysPerWeek: Double
    let projectedDaysPerWeek: Double
    let projectedYearSessions: Int
    /// Real-world 12-month output (e.g. "43h", "2,600 pages (~10 books)", "390 km", or "260 days").
    let headlineOutput: String
    /// Tangible extra output vs. current pace (e.g. "+17h", "+52 days"), nil on `.current` or when 0.
    let upsideText: String?

    var id: String { habit.uid }
}

struct MilestoneETARow: Identifiable {
    let habit: Habit
    let title: String
    let milestoneCount: Int
    let milestoneNote: String
    let icon: String
    let remainingVotes: Int
    /// Projected local "YYYY-MM-DD" arrival date (nil if projected pace is 0).
    let etaDate: String?
    /// Days until arrival at the selected pace.
    let daysFromNow: Int?
    /// How many calendar days sooner this arrives compared to `.current` pace (when > 0).
    let daysSooner: Int?

    var id: String { "\(habit.uid)-\(milestoneCount)" }
}

struct TrajectoryForecast {
    let pace: ForecastPace
    let habits: [HabitForecastRow]
    let milestoneETAs: [MilestoneETARow]

    static func build(habits all: [Habit], now: Date, tz: String, pace: ForecastPace) -> TrajectoryForecast {
        let active = all.filter { $0.archivedAt == nil && $0.pausedAt == nil }
            .sorted { $0.createdAt < $1.createdAt }
        let today = LocalDate.of(now, tz: tz)
        let d30From = LocalDate.shift(today, by: -29)

        var rows: [HabitForecastRow] = []
        var etas: [MilestoneETARow] = []

        for h in active {
            let title = h.action?.trimmed.nonEmpty.map { $0.prefix(1).uppercased() + $0.dropFirst() }
                ?? TodayState.shortName(h.title)
            let breaking = h.kind == "break"
            let sched = Schedule(h)
            let scheduledPerWeek: Double = {
                switch sched {
                case .weekly(let q): return Double(max(1, q))
                case .days(let d): return Double(max(1, d.count))
                }
            }()

            let bounds = ScheduleBounds(h, tz: tz)
            let logs = h.logs ?? []
            let hits = Set(logs.filter(\.isSuccess).map(\.date))
            let loggedToday = logs.contains { $0.date == today }
            let recent = ScheduleResolver.resolveRange(sched, from: d30From, to: today, hitDates: hits, bounds: bounds)

            var done30 = 0, sched30 = 0
            for rd in recent where rd.scheduled {
                if rd.date == today && !loggedToday { continue }
                sched30 += 1
                if hits.contains(rd.date) { done30 += 1 }
            }

            let currentRate = sched30 > 0 ? min(1.0, Double(done30) / Double(sched30)) : 0
            let currentPerWeek = currentRate * scheduledPerWeek
            let projectedPerWeek: Double = {
                switch pace {
                case .current: return currentPerWeek
                case .plusOne: return min(scheduledPerWeek, currentPerWeek + 1.0)
                case .ideal: return scheduledPerWeek
                }
            }()

            let currentSessions = Int((currentPerWeek * 52.0).rounded())
            let projectedSessions = Int((projectedPerWeek * 52.0).rounded())
            let extraSessions = max(0, projectedSessions - currentSessions)

            let targetText = h.activePhase?.targetText ?? h.sortedPhases.last?.targetText ?? ""
            let parsed = (breaking && h.breakMode == "taper") ? nil : HabitOutput.parse(targetText)

            let headline = formatYearOutput(sessions: projectedSessions, parsed: parsed, breaking: breaking)
            let upside: String? = {
                guard pace != .current, extraSessions > 0 else { return nil }
                if let p = parsed {
                    let delta = Double(extraSessions) * p.value
                    return "+\(HabitOutput.format(delta, kind: p.kind))"
                }
                return "+\(extraSessions) \(extraSessions == 1 ? "day" : "days")"
            }()

            rows.append(HabitForecastRow(
                habit: h,
                title: title,
                breaking: breaking,
                scheduledPerWeek: scheduledPerWeek,
                currentDaysPerWeek: currentPerWeek,
                projectedDaysPerWeek: projectedPerWeek,
                projectedYearSessions: projectedSessions,
                headlineOutput: headline,
                upsideText: upside
            ))

            if let next = Milestones.forHabit(h).next {
                let projDays: Int? = projectedPerWeek > 0.05
                    ? max(1, Int(ceil(Double(next.remaining) / (projectedPerWeek / 7.0))))
                    : nil
                let curDays: Int? = currentPerWeek > 0.05
                    ? max(1, Int(ceil(Double(next.remaining) / (currentPerWeek / 7.0))))
                    : nil
                let sooner: Int? = {
                    guard pace != .current, let p = projDays, let c = curDays, c - p >= 2 else { return nil }
                    return c - p
                }()
                etas.append(MilestoneETARow(
                    habit: h,
                    title: title,
                    milestoneCount: next.count,
                    milestoneNote: next.note,
                    icon: next.icon,
                    remainingVotes: next.remaining,
                    etaDate: projDays.map { LocalDate.shift(today, by: $0) },
                    daysFromNow: projDays,
                    daysSooner: sooner
                ))
            }
        }

        // Sort milestone ETAs soonest-arriving first (with paused/0-pace at the end).
        etas.sort { a, b in
            switch (a.daysFromNow, b.daysFromNow) {
            case let (da?, db?): return da < db
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.remainingVotes < b.remainingVotes
            }
        }

        return TrajectoryForecast(pace: pace, habits: rows, milestoneETAs: etas)
    }

    private static func formatYearOutput(sessions: Int, parsed: HabitOutput.ParsedAmount?, breaking: Bool) -> String {
        guard sessions > 0 else { return "0 days" }
        if let p = parsed {
            let total = Double(sessions) * p.value
            let base = HabitOutput.format(total, kind: p.kind)
            if p.kind == .pages, total >= 250 {
                let books = Int((total / 250.0).rounded())
                return "\(base) (~\(books) \(books == 1 ? "book" : "books"))"
            }
            return base
        }
        let unit = breaking ? (sessions == 1 ? "clean day" : "clean days") : (sessions == 1 ? "day" : "days")
        return "\(sessions) \(unit)"
    }
}
