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
                accent: WidgetSnapshot.accentHex(uid: h.uid, isBreak: h.kind == "break"),
                isAnchor: h.isAnchor,
                isBreak: h.kind == "break",
                isTaper: h.kind == "break" && h.breakMode == "taper",
                status: item.todayLog?.status,
                days: days,
                optionalToday: tier == 1,
                offToday: tier == 2
            )
        }
        return WidgetSnapshot(date: p.date, timezone: tz, rows: rows)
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
