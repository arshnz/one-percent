import SwiftUI

// The never-miss-twice strip — the workbook's green-dot/red-dot tracker.
// Accent = showed up, amber = fail-safe (still a vote), red = missed a
// scheduled day, hollow = today still open, faint = rest day or before the
// habit existed. Two reds in a row get a warning ring.
struct WeekStripView: View {
    let days: [WeekStripDay]
    let accent: Color
    /// Tap a past day to correct it.
    var onEdit: ((String) -> Void)?

    private enum Kind { case vote, failsafe, miss, open, rest }
    private static let letters = ["S", "M", "T", "W", "T", "F", "S"]

    private func kind(_ d: WeekStripDay, isToday: Bool) -> Kind {
        if !d.scheduled { return .rest }
        switch d.status {
        case "target": return .vote
        case "failsafe": return .failsafe
        case "miss": return .miss
        default: return isToday ? .open : .miss
        }
    }

    var body: some View {
        let kinds = days.enumerated().map { kind($1, isToday: $0 == days.count - 1) }
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.element.date) { i, d in
                let k = kinds[i]
                let isToday = i == days.count - 1
                let canEdit = onEdit != nil && d.editable && !isToday
                VStack(spacing: 4) {
                    dot(k, secondMiss: k == .miss && i > 0 && kinds[i - 1] == .miss)
                        .frame(width: 24, height: 24)
                    Text(Self.letters[LocalDate.weekday(d.date)])
                        .font(.ui(9.5, weight: isToday ? .semibold : .medium))
                        .foregroundStyle(isToday ? Theme.ink2 : Theme.faint)
                }
                .frame(minWidth: 38, minHeight: 44)
                .contentShape(Rectangle())
                .onTapGesture { if canEdit { onEdit?(d.date) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(d, k))
                .accessibilityHint(canEdit ? "Double-tap to edit this day" : "")
                .accessibilityAddTraits(canEdit ? .isButton : [])
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private func dot(_ k: Kind, secondMiss: Bool) -> some View {
        let size: CGFloat = 15
        Group {
            switch k {
            case .vote:
                Circle().fill(accent)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.onStatus))
            case .failsafe:
                Circle().fill(Theme.amber)
                    .overlay(Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.onStatus))
            case .miss:
                Circle().fill(Theme.red)
                    .overlay(Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.onStatus))
            case .open:
                Circle().strokeBorder(Theme.faint, lineWidth: 1.5)
            case .rest:
                Circle().fill(Theme.rest).frame(width: 6, height: 6)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if secondMiss { Circle().stroke(Theme.red.opacity(0.4), lineWidth: 2).frame(width: size + 6, height: size + 6) }
        }
    }

    private func label(_ d: WeekStripDay, _ k: Kind) -> String {
        let what = switch k {
        case .vote: "voted"
        case .failsafe: "fail-safe"
        case .miss: "missed"
        case .open: "still open"
        case .rest: "rest day"
        }
        return "\(DateText.weekday(d.date)), \(what)"
    }
}

nonisolated enum DateText {
    static func formatted(_ iso: String, _ pattern: String) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "UTC")
        parse.dateFormat = "yyyy-MM-dd"
        let out = DateFormatter()
        out.timeZone = TimeZone(identifier: "UTC")
        out.dateFormat = pattern
        return parse.date(from: iso).map(out.string) ?? iso
    }

    /// "Wednesday"
    static func weekday(_ iso: String) -> String { formatted(iso, "EEEE") }
    /// "Wednesday, Oct 29"
    static func dayMonth(_ iso: String) -> String { formatted(iso, "EEEE, MMM d") }
    /// "October 27"
    static func monthDay(_ iso: String) -> String { formatted(iso, "MMMM d") }
    /// "Wednesday, October 29"
    static func long(_ iso: String) -> String { formatted(iso, "EEEE, MMMM d") }
    /// "Wed 29"
    static func shortWeekdayDay(_ iso: String) -> String { formatted(iso, "EEE d") }
    /// "Wed, Oct 29"
    static func shortDayMonth(_ iso: String) -> String { formatted(iso, "EEE, MMM d") }
    /// "29 Oct 2026"
    static func dayMonthYear(_ iso: String) -> String { formatted(iso, "d MMM yyyy") }
    /// "October 2026"
    static func monthYear(_ iso: String) -> String { formatted(iso, "MMMM yyyy") }
    /// "Oct 29"
    static func shortMonthDay(_ iso: String) -> String { formatted(iso, "MMM d") }
}
