import Foundation
#if os(iOS)
import WidgetKit
#endif

// Keeps the Today widget's snapshot in step with the Launchpad. Called with
// every Today payload; writes and reloads the widget only when something the
// widget shows has changed.
enum WidgetBridge {
    static func snapshot(_ p: TodayPayload, tz: String) -> WidgetSnapshot {
        let rows = TodayState.sorted(p).map { item -> WidgetSnapshot.Row in
            let h = item.habit
            let days: [Int]? = {
                if case .days(let d) = Schedule(h) { return d }
                return nil
            }()
            let tier = TodayState.tier(item, weekday: p.weekday)
            return WidgetSnapshot.Row(
                uid: h.uid,
                title: h.title,
                action: item.phase?.targetText.trimmed.nonEmpty ?? h.title,
                accent: WidgetSnapshot.accentHex(uid: h.uid, isBreak: h.kind == "break"),
                isAnchor: h.isAnchor,
                isBreak: h.kind == "break",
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
        if snapshot(p, tz: tz).save() {
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }
}
