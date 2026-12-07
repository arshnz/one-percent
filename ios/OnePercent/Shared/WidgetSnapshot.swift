import Foundation

// What the Today widget shows, handed over from the app through the App Group
// folder. The widget can't open the SwiftData store (it lives in the app's own
// container, mirrored to iCloud), so the app writes this small file whenever
// Today changes. Tapping a row's check button in the widget updates the
// snapshot optimistically and appends a pending vote that the app flushes into
// SwiftData on next open.
//
// Compiled into both the app and the widget extension — keep it Foundation-only.

nonisolated struct WidgetPendingVote: Codable, Sendable, Equatable {
    let uid: String
    let date: String
    /// "target" when voting, nil when undoing today's vote.
    let status: String?
    let timestamp: Date
}

nonisolated struct WidgetSnapshot: Codable, Sendable, Equatable {
    nonisolated struct Row: Codable, Sendable, Equatable, Identifiable {
        let uid: String
        let title: String
        /// The concrete action — the current phase's target, else the title.
        let action: String
        /// Formatted alarm/cue time (e.g. "6:30 am"), when scheduled at a clock time.
        let cueLabel: String?
        let accent: UInt32
        let isAnchor: Bool
        /// Taper habits need a numeric count, so tapping them opens the app.
        let isTaper: Bool
        /// Today's log status on the day written ("target", "failsafe", "miss"), or nil.
        let status: String?
        /// Fixed weekdays (0 = Sunday); nil for an "N× per week, any days" habit.
        let days: [Int]?
        /// On the day written: true when today doesn't strictly ask for it
        /// (a weekly habit with slack).
        let optionalToday: Bool
        /// On the day written: true when it's genuinely off (rest day / week done).
        let offToday: Bool

        var id: String { uid }
        var done: Bool { status == "target" || status == "failsafe" }
        var skipped: Bool { status == "miss" }
        var settled: Bool { done || skipped }

        init(
            uid: String, title: String, action: String, cueLabel: String? = nil, accent: UInt32,
            isAnchor: Bool, isTaper: Bool = false, status: String?,
            days: [Int]?, optionalToday: Bool, offToday: Bool
        ) {
            self.uid = uid; self.title = title; self.action = action; self.cueLabel = cueLabel; self.accent = accent
            self.isAnchor = isAnchor; self.isTaper = isTaper
            self.status = status; self.days = days; self.optionalToday = optionalToday; self.offToday = offToday
        }

        enum CodingKeys: String, CodingKey {
            case uid, title, action, cueLabel, accent, isAnchor, isTaper, status, days, optionalToday, offToday
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uid = try c.decode(String.self, forKey: .uid)
            title = try c.decode(String.self, forKey: .title)
            action = try c.decode(String.self, forKey: .action)
            cueLabel = try c.decodeIfPresent(String.self, forKey: .cueLabel)
            accent = try c.decode(UInt32.self, forKey: .accent)
            isAnchor = try c.decode(Bool.self, forKey: .isAnchor)
            isTaper = try c.decodeIfPresent(Bool.self, forKey: .isTaper) ?? false
            status = try c.decodeIfPresent(String.self, forKey: .status)
            days = try c.decodeIfPresent([Int].self, forKey: .days)
            optionalToday = try c.decode(Bool.self, forKey: .optionalToday)
            offToday = try c.decode(Bool.self, forKey: .offToday)
        }
    }

    let date: String
    let timezone: String
    /// Every live habit, in Today's order.
    let rows: [Row]

    static let appGroup = "group.com.arshdeep.onepercent"
    private static let fileName = "widget-today.json"
    private static let pendingFileName = "widget-pending-votes.json"

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(fileName)
    }

    static var pendingURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(pendingFileName)
    }

    static func clear() {
        if let url { try? FileManager.default.removeItem(at: url) }
        if let pendingURL { try? FileManager.default.removeItem(at: pendingURL) }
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

    // MARK: Interactive widget pending queue

    static func loadPending() -> [WidgetPendingVote] {
        guard let url = pendingURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WidgetPendingVote].self, from: data)) ?? []
    }

    static func hasPendingVotes() -> Bool { !loadPending().isEmpty }

    private static func savePending(_ votes: [WidgetPendingVote]) {
        guard let url = pendingURL else { return }
        if votes.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        if let data = try? JSONEncoder().encode(votes) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Reads and clears queued widget taps so the main app can apply them to SwiftData.
    static func drainPendingVotes() -> [WidgetPendingVote] {
        let votes = loadPending()
        if !votes.isEmpty { savePending([]) }
        return votes
    }

    /// Called by the interactive widget intent: optimistically updates the
    /// snapshot for immediate visual feedback and queues the write for SwiftData.
    @discardableResult
    static func toggleFromWidget(uid: String, now: Date = Date()) -> Bool {
        guard let snap = load() else { return false }
        let (updated, vote) = snap.toggling(uid: uid, now: now)
        guard let vote else { return false }
        updated.save()
        var pending = loadPending().filter { !($0.uid == vote.uid && $0.date == vote.date) }
        pending.append(vote)
        savePending(pending)
        return true
    }

    /// Pure transformation used by both `toggleFromWidget` and unit tests.
    func toggling(uid: String, now: Date) -> (WidgetSnapshot, WidgetPendingVote?) {
        let tz = TimeZone(identifier: timezone) ?? .current
        let today = Self.iso(now, tz: tz)
        let sameDay = (date == today)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let weekday = cal.component(.weekday, from: now) - 1

        var emitted: WidgetPendingVote?
        let newRows: [Row] = rows.map { r in
            let currentStatus = sameDay ? r.status : nil
            let optToday = sameDay ? r.optionalToday : (r.days == nil)
            let offToday = sameDay ? r.offToday : (r.days.map { !$0.contains(weekday) } ?? false)
            guard r.uid == uid && !r.isTaper else {
                return Row(uid: r.uid, title: r.title, action: r.action, cueLabel: r.cueLabel, accent: r.accent,
                           isAnchor: r.isAnchor, isTaper: r.isTaper,
                           status: currentStatus, days: r.days, optionalToday: optToday, offToday: offToday)
            }
            let wasDone = currentStatus == "target" || currentStatus == "failsafe"
            let nextStatus: String? = wasDone ? nil : "target"
            emitted = WidgetPendingVote(uid: uid, date: today, status: nextStatus, timestamp: now)
            return Row(uid: r.uid, title: r.title, action: r.action, cueLabel: r.cueLabel, accent: r.accent,
                       isAnchor: r.isAnchor, isTaper: r.isTaper,
                       status: nextStatus, days: r.days, optionalToday: optToday, offToday: offToday)
        }
        return (WidgetSnapshot(date: today, timezone: timezone, rows: newRows), emitted)
    }

    // MARK: Reading it back

    struct Day: Equatable {
        let rows: [Row]
        let votesLeft: Int

        /// Progress across due habits (falling back to all visible rows if every habit is optional today).
        var progress: (done: Int, total: Int) {
            let due = rows.filter { !$0.optionalToday && !$0.offToday }
            let base = due.isEmpty ? rows : due
            return (base.filter(\.done).count, base.count)
        }

        var allCast: Bool {
            let p = progress
            return p.total > 0 && p.done >= p.total
        }

        var nextOpen: Row? { rows.first { !$0.settled } }
    }

    /// What `now` looks like. On the day it was written, exactly that. On a
    /// later day (the app hasn't been opened since midnight), each habit's
    /// schedule decides whether it's due, and nothing is logged yet.
    func day(at now: Date) -> Day {
        let tz = TimeZone(identifier: timezone) ?? .current
        let today = Self.iso(now, tz: tz)
        if today == date {
            let visible = rows.filter { !$0.offToday || $0.settled }
            let shown = visible.filter { !$0.settled } + visible.filter(\.done) + visible.filter(\.skipped)
            let left = shown.filter { !$0.optionalToday && !$0.offToday && !$0.settled }.count
            return Day(rows: shown, votesLeft: left)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let weekday = cal.component(.weekday, from: now) - 1
        // Preserve the snapshot's chronological cue/reminder order across midnight.
        let due = rows.filter { $0.days.map { $0.contains(weekday) } ?? true }
            .map { Row(uid: $0.uid, title: $0.title, action: $0.action, cueLabel: $0.cueLabel, accent: $0.accent, isAnchor: $0.isAnchor,
                       isTaper: $0.isTaper, status: nil, days: $0.days, optionalToday: $0.days == nil, offToday: false) }
        return Day(rows: due, votesLeft: due.filter { !$0.optionalToday }.count)
    }

    static func iso(_ d: Date, tz: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The app's per-habit colour (Theme.accent(for:)), as a hex the widget can draw.
    static func accentHex(uid: String, isBreak: Bool, accentColor: String? = nil) -> UInt32 {
        let named: [String: UInt32] = [
            "slate": 0x5B7F95, "taupe": 0x8B6E4E, "sage": 0x6B8F71, "plum": 0x9B7EA4,
            "terracotta": 0xC2855A, "teal": 0x7A9EA0, "indigo": 0x5C6BC0, "rose": 0xA86B74,
        ]
        if let key = accentColor, let hex = named[key] { return hex }
        if isBreak { return 0x5C6BC0 }
        let palette: [UInt32] = [0x5B7F95, 0x8B6E4E, 0x6B8F71, 0x9B7EA4, 0xC2855A, 0x7A9EA0]
        var hash: Int32 = 0
        for u in uid.utf16 { hash = (hash &<< 5) &- hash &+ Int32(u) }
        return palette[Int(abs(Int64(hash)) % Int64(palette.count))]
    }
}
