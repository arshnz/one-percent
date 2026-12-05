import SwiftUI

// A habit's day-by-day grid. Filled in the habit's own accent colour for a vote
// (softened slightly for a 2-minute fail-safe or saved miss so you can see the
// texture while still celebrating every day you showed up), grey for a rest day,
// and an empty square for a miss.
struct ContributionGridView: View {
    let cells: [MomentumData.Cell]
    /// When set, the parent owns the range picker so every habit card doesn't
    /// repeat its own segmented control.
    var externalRangeDays: Int? = nil
    /// Fill colour for completed days; defaults to neutral ink.
    var accent: Color = Theme.ink

    @State private var rangeDays = 30
    @State private var selected: MomentumData.Cell?
    @State private var expanded = false

    private static let ranges = [("7d", 7), ("30d", 30), ("6m", 182), ("1y", 365)]

    var body: some View {
        let activeRange = externalRangeDays ?? rangeDays
        let shown = activeRange >= cells.count ? cells : Array(cells.suffix(activeRange))
        VStack(alignment: .leading, spacing: 8) {
            if externalRangeDays == nil {
                HStack {
                    Picker("Range", selection: $rangeDays) {
                        ForEach(Self.ranges, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .frame(maxWidth: 220)
                    Spacer()
                    Button { expanded = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.ui(12))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(Theme.faint)
                    .accessibilityLabel("Show full lifetime activity")
                }
            }
            GridBody(cells: shown, accent: accent, selected: $selected, exposeCells: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.summary(shown))
            if let c = selected { Text(Self.describe(c)).font(.ui(12)).foregroundStyle(Theme.ink2).transition(.opacity) }
        }
        .onChange(of: activeRange) {
            if let s = selected, !shown.contains(where: { $0.date == s.date }) { selected = nil }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        GridBody(cells: cells, accent: accent, selected: $selected, exposeCells: true)
                        if let c = selected {
                            Text(Self.describe(c))
                                .font(.ui(13, weight: .medium))
                                .foregroundStyle(Theme.ink2)
                        } else {
                            Text("Tap any day to see details.")
                                .font(.ui(12))
                                .foregroundStyle(Theme.faint)
                        }
                    }
                    .padding()
                }
                .navigationTitle("Full lifetime activity")
                .inlineTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } } }
            }
            .presentationDetents([.medium, .large])
            .macSheet(width: 720, height: 520)
        }
    }

    static func summary(_ cells: [MomentumData.Cell]) -> String {
        let votes = cells.filter { $0.count > 0 || $0.wasSavedMiss }.count
        let misses = cells.filter { $0.count == 0 && $0.scheduled && !$0.wasSavedMiss }.count
        var parts = ["Last \(cells.count) days: \(votes) done"]
        parts.append("\(misses) missed")
        return parts.joined(separator: ", ")
    }

    static func describe(_ c: MomentumData.Cell) -> String {
        let day = DateText.formatted(c.date, "EEEE, MMM d")
        if c.wasSavedMiss { return "\(day) — Saved miss, chain protected" }
        if c.status == "failsafe" { return "\(day) — Fail-safe vote cast" }
        if c.count > 0 { return "\(day) — \(c.count) vote\(c.count == 1 ? "" : "s") cast" }
        if !c.scheduled { return "\(day) — Nothing owed this day" }
        if let r = c.missReasons, !r.isEmpty { return "\(day) — Missed: \(r.joined(separator: ", ").lowercased())" }
        return "\(day) — No vote cast"
    }
}

private struct GridBody: View {
    let cells: [MomentumData.Cell]
    let accent: Color
    @Binding var selected: MomentumData.Cell?
    let exposeCells: Bool

    private let size: CGFloat = 14
    private let gap: CGFloat = 2
    private let monthRowHeight: CGFloat = 13

    /// Columns of weeks, Sunday on top; the first week padded so rows line up.
    private var weeks: [[MomentumData.Cell?]] {
        var out: [[MomentumData.Cell?]] = []
        var week: [MomentumData.Cell?] = []
        for (i, c) in cells.enumerated() {
            if i == 0 { week = Array(repeating: nil, count: LocalDate.weekday(c.date)) }
            week.append(c)
            if week.count == 7 { out.append(week); week = [] }
        }
        if !week.isEmpty { out.append(week) }
        return out
    }

    /// Short month labels ("Oct", "Nov") positioned on the first column of each month,
    /// skipping the leading column if the next month starts too close to prevent overlap.
    private func monthLabels(for weeks: [[MomentumData.Cell?]]) -> [Int: String] {
        guard weeks.count >= 4 else { return [:] }
        var changes: [(Int, String)] = []
        var prevYM: String?
        for (wi, week) in weeks.enumerated() {
            guard let first = week.compactMap({ $0 }).first else { continue }
            let ym = String(first.date.prefix(7))
            if ym != prevYM {
                changes.append((wi, DateText.formatted(first.date, "MMM")))
                prevYM = ym
            }
        }
        var labels: [Int: String] = [:]
        var lastPlaced = -10
        for (idx, item) in changes.enumerated() {
            let (wi, text) = item
            // If the very first month is only 1–2 weeks wide before the next month starts, skip it so labels never collide.
            if idx == 0, changes.count > 1, changes[1].0 - wi < 3 { continue }
            if wi - lastPlaced >= 3 {
                labels[wi] = text
                lastPlaced = wi
            }
        }
        return labels
    }

    var body: some View {
        let weekCols = weeks
        let labels = monthLabels(for: weekCols)
        let showMonths = !labels.isEmpty

        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: gap) {
                    VStack(spacing: gap) {
                        if showMonths {
                            Color.clear.frame(width: 12, height: monthRowHeight)
                        }
                        ForEach(0..<7, id: \.self) { i in
                            Text(i % 2 == 1 ? ["S", "M", "T", "W", "T", "F", "S"][i] : "")
                                .font(.ui(8)).foregroundStyle(Theme.faint).frame(width: 12, height: size)
                        }
                    }
                    ForEach(Array(weekCols.enumerated()), id: \.offset) { wi, week in
                        VStack(alignment: .leading, spacing: gap) {
                            if showMonths {
                                Color.clear
                                    .frame(width: size, height: monthRowHeight)
                                    .overlay(alignment: .leading) {
                                        if let m = labels[wi] {
                                            Text(m)
                                                .font(.ui(9, weight: .medium))
                                                .foregroundStyle(Theme.faint)
                                                .fixedSize(horizontal: true, vertical: false)
                                        }
                                    }
                            }
                            ForEach(0..<week.count, id: \.self) { di in
                                if let c = week[di] {
                                    cell(c)
                                        .onTapGesture { selected = selected?.date == c.date ? nil : c }
                                        .overlay { if selected?.date == c.date { RoundedRectangle(cornerRadius: 3).stroke(Theme.ink, lineWidth: 1.5) } }
                                        .accessibilityLabel(exposeCells ? ContributionGridView.describe(c) : "")
                                        .accessibilityAddTraits(exposeCells ? .isButton : [])
                                } else {
                                    Color.clear.frame(width: size, height: size)
                                }
                            }
                        }
                        .id(wi)
                    }
                }
            }
            .onAppear { proxy.scrollTo(weekCols.count - 1, anchor: .trailing) }
            .onChange(of: cells.count) { proxy.scrollTo(weekCols.count - 1, anchor: .trailing) }
        }
        .sensoryFeedback(.selection, trigger: selected?.date)
    }

    @ViewBuilder private func cell(_ c: MomentumData.Cell) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        if c.count > 0 && c.status != "failsafe" {
            shape.fill(accent).frame(width: size, height: size)
        } else if c.status == "failsafe" || c.wasSavedMiss {
            shape.fill(accent.opacity(0.5)).frame(width: size, height: size)
        } else if !c.scheduled {
            shape.fill(Theme.rest).frame(width: size, height: size)
        } else {
            shape.fill(Theme.card).overlay(shape.stroke(Theme.line, lineWidth: 1)).frame(width: size, height: size)
        }
    }
}

/// The legend that sits over the per-habit grids.
struct GridLegend: View {
    var body: some View {
        FlowLayout(spacing: 12) {
            item("Done") { RoundedRectangle(cornerRadius: 2).fill(Theme.ink) }
            item("Fail-safe / saved") { RoundedRectangle(cornerRadius: 2).fill(Theme.ink.opacity(0.45)) }
            item("Rest day") { RoundedRectangle(cornerRadius: 2).fill(Theme.rest) }
            item("Miss") { RoundedRectangle(cornerRadius: 2).fill(Theme.card).overlay(RoundedRectangle(cornerRadius: 2).stroke(Theme.line)) }
        }
    }

    private func item<S: View>(_ label: String, @ViewBuilder _ swatch: () -> S) -> some View {
        HStack(spacing: 5) {
            swatch().frame(width: 10, height: 10)
            Text(label).font(.ui(10)).foregroundStyle(Theme.faint)
        }
    }
}
