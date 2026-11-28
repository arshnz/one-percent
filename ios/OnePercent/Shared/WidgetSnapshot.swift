import Foundation

// What the Today widget shows, handed over from the app through the App Group
// folder. The widget can't open the SwiftData store (it lives in the app's own
// container, mirrored to iCloud), so the app writes this small file whenever
// Today changes and the widget only ever reads it.
//
// Compiled into both the app and the widget extension — keep it Foundation-only.

nonisolated struct WidgetSnapshot: Codable, Sendable, Equatable {
    nonisolated struct Row: Codable, Sendable, Equatable, Identifiable {
        let uid: String
        let title: String
        /// The concrete action — the current phase's target, else the title.
        let action: String
        let accent: UInt32
        let isAnchor: Bool
        let isBreak: Bool
        /// Today's log status on the day written ("target", "failsafe", "miss"), or nil.
        let status: String?
        /// Fixed weekdays (0 = Sunday); nil for an "N× per week, any days" habit.
        let days: [Int]?
        /// On the day written: true when today doesn't strictly ask for it
        /// (a weekly habit with slack). Off days aren't in the snapshot at all
        /// unless the habit could matter on a later day.
        let optionalToday: Bool
        /// On the day written: true when it's genuinely off (rest day / week done).
        let offToday: Bool

        var id: String { uid }
        var done: Bool { status == "target" || status == "failsafe" }
    }

    let date: String
    let timezone: String
    /// Every live habit, in Today's order.
    let rows: [Row]

    static let appGroup = "group.com.arshdeep.onepercent"
    private static let fileName = "widget-today.json"

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(fileName)
    }

    static func load() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Writes only when something changed. True when it wrote.
    @discardableResult
    func save() -> Bool {
        guard let url = Self.url else { return false }
        if Self.load() == self { return false }
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    // MARK: Reading it back

    struct Day: Equatable {
        let rows: [Row]
        let votesLeft: Int
        /// True when the snapshot is from an earlier day, so statuses were cleared.
        let carriedOver: Bool
    }

    /// What `now` looks like. On the day it was written, exactly that. On a
    /// later day (the app hasn't been opened since midnight), each habit's
    /// schedule decides whether it's due, and nothing is logged yet.
    func day(at now: Date) -> Day {
        let tz = TimeZone(identifier: timezone) ?? .current
        let today = Self.iso(now, tz: tz)
        if today == date {
            let shown = rows.filter { !$0.offToday || $0.done }
            let left = shown.filter { !$0.optionalToday && !$0.offToday && !$0.done }.count
            return Day(rows: shown, votesLeft: left, carriedOver: false)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let weekday = cal.component(.weekday, from: now) - 1
        let due = rows.filter { $0.days.map { $0.contains(weekday) } ?? true }
            .map { Row(uid: $0.uid, title: $0.title, action: $0.action, accent: $0.accent, isAnchor: $0.isAnchor,
                       isBreak: $0.isBreak, status: nil, days: $0.days, optionalToday: $0.days == nil, offToday: false) }
        let ordered = due.filter(\.isAnchor) + due.filter { !$0.isAnchor }
        return Day(rows: ordered, votesLeft: ordered.filter { !$0.optionalToday }.count, carriedOver: true)
    }

    static func iso(_ d: Date, tz: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The app's per-habit colour (Theme.accent(for:)), as a hex the widget can draw.
    static func accentHex(uid: String, isBreak: Bool) -> UInt32 {
        if isBreak { return 0x5C6BC0 }
        let palette: [UInt32] = [0x5B7F95, 0x8B6E4E, 0x6B8F71, 0x9B7EA4, 0xC2855A, 0x7A9EA0]
        var hash: Int32 = 0
        for u in uid.utf16 { hash = (hash &<< 5) &- hash &+ Int32(u) }
        return palette[Int(abs(Int64(hash)) % Int64(palette.count))]
    }
}
