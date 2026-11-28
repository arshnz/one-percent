import SwiftUI
import WidgetKit
import AppIntents

// The Today widget: medium (3 rows) or large (6 rows — the full workbook cap).
// Tap a habit's circle to cast or undo a vote right from the Home Screen;
// tapping anywhere else opens One Percent.

@main
struct OnePercentWidgets: WidgetBundle {
    var body: some Widget { TodayWidget() }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayWidget", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { Palette.bg }
        }
        .configurationDisplayName("Today")
        .description("Today’s habits — tap a circle to cast your vote right from the Home Screen.")
        .supportedFamilies([.systemMedium, .systemLarge])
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

    private var maxRows: Int { family == .systemLarge ? 6 : 3 }

    var body: some View {
        if let snap = entry.snapshot {
            let day = snap.day(at: entry.date)
            content(day)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                eyebrow("Today")
                Text("Open One Percent to set up your day.")
                    .font(.system(size: 15, weight: .medium, design: .serif))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func content(_ day: WidgetSnapshot.Day) -> some View {
        let overflow = day.rows.count > maxRows
        let shown = Array(day.rows.prefix(overflow ? maxRows - 1 : maxRows))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                eyebrow("Today")
                Spacer()
                if day.rows.isEmpty {
                    Text("Nothing due").font(.system(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                } else if day.votesLeft == 0 {
                    Label("All votes cast", systemImage: "checkmark").font(.system(.caption, weight: .semibold)).foregroundStyle(Palette.green)
                } else {
                    Text("\(day.votesLeft) \(day.votesLeft == 1 ? "vote" : "votes") left")
                        .font(.system(.caption, weight: .semibold)).foregroundStyle(Palette.accent)
                }
            }
            .padding(.bottom, family == .systemLarge ? 12 : 8)

            if day.rows.isEmpty {
                Text("A rest day. No votes owed.")
                    .font(.system(.subheadline, design: .serif)).foregroundStyle(Palette.ink2)
            }
            VStack(alignment: .leading, spacing: family == .systemLarge ? 12 : 8) {
                ForEach(shown) { row($0) }
                if overflow {
                    Text("+\(day.rows.count - shown.count) more")
                        .font(.system(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                        .padding(.leading, 13)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func row(_ r: WidgetSnapshot.Row) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: r.accent)).frame(width: 3, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if r.isAnchor {
                        Image(systemName: "pin.fill").font(.system(.caption2)).foregroundStyle(Palette.accent)
                            .accessibilityHidden(true)
                    }
                    Text(r.title)
                        .font(.system(.subheadline, design: .serif, weight: .medium))
                        .foregroundStyle(r.done ? Palette.muted : Palette.ink)
                        .strikethrough(r.done, color: Palette.faint)
                        .lineLimit(1)
                }
                if r.action != r.title {
                    Text(r.status == "failsafe" ? "Fail-safe · still counts" : r.action)
                        .font(.system(.caption)).foregroundStyle(Palette.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if r.optionalToday && !r.done {
                Text("optional").font(.system(.caption2)).foregroundStyle(Palette.faint)
            }
            if r.isTaper && !r.done {
                statusIcon(r).font(.system(size: 18)).frame(width: 28, height: 28)
                    .accessibilityLabel("Open app to log count for \(r.title)")
            } else {
                Button(intent: ToggleHabitVoteIntent(habitUid: r.uid)) {
                    statusIcon(r)
                        .font(.system(size: 20))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(r.done ? "Undo vote for \(r.title)" : "Cast vote for \(r.title)")
            }
        }
    }

    @ViewBuilder private func statusIcon(_ r: WidgetSnapshot.Row) -> some View {
        switch r.status {
        case "target": Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
        case "failsafe": Image(systemName: "checkmark.circle").foregroundStyle(Palette.green)
        case "miss": Image(systemName: "xmark.circle").foregroundStyle(Palette.red)
        default: Image(systemName: "circle").foregroundStyle(Palette.faint)
        }
    }

    private func eyebrow(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(.caption2, weight: .semibold)).tracking(1.6).foregroundStyle(Palette.faint)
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
            .init(uid: "a", title: "Meditate every morning", action: "10 minutes", accent: 0x6B8F71, isAnchor: true, isBreak: false,
                  status: "target", days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            .init(uid: "b", title: "Read before bed", action: "10 pages", accent: 0x5B7F95, isAnchor: false, isBreak: false,
                  status: nil, days: [0, 1, 2, 3, 4, 5, 6], optionalToday: false, offToday: false),
            .init(uid: "c", title: "Run outdoors", action: "3 km", accent: 0xC2855A, isAnchor: false, isBreak: false,
                  status: nil, days: nil, optionalToday: true, offToday: false),
        ]
    )
}

#Preview(as: .systemMedium) {
    TodayWidget()
} timeline: {
    TodayEntry(date: Date(), snapshot: .sample)
}
