import SwiftUI
import WidgetKit
import AppIntents

// The Today widget: Lock Screen (circular, rectangular, inline) and Home Screen
// (small, medium, large). Tap a habit's circle to cast or undo a vote right
// from the Home Screen; tapping anywhere else opens One Percent.

@main
struct OnePercentWidgets: WidgetBundle {
    var body: some Widget { TodayWidget() }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayWidget", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Today’s habits — glance at your day or tap to cast a vote right from the Home Screen.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

// MARK: Interactive Intent

struct ToggleHabitVoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle habit vote"
    static let description = IntentDescription("Cast or undo today’s vote for a habit.")

    @Parameter(title: "Habit ID")
    var habitUid: String

    init() { self.habitUid = "" }
    init(habitUid: String) { self.habitUid = habitUid }

    nonisolated func perform() async throws -> some IntentResult {
        if WidgetSnapshot.toggleFromWidget(uid: habitUid) {
            WidgetCenter.shared.reloadTimelines(ofKind: "TodayWidget")
        }
        return .result()
    }
}

// MARK: Timeline

struct TodayEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: Date(), snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(TodayEntry(date: Date(), snapshot: WidgetSnapshot.load() ?? (context.isPreview ? .sample : nil)))
    }

    /// Now, and again just after midnight so a new day starts fresh even if
    /// the app isn't opened. The app reloads the timeline whenever you vote.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let snap = WidgetSnapshot.load()
        let now = Date()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = snap.flatMap { TimeZone(identifier: $0.timezone) } ?? .current
        let midnight = cal.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 30), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
        completion(Timeline(entries: [TodayEntry(date: now, snapshot: snap), TodayEntry(date: midnight, snapshot: snap)], policy: .atEnd))
    }
}

// MARK: View

struct TodayWidgetView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                accessoryCircularView
            case .accessoryRectangular:
                accessoryRectangularView
            case .accessoryInline:
                accessoryInlineView
            case .systemSmall:
                smallView
            default:
                listView
            }
        }
        .containerBackground(for: .widget) {
            if isAccessory {
                Color.clear
            } else {
                Palette.bg
            }
        }
    }

    // MARK: - Home Screen: Medium & Large

    private var maxRows: Int { family == .systemLarge ? 6 : 3 }

    @ViewBuilder private var listView: some View {
        if let snap = entry.snapshot {
            let day = snap.day(at: entry.date)
            let shown = Array(day.rows.prefix(maxRows))
            let overflowCount = max(0, day.rows.count - shown.count)
            let progress = day.progress
            let compact = family == .systemMedium && shown.count >= 3

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    eyebrow("Today", compact: compact)
                    Spacer(minLength: 4)
                    if day.rows.isEmpty {
                        Text("Nothing due")
                            .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                            .foregroundStyle(Palette.muted)
                    } else if day.allCast {
                        Label("All votes cast", systemImage: "checkmark")
                            .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                            .foregroundStyle(Palette.green)
                            .widgetAccentable()
                    } else if day.votesLeft == 0 {
                        Text("\(progress.done)/\(progress.total) cast")
                            .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                    } else {
                        let leftText = "\(day.votesLeft) left"
                        Text(overflowCount > 0 ? "\(leftText) · +\(overflowCount) more" : leftText)
                            .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                            .lineLimit(1)
                            .widgetAccentable()
                    }
                }
                .padding(.bottom, compact ? 3 : 6)

                if progress.total > 0 {
                    progressBar(done: progress.done, total: progress.total, complete: day.allCast)
                        .padding(.bottom, family == .systemLarge ? 10 : (compact ? 5 : 8))
                }

                if day.rows.isEmpty {
                    Text("A rest day. No votes owed.")
                        .font(.system(.subheadline, design: .serif))
                        .foregroundStyle(Palette.ink2)
                    Spacer(minLength: 0)
                } else if compact {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 { Spacer(minLength: 3) }
                            row(item, compact: true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    VStack(alignment: .leading, spacing: family == .systemLarge ? 9 : 8) {
                        ForEach(shown) { row($0, compact: false) }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dynamicTypeSize(...DynamicTypeSize.large)
        } else {
            emptyState
        }
    }

    private func row(_ r: WidgetSnapshot.Row, compact: Bool = false) -> some View {
        let detail = subtitle(for: r)
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(hex: r.accent))
                .frame(width: 3, height: detail == nil ? (compact ? 15 : 20) : (compact ? 21 : 28))
                .widgetAccentable()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: compact ? 0 : 1) {
                HStack(spacing: 4) {
                    if r.isAnchor {
                        Image(systemName: "pin.fill")
                            .font(.system(size: compact ? 8 : 9))
                            .foregroundStyle(Palette.accent)
                            .widgetAccentable()
                            .accessibilityHidden(true)
                    }
                    Text(r.title)
                        .font(.system(size: compact ? 13 : 15, weight: .medium, design: .serif))
                        .foregroundStyle(r.settled ? Palette.muted : Palette.ink)
                        .strikethrough(r.done, color: Palette.faint)
                        .lineLimit(1)
                }
                if let detail {
                    Text(detail)
                        .font(.system(size: compact ? 10 : 11))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if r.optionalToday && !r.done {
                Text("optional")
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(Palette.faint)
            }
            trailingControl(for: r, compact: compact)
        }
    }

    @ViewBuilder private func trailingControl(for r: WidgetSnapshot.Row, compact: Bool = false) -> some View {
        let hit: CGFloat = compact ? 25 : 32
        if r.isTaper {
            if r.done {
                statusIcon(r)
                    .font(.system(size: compact ? 17 : 18))
                    .frame(width: hit, height: hit)
                    .widgetAccentable()
                    .accessibilityLabel("\(r.title) logged")
            } else {
                HStack(spacing: 2) {
                    Text("Log")
                        .font(.system(size: 10, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, 7)
                .padding(.vertical, compact ? 3 : 4)
                .background(Palette.faint.opacity(0.14), in: Capsule())
                .accessibilityLabel("Open app to log count for \(r.title)")
            }
        } else {
            Button(intent: ToggleHabitVoteIntent(habitUid: r.uid)) {
                statusIcon(r)
                    .font(.system(size: compact ? 18 : 20))
                    .frame(width: hit, height: hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .widgetAccentable(r.done)
            .accessibilityLabel(r.done ? "Undo vote for \(r.title)" : "Cast vote for \(r.title)")
        }
    }

    // MARK: - Home Screen: Small

    @ViewBuilder private var smallView: some View {
        if let snap = entry.snapshot {
            let day = snap.day(at: entry.date)
            let progress = day.progress
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    eyebrow("Today")
                    Spacer(minLength: 4)
                    if progress.total > 0 {
                        if day.allCast {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.green)
                                .widgetAccentable()
                        } else {
                            Text("\(progress.done)/\(progress.total)")
                                .font(.system(.caption2, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(day.votesLeft == 0 ? Palette.muted : Palette.accent)
                                .widgetAccentable()
                        }
                    }
                }
                .padding(.bottom, 6)

                if progress.total > 0 {
                    progressBar(done: progress.done, total: progress.total, complete: day.allCast)
                        .padding(.bottom, 10)
                }

                if day.rows.isEmpty {
                    Spacer(minLength: 0)
                    Text("Rest day")
                        .font(.system(size: 17, weight: .medium, design: .serif))
                        .foregroundStyle(Palette.ink)
                    Text("No votes owed today.")
                        .font(.system(.caption))
                        .foregroundStyle(Palette.muted)
                    Spacer(minLength: 0)
                } else if let next = day.nextOpen {
                    let detail = subtitle(for: next)
                    HStack(alignment: .top, spacing: 7) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color(hex: next.accent))
                            .frame(width: 3)
                            .frame(maxHeight: 42)
                            .widgetAccentable()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(next.title)
                                .font(.system(size: 15, weight: .medium, design: .serif))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(2)
                            if let detail {
                                Text(detail)
                                    .font(.system(.caption2))
                                    .foregroundStyle(Palette.muted)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 6)
                    let openCount = day.rows.filter { !$0.settled }.count
                    if next.isTaper {
                        HStack {
                            Text("Open to log")
                                .font(.system(.caption2, weight: .semibold))
                                .foregroundStyle(Palette.ink2)
                            Spacer()
                            if openCount > 1 {
                                Text("+\(openCount - 1)")
                                    .font(.system(.caption2, weight: .medium))
                                    .foregroundStyle(Palette.faint)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            Button(intent: ToggleHabitVoteIntent(habitUid: next.uid)) {
                                Label("Cast vote", systemImage: "checkmark")
                                    .font(.system(.caption2, weight: .semibold))
                                    .foregroundStyle(Palette.bg)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Palette.ink, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .widgetAccentable()
                            Spacer(minLength: 0)
                            if openCount > 1 {
                                Text("+\(openCount - 1)")
                                    .font(.system(.caption2, weight: .medium))
                                    .foregroundStyle(Palette.faint)
                            }
                        }
                    }
                } else {
                    Spacer(minLength: 0)
                    Text(day.allCast ? "All votes cast" : "Wrapped for today")
                        .font(.system(size: 17, weight: .medium, design: .serif))
                        .foregroundStyle(Palette.ink)
                    Text("\(progress.done) \(progress.done == 1 ? "vote" : "votes") today")
                        .font(.system(.caption))
                        .foregroundStyle(day.allCast ? Palette.green : Palette.muted)
                        .widgetAccentable()
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.large)
        } else {
            emptyState
        }
    }

    // MARK: - Lock Screen Accessories

    @ViewBuilder private var accessoryCircularView: some View {
        if let snap = entry.snapshot {
            let day = snap.day(at: entry.date)
            let p = day.progress
            let total = max(1, p.total)
            Gauge(value: Double(min(p.done, total)), in: 0...Double(total)) {
                Text("Today")
            } currentValueLabel: {
                if p.total == 0 {
                    Image(systemName: "moon.zzz")
                        .font(.system(size: 16))
                } else if day.allCast {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .bold))
                } else {
                    Text("\(p.done)/\(p.total)")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Text("1%")
                    .font(.system(size: 16, weight: .bold, design: .serif))
            }
        }
    }

    @ViewBuilder private var accessoryRectangularView: some View {
        if let snap = entry.snapshot {
            let day = snap.day(at: entry.date)
            let p = day.progress
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text("ONE PERCENT")
                        .font(.system(size: 10, weight: .bold))
                        .widgetAccentable()
                    if p.total > 0 {
                        Text("· \(p.done)/\(p.total)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if day.rows.isEmpty {
                    Text("Rest day")
                        .font(.system(.headline, design: .serif))
                        .lineLimit(1)
                    Text("No votes owed today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let next = day.nextOpen {
                    Text(next.title)
                        .font(.system(.headline, design: .serif))
                        .lineLimit(1)
                    if let detail = subtitle(for: next) {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("\(day.votesLeft) \(day.votesLeft == 1 ? "vote" : "votes") left")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Label(day.allCast ? "All votes cast" : "Wrapped for today", systemImage: day.allCast ? "checkmark.circle.fill" : "sunrise.fill")
                        .font(.system(.subheadline, weight: .semibold))
                        .lineLimit(1)
                    Text("\(p.done) \(p.done == 1 ? "vote" : "votes") banked today")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("ONE PERCENT").font(.system(size: 10, weight: .bold))
                Text("Open app to set up Today").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var accessoryInlineView: some View {
        if let snap = entry.snapshot {
            let day = snap.day(at: entry.date)
            if day.rows.isEmpty {
                Label("Rest day", systemImage: "moon.zzz")
            } else if day.allCast {
                Label("All votes cast", systemImage: "checkmark.circle.fill")
            } else if day.votesLeft == 0 {
                Label("Wrapped for today", systemImage: "sunrise.fill")
            } else if let next = day.nextOpen {
                let time = next.cueLabel.map { "\($0) · " } ?? ""
                Label("\(time)\(next.title)", systemImage: "circle")
            } else {
                Label("\(day.votesLeft) left", systemImage: "circle")
            }
        } else {
            Label("One Percent", systemImage: "sun.max")
        }
    }

    // MARK: - Shared Pieces

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            eyebrow("Today")
            Text("Open One Percent to set up your day.")
                .font(.system(size: 15, weight: .medium, design: .serif))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func progressBar(done: Int, total: Int, complete: Bool) -> some View {
        let ratio = total > 0 ? min(1, max(0, CGFloat(done) / CGFloat(total))) : 0
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.faint.opacity(0.18))
                if ratio > 0 {
                    Capsule()
                        .fill(complete ? Palette.green : Palette.accent)
                        .frame(width: max(4, geo.size.width * ratio))
                        .widgetAccentable()
                }
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func subtitle(for r: WidgetSnapshot.Row) -> String? {
        if r.status == "failsafe" { return "Fail-safe · still counts" }
        if r.skipped { return "Not today" }
        var parts: [String] = []
        if let cue = r.cueLabel, !cue.isEmpty { parts.append(cue) }
        if r.action != r.title, !r.action.isEmpty { parts.append(r.action) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private func statusIcon(_ r: WidgetSnapshot.Row) -> some View {
        switch r.status {
        case "target": Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
        case "failsafe": Image(systemName: "checkmark.circle").foregroundStyle(Palette.green)
        case "miss": Image(systemName: "xmark.circle").foregroundStyle(Palette.red)
        default: Image(systemName: "circle").foregroundStyle(Palette.faint)
        }
    }

    private func eyebrow(_ s: String, compact: Bool = false) -> some View {
        Text(s.uppercased())
            .font(.system(size: compact ? 10 : 11, weight: .semibold))
            .tracking(1.6)
            .foregroundStyle(Palette.faint)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Colours — the app's WCAG AA Theme, light and dark.

enum Palette {
    static let bg = dynamic(0xFFFFFF, 0x1D1C19)
    static let ink = dynamic(0x1B1A17, 0xF2EFE8)
    static let ink2 = dynamic(0x57534B, 0xC8C3B9)
    static let muted = dynamic(0x635F57, 0xA6A197)
    static let faint = dynamic(0x6D6960, 0x979288)
    static let accent = dynamic(0x9A5430, 0xDC976F)
    static let green = dynamic(0x1E7A50, 0x42C48C)
    static let red = dynamic(0xB53A21, 0xEA755B)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

extension WidgetSnapshot {
    static let sample = WidgetSnapshot(
        date: WidgetSnapshot.iso(Date(), tz: .current),
        timezone: TimeZone.current.identifier,
        rows: [
            .init(uid: "a", title: "Meditate", action: "10 minutes", cueLabel: "6:30 am", accent: 0x6B8F71, isAnchor: true,
                  status: "target", days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            .init(uid: "b", title: "Read before bed", action: "10 pages", cueLabel: "9:30 pm", accent: 0x5B7F95, isAnchor: false,
                  status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            .init(uid: "c", title: "Run outdoors", action: "3 km", cueLabel: nil, accent: 0xC2855A, isAnchor: false,
                  status: nil, days: nil, optionalToday: true, offToday: false),
        ]
    )
}

#Preview(as: .systemMedium) {
    TodayWidget()
} timeline: {
    TodayEntry(date: Date(), snapshot: .sample)
}
