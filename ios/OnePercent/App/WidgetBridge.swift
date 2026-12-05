import Foundation
import SwiftData
#if os(iOS)
import WidgetKit
#endif

// Keeps the Today widget's snapshot in step with Today, and flushes any votes
// cast interactively from the Home Screen widget into SwiftData.
enum WidgetBridge {
    static func snapshot(_ p: TodayPayload, tz: String) -> WidgetSnapshot {
        let rows = TodayState.sorted(p).map { item -> WidgetSnapshot.Row in
            let h = item.habit
            let days: [Int]? = {
                if case .days(let d) = Schedule(h) { return d }
                return nil
            }()
            let tier = TodayState.tier(item, weekday: p.weekday)
            let phaseTarget = item.phase?.targetText.trimmed.nonEmpty ?? ""
            let title: String
            let action: String
            if let verb = h.action?.trimmed.nonEmpty {
                let line = TodayState.voteLine(action: verb, target: phaseTarget)
                title = line.main
                action = line.detail ?? line.main
            } else {
                title = TodayState.shortName(h.title)
                action = phaseTarget.nonEmpty ?? title
            }
            return WidgetSnapshot.Row(
                uid: h.uid,
                title: title,
                action: action,
                cueLabel: Self.cueLabel(for: h),
                accent: WidgetSnapshot.accentHex(uid: h.uid, isBreak: h.kind == "break", accentColor: h.accentColor),
                isAnchor: h.isAnchor,
                isTaper: h.kind == "break" && h.breakMode == "taper",
                status: item.todayLog?.status,
                days: days,
                optionalToday: tier == 1,
                offToday: tier == 2
            )
        }
        return WidgetSnapshot(date: p.date, timezone: tz, rows: rows)
    }

    /// Short clock time (e.g. "6:30 am") from the habit's reminder or time cue.
    static func cueLabel(for h: Habit) -> String? {
        let raw: String? = {
            if h.reminderEnabled, let rt = h.reminderTime?.trimmed.nonEmpty { return rt }
            if h.cueType == "time", let ct = h.cueTime?.trimmed.nonEmpty { return ct }
            return nil
        }()
        guard let raw else { return nil }
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return raw }
        let (h24, m) = (parts[0], parts[1])
        let period = h24 >= 12 ? "pm" : "am"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return m == 0 ? "\(h12) \(period)" : String(format: "%d:%02d %@", h12, m, period)
    }

    static func publish(_ p: TodayPayload, tz: String) {
        #if os(iOS)
        // Never clobber an interactive widget vote before flushPending applies it.
        guard !WidgetSnapshot.hasPendingVotes() else { return }
        if snapshot(p, tz: tz).save() {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }

    static func clear() {
        #if os(iOS)
        WidgetSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Apply any votes queued by interactive widget taps into SwiftData.
    @discardableResult
    @MainActor static func flushPending(ctx: ModelContext, tz: String, now: Date = Date()) -> Int {
        #if os(iOS)
        let pending = WidgetSnapshot.drainPendingVotes()
        guard !pending.isEmpty else { return 0 }
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>())) ?? []
        let byUid = Dictionary(habits.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let today = LocalDate.of(now, tz: tz)
        var applied = 0
        for v in pending {
            guard let h = byUid[v.uid], h.archivedAt == nil, h.pausedAt == nil else { continue }
            if let status = v.status {
                if (try? DailyLoop.vote(h, status: status, date: v.date, today: today, now: v.timestamp, ctx: ctx)) != nil {
                    applied += 1
                }
            } else {
                if (try? DailyLoop.clear(h, date: v.date, today: today, ctx: ctx)) != nil {
                    applied += 1
                }
            }
        }
        let payload = TodayState.build(habits, now: now, tz: tz)
        publish(payload, tz: tz)
        return applied
        #else
        return 0
        #endif
    }
}
