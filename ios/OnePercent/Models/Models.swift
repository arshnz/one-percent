import Foundation
import SwiftData

// The on-device data model — the Prisma schema minus everything that only made
// sense with a server (users table, push subscriptions, sync bookkeeping, raw
// Garmin payloads, the Vision Canvas).
//
// Written to be CloudKit-ready from day one: every stored property has a
// default, every relationship is optional, and nothing is @Attribute(.unique).
// CloudKit rejects a model that breaks any of those, and retrofitting them
// after real data exists is a migration nobody wants.
//
// Field names and value conventions match the web app exactly — dates as local
// "YYYY-MM-DD" strings, statuses as the same string enums, JSON blobs kept as
// JSON strings — so the ported logic reads like the TypeScript it came from.
// `uid` carries the original Prisma cuid for imported rows.

/// The single person using the app. Folds in the old User and Workstation rows,
/// since on a phone there is exactly one of each.
@Model final class Profile {
    var uid: String = UUID().uuidString
    var name: String?
    var timezone: String = "Pacific/Auckland"
    var personalContext: String?
    /// Free-text statement of life purpose, shown at the top of the Compass.
    var lifePurpose: String?
    /// JSON array of milestone IDs already celebrated with a banner/sheet.
    var celebratedMilestones: String = "[]"
    /// JSON — the Compass self-assessment.
    var assessment: String?
    /// JSON — an in-progress Compass draft.
    var compassDraft: String?
    /// JSON array of strings — cached "What the data says".
    var momentumInsights: String?
    var momentumInsightsAt: Date?
    /// Master switch for every local notification this app schedules. Off here
    /// means nothing is queued at all, whatever the individual switches say.
    var remindersEnabled: Bool = true
    /// Per-habit nudges at each habit's own reminder time.
    var habitRemindersEnabled: Bool = true
    /// The morning digest — today's intentions in one notification.
    ///
    /// Replaces the server's 6am digest email (`server/src/lib/digest.ts`),
    /// which was the last of the four daily mails with no on-device
    /// equivalent. Default kept at 6am so the swap is like-for-like.
    var digestEnabled: Bool = true
    /// "HH:MM", 24-hour, in the profile's timezone.
    var digestTime: String = "06:00"
    /// The Sunday check-in nudge.
    var checkInNudgeEnabled: Bool = true
    /// "HH:MM", 24-hour. Was hard-coded at 17:00 before it became a setting.
    var checkInTime: String = "17:00"
    /// How many habits can be anchors at once. Lowering it never strips an
    /// existing anchor; it only stops new ones past the cap.
    var anchorLimit: Int = 3
    /// The monthly "rate your areas" nudge — only fires once ~4 weeks pass
    /// without a rating.
    var ratingNudgeEnabled: Bool = true
    /// Opt-in Compass reminder for your life purpose.
    var purposeReminderEnabled: Bool = false
    /// JSON array of "HH:MM" times (24-hour) for life purpose reminders.
    var purposeReminderTimes: String = #"["12:30"]"#
    /// JSON array of weekdays (0 = Sunday … 6 = Saturday) for life purpose reminders.
    var purposeReminderDays: String = "[0,1,2,3,4,5,6]"
    /// Opt-in Compass reminder for your values.
    var valuesReminderEnabled: Bool = false
    /// JSON array of "HH:MM" times (24-hour) for values reminders.
    var valuesReminderTimes: String = #"["09:00"]"#
    /// JSON array of weekdays (0 = Sunday … 6 = Saturday) for values reminders.
    var valuesReminderDays: String = "[0,1,2,3,4,5,6]"
    /// "rotate" (highlight one value per reminder) | "all" (show all active values together).
    var valuesReminderMode: String = "rotate"
    var createdAt: Date = Date()

    init() {}
}

@Model final class Goal {
    var uid: String = UUID().uuidString
    var title: String = ""
    var domain: String = "health"
    var whyText: String?
    var timeframe: String?
    var sourceNote: String?
    var sourceId: String?
    /// The LifeValue this goal serves — its "why". Nil = none picked.
    var valueUid: String?
    var status: String = "active"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    @Relationship(deleteRule: .nullify, inverse: \Habit.goal) var habits: [Habit]? = []

    init(title: String) { self.title = title }
}

@Model final class Habit {
    var uid: String = UUID().uuidString
    var goal: Goal?
    /// "build" | "break"
    var kind: String = "build"
    /// "abstain" | "taper" (break habits only)
    var breakMode: String?
    var avoidTrigger: String?
    var replacementAction: String?
    var frictionDevice: String?
    /// "hold" | "yesno"
    var checkStyle: String = "hold"
    var checkQuestion: String?
    var title: String = ""
    /// The verb Today leads with ("Meditate", "Skip the scroll"); the title
    /// is the identity behind it. Nil on older habits until backfilled.
    var action: String?
    var whyText: String?
    var whyImageData: Data?
    var anchorRoutine: String?
    var cueType: String = "habit_stack"
    var cueTime: String?
    var cueLocation: String?
    var failSafeAction: String = ""
    var celebration: String?
    var temptationBundle: String?
    /// "days" | "weekly"
    var scheduleType: String = "days"
    /// JSON array of weekdays, 0 = Sunday.
    var scheduleDays: String = "[0,1,2,3,4,5,6]"
    var timesPerWeek: Int?
    var reminderTime: String?
    var reminderEnabled: Bool = true
    /// Apple Health auto-tick (see HealthLink): a HealthMetric raw value, or nil
    /// for a habit that's only ever logged by hand.
    var healthMetric: String?
    /// The day's reading at or above this ticks the habit, in the metric's unit.
    var healthThreshold: Double?
    /// Workout links only: a BodyActivity type name ("yoga"), nil = any workout.
    var healthWorkoutType: String?
    /// JSON array of dates whose auto-tick the person undid, so Health doesn't
    /// put them back on the next read.
    var healthDeclined: String = "[]"
    var nightstandRule: String?
    /// JSON array of { obstacle, plan }.
    var setbackPlans: String = "[]"
    var systemFocusConfirmed: Bool = false
    /// JSON object of per-section notes.
    var sectionNotes: String = "{}"
    /// An anchor habit: non-negotiable, the floor that holds on the worst
    /// days. Pinned above everything else on Today. Not to be confused with
    /// `anchorRoutine`, the habit-stacking cue ("After I…").
    var isAnchor: Bool = false
    /// Curated swatch key from Theme.habitSwatches ("sage", "slate", ...), or nil for automatic.
    var accentColor: String?
    var pausedAt: Date?
    var archivedAt: Date?
    /// In the Hall of Fame: mastered and retired from Today. Always set
    /// together with `archivedAt`, so every live-habit filter already leaves
    /// it out while its history stays on the curve. See DailyLoop.induct.
    var masteredAt: Date?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Phase.habit) var phases: [Phase]? = []
    @Relationship(deleteRule: .cascade, inverse: \HabitLog.habit) var logs: [HabitLog]? = []
    @Relationship(deleteRule: .cascade, inverse: \AutomaticityCheck.habit) var checks: [AutomaticityCheck]? = []
    @Relationship(deleteRule: .cascade, inverse: \HabitMetricLink.habit) var metricLinks: [HabitMetricLink]? = []

    init(title: String, failSafeAction: String) {
        self.title = title
        self.failSafeAction = failSafeAction
    }

    var sortedPhases: [Phase] { (phases ?? []).sorted { $0.phaseNumber < $1.phaseNumber } }
    var activePhase: Phase? { sortedPhases.first { $0.status == "active" || $0.status == "ready" } }
}

@Model final class Phase {
    var uid: String = UUID().uuidString
    var habit: Habit?
    var phaseNumber: Int = 1
    var targetText: String = ""
    var definitionOfDone: String?
    var targetCount: Int = 30
    var dailyLimit: Int?
    /// "locked" | "active" | "ready" | "graduated"
    var status: String = "active"
    var graduatedAt: Date?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    @Relationship(deleteRule: .nullify, inverse: \HabitLog.phase) var logs: [HabitLog]? = []
    @Relationship(deleteRule: .cascade, inverse: \AutomaticityCheck.phase) var checks: [AutomaticityCheck]? = []

    init(phaseNumber: Int, targetText: String) {
        self.phaseNumber = phaseNumber
        self.targetText = targetText
    }
}

@Model final class AutomaticityCheck {
    var uid: String = UUID().uuidString
    var habit: Habit?
    var phase: Phase?
    /// JSON array of 4 ints (1–5 agreement).
    var scores: String = "[]"
    var mean: Double = 0
    var passed: Bool = false
    var createdAt: Date = Date()

    init() {}
}

@Model final class HabitLog {
    var uid: String = UUID().uuidString
    var habit: Habit?
    var phase: Phase?
    /// Local "YYYY-MM-DD". One log per habit per date (enforced in code — CloudKit
    /// can't hold a unique constraint).
    var date: String = ""
    /// "target" | "failsafe" | "miss"
    var status: String = "target"
    var quantity: Int?
    var goldilocks: String?
    /// JSON array of reason keys.
    var missReasons: String = "[]"
    var missNote: String?
    /// "health" when Apple Health ticked it; nil when logged by hand.
    var source: String?
    var createdAt: Date = Date()

    init(date: String, status: String) {
        self.date = date
        self.status = status
    }

    var isSuccess: Bool { status == "target" || status == "failsafe" }
}

@Model final class HabitMetricLink {
    var uid: String = UUID().uuidString
    var habit: Habit?
    var metric: String = ""
    var direction: String = ""
    var lagDays: Int = 1
    var createdAt: Date = Date()

    init() {}
}

@Model final class CheckIn {
    var uid: String = UUID().uuidString
    /// Monday of the reviewed week, "YYYY-MM-DD". Unique, enforced in code.
    var weekOf: String = ""
    var rating: Int?
    var tinyVictory: String?
    var workingWell: String?
    var notWorking: String?
    /// JSON array.
    var obstacles: String = "[]"
    var freeform: String?
    var aiSummary: String?
    /// "completed" | "snoozed" | "skipped"
    var status: String = "completed"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(weekOf: String) { self.weekOf = weekOf }
}

@Model final class CompassSnapshot {
    var uid: String = UUID().uuidString
    var label: String?
    /// JSON — a CompassState (values, ratings, goals, how you work). Nil on
    /// snapshots saved before the one-page Compass; those read the old fields.
    var state: String?
    /// JSON.
    var assessment: String = "{}"
    /// JSON.
    var vision: String = "{}"
    /// JSON.
    var goals: String = "[]"
    var createdAt: Date = Date()

    init() {}
}

@Model final class CoachConversation {
    var uid: String = UUID().uuidString
    var title: String = "New chat"
    var createdAt: Date = Date()
    var lastMessageAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \CoachMessage.conversation) var messages: [CoachMessage]? = []

    init() {}

    var sortedMessages: [CoachMessage] { (messages ?? []).sorted { $0.createdAt < $1.createdAt } }
}

@Model final class CoachMessage {
    var uid: String = UUID().uuidString
    var conversation: CoachConversation?
    /// "user" | "model"
    var role: String = "user"
    var text: String = ""
    var createdAt: Date = Date()

    init(role: String, text: String) {
        self.role = role
        self.text = text
    }
}

/// One day of body metrics. Imported Garmin history keeps every column it had;
/// Apple Health fills the subset it can (source "health").
@Model final class BodyDay {
    var uid: String = UUID().uuidString
    var date: String = ""
    /// "garmin" | "health"
    var source: String = "garmin"
    var sleepMinutes: Int?
    var deepMinutes: Int?
    var remMinutes: Int?
    var sleepScore: Int?
    var restingHr: Int?
    var hrvNight: Int?
    var bodyBatteryHigh: Int?
    var bodyBatteryLow: Int?
    var stressAvg: Int?
    var respirationAvg: Double?
    var steps: Int?
    var activeMinutes: Int?
    var sedentarySeconds: Int?
    var sleepStartMin: Int?
    var sleepEndMin: Int?
    var avgSleepStress: Double?
    var awakeCount: Int?
    var bodyBatteryAtWake: Int?
    var lowStressSeconds: Int?
    var highStressSeconds: Int?
    var minHeartRate: Int?
    var maxHeartRate: Int?
    var avgWakingRespiration: Double?
    var fetchedAt: Date = Date()

    init(date: String, source: String) {
        self.date = date
        self.source = source
    }
}

@Model final class BodyActivity {
    var uid: String = UUID().uuidString
    var source: String = "garmin"
    var externalId: String = ""
    var type: String = ""
    var startedAt: Date = Date()
    var localDate: String = ""
    var durationSec: Int = 0
    var distanceM: Double?
    var avgHr: Int?

    init() {}
}

/// A passage of the book the coach grounds its answers in. The embedding is
/// computed on-device (NLEmbedding) after import.
@Model final class BookChunk {
    var idx: Int = 0
    var content: String = ""
    var embedding: Data?

    init(idx: Int, content: String) {
        self.idx = idx
        self.content = content
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Profile.self, Goal.self, Habit.self, Phase.self, AutomaticityCheck.self,
        HabitLog.self, HabitMetricLink.self, CheckIn.self, CompassSnapshot.self,
        CoachConversation.self, CoachMessage.self, BodyDay.self, BodyActivity.self,
        BookChunk.self, LifeDomain.self, DomainRating.self, LifeValue.self,
        Sprint.self,
    ]
}

// MARK: The Compass — values, areas of life, and how each area is going.

/// An area of life (Health, Career…). The five seeded ones keep the old
/// domain keys as their uid, so `Goal.domain` needs no migration.
@Model final class LifeDomain {
    var uid: String = UUID().uuidString
    var name: String = ""
    var sortOrder: Int = 0
    var archivedAt: Date?
    var createdAt: Date = Date()

    init(uid: String = UUID().uuidString, name: String, sortOrder: Int) {
        self.uid = uid
        self.name = name
        self.sortOrder = sortOrder
    }
}

/// "How is this area going, 1–5?" A new row per day rated; the latest is Now.
@Model final class DomainRating {
    var uid: String = UUID().uuidString
    var domainUid: String = ""
    var score: Int = 3
    var note: String?
    /// Local "YYYY-MM-DD".
    var date: String = ""
    var createdAt: Date = Date()

    init(domainUid: String, score: Int, date: String) {
        self.domainUid = domainUid
        self.score = score
        self.date = date
    }
}

/// Something that matters most — the roots goals hang their "why" on.
@Model final class LifeValue {
    var uid: String = UUID().uuidString
    var text: String = ""
    var sortOrder: Int = 0
    var archivedAt: Date?
    var createdAt: Date = Date()

    init(text: String, sortOrder: Int) {
        self.text = text
        self.sortOrder = sortOrder
    }
}

// MARK: Short-Term Sprints (opt-in 7/14/21-day challenges with daily journal logging)

/// A finite personal focus challenge — max 1 active at a time. Tracks either a
/// single habit, all due habits, or a standalone custom challenge with its own
/// daily check-offs and journal logbook.
@Model final class Sprint {
    var uid: String = UUID().uuidString
    var title: String = ""
    /// "habit" | "all_habits" | "custom"
    var kind: String = "custom"
    /// Linked Habit.uid when kind == "habit".
    var habitUid: String?
    /// Inclusive local start date ("YYYY-MM-DD").
    var startDate: String = ""
    /// Total calendar length in days (e.g. 7, 14, 21).
    var durationDays: Int = 14
    /// Forgiving target (e.g. 12 of 14 days).
    var targetDays: Int = 12
    /// Optional real-world finish-line reward.
    var reward: String?
    /// JSON array of local "YYYY-MM-DD" dates checked off manually (custom sprints).
    var loggedDates: String = "[]"
    /// JSON object mapping "YYYY-MM-DD" -> daily journal entry text.
    var dailyNotes: String = "{}"
    /// Closing reflection written when finishing the sprint.
    var closingNote: String?
    /// "active" | "completed" | "ended"
    var status: String = "active"
    var completedAt: Date?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(
        title: String,
        kind: String,
        habitUid: String? = nil,
        startDate: String,
        durationDays: Int,
        targetDays: Int,
        reward: String? = nil
    ) {
        self.title = title
        self.kind = kind
        self.habitUid = habitUid
        self.startDate = startDate
        self.durationDays = durationDays
        self.targetDays = targetDays
        self.reward = reward
    }
}
