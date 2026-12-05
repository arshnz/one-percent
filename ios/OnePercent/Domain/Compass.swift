import Foundation
import SwiftData

// The Compass — four layers, one question each:
//
//   VALUES   What matters most to me?          LifeValue rows
//   NOW      How is each area of life, 1–5?    DomainRating rows, latest wins
//   HEADING  Where do I want this area to go?  Goal rows, edited directly
//   HABITS   What do I do day to day?          anchors + the habits under goals
//
// Goals are edited as live rows — there's no draft to reconcile any more. The
// old worksheet (`CompassDraft`) survives only to decode old data and to hold
// "how you work" (best hours, past sticky habits), which the Architect reads.
// See COMPASS_SIMPLIFY_PLAN.md.

struct CompassDraft: Codable, Equatable {
    var assessment = AssessmentForm()
    var vision = VisionForm()
    var goals: [GoalForm] = []

    struct StickyHabit: Codable, Equatable, Hashable {
        var habit = ""
        var whyItStuck = ""
    }

    struct AssessmentForm: Codable, Equatable {
        var contentmentPersonal: Int?
        var contentmentPersonalWhy: String?
        var contentmentProfessional: Int?
        var contentmentProfessionalWhy: String?
        var priorities: [String]?
        var highQualityHours: String?
        var workingWell: [String]?
        var notWorking: [String]?
        var obstacles: [String]?
        var pastStickyHabits: [StickyHabit]?
    }

    struct DomainVision: Codable, Equatable, Hashable {
        var domain: String
        var vision: String
    }

    struct VisionForm: Codable, Equatable {
        var dreamBig: String?
        var successMeaning: String?
        var domainVisions: [DomainVision]?
        var timeline6mo: String?
        var timeline2yr: String?
        var timeline10yr: String?
        var idealIdentity: String?
    }

    struct GoalForm: Codable, Equatable, Identifiable {
        /// Stable id so a goal survives title edits.
        var id: String? = UUID().uuidString
        var title = ""
        var domain = "health"
        var whyText: String?
        var timeframe: String?
        var currentSystem: String?
        var idealSystem: String?
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assessment = (try? c.decodeIfPresent(AssessmentForm.self, forKey: .assessment)) ?? AssessmentForm()
        vision = (try? c.decodeIfPresent(VisionForm.self, forKey: .vision)) ?? VisionForm()
        // Legacy goals predate ids — backfill so they survive title edits.
        goals = ((try? c.decodeIfPresent([GoalForm].self, forKey: .goals)) ?? []).map { g in
            var g = g
            if g.id == nil { g.id = UUID().uuidString }
            return g
        }
    }
}

/// What the AI pulled out of a Compass conversation, before it's merged.
struct CompassPull: Equatable {
    struct Rating: Equatable { var domain: String; var score: Int; var note = "" }
    struct GoalPull: Equatable { var title: String; var domain: String; var value = ""; var timeframe = "" }
    var values: [String] = []
    var ratings: [Rating] = []
    var goals: [GoalPull] = []

    struct Result: Equatable {
        var values = 0, ratings = 0, goals = 0
        /// Ratings or goals for an area that isn't one of yours.
        var skipped = 0
        var added: Int { values + ratings + goals }
    }
}

/// A frozen copy of the Compass, for snapshots.
struct CompassState: Codable, Equatable {
    struct Rated: Codable, Equatable {
        var domainUid: String
        var domain: String
        var score: Int
        var note: String?
        var date: String
    }
    struct GoalState: Codable, Equatable {
        var uid: String
        var title: String
        var domainUid: String
        var domain: String
        var value: String?
        var timeframe: String?
    }
    var values: [String] = []
    var ratings: [Rated] = []
    var goals: [GoalState] = []
    var highQualityHours: String?
    var pastStickyHabits: [CompassDraft.StickyHabit] = []
}

enum Compass {
    /// The five areas every Compass starts with. Their keys are also the uids
    /// of the seeded LifeDomain rows and the old `Goal.domain` values.
    static let seedDomainList = [("health", "Health"), ("career", "Career"), ("relationships", "Relationships"), ("money", "Money"), ("mind", "Mind")]
    /// Days without a rating before the "rate your areas" nudge.
    static let nudgeAfterDays = 28

    // MARK: Domains

    /// Seed the five starting areas once. Safe to call on every launch.
    static func seedDomains(_ ctx: ModelContext, now: Date = Date()) {
        guard (try? ctx.fetchCount(FetchDescriptor<LifeDomain>())) == 0 else { return }
        for (i, (uid, name)) in seedDomainList.enumerated() {
            let d = LifeDomain(uid: uid, name: name, sortOrder: i)
            d.createdAt = now
            ctx.insert(d)
        }
        try? ctx.save()
    }

    static func active(_ domains: [LifeDomain]) -> [LifeDomain] {
        domains.filter { $0.archivedAt == nil }.sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    @discardableResult
    static func addDomain(_ name: String, ctx: ModelContext, now: Date = Date()) throws -> LifeDomain? {
        guard let name = name.trimmed.nonEmpty else { return nil }
        let next = ((try? ctx.fetch(FetchDescriptor<LifeDomain>()))?.map(\.sortOrder).max() ?? -1) + 1
        let d = LifeDomain(name: name, sortOrder: next)
        d.createdAt = now
        ctx.insert(d)
        try ctx.save()
        return d
    }

    /// Archive an area. Its active goals are shelved; their habits keep running.
    static func archiveDomain(_ d: LifeDomain, ctx: ModelContext, now: Date = Date()) throws {
        d.archivedAt = now
        for g in try ctx.fetch(FetchDescriptor<Goal>()) where g.domain == d.uid && g.status == "active" {
            g.status = "shelved"
            g.updatedAt = now
        }
        try ctx.save()
    }

    static func restoreDomain(_ d: LifeDomain, ctx: ModelContext) throws {
        d.archivedAt = nil
        try ctx.save()
    }

    /// Write a new order, given the active areas in their new sequence.
    static func reorder(_ ordered: [LifeDomain], ctx: ModelContext) throws {
        for (i, d) in ordered.enumerated() { d.sortOrder = i }
        try ctx.save()
    }

    // MARK: Ratings — "Now"

    /// The newest rating for each area, keyed by domain uid.
    static func latest(_ ratings: [DomainRating]) -> [String: DomainRating] {
        var out: [String: DomainRating] = [:]
        for r in ratings {
            if let cur = out[r.domainUid], (cur.date, cur.createdAt) >= (r.date, r.createdAt) { continue }
            out[r.domainUid] = r
        }
        return out
    }

    /// Rate an area for today. A second rating the same day replaces the
    /// first, so history keeps one point per day.
    @discardableResult
    static func rate(_ domainUid: String, score: Int, note: String? = nil, profile: Profile?, now: Date = Date(), tz: String, ctx: ModelContext) throws -> DomainRating {
        let today = LocalDate.of(now, tz: tz)
        let existing = try ctx.fetch(FetchDescriptor<DomainRating>()).first { $0.domainUid == domainUid && $0.date == today }
        let r = existing ?? DomainRating(domainUid: domainUid, score: score, date: today)
        if existing == nil { r.createdAt = now; ctx.insert(r) }
        r.score = min(5, max(1, score))
        if let note { r.note = note.trimmed.nonEmpty }
        try ctx.save()
        if let profile { try refreshAssessment(profile, ctx: ctx, now: now) }
        return r
    }

    /// When the monthly nudge is due: 28 days after the latest rating, or after
    /// install if nothing has been rated yet.
    static func nudgeDate(ratings: [DomainRating], installedAt: Date, tz: String) -> String {
        let from = ratings.map(\.date).max() ?? LocalDate.of(installedAt, tz: tz)
        return LocalDate.shift(from, by: nudgeAfterDays)
    }

    /// The nudge to plan, or nil when it's switched off.
    static func plannedNudge(profile: Profile?, ctx: ModelContext, tz: String) -> String? {
        guard let p = profile, p.ratingNudgeEnabled else { return nil }
        let ratings = (try? ctx.fetch(FetchDescriptor<DomainRating>())) ?? []
        return nudgeDate(ratings: ratings, installedAt: p.createdAt, tz: tz)
    }

    // MARK: Values

    static func activeValues(_ values: [LifeValue]) -> [LifeValue] {
        values.filter { $0.archivedAt == nil }.sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// Add a value, or bring back an archived one with the same words.
    @discardableResult
    static func addValue(_ text: String, ctx: ModelContext, now: Date = Date()) throws -> LifeValue? {
        guard let text = text.trimmed.nonEmpty else { return nil }
        let all = try ctx.fetch(FetchDescriptor<LifeValue>())
        if let same = all.first(where: { $0.text.trimmed.lowercased() == text.lowercased() }) {
            same.archivedAt = nil
            try ctx.save()
            return same
        }
        let v = LifeValue(text: text, sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1)
        v.createdAt = now
        ctx.insert(v)
        try ctx.save()
        return v
    }

    // MARK: Goals — edited directly

    @discardableResult
    static func addGoal(_ title: String, domainUid: String, ctx: ModelContext, now: Date = Date()) throws -> Goal {
        let g = Goal(title: title.trimmed)
        g.domain = domainUid
        g.sourceNote = "compass"
        g.sourceId = g.uid
        g.status = "active"
        g.createdAt = now
        g.updatedAt = now
        ctx.insert(g)
        try ctx.save()
        return g
    }

    static func setStatus(_ g: Goal, active: Bool, ctx: ModelContext, now: Date = Date()) throws {
        g.status = active ? "active" : "shelved"
        g.updatedAt = now
        try ctx.save()
    }

    /// Habits with nowhere to sit: no goal, or a goal that isn't active.
    /// Anchors have their own place and never show here.
    static func unassigned(_ habits: [Habit]) -> [Habit] {
        habits.filter { $0.archivedAt == nil && !$0.isAnchor && $0.goal?.status != "active" }
    }

    /// How often habits showed up over the last 28 days, across scheduled days.
    static func showUp(_ habits: [Habit], now: Date, tz: String) -> (hits: Int, scheduled: Int) {
        let today = LocalDate.of(now, tz: tz)
        let from = LocalDate.shift(today, by: -27)
        var hits = 0, scheduled = 0
        for h in habits where h.archivedAt == nil {
            let logs = (h.logs ?? []).filter { $0.date >= from && $0.date <= today }
            let hitDates = Set(logs.filter(\.isSuccess).map(\.date))
            for d in ScheduleResolver.resolveRange(Schedule(h), from: from, to: today, hitDates: hitDates, bounds: ScheduleBounds(h, tz: tz)) where d.scheduled {
                // Today only counts once it's been done.
                if d.date == today && !hitDates.contains(d.date) { continue }
                scheduled += 1
                if hitDates.contains(d.date) { hits += 1 }
            }
        }
        return (hits, scheduled)
    }

    // MARK: How you work

    static func load(_ p: Profile) -> CompassDraft {
        guard let s = p.compassDraft, let data = s.data(using: .utf8) else { return CompassDraft() }
        return (try? JSONDecoder().decode(CompassDraft.self, from: data)) ?? CompassDraft()
    }

    /// Save best hours and past sticky habits. The rest of the old worksheet is
    /// left exactly as it was — nobody's old answers are deleted.
    static func saveHowYouWork(hours: String?, sticky: [CompassDraft.StickyHabit], profile: Profile, ctx: ModelContext, now: Date = Date()) throws {
        var d = load(profile)
        d.assessment.highQualityHours = hours?.trimmed.nonEmpty
        d.assessment.pastStickyHabits = sticky.filter { !$0.habit.trimmed.isEmpty }
        profile.compassDraft = JSONText.encode(d)
        try refreshAssessment(profile, ctx: ctx, now: now)
    }

    private static let isoMillis: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// The assessment the Architect and coaches read: best hours, past sticky
    /// habits, and "contentment" from the latest rating of each live area.
    static func assessmentJSON(hours: String?, sticky: [CompassDraft.StickyHabit], contentment: [(String, Int)], now: Date) -> String {
        let obj: [String: Any] = [
            "contentment": contentment.map { ["domain": $0.0, "score": $0.1] },
            "highQualityHours": hours ?? "",
            "pastStickyHabits": sticky.filter { !$0.habit.trimmed.isEmpty }.map { ["habit": $0.habit, "whyItStuck": $0.whyItStuck] },
            "updatedAt": isoMillis.string(from: now),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func refreshAssessment(_ profile: Profile, ctx: ModelContext, now: Date = Date()) throws {
        let d = load(profile)
        let latest = latest(try ctx.fetch(FetchDescriptor<DomainRating>()))
        let contentment = active(try ctx.fetch(FetchDescriptor<LifeDomain>())).compactMap { dom in latest[dom.uid].map { (dom.name, $0.score) } }
        let hours = d.assessment.highQualityHours, sticky = d.assessment.pastStickyHabits ?? []
        profile.assessment = (hours?.isEmpty == false || !sticky.isEmpty || !contentment.isEmpty)
            ? assessmentJSON(hours: hours, sticky: sticky, contentment: contentment, now: now) : nil
        try ctx.save()
    }

    // MARK: Pulling a conversation in

    /// Merge what the AI pulled from a conversation. Never overwrites: values
    /// and goals already there are skipped, and only unrated areas get a
    /// rating. An area that isn't one of yours is dropped, never guessed.
    @discardableResult
    static func merge(_ pull: CompassPull, profile: Profile?, tz: String, now: Date = Date(), ctx: ModelContext) throws -> CompassPull.Result {
        var out = CompassPull.Result()
        let domains = active(try ctx.fetch(FetchDescriptor<LifeDomain>()))
        func area(_ s: String) -> LifeDomain? {
            let k = s.trimmed.lowercased()
            return domains.first { $0.name.trimmed.lowercased() == k || $0.uid == k }
        }

        let have = Set(activeValues(try ctx.fetch(FetchDescriptor<LifeValue>())).map { $0.text.trimmed.lowercased() })
        for v in pull.values where !v.trimmed.isEmpty && !have.contains(v.trimmed.lowercased()) {
            if try addValue(v, ctx: ctx, now: now) != nil { out.values += 1 }
        }

        let today = LocalDate.of(now, tz: tz)
        let ratedToday = Set(try ctx.fetch(FetchDescriptor<DomainRating>()).filter { $0.date == today }.map(\.domainUid))
        for r in pull.ratings {
            guard let d = area(r.domain) else { out.skipped += 1; continue }
            guard !ratedToday.contains(d.uid), (1...5).contains(r.score) else { continue }
            try rate(d.uid, score: r.score, note: r.note, profile: nil, now: now, tz: tz, ctx: ctx)
            out.ratings += 1
        }

        let values = try ctx.fetch(FetchDescriptor<LifeValue>())
        let titles = Set(try ctx.fetch(FetchDescriptor<Goal>()).filter { $0.status == "active" }.map { $0.title.trimmed.lowercased() })
        for g in pull.goals where !g.title.trimmed.isEmpty && !titles.contains(g.title.trimmed.lowercased()) {
            guard let d = area(g.domain) else { out.skipped += 1; continue }
            let goal = try addGoal(g.title, domainUid: d.uid, ctx: ctx, now: now)
            goal.timeframe = g.timeframe.trimmed.nonEmpty
            goal.valueUid = values.first { $0.archivedAt == nil && $0.text.trimmed.lowercased() == g.value.trimmed.lowercased() }?.uid
            out.goals += 1
        }
        try ctx.save()
        if let profile { try refreshAssessment(profile, ctx: ctx, now: now) }
        return out
    }

    // MARK: Lines for the AI packs

    static func valuesLine(_ values: [LifeValue]) -> String? {
        let v = activeValues(values).map(\.text)
        return v.isEmpty ? nil : "Their values: \(v.joined(separator: "; "))."
    }

    static func ratingsLine(domains: [LifeDomain], ratings: [DomainRating]) -> String? {
        let latest = latest(ratings)
        let bits = active(domains).compactMap { d in latest[d.uid].map { "\(d.name) \($0.score)/5" } }
        return bits.isEmpty ? nil : "How they rate life right now: \(bits.joined(separator: ", "))."
    }

    /// The life purpose, values and Now lines, for the coach and check-in packs.
    static func aiLines(_ ctx: ModelContext) -> [String] {
        let profile = (try? ctx.fetch(FetchDescriptor<Profile>()))?.first
        let values = (try? ctx.fetch(FetchDescriptor<LifeValue>())) ?? []
        let domains = (try? ctx.fetch(FetchDescriptor<LifeDomain>())) ?? []
        let ratings = (try? ctx.fetch(FetchDescriptor<DomainRating>())) ?? []
        return [
            profile?.lifePurpose?.trimmed.nonEmpty.map { "Their life purpose: \($0)" },
            valuesLine(values),
            ratingsLine(domains: domains, ratings: ratings),
        ].compactMap { $0 }
    }

    // MARK: Snapshots

    static func state(profile: Profile, ctx: ModelContext) throws -> CompassState {
        let domains = try ctx.fetch(FetchDescriptor<LifeDomain>())
        let values = try ctx.fetch(FetchDescriptor<LifeValue>())
        let name = Dictionary(domains.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let valueText = Dictionary(values.map { ($0.uid, $0.text) }, uniquingKeysWith: { a, _ in a })
        let latest = latest(try ctx.fetch(FetchDescriptor<DomainRating>()))
        let d = load(profile)
        var st = CompassState()
        st.values = activeValues(values).map(\.text)
        st.ratings = active(domains).compactMap { dom in
            latest[dom.uid].map { .init(domainUid: dom.uid, domain: dom.name, score: $0.score, note: $0.note, date: $0.date) }
        }
        st.goals = try ctx.fetch(FetchDescriptor<Goal>(sortBy: [SortDescriptor(\.createdAt)])).filter { $0.status == "active" }.map {
            .init(uid: $0.uid, title: $0.title, domainUid: $0.domain, domain: name[$0.domain] ?? $0.domain,
                  value: $0.valueUid.flatMap { valueText[$0] }, timeframe: $0.timeframe)
        }
        st.highQualityHours = d.assessment.highQualityHours
        st.pastStickyHabits = d.assessment.pastStickyHabits ?? []
        return st
    }

    /// Freeze the Compass into a read-only copy. The old fields are filled too,
    /// so a backup read by an older build still lists the goals.
    @discardableResult
    static func snapshot(label: String?, profile: Profile, now: Date = Date(), ctx: ModelContext) throws -> CompassSnapshot {
        let st = try state(profile: profile, ctx: ctx)
        let s = CompassSnapshot()
        s.label = label?.trimmed.nonEmpty
        s.state = JSONText.encode(st)
        var a = CompassDraft.AssessmentForm()
        a.highQualityHours = st.highQualityHours
        a.pastStickyHabits = st.pastStickyHabits
        s.assessment = JSONText.encode(a)
        s.goals = JSONText.encode(st.goals.map { CompassDraft.GoalForm(id: $0.uid, title: $0.title, domain: $0.domainUid, timeframe: $0.timeframe) })
        s.createdAt = now
        ctx.insert(s)
        try ctx.save()
        return s
    }

    /// The state a snapshot holds — new ones directly, old worksheet ones
    /// translated (their goals and how-you-work carry over; nothing else did).
    static func state(of s: CompassSnapshot) -> CompassState {
        if let raw = s.state, let st = JSONText.decode(CompassState?.self, raw, default: nil) { return st }
        let d = draft(of: s)
        var st = CompassState()
        st.goals = d.goals.filter { !$0.title.trimmed.isEmpty }.map { g in
            .init(uid: g.id ?? UUID().uuidString, title: g.title, domainUid: g.domain,
                  domain: seedDomainList.first { $0.0 == g.domain }?.1 ?? g.domain, value: nil, timeframe: g.timeframe)
        }
        st.highQualityHours = d.assessment.highQualityHours
        st.pastStickyHabits = d.assessment.pastStickyHabits ?? []
        return st
    }

    static func draft(of s: CompassSnapshot) -> CompassDraft {
        var d = CompassDraft()
        d.assessment = JSONText.decode(CompassDraft.AssessmentForm.self, s.assessment, default: .init())
        d.vision = JSONText.decode(CompassDraft.VisionForm.self, s.vision, default: .init())
        d.goals = JSONText.decode([CompassDraft.GoalForm].self, s.goals, default: []).map { g in
            var g = g
            if g.id == nil { g.id = UUID().uuidString }
            return g
        }
        return d
    }

    /// Put a snapshot back: its values and goals become the live ones (others
    /// are archived or shelved, never deleted), and how-you-work returns.
    /// Ratings aren't touched — they're history, not a setting.
    static func restore(_ s: CompassSnapshot, profile: Profile, now: Date = Date(), ctx: ModelContext) throws {
        let st = state(of: s)

        if s.state != nil {
            let keep = st.values.map { $0.trimmed.lowercased() }
            for v in try ctx.fetch(FetchDescriptor<LifeValue>()) where v.archivedAt == nil && !keep.contains(v.text.trimmed.lowercased()) {
                v.archivedAt = now
            }
            for (i, text) in st.values.enumerated() { try addValue(text, ctx: ctx, now: now)?.sortOrder = i }
        }

        let values = try ctx.fetch(FetchDescriptor<LifeValue>())
        let goals = try ctx.fetch(FetchDescriptor<Goal>())
        var restored = Set<ObjectIdentifier>()
        for gs in st.goals {
            let g = goals.first { $0.uid == gs.uid || $0.sourceId == gs.uid } ?? {
                let g = Goal(title: gs.title)
                g.sourceNote = "compass"
                g.sourceId = gs.uid
                g.createdAt = now
                ctx.insert(g)
                return g
            }()
            g.title = gs.title
            g.domain = gs.domainUid
            g.timeframe = gs.timeframe
            if let v = gs.value { g.valueUid = values.first { $0.text.trimmed.lowercased() == v.trimmed.lowercased() }?.uid }
            g.status = "active"
            g.updatedAt = now
            restored.insert(ObjectIdentifier(g))
            // An area the snapshot used that's since been archived comes back.
            if let dom = try ctx.fetch(FetchDescriptor<LifeDomain>()).first(where: { $0.uid == gs.domainUid }) { dom.archivedAt = nil }
        }
        for g in goals where g.status == "active" && !restored.contains(ObjectIdentifier(g)) {
            g.status = "shelved"
            g.updatedAt = now
        }
        try saveHowYouWork(hours: st.highQualityHours, sticky: st.pastStickyHabits, profile: profile, ctx: ctx, now: now)
    }

    /// Start fresh: archive values, shelve goals, clear how-you-work. Habits
    /// are never paused — they keep running and land in Unassigned. Rating
    /// history and snapshots stay.
    static func reset(profile: Profile, now: Date = Date(), ctx: ModelContext) throws {
        for v in try ctx.fetch(FetchDescriptor<LifeValue>()) where v.archivedAt == nil { v.archivedAt = now }
        for g in try ctx.fetch(FetchDescriptor<Goal>()) where g.status == "active" {
            g.status = "shelved"
            g.updatedAt = now
        }
        try saveHowYouWork(hours: nil, sticky: [], profile: profile, ctx: ctx, now: now)
    }
}
