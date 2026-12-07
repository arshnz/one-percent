import Foundation
import SwiftData
import UserNotifications

// Reminders as local notifications — the on-device replacement for the
// server's 15-minute cron (server/src/lib/reminders.ts, checkinNudge.ts).
//
// The cron decided at send time; a phone has to decide ahead of time. So the
// whole next week is planned from what's known now and re-planned every time
// something changes (a vote, an edit, opening the app). The rules are the
// cron's, applied per future day:
//
//   - fixed days: remind on the habit's weekdays
//   - weekly quota: stay quiet while there's slack; speak up once the buffer
//     is gone (reps left == days left), plus one Thursday nudge if the week
//     hasn't started — planned assuming no more reps land before that day,
//     and re-planned the moment one does
//   - never on a day already voted
//   - the weekly check-in nudge, Sunday 5pm, unless that week's is done

enum Reminders {
    static let horizonDays = 7
    /// Thursday — late enough that a quiet Mon–Wed means something, early
    /// enough to leave four days to make good on a weekly quota.
    static let midWeekNudgeDay = 4
    static let checkInHour = 17
    static let digestHour = 6
    static let defaultPurposeMinutes = 12 * 60 + 30
    static let defaultValuesMinutes = 9 * 60
    static let maxPending = 64
    static let prefix = "op."

    struct CompassReminder: Equatable {
        var enabled = false
        /// Minutes from midnight, sorted & deduplicated.
        var times: [Int] = []
        /// Weekdays 0 = Sunday … 6 = Saturday.
        var days: Set<Int> = Set(0...6)
        /// Values only: true = rotate one value per reminder; false = list all active values.
        var rotateValues = true
    }

    /// What the user has switched on, and when.
    ///
    /// Every notification this app sends is individually switchable and
    /// individually timed — which is the point of it living on the phone
    /// rather than in a cron. The server sent what it sent; this does not.
    /// Defaults match the old server times exactly, so nothing moves until it
    /// is deliberately moved.
    struct Prefs: Equatable {
        var habitReminders = true
        var digest = true
        var digestMinutes = digestHour * 60
        var checkIn = true
        var checkInMinutes = checkInHour * 60
        var purpose = CompassReminder(enabled: false, times: [defaultPurposeMinutes], days: Set(0...6), rotateValues: false)
        var values = CompassReminder(enabled: false, times: [defaultValuesMinutes], days: Set(0...6), rotateValues: true)

        static let `default` = Prefs()

        init() {}

        init(_ p: Profile?) {
            guard let p else { return }
            habitReminders = p.habitRemindersEnabled
            digest = p.digestEnabled
            digestMinutes = LocalDate.parseHHMM(p.digestTime) ?? Reminders.digestHour * 60
            checkIn = p.checkInNudgeEnabled
            checkInMinutes = LocalDate.parseHHMM(p.checkInTime) ?? Reminders.checkInHour * 60
            purpose = CompassReminder(
                enabled: p.purposeReminderEnabled,
                times: Reminders.parseTimes(p.purposeReminderTimes, fallback: [Reminders.defaultPurposeMinutes]),
                days: Reminders.parseDays(p.purposeReminderDays),
                rotateValues: false
            )
            values = CompassReminder(
                enabled: p.valuesReminderEnabled,
                times: Reminders.parseTimes(p.valuesReminderTimes, fallback: [Reminders.defaultValuesMinutes]),
                days: Reminders.parseDays(p.valuesReminderDays),
                rotateValues: p.valuesReminderMode != "all"
            )
        }
    }

    static func parseTimes(_ json: String, fallback: [Int]) -> [Int] {
        let parsed = Set(JSONText.strings(json).compactMap { LocalDate.parseHHMM($0) }).sorted()
        return parsed.isEmpty ? fallback : parsed
    }

    static func parseDays(_ json: String) -> Set<Int> {
        let raw = JSONText.decode([Int].self, json, default: Array(0...6))
        return Set(raw.filter { (0...6).contains($0) })
    }

    static func formatClock(_ mins: Int) -> String {
        let clamped = max(0, min(1439, mins))
        let h24 = clamped / 60, m = clamped % 60
        let period = h24 < 12 ? "AM" : "PM"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return m == 0 ? "\(h12) \(period)" : String(format: "%d:%02d %@", h12, m, period)
    }

    static func daysLabel(_ days: Set<Int>) -> String {
        let weekdays: Set<Int> = [1, 2, 3, 4, 5]
        let weekend: Set<Int> = [0, 6]
        if days.count == 7 { return "Daily" }
        if days == weekdays { return "Weekdays" }
        if days == weekend { return "Weekends" }
        let short = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        // Mon–Sun display order
        let ordered = [1, 2, 3, 4, 5, 6, 0].filter { days.contains($0) }
        return ordered.map { short[$0] }.joined(separator: ", ")
    }

    static func summaryLine(_ c: CompassReminder) -> String {
        guard c.enabled, !c.times.isEmpty, !c.days.isEmpty else { return "Off" }
        let timesStr = c.times.map(formatClock).joined(separator: ", ")
        return "\(timesStr) · \(daysLabel(c.days))"
    }

    struct Planned: Equatable {
        let id: String
        let date: String
        let minutes: Int
        let title: String
        let body: String
    }

    /// Pure planning, separate from the notification center so it can be tested.
    static func plan(
        habits all: [Habit],
        checkIns: [CheckIn],
        now: Date,
        tz: String,
        prefs: Prefs = .default,
        ratingNudge: String? = nil,
        lifePurpose: String? = nil,
        values: [String] = []
    ) -> [Planned] {
        let today = LocalDate.of(now, tz: tz)
        let nowMin = LocalDate.minutesOfDay(now, tz: tz)
        let live = all.filter { $0.archivedAt == nil && $0.pausedAt == nil }
        var out: [Planned] = []

        for h in live where h.reminderEnabled && prefs.habitReminders {
            guard let minutes = LocalDate.parseHHMM(h.reminderTime) else { continue }
            let sched = Schedule(h)
            let hits = Set((h.logs ?? []).filter(\.isSuccess).map(\.date))
            let logged = Set((h.logs ?? []).map(\.date))
            let bounds = ScheduleBounds(h, tz: tz)

            for k in 0..<horizonDays {
                let date = LocalDate.shift(today, by: k)
                if k == 0 && minutes <= nowMin { continue }
                if logged.contains(date) { continue }
                let weekday = LocalDate.weekday(date)
                switch sched {
                case .days(let days):
                    if !days.contains(weekday) { continue }
                case .weekly:
                    guard let p = ScheduleResolver.weekProgress(sched, today: date, hitDates: hits, bounds: bounds),
                          p.remaining > 0 else { continue }
                    let midWeek = p.hits == 0 && weekday == midWeekNudgeDay
                    if !p.obligatedToday && !midWeek { continue }
                }
                let (title, body) = text(for: h)
                out.append(Planned(id: "\(prefix)\(h.uid).\(date)", date: date, minutes: minutes, title: title, body: body))
            }
        }

        if !live.isEmpty && prefs.checkIn {
            for k in 0..<horizonDays {
                let date = LocalDate.shift(today, by: k)
                guard LocalDate.weekday(date) == 0 else { continue }
                if k == 0 && prefs.checkInMinutes <= nowMin { continue }
                let weekOf = LocalDate.mondayOf(date)
                if checkIns.contains(where: { $0.weekOf == weekOf }) { continue }
                out.append(Planned(
                    id: "\(prefix)checkin.\(date)", date: date, minutes: prefs.checkInMinutes,
                    title: "Your weekly check-in is ready",
                    body: "Take five minutes to look back on the week — what worked, what didn’t, what’s next."
                ))
            }
        }
        // ── The morning digest ────────────────────────────────────────────
        //
        // The on-device replacement for server/src/lib/digest.ts, the last of
        // the daily emails with no equivalent here. One notification listing
        // today's implementation intentions, rather than one per habit — the
        // whole point of a digest is that it is a single look at the day.
        //
        // Planned per future day against what is due THAT day, using the same
        // schedule rules the per-habit nudges use, so a digest never lists a
        // habit that is not actually on today. A day with nothing due gets no
        // digest at all rather than an empty one.
        if prefs.digest {
            for k in 0..<horizonDays {
                let date = LocalDate.shift(today, by: k)
                if k == 0 && prefs.digestMinutes <= nowMin { continue }
                let due = live.filter { h in
                    if loggedFor(h).contains(date) { return false }
                    switch Schedule(h) {
                    case .days(let days):
                        return days.contains(LocalDate.weekday(date))
                    case .weekly:
                        guard let pr = ScheduleResolver.weekProgress(
                            Schedule(h), today: date, hitDates: hitsFor(h), bounds: ScheduleBounds(h, tz: tz)
                        ) else { return false }
                        return pr.remaining > 0
                    }
                }
                guard !due.isEmpty else { continue }
                out.append(Planned(
                    id: "\(prefix)digest.\(date)",
                    date: date,
                    minutes: prefs.digestMinutes,
                    title: "Today's intentions — \(due.count) habit\(due.count == 1 ? "" : "s")",
                    body: due.map(intentionLine).joined(separator: "\n")
                ))
            }
        }

        // ── The monthly "rate your areas" nudge ───────────────────────────
        //
        // `ratingNudge` is the day it's due (Compass.nudgeDate), or nil when
        // it's switched off. When overdue, nudge on the next Sunday (at most
        // once a week rather than nagging every single day).
        if let due = ratingNudge {
            var date = due
            if date < today || (date == today && prefs.checkInMinutes <= nowMin) {
                let wd = LocalDate.weekday(today)
                let daysToSunday = wd == 0 ? (prefs.checkInMinutes > nowMin ? 0 : 7) : (7 - wd)
                date = LocalDate.shift(today, by: daysToSunday)
            }
            out.append(Planned(
                id: "\(prefix)rating.\(date)", date: date, minutes: prefs.checkInMinutes,
                title: "How’s life looking?",
                body: "It’s been a few weeks — take a minute to rate your areas in the Compass."
            ))
        }

        // ── Compass: Life purpose reminders ───────────────────────────────
        if prefs.purpose.enabled,
           let purposeText = lifePurpose?.trimmed.nonEmpty,
           !prefs.purpose.times.isEmpty,
           !prefs.purpose.days.isEmpty {
            let sortedTimes = Set(prefs.purpose.times).sorted()
            for k in 0..<horizonDays {
                let date = LocalDate.shift(today, by: k)
                guard prefs.purpose.days.contains(LocalDate.weekday(date)) else { continue }
                for mins in sortedTimes {
                    if k == 0 && mins <= nowMin { continue }
                    out.append(Planned(
                        id: "\(prefix)purpose.\(date).\(mins)",
                        date: date,
                        minutes: mins,
                        title: "Your life purpose",
                        body: purposeText
                    ))
                }
            }
        }

        // ── Compass: Values reminders ─────────────────────────────────────
        let liveValues = values.compactMap { $0.trimmed.nonEmpty }
        if prefs.values.enabled,
           !liveValues.isEmpty,
           !prefs.values.times.isEmpty,
           !prefs.values.days.isEmpty {
            let sortedTimes = Set(prefs.values.times).sorted()
            for k in 0..<horizonDays {
                let date = LocalDate.shift(today, by: k)
                guard prefs.values.days.contains(LocalDate.weekday(date)) else { continue }
                let dayIdx = LocalDate.dayIndex(date)
                for (slot, mins) in sortedTimes.enumerated() {
                    if k == 0 && mins <= nowMin { continue }
                    let title: String
                    let body: String
                    if prefs.values.rotateValues || liveValues.count == 1 {
                        let pick = abs(dayIdx * sortedTimes.count + slot) % liveValues.count
                        title = "Your value · \(liveValues[pick])"
                        body = "Pause for a moment — let this guide your next choice."
                    } else {
                        title = "Your values"
                        body = liveValues.joined(separator: " · ")
                    }
                    out.append(Planned(
                        id: "\(prefix)values.\(date).\(mins)",
                        date: date,
                        minutes: mins,
                        title: title,
                        body: body
                    ))
                }
            }
        }

        return out
    }

    private static func hitsFor(_ h: Habit) -> Set<String> {
        Set((h.logs ?? []).filter(\.isSuccess).map(\.date))
    }

    private static func loggedFor(_ h: Habit) -> Set<String> {
        Set((h.logs ?? []).map(\.date))
    }

    /// One habit's implementation intention, as a sentence.
    ///
    /// Mirrors `intentionLine()` in server/src/lib/digest.ts and the cue line
    /// on the habit card, so the notification, the email that preceded it and
    /// the card all phrase the same habit the same way.
    static func intentionLine(for h: Habit) -> String {
        if h.kind == "break" {
            let rawInstead = h.replacementAction?.trimmed.nonEmpty ?? h.action?.trimmed.nonEmpty ?? ""
            let instead = lowerFirst(stripIWill(rawInstead))
            let trigger = h.avoidTrigger?.trimmed.nonEmpty
            if let trigger, !instead.isEmpty { return "When \(trigger), I'll \(instead) instead" }
            if !instead.isEmpty { return "I'll \(instead) instead of slipping" }
            return "Stay free today — one clean day is a vote"
        }
        let phaseTarget = Phases.current(h)?.targetText.trimmed.nonEmpty ?? ""
        let fallbackAction = buildActionPhrase(h, target: phaseTarget)
        let action = lowerFirst(stripIWill(h.failSafeAction.trimmed.nonEmpty ?? fallbackAction))
        var cue = ""
        switch h.cueType {
        case "habit_stack": if let a = h.anchorRoutine?.trimmed.nonEmpty { cue = "After I \(a)" }
        case "time": if let t = h.cueTime?.trimmed.nonEmpty { cue = "At \(formatClock(t))" }
        case "location": if let l = h.cueLocation?.trimmed.nonEmpty { cue = "When I get to \(l)" }
        default: break
        }
        if cue.isEmpty { return action.isEmpty ? h.title : "I will \(action)" }
        if action.isEmpty { return "\(cue) — \(h.title)" }
        return "\(cue), I will \(action)"
    }

    private static func stripIWill(_ s: String) -> String {
        s.replacingOccurrences(of: #"^i will\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// Combine a habit's action verb and current phase target into a natural phrase
    /// ("Meditate for 8 minutes") so reminders never say "Time to 8 minutes".
    private static func buildActionPhrase(_ h: Habit, target: String) -> String {
        if let action = h.action?.trimmed.nonEmpty {
            let line = TodayState.voteLine(action: action, target: target)
            return line.main + (TodayState.amountPhrase(line.detail) ?? "")
        }
        return target
    }

    /// Lowercase the leading character unless the word is an acronym ("HIIT").
    private static func lowerFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        if let second = s.dropFirst().first, second.isUppercase { return s }
        return first.lowercased() + s.dropFirst()
    }

    private static func formatClock(_ raw: String) -> String {
        guard let mins = LocalDate.parseHHMM(raw) else { return raw }
        return formatClock(mins)
    }

    /// Break habits get a pre-emptive guard at the moment of risk; build habits
    /// get the usual "cast your vote".
    static func text(for h: Habit) -> (String, String) {
        let phaseTarget = Phases.current(h)?.targetText.trimmed.nonEmpty ?? ""
        let bundle = h.temptationBundle?.trimmed.nonEmpty
        let replacement = h.replacementAction?.trimmed.nonEmpty ?? h.action?.trimmed.nonEmpty
        let trigger = h.avoidTrigger?.trimmed.nonEmpty
        if h.kind == "break" {
            return (
                trigger.map { "Heads up: \($0) usually hits about now" } ?? "Stay strong — your risky moment is here",
                replacement.map { "Your move instead: \($0)." } ?? "Ride out the urge — a clean day is the vote."
            )
        }
        let what = buildActionPhrase(h, target: phaseTarget)
        let prompt = what.isEmpty ? h.title : lowerFirst(what)
        return (
            "Time to \(prompt)",
            bundle.map { "Make it a treat — \($0)." } ?? "Cast today's vote — even the 2-minute version counts."
        )
    }

    /// The soonest planned notification, for Settings to show that reminders
    /// are really queued on this phone.
    static func next() async -> (title: String, at: Date)? {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending
            .filter { $0.identifier.hasPrefix(prefix) }
            .compactMap { r in (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate().map { (r.content.title, $0) } }
            .min { $0.1 < $1.1 }
    }

    /// Convenience helper that reads current SwiftData state and replans notifications.
    @MainActor
    static func reschedule(ctx: ModelContext, now: Date = Date()) async {
        let profile = (try? ctx.fetch(FetchDescriptor<Profile>()))?.first
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>())) ?? []
        let checkIns = (try? ctx.fetch(FetchDescriptor<CheckIn>())) ?? []
        let values = Compass.activeValues((try? ctx.fetch(FetchDescriptor<LifeValue>())) ?? []).map(\.text)
        let tz = profile?.timezone ?? TimeZone.current.identifier
        let enabled = profile?.remindersEnabled ?? true
        let prefs = Prefs(profile)
        let ratingNudge = Compass.plannedNudge(profile: profile, ctx: ctx, tz: tz)
        await reschedule(
            habits: habits,
            checkIns: checkIns,
            tz: tz,
            enabled: enabled,
            prefs: prefs,
            ratingNudge: ratingNudge,
            lifePurpose: profile?.lifePurpose,
            values: values,
            now: now
        )
    }

    /// Replace every pending One Percent notification with a fresh plan.
    static func reschedule(
        habits: [Habit],
        checkIns: [CheckIn],
        tz: String,
        enabled: Bool = true,
        prefs: Prefs = .default,
        ratingNudge: String? = nil,
        lifePurpose: String? = nil,
        values: [String] = [],
        now: Date = Date()
    ) async {
        let center = UNUserNotificationCenter.current()
        #if os(macOS)
        // The iPhone owns reminders; with the data synced, a Mac planning the
        // same ones would send every nudge twice.
        let planned: [Planned] = []
        #else
        let raw = enabled
            ? plan(
                habits: habits,
                checkIns: checkIns,
                now: now,
                tz: tz,
                prefs: prefs,
                ratingNudge: ratingNudge,
                lifePurpose: lifePurpose,
                values: values
            )
            : []
        // Sort chronologically and respect iOS's 64-pending-notification limit so
        // the soonest reminders across habits, digest, and Compass always land.
        let planned = Array(raw.sorted { ($0.date, $0.minutes, $0.id) < ($1.date, $1.minutes, $1.id) }.prefix(maxPending))
        #endif
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined && !planned.isEmpty {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }

        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz) ?? .current
        for p in planned {
            let parts = p.date.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            var dc = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: p.minutes / 60, minute: p.minutes % 60)
            dc.timeZone = cal.timeZone
            let content = UNMutableNotificationContent()
            content.title = p.title
            content.body = p.body
            content.sound = .default
            let isCompass = p.id.hasPrefix("\(prefix)rating.") || p.id.hasPrefix("\(prefix)purpose.") || p.id.hasPrefix("\(prefix)values.")
            content.userInfo = ["tab": isCompass ? "compass" : "today"]
            let req = UNNotificationRequest(identifier: p.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: false))
            try? await center.add(req)
        }
    }
}

extension String {
    nonisolated var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}
