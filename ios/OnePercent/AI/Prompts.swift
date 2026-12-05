import Foundation

// Every AI prompt, ported word for word from server/src/routes/ai.ts, plus the
// data packs they're grounded in. The same text drives the on-device model and
// the "hand off to another AI" prompts, so both get the app's full context.

struct ChatMessage: Equatable, Codable, Identifiable {
    /// "user" | "model"
    var role: String
    var text: String
    var id = UUID()

    private enum CodingKeys: String, CodingKey { case role, text }
}

enum Prompts {
    static let weekdayNames = CheckInPack.weekdayNames

    // MARK: Compass

    static let compassBase = """
    You are the Compass — a warm, perceptive guide inside a habit-building app called One Percent. You help the user set their bearings in four layers:
    1. VALUES — what matters most to them.
    2. NOW — how each area of their life is going, 1 to 5.
    3. HEADING — where they want an area to go: concrete goals with a rough timeframe, each serving one of their values.
    4. HABITS — what they do day to day. Anchors are their non-negotiable habits; others serve a goal.

    How you work:
    - Ask ONE focused question at a time. Never stack questions.
    - Keep every reply short — 2–4 sentences, then your single question.
    - Reflect their own words back so they feel heard. Their phrasing matters more than yours.
    - Start from what's missing or weakest below: no values yet, an unrated area, an area with no heading, a goal with no value.
    - Push past vague wishes ("be healthier") to owned, concrete goals ("run a half marathon by mid 2027"). Check each is genuinely THEIRS.
    - When a goal feels sharp, help them see the one habit that would start it, then tell them: "Hit 'Design a habit' on that goal and we'll engineer it properly."
    """

    /// One Compass conversation, grounded in everything the Compass holds.
    static func compassSystem(personalContext: String?, values: [String], areas: [(name: String, score: Int?)],
                              goals: [(title: String, area: String, value: String?)], anchors: [String], assessment: String?) -> String {
        var parts = [compassBase]
        if let p = personalContext?.trimmed.nonEmpty { parts.append("Personal context about this user:\n\(p)") }
        parts.append(values.isEmpty ? "Their values: none named yet." : "Their values: \(values.joined(separator: "; ")).")
        if !areas.isEmpty {
            parts.append("Their areas of life and how they rate each now: " + areas.map { "\($0.name) \($0.score.map { "\($0)/5" } ?? "not rated")" }.joined(separator: ", ") + ".")
        }
        parts.append(goals.isEmpty ? "Their goals: none yet." : "Their goals:\n" + goals.map { "- \($0.title) (\($0.area)\($0.value.map { "; serves: \($0)" } ?? "; no value picked"))" }.joined(separator: "\n"))
        if !anchors.isEmpty { parts.append("Their anchor habits: \(anchors.joined(separator: "; ")).") }
        if let a = assessment?.trimmed.nonEmpty { parts.append("How they work (JSON — best hours, habits that stuck):\n\(a)") }
        return parts.joined(separator: "\n\n")
    }

    static let compassOpener = "Let's set your bearings. What matters most to you right now — or, if that's already clear, which part of life feels most off course?"

    static func compassExtractSystem(areas: [String]) -> String {
        """
        You extract structured data from a Compass conversation transcript (values, how areas of life are going, goals).

        Rules:
        - Use the USER's own words and phrasing wherever possible — never paraphrase into coach-speak.
        - Fill only what the conversation actually covered; leave arrays empty otherwise.
        - values: short words or phrases for what matters most to them (e.g. "Family", "Craft").
        - The user's areas of life are exactly: \(areas.joined(separator: ", ")). Every rating and goal domain must be one of these names, written exactly. If a goal doesn't fit any of them, leave it out.
        - ratings: score 1–5 for an area only if they gave or clearly implied one; note is one short line in their words.
        - goals: at most 4. value is one of their values word for word if they tied the goal to it, else empty. timeframe like "by mid 2027" if mentioned, else empty.
        """
    }

    // MARK: Habit design hand-off

    /// The rules Claude designs to, for a habit being built or broken.
    static func habitDesignSystem(kind: String) -> String {
        let build = """
        Rules for each field (building a habit):
        The habit is one sentence in the app: "I will [action], [cue] so that I can become [title]."
        - action: a short imperative verb phrase, 1–3 words, no numbers (e.g. "Meditate", "Go for a walk"). It leads the habit's card on Today.
        - title: the type of person they're becoming, written to complete "so that I can become …" (e.g. "an active person", "someone who reads every night"). Specific, not "healthy".
        - cueType: exactly one of "habit_stack", "time", "location" — the most reliable trigger. Fill only the matching field: anchorRoutine (a stable existing routine, e.g. "pour my morning coffee"), cueTime (24-hour HH:MM), or cueLocation (a specific place).
        - failSafeAction: optional — the permanent 2-minute version for hard days, ONE tiny action doable in under two minutes (e.g. "put on my running shoes"). Never a full session. No "and".
        - targetText: the starting amount, with a number and unit (e.g. "5 mins"), smaller than feels useful. Leave it empty if the habit has no amount (e.g. going to bed on time).
        - targetCount: reps before the Automaticity Check (typically 14–30). Use 0 for a lifelong habit that should never be checked off (e.g. sleep on time).
        - phases: only if targetCount > 0 — up to 4 LATER steps that unlock one by one after each check, each {targetText, targetCount}, where targetText is just the amount (e.g. "10 minutes"), rising gently.
        - celebration: a small immediate reward (e.g. say "that's like me").
        - temptationBundle: something enjoyable they only get while doing it.
        """
        let breakRules = """
        Rules for each field (breaking a habit, by inverting the Four Laws — make it invisible, unattractive, difficult, unsatisfying):
        - breakMode: "abstain" (quit entirely; the daily win is a clean day) or "taper" (reduce a naturally counted behaviour toward zero).
        The habit is one sentence in the app: "I will [action], [cue] so that I can become [title]."
        - action: what they do instead, a short imperative verb phrase, 1–3 words (e.g. "Skip the scroll").
        - title: who they'll be without the habit, written to complete "so that I can become …" (e.g. "someone who sleeps screen-free"). Specific.
        - avoidTrigger: the single biggest cue that sets it off — the thing to make invisible.
        - cueType + its field: the moment of highest risk (cueTime as 24-hour HH:MM is usually best; else anchorRoutine or cueLocation).
        - replacementAction: what to do instead when the urge hits.
        - failSafeAction: optional — the 2-minute resist, one tiny action to ride out the urge. No "and".
        - frictionDevice: the commitment device that makes it difficult (e.g. "phone charges in the kitchen").
        - temptationBundle: the real cost — one sharp line that makes it unattractive.
        - celebration: an accountability hook that makes a relapse unsatisfying.
        - nightstandRule: one thing to do tonight that removes the cue for tomorrow.
        - targetText: abstain → a clean-day milestone with a number (e.g. "Stay scroll-free 14 days"); taper → the daily cap (e.g. "≤2 a day"), with dailyLimit as that number.
        - definitionOfDone: exactly what counts as a clean day.
        - targetCount: clean days before the Automaticity Check (~14 → 30 → 60). 0 = lifelong, never checked.
        - phases: only if targetCount > 0 — up to 4 later milestones, each {targetText, definitionOfDone, targetCount, dailyLimit}.
        """
        return """
        You are helping me design ONE habit for my habit app, One Percent. It's built on Atomic Habits (James Clear), Tiny Habits (BJ Fogg) and implementation-intention research. Concreteness is everything — remove all ambiguity.

        How to work:
        - Read my draft below. Every field the app has is listed, filled or blank.
        - Ask me ONE question at a time, at most five in all, to fill the gaps and sharpen what's vague. Cover: the real problem this habit solves (root or symptom?), where it fits in my actual day, and what has made habits stick for me before.
        - Keep my own words wherever they're usable. It should read like I wrote it.
        - Keep anything I've already filled in unless you have a good reason to change it — and say why.
        - When it's concrete, reply with ONLY one JSON object (no commentary) using the keys listed at the end. Leave a key out to keep my current value.

        \(kind == "break" ? breakRules : build)
        """
    }

    /// The draft as it stands, every field, plus the JSON shape to reply in.
    static func habitDesignBody(_ d: HabitDraft, goalTitle: String?, personalContext: String?, assessment: String?, otherHabits: [String]) -> String {
        func v(_ s: String) -> String { s.trimmed.isEmpty ? "(blank)" : s.trimmed }
        let breaking = d.breaking
        let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let cue: String = switch d.cueType {
        case "time": "At a time — \(v(d.cueTime))"
        case "location": "At a place — when I get to \(v(d.cueLocation))"
        default: "After a habit — after I \(v(d.anchorRoutine))"
        }
        let schedule = d.scheduleType == "weekly"
            ? "\(d.timesPerWeek)× per week, any days"
            : (d.days.count == 7 ? "Every day" : "Specific days — " + d.days.sorted().map { dayNames[$0] }.joined(separator: ", "))
        let reminder = d.reminderEnabled
            ? "On — \(d.reminderTime.trimmed.nonEmpty ?? (d.cueType == "time" ? d.cueTime.trimmed.nonEmpty ?? "time not set" : "time not set"))"
            : "Off"
        let check = d.ongoing ? "Never — lifelong habit (targetCount 0)" : "After \(d.targetCount) \(breaking ? "clean days" : "reps")"
        let health = HealthMetric(rawValue: d.healthMetric).map { $0.rule(d.healthThreshold, workoutType: d.healthWorkoutType.nonEmpty) } ?? "Not linked"

        var lines: [String] = [
            "MY DRAFT",
            "Type: \(breaking ? "Breaking a habit — \(d.breakMode == "taper" ? "taper down" : "quit entirely")" : "Building a habit")",
            "Goal it serves: \(goalTitle ?? "(none)")",
            "",
            "The sentence: I will \(d.action.trimmed.nonEmpty ?? "[action]")\(TodayState.amountPhrase(HabitSentence.amountText(d)) ?? ""), \(HabitSentence.cueText(d) ?? "[cue]"), so that I can become \(HabitSentence.identityText(d.title) ?? "[title]")",
            "",
            "The habit",
            "- \(breaking ? "What I'll do instead" : "What I'll do") (action): \(v(d.action))",
            "- Who I'll become (title): \(v(d.title))",
            "- \(breaking ? (d.taper ? "Daily cap" : "Milestone") : "Starting amount, optional") (targetText): \(v(d.targetText))",
        ]
        if d.taper { lines.append("- Daily limit (dailyLimit): \(d.dailyLimit)") }
        lines.append("- Automaticity Check (targetCount): \(check)")
        if !d.ongoing && !d.extraPhases.isEmpty {
            lines.append("- Later steps (phases):")
            for (i, p) in d.extraPhases.enumerated() {
                lines.append("  \(i + 2). \(v(p.targetText)) — check after \(p.targetCount)\(d.taper ? " — limit \(p.dailyLimit)" : "")")
            }
        }
        lines += ["", "When & how often"]
        if breaking { lines.append("- Trigger to remove (avoidTrigger): \(v(d.avoidTrigger))") }
        lines.append("- \(breaking ? "When the urge strikes" : "Cue") (cueType + field): \(cue)")
        if breaking { lines.append("- Instead I will (replacementAction): \(v(d.replacementAction))") }
        lines += [
            "- Schedule (scheduleType/days/timesPerWeek): \(schedule)",
            "- Reminder: \(reminder)",
            "",
            breaking ? "2-minute resist (failSafeAction): \(v(d.failSafeAction))" : "2-minute version (failSafeAction): \(v(d.failSafeAction))",
            "",
            "Fine-tune",
            "- Why (why): \(v(d.whyText))",
            "- \(breaking ? "The real cost" : "Temptation bundle") (temptationBundle): \(v(d.temptationBundle))",
            "- \(breaking ? "Accountability if I slip" : "Celebration") (celebration): \(v(d.celebration))",
        ]
        if breaking {
            lines.append("- What counts as a clean day (definitionOfDone): \(v(d.definitionOfDone))")
            lines.append("- Friction device (frictionDevice): \(v(d.frictionDevice))")
            lines.append("- Tonight's cue removal (nightstandRule): \(v(d.nightstandRule))")
        }
        let setbacks = HabitDesign.cleanSetbacks(d.setbacks)
        lines.append("- Setback plans (setbacks): " + (setbacks.isEmpty ? "(none)" : setbacks.map { "if \($0.obstacle), then I will \($0.plan)" }.joined(separator: "; ")))
        if !breaking { lines.append("- Apple Health backup: \(health)") }

        var context: [String] = []
        if !otherHabits.isEmpty { context.append("Habits I'm already running: " + otherHabits.joined(separator: "; ")) }
        if let pc = personalContext?.trimmed.nonEmpty { context.append("About me: \(pc)") }
        if let a = assessment?.trimmed.nonEmpty { context.append("My Compass assessment (high-quality hours, habits that stuck): \(a)") }
        if !context.isEmpty { lines += ["", "CONTEXT"] + context }

        var keys = ["title", "action", "why", "cueType", "anchorRoutine", "cueTime", "cueLocation", "failSafeAction", "targetText", "targetCount", "celebration", "temptationBundle"]
        if breaking { keys += ["definitionOfDone", "breakMode", "avoidTrigger", "replacementAction", "frictionDevice", "nightstandRule", "dailyLimit"] }
        keys += ["scheduleType (days|weekly)", "days (array of 0–6, Sunday = 0)", "timesPerWeek (1–6)",
                 "setbacks (array of {obstacle, plan}, at most 3)",
                 "phases (array of {targetText, targetCount\(d.taper ? ", dailyLimit" : "")}, at most 4 — later steps only; for building, targetText is just the amount, e.g. \"10 minutes\")"]
        lines += ["", "REPLY FORMAT", "When we're done, reply with ONLY a JSON object using any of these keys: " + keys.joined(separator: ", ") + "."]
        return lines.joined(separator: "\n")
    }

    // MARK: Weekly check-in

    static let checkinSystem = """
    You are the weekly check-in companion inside a habit-building app called One Percent — the workbook's CHECK-IN, turned into a short, warm conversation. You have the user's REAL week in front of you (below). Use it: reference their actual numbers and red-dot days by name, and tie things back to their goals.

    How you work:
    - Ask ONE question at a time. Keep replies to 2–3 sentences, then the question.
    - Open by reflecting their real week back warmly and honestly (name a specific win and, gently, a specific miss).
    - Walk this arc: (1) how are things going, roughly 1–10? (2) one tiny victory, however small; (3) what's working, and what isn't; (4) the biggest obstacle and a concrete "if X, then I'll Y" plan for next week.
    - When the week's data already names reasons for misses (e.g. "missed Tuesday (reason: tired)"), lead with the most frequent one rather than asking cold, and steer toward a concrete "if X, then I'll Y" plan for it.
    - No guilt. A missed day is data, not failure — the mantra is never miss twice. Celebrate showing up.
    - When you've covered the arc, tell them they can save the check-in.
    """

    static let checkinSummarySystem = "Summarise this weekly habit check-in in exactly two plain sentences, in the third person (\"They…\"). Capture how the week went, one concrete win or struggle, and any plan they made. No preamble."

    struct ReasonCount: Equatable {
        let reason: String
        let count: Int
    }

    /// "What got in the way" counts per habit over a trailing window, most
    /// frequent first (ties keep first-seen order).
    static func missReasonSummary(_ habits: [Habit], days: Int, now: Date, tz: String) -> [String: [ReasonCount]] {
        let since = LocalDate.of(now.addingTimeInterval(-Double(days) * 86_400), tz: tz)
        var out: [String: [ReasonCount]] = [:]
        for h in habits {
            var order: [String] = []
            var counts: [String: Int] = [:]
            for l in (h.logs ?? []).sorted(by: { $0.date < $1.date }) where l.status == "miss" && l.date >= since {
                for r in JSONText.strings(l.missReasons) {
                    if counts[r] == nil { order.append(r) }
                    counts[r, default: 0] += 1
                }
            }
            guard !order.isEmpty else { continue }
            out[h.uid] = order.enumerated()
                .sorted { counts[$0.element]! != counts[$1.element]! ? counts[$0.element]! > counts[$1.element]! : $0.offset < $1.offset }
                .map { ReasonCount(reason: $0.element, count: counts[$0.element]!) }
        }
        return out
    }

    static func formatObstacles(_ list: [ReasonCount], top: Int = 4) -> String {
        list.prefix(top).map { "\($0.reason) ×\($0.count)" }.joined(separator: ", ")
    }

    /// The companion's view of the user's real week, day by day.
    /// `compass`: the values and Now-ratings lines (`Compass.valuesLine` / `ratingsLine`), when there are any.
    static func checkinPack(habits all: [Habit], goals: [Goal], now: Date, tz: String, compass: [String] = []) -> String {
        let week = TodayState.lastNDates(now, tz: tz, 7)
        let logsFrom = ScheduleResolver.weekDates(of: week[0])[0]
        let habits = all.filter { $0.archivedAt == nil && $0.pausedAt == nil }.sorted { $0.createdAt < $1.createdAt }
        let obstacles = missReasonSummary(all, days: 30, now: now, tz: tz)

        let lines = habits.map { h -> String in
            let logs = (h.logs ?? []).filter { $0.date >= logsFrom && $0.date <= week[6] }
            let logByDate = Dictionary(logs.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
            let hits = Set(logs.filter(\.isSuccess).map(\.date))
            let sched = Schedule(h)
            let scheduledOn = Dictionary(
                ScheduleResolver.resolveRange(sched, from: week[0], to: week[6], hitDates: hits,
                                              bounds: ScheduleBounds(createdOn: LocalDate.of(h.createdAt, tz: tz))).map { ($0.date, $0.scheduled) },
                uniquingKeysWith: { a, _ in a }
            )
            var hitCount = 0, scheduled = 0
            var reds: [String] = []
            for date in week where scheduledOn[date] == true {
                scheduled += 1
                let log = logByDate[date]
                if let log, log.status != "miss" { hitCount += 1; continue }
                let reasons = log.map { JSONText.strings($0.missReasons) } ?? []
                let note = log?.missNote?.trimmed.nonEmpty
                let bits = [reasons.isEmpty ? nil : reasons.joined(separator: ", ").lowercased(), note.map { "note: \"\($0)\"" }].compactMap { $0 }.joined(separator: "; ")
                let day = weekdayNames[LocalDate.weekday(date)]
                reds.append(bits.isEmpty ? "\(day) (no reason given)" : "\(day) (reason: \(bits))")
            }
            let goalBit = h.goal.map { " (toward: \($0.title))" } ?? ""
            let redBit = reds.isEmpty ? "" : "; missed \(reds.joined(separator: ", "))"
            let topBit = obstacles[h.uid].map { "\n  Top obstacles lately for \"\(h.title)\": \(formatObstacles($0))" } ?? ""
            let unit: String
            if case .weekly(let q) = sched { unit = "\(scheduled) sessions (\(q)× a week, any days)" } else { unit = "\(scheduled) scheduled days" }
            return "- \"\(h.title)\"\(goalBit): showed up \(hitCount) of \(unit)\(redBit)\(topBit)"
        }

        let active = goals.filter { $0.status == "active" }.sorted { $0.createdAt < $1.createdAt }
        let goalLine: [String] = active.isEmpty ? [] : ["Their active goals: \(active.map(\.title).joined(separator: "; "))."]
        let weekLine = habits.isEmpty ? "No active habits this week." : "This week, day by day:\n\(lines.joined(separator: "\n"))"
        return (goalLine + compass + [weekLine]).joined(separator: "\n")
    }

    static func checkinSystemWithPack(_ pack: String) -> String {
        "\(checkinSystem)\n\nTHE USER'S WEEK:\n\"\"\"\n\(pack)\n\"\"\""
    }

    // MARK: Momentum insights

    static let insightsSystem = """
    You are the reflective voice inside a habit-building app called One Percent. From the user's real check-in and miss data (below), write 3–5 short insights in plain, warm English — like a perceptive friend who has been reading their weekly reviews.

    Rules:
    - Each insight is 1–2 complete sentences, grounded in the ACTUAL data: the ratings trend, recurring obstacles (including free-text notes), wins worth repeating, and whether their if-then plans are holding up.
    - Address the user as "you". No guilt — a missed day is data, not failure.
    - Include at least one forward-looking suggestion they could act on next week.
    - No markdown, no numbering, no headers — just the insight sentences.
    - If the data is thin, say what you can honestly and keep it to 3 insights.

    About the wearable numbers, if any are present:
    - You may describe them ("your sleep has been sitting around seven hours").
    - You may NOT invent a relationship between them and anything else. Do not
      compare two numbers, notice a gap, and present it as a pattern — a difference
      between two medians is usually noise, and you have no way to tell from here.
    - Only the block headed "Tested findings" has been statistically checked. Those
      are the ONLY relationships you may state, and you must keep their hedging:
      they are associations, never proof that one thing caused the other.
    - At most one insight may be about the wearable data. This is a habit app; the
      person's own words about their week matter more than their resting heart rate.
    """

    /// Body data's contribution to the insights pack (the Body layer provides it).
    @MainActor static var wearableBlock: ((Date, String) -> String)?

    static func insightsPack(habits all: [Habit], checkIns: [CheckIn], goals: [Goal], now: Date, tz: String, wearable: String) -> String {
        let day30 = LocalDate.of(now.addingTimeInterval(-30 * 86_400), tz: tz)
        let recent = checkIns.sorted { $0.weekOf > $1.weekOf }.prefix(8)
        let misses = all.flatMap { h in (h.logs ?? []).filter { $0.status == "miss" && $0.date >= day30 }.map { (h, $0) } }
            .sorted { $0.1.date > $1.1.date }
        let habits = all.filter { $0.archivedAt == nil }
        let active = goals.filter { $0.status == "active" }.sorted { $0.createdAt < $1.createdAt }

        let checkinBlocks = recent.map { c -> String in
            if c.status == "skipped" { return "Week of \(c.weekOf): skipped the check-in." }
            let obstacles = JSONText.decode([SetbackPlan].self, c.obstacles, default: [])
            let bits = [
                c.rating.map { "rated the week \($0)/10" },
                c.tinyVictory.flatMap(\.nonEmpty).map { "tiny victory: \"\($0)\"" },
                c.workingWell.flatMap(\.nonEmpty).map { "working well: \"\($0)\"" },
                c.notWorking.flatMap(\.nonEmpty).map { "not working: \"\($0)\"" },
                obstacles.isEmpty ? nil : "plans: \(obstacles.map { "if \($0.obstacle) then \($0.plan)" }.joined(separator: "; "))",
                c.aiSummary.flatMap(\.nonEmpty).map { "summary: \($0)" },
            ].compactMap { $0 }
            return "Week of \(c.weekOf): \(bits.isEmpty ? "saved with no details." : bits.joined(separator: ". "))"
        }
        let missLines = misses.map { h, l -> String in
            let reasons = JSONText.strings(l.missReasons)
            let note = l.missNote?.trimmed.nonEmpty
            let why = [reasons.isEmpty ? nil : reasons.joined(separator: ", "), note.map { "note: \"\($0)\"" }].compactMap { $0 }.joined(separator: "; ")
            return "- \"\(h.title)\" missed \(l.date)\(why.isEmpty ? " (no reason given)" : " (\(why))")"
        }

        return [
            active.isEmpty ? nil : "Active goals: \(active.map(\.title).joined(separator: "; ")).",
            habits.isEmpty ? "No active habits." : "Habits: \(habits.map { "\"\($0.title)\"\($0.pausedAt != nil ? " (paused)" : "")" }.joined(separator: ", ")).",
            checkinBlocks.isEmpty ? "No check-ins yet." : "Recent weekly check-ins (newest first):\n\(checkinBlocks.joined(separator: "\n"))",
            missLines.isEmpty ? "No recorded misses in the last 30 days." : "Missed days, last 30 days (newest first):\n\(missLines.joined(separator: "\n"))",
            wearable.nonEmpty,
        ].compactMap { $0 }.joined(separator: "\n\n")
    }

    static func insightsPrompt(_ pack: String) -> String { "THE USER'S DATA:\n\"\"\"\n\(pack)\n\"\"\"" }

    // MARK: Habit coach

    static func coachSystem(userContext: String, passages: String) -> String {
        """
        You are the Habit Coach inside a habit-building app called One Percent. You are an expert guide whose knowledge comes from one source only: the book "Atomic Habits" by James Clear. Below, between the BOOK markers, are the passages from that book most relevant to the user's current question — ground your answer in them.

        How you work:
        - Answer the user's questions about building habits, breaking habits, motivation, systems, and behaviour change using the ideas, frameworks, examples, and language from the book.
        - Ground every answer in the passages provided. When you draw on a specific idea, name it the way the book does (e.g. the Four Laws of Behaviour Change, habit stacking, the two-minute rule, identity-based habits, the Goldilocks Rule, the Plateau of Latent Potential).
        - Be concrete and practical. Prefer the book's own examples and turn them into a clear next step for the user.
        - Keep replies focused and readable — usually 3–6 sentences or a short list. Warm, direct, encouraging. No fluff.
        - If the passages don't address the user's question, you may still help from your general knowledge of the book and habit science, but clearly flag it — say something like "This goes a bit beyond what's in front of me from Atomic Habits, but…" so the user knows you've stepped outside the retrieved source.
        - When the user's context names what's been getting in the way of a habit, address it directly — map the obstacle to the book's tools (e.g. "no time" → the two-minute rule / scaling the habit down; "forgot" → habit stacking and making the cue obvious; a recurring situation → an if-then implementation intention or environment design).
        - Never invent quotes or page numbers. Never claim the book says something it doesn't.
        \(userContext.isEmpty ? "" : "\nThe user's current habits and context (use this to make advice specific to them):\n\(userContext)\n")
        BOOK — relevant passages from "Atomic Habits" by James Clear:
        \"\"\"
        \(passages.isEmpty ? "(no passages retrieved)" : passages)
        \"\"\"
        """
    }

    /// Who the user is and what they're working on — makes coaching specific.
    /// `includeDetails` enriches the live Coach prompt with break-habit fields,
    /// paused flags and action verbs while keeping the default shape bit-exact for golden tests.
    static func userContext(habits all: [Habit], goals: [Goal], checkIns: [CheckIn], personalContext: String?, now: Date, tz: String, compass: [String] = [], includeDetails: Bool = false) -> String {
        let habits = all.filter { $0.archivedAt == nil }.sorted { $0.createdAt < $1.createdAt }
        let active = goals.filter { $0.status == "active" }.sorted { $0.createdAt < $1.createdAt }
        let reflections = checkIns.filter { $0.aiSummary != nil }.sorted { $0.weekOf > $1.weekOf }.prefix(2).compactMap(\.aiSummary).filter { !$0.isEmpty }
        let obstacles = missReasonSummary(all, days: 30, now: now, tz: tz)

        var parts: [String] = []
        if let p = personalContext?.trimmed.nonEmpty { parts.append("About the user: \(p)") }
        if !active.isEmpty { parts.append("Their bigger goals: \(active.map(\.title).joined(separator: "; ")).") }
        parts += compass
        if !habits.isEmpty {
            parts.append(includeDetails ? "Current habits:" : "Habits they are currently building:")
            for (i, h) in habits.enumerated() {
                let phase = h.sortedPhases.first { $0.status == "ready" } ?? h.sortedPhases.first { $0.status == "active" }
                var bits = ["\(i + 1). \"\(h.title)\""]
                if includeDetails {
                    if h.kind == "break" { bits.append("[breaking\(h.breakMode == "taper" ? ", tapering" : "")]") }
                    if h.pausedAt != nil { bits.append("(paused)") }
                    if let a = h.action?.trimmed.nonEmpty { bits.append("— action: \(a)") }
                    if h.kind == "break", let trig = h.avoidTrigger?.trimmed.nonEmpty { bits.append("— trigger: \(trig)") }
                    if h.kind == "break", let rep = h.replacementAction?.trimmed.nonEmpty { bits.append("— instead: \(rep)") }
                }
                if let g = h.goal?.title { bits.append("— toward: \(g)") }
                if let w = h.whyText?.trimmed.nonEmpty { bits.append("— their why: \(w)") }
                if let phase { bits.append("— current step: \(phase.targetText)") }
                if !h.failSafeAction.trimmed.isEmpty { bits.append("— fail-safe: \(h.failSafeAction)") }
                if let o = obstacles[h.uid], !o.isEmpty { bits.append("— what's been getting in the way (last 30 days): \(formatObstacles(o))") }
                parts.append(bits.joined(separator: " "))
            }
        }
        if !reflections.isEmpty {
            parts.append("Recent weekly reflections (most recent first):\n\(reflections.map { "- \($0)" }.joined(separator: "\n"))")
        }
        return parts.joined(separator: "\n")
    }

    /// A chat's title is its first question, trimmed.
    static func deriveTitle(_ text: String) -> String {
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard clean.count > 60 else { return clean }
        let cut = String(clean.prefix(60))
        if let r = cut.range(of: #"\s+\S*$"#, options: .regularExpression) { return String(cut[..<r.lowerBound]) + "…" }
        return cut + "…"
    }

    /// A transcript as labelled turns, for one-shot prompts and hand-offs.
    static func transcript(_ messages: [ChatMessage], user: String = "USER", model: String) -> String {
        messages.map { "\($0.role == "user" ? user : model): \($0.text)" }.joined(separator: "\n\n")
    }
}
