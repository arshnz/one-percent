import SwiftUI
import SwiftData

// Momentum — objective, real-impact progress:
// - This week & plain 30-day consistency (no opaque decay math, no vanity multipliers)
// - Active Sprint, Sprints & Quiet Milestones
// - Colored habit heatmaps with real cumulative output banked (hours, pages, km)
// - Hall of Fame & per-habit deep dives (obstacles, phases, milestones, body effect)
struct MomentumView: View {
    var onEditHabit: ((Habit) -> Void)?
    var onAddHabit: (() -> Void)?
    /// Extra content per habit (the habit-effect card arrives with Body).
    var habitFooter: ((Habit) -> AnyView)?
    /// Optional Body view shown as a second segment on iPhone.
    var bodyView: (() -> AnyView)?

    private enum Section { case habits, body }
    private enum DeepDive: String, Identifiable {
        case curve, checkIns, sprints, milestones
        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query(sort: \CheckIn.weekOf, order: .reverse) private var checkIns: [CheckIn]
    @Query private var phases: [Phase]
    @Query private var profiles: [Profile]
    @Query(sort: \Sprint.createdAt, order: .reverse) private var sprints: [Sprint]
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()
    @State private var data: MomentumData?
    @State private var section: Section = .habits
    @State private var deepDive: DeepDive?
    @State private var selectedHabitUid: HabitSelection?
    @State private var openSprint: Sprint?
    @State private var activeInfo: MetricInfo?
    #if os(macOS)
    @State private var rangeDays = 182
    #else
    @State private var rangeDays = 91
    #endif

    private enum MetricInfo: String, Identifiable {
        case thisWeek, last30Days
        var id: String { rawValue }
    }

    private struct HabitSelection: Identifiable {
        let uid: String
        var id: String { uid }
    }

    private static let ranges = [("30d", 30), ("3m", 91), ("6m", 182), ("1y", 365)]
    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    /// Changes whenever anything Momentum reads changes — a year of grids is
    /// too much work to redo on every redraw.
    private var inputs: Int {
        var h = Hasher()
        h.combine(now.timeIntervalSince1970 / 60)
        h.combine(tz)
        for l in logs { h.combine(l.date); h.combine(l.status); h.combine(l.quantity); h.combine(l.missReasons) }
        for p in phases { h.combine(p.status); h.combine(p.targetText) }
        for x in habits { h.combine(x.pausedAt); h.combine(x.archivedAt); h.combine(x.scheduleDays); h.combine(x.scheduleType); h.combine(x.timesPerWeek); h.combine(x.setbackPlans); h.combine(x.accentColor) }
        for c in checkIns { h.combine(c.weekOf); h.combine(c.rating) }
        return h.finalize()
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            if bodyView != nil {
                HStack(alignment: .center, spacing: 12) {
                    Text(section == .habits ? "Momentum" : "Body")
                        .font(.ui(28, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    Picker("Momentum section", selection: $section) {
                        Text("Habits").tag(Section.habits)
                        Text("Body").tag(Section.body)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 148)
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(Theme.bg)
            }
            #endif
            if section == .body, let bodyView {
                bodyView()
            } else {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if let data { content(data) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .padding(.bottom, 32)
                    }
                    .background(Theme.bg)
                    .refreshable { now = Date() }
                    .hidePhoneNavBar()
                }
            }
        }
        .background(Theme.bg)
        .onChange(of: scenePhase) { if scenePhase == .active { now = Date() } }
        .task(id: inputs) { data = Momentum.compute(habits: habits, checkIns: checkIns, now: now, tz: tz, includeUnloggedToday: false) }
        .sheet(item: $deepDive) { sheet in deepDiveView(sheet).toasts().macSheet(width: 640, height: 700) }
        .sheet(item: $openSprint) { s in
            SprintDetailSheet(sprint: s, habits: habits, today: LocalDate.of(now, tz: tz), tz: tz)
                .toasts()
                .macSheet(width: 560, height: 680)
        }
        .sheet(item: $selectedHabitUid) { sel in
            if let t = data?.trajectory.first(where: { $0.habit.uid == sel.uid }) {
                HabitMomentumSheet(
                    t: t,
                    today: LocalDate.of(now, tz: tz),
                    onEdit: onEditHabit,
                    footer: habitFooter?(t.habit)
                )
                .macSheet(width: 600, height: 680)
            }
        }
    }

    // MARK: Main Surface (Real Consistency + Heatmaps)

    @ViewBuilder private func content(_ data: MomentumData) -> some View {
        let hasMastered = habits.contains { $0.masteredAt != nil }
        let today = LocalDate.of(now, tz: tz)
        let activeSprint = sprints.first { $0.status == "active" }
        let milestones = Milestones.compute(habits: habits, data: data)
        let real = RealConsistency.summary(habits: habits, now: now, tz: tz)

        if data.habitCount == 0 {
            empty
            if let active = activeSprint {
                let p = Sprints.progress(for: active, habits: habits, today: today, tz: tz)
                ActiveSprintBanner(
                    progress: p,
                    viewDate: today,
                    isFuture: false,
                    onOpen: { _ in openSprint = active },
                    onToggleCustom: { date in
                        do {
                            let done = try Sprints.toggleLog(active, date: date, ctx: ctx)
                            toasts.show(done ? "Sprint day logged" : "Sprint log cleared")
                        } catch { toasts.error(error.localizedDescription) }
                    }
                )
            }
            HallOfFameSection()
        } else {
            consistencyStrip(real)

            if let active = activeSprint {
                let p = Sprints.progress(for: active, habits: habits, today: today, tz: tz)
                ActiveSprintBanner(
                    progress: p,
                    viewDate: today,
                    isFuture: false,
                    onOpen: { _ in openSprint = active },
                    onToggleCustom: { date in
                        do {
                            let done = try Sprints.toggleLog(active, date: date, ctx: ctx)
                            toasts.show(done ? "Sprint day logged" : "Sprint log cleared")
                        } catch { toasts.error(error.localizedDescription) }
                    }
                )
            }

            quickAccessRow(data: data, activeSprint: activeSprint, today: today, earnedMilestones: milestones.earned.count)

            if hasMastered {
                HallOfFameSection()
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Eyebrow("Heatmaps", color: Theme.ink2)
                    Spacer()
                    Picker("Range", selection: $rangeDays) {
                        ForEach(Self.ranges, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 196)
                }
                .padding(.horizontal, 2)

                GridLegend()
                    .padding(.horizontal, 2)

                #if os(macOS)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 420), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    ForEach(data.trajectory) { t in
                        CompactHeatmapCard(t: t, today: today, rangeDays: rangeDays, rangeLabel: Self.rangeLabel(rangeDays)) {
                            selectedHabitUid = HabitSelection(uid: t.habit.uid)
                        }
                    }
                }
                #else
                VStack(spacing: 12) {
                    ForEach(data.trajectory) { t in
                        CompactHeatmapCard(t: t, today: today, rangeDays: rangeDays, rangeLabel: Self.rangeLabel(rangeDays)) {
                            selectedHabitUid = HabitSelection(uid: t.habit.uid)
                        }
                    }
                }
                #endif
            }

            if !hasMastered {
                HallOfFameSection()
            }
        }
    }

    private static func rangeLabel(_ days: Int) -> String {
        ranges.first { $0.1 == days }?.0 ?? "\(days)d"
    }

    private func consistencyStrip(_ real: RealConsistencySummary) -> some View {
        let weekComplete = real.weekTarget > 0 && real.weekDone >= real.weekTarget
        let weekSub: String = {
            guard real.weekTarget > 0 else { return "Nothing scheduled" }
            if weekComplete { return "All done this week" }
            return "\(real.weekRemaining) left before Sun"
        }()

        let monthValue = real.last30Pct.map { "\($0)%" } ?? "—"
        let monthSub: (text: String, tint: Color) = {
            if let delta = real.delta30Pct, delta != 0 {
                let sign = delta > 0 ? "+\(delta)%" : "\(delta)%"
                return ("\(sign) vs prior 30d", delta > 0 ? Theme.green : Theme.faint)
            }
            if real.last30Scheduled > 0 {
                return ("\(real.last30Done) of \(real.last30Scheduled) scheduled", Theme.faint)
            }
            return ("Building history", Theme.faint)
        }()

        let weekInfo = real.weekTarget > 0
            ? "You’ve completed \(real.weekDone) of the \(real.weekTarget) habit sessions scheduled across your active habits from Monday to Sunday this week. Paused habits aren’t counted."
            : "Counts how many scheduled habit sessions you’ve completed across your active habits from Monday to Sunday this week."
        let monthInfo: String = {
            let base = real.last30Scheduled > 0
                ? "Across all active habits over the past 30 days, you completed \(real.last30Done) of \(real.last30Scheduled) scheduled sessions (\(real.last30Pct ?? 0)%)."
                : "Your plain completion rate (done ÷ scheduled) across all active habits over the past 30 days."
            return base + " Unlogged today and rest days aren’t counted against you."
        }()

        return HStack(spacing: 10) {
            metricTile(
                label: "This week",
                value: real.weekTarget > 0 ? "\(real.weekDone)/\(real.weekTarget)" : "—",
                valueTint: weekComplete ? Theme.green : Theme.ink,
                caption: weekSub,
                captionTint: weekComplete ? Theme.green : Theme.faint,
                info: .thisWeek,
                infoText: weekInfo
            )
            metricTile(
                label: "Last 30 days",
                value: monthValue,
                valueTint: Theme.ink,
                caption: monthSub.text,
                captionTint: monthSub.tint,
                info: .last30Days,
                infoText: monthInfo
            )
        }
    }

    private func metricTile(label: String, value: String, valueTint: Color, caption: String, captionTint: Color, info: MetricInfo, infoText: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(caps(label))
                    .font(.ui(10, weight: .semibold))
                    .capsTracking(1.1)
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button {
                    activeInfo = (activeInfo == info) ? nil : info
                } label: {
                    Image(systemName: "info.circle")
                        .font(.ui(12))
                        .foregroundStyle(Theme.faint)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Explain \(label)")
                .popover(isPresented: Binding(get: { activeInfo == info }, set: { if !$0 { activeInfo = nil } }), arrowEdge: .top) {
                    MetricInfoPopover(title: label, message: infoText)
                }
            }
            Text(value)
                .font(.ui(26, weight: .bold))
                .monospacedDigit()
                .tracking(-0.5)
                .foregroundStyle(valueTint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(caption)
                .font(.ui(11.5, weight: .medium))
                .foregroundStyle(captionTint)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder private func quickAccessRow(data: MomentumData, activeSprint: Sprint?, today: String, earnedMilestones: Int) -> some View {
        let latestCheckIn = checkIns.first { $0.status != "skipped" } ?? checkIns.first
        let pastSprints = sprints.filter { $0.status != "active" }.count
        let sprintDetail: String = {
            if let active = activeSprint {
                let p = Sprints.progress(for: active, habits: habits, today: today, tz: tz)
                return "\(p.completedCount)/\(p.targetDays) active"
            }
            return pastSprints > 0 ? "\(pastSprints) completed" : "Start 7–21d"
        }()

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            quickLinkChip(
                icon: "chart.line.uptrend.xyaxis",
                title: "Trajectory",
                detail: "1-year forecast",
                tint: Theme.accent
            ) { deepDive = .curve }

            quickLinkChip(
                icon: "flag.fill",
                title: "Sprints",
                detail: sprintDetail,
                tint: Theme.accent
            ) { deepDive = .sprints }

            quickLinkChip(
                icon: "star.fill",
                title: "Milestones",
                detail: earnedMilestones == 0 ? "Next up" : "\(earnedMilestones) earned",
                tint: Theme.gold
            ) { deepDive = .milestones }

            if let latest = latestCheckIn {
                let badge = latest.status == "skipped" ? "Skipped" : latest.rating.map { "\($0)/10" } ?? DateText.shortMonthDay(latest.weekOf)
                quickLinkChip(
                    icon: "calendar.badge.checkmark",
                    title: "Check-ins",
                    detail: "\(checkIns.count) · \(badge)",
                    tint: Theme.green
                ) { deepDive = .checkIns }
            }
        }
    }

    private func quickLinkChip(icon: String, title: String, detail: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.ui(13, weight: .semibold))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.ui(13, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(detail).font(.ui(11)).foregroundStyle(Theme.faint).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.ui(10, weight: .semibold))
                    .foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func deepDiveView(_ kind: DeepDive) -> some View {
        switch kind {
        case .curve:
            TrajectorySheet(habits: habits, data: data, now: now, tz: tz)
        case .sprints:
            SprintsSheet(sprints: sprints, habits: habits, today: LocalDate.of(now, tz: tz), tz: tz)
        case .milestones:
            let m = data.map { Milestones.compute(habits: habits, data: $0) } ?? (earned: [], nextUp: [])
            MilestonesSheet(earned: m.earned, nextUp: m.nextUp, habits: habits)
        case .checkIns:
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        CheckInHistoryView(checkIns: Array(checkIns.prefix(20)))
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
                .background(Theme.bg)
                .navigationTitle("Check-in history")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { deepDive = nil } }
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text("No habits logged yet").font(.serif(18)).foregroundStyle(Theme.ink)
            Text("Create a habit and log your first day — your heatmaps and banked progress start filling in from day one.")
                .font(.ui(14)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
            if let onAddHabit {
                Button("New habit", action: onAddHabit).buttonStyle(PrimaryButtonStyle()).padding(.top, 12)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .card()
    }
}

// MARK: - Compact Heatmap Card (Main Momentum Surface)

private struct CompactHeatmapCard: View {
    let t: MomentumData.HabitTrajectory
    let today: String
    let rangeDays: Int
    let rangeLabel: String
    let onTap: () -> Void

    private var rangeCells: [MomentumData.Cell] {
        rangeDays >= t.contributions.count ? t.contributions : Array(t.contributions.suffix(rangeDays))
    }

    private var rangeFrom: String? { rangeCells.first?.date }

    private var primaryTitle: String {
        if let a = t.habit.action?.trimmed.nonEmpty {
            return a.prefix(1).uppercased() + a.dropFirst()
        }
        return TodayState.shortName(t.habit.title)
    }

    private var identityCaption: String? {
        guard t.habit.action?.trimmed.nonEmpty != nil else { return nil }
        let short = TodayState.shortName(t.habit.title)
        return short.caseInsensitiveCompare(primaryTitle) == .orderedSame ? nil : short
    }

    var body: some View {
        let color = Theme.accent(for: t.habit)
        let activePhase = t.phases.first { $0.status == "ready" } ?? t.phases.first { $0.status == "active" } ?? t.phases.last
        let rate = RealConsistency.rangeRate(cells: rangeCells, today: today)
        let banked = HabitOutput.summary(for: t.habit, from: rangeFrom, to: today)
        let breaking = t.habit.kind == "break"
        let ms = Milestones.forHabit(t.habit)

        VStack(alignment: .leading, spacing: 10) {
            Button(action: onTap) {
                HStack(alignment: .center, spacing: 8) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color)
                        .frame(width: 3.5, height: identityCaption == nil ? 20 : 30)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(primaryTitle)
                            .font(.serif(16.5))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        if let identityCaption {
                            Text(identityCaption)
                                .font(.ui(11.5))
                                .foregroundStyle(Theme.faint)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    Text(t.paused ? "Paused" : (rate.pct.map { "\($0)%" } ?? "—"))
                        .font(.ui(12, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(t.paused ? Theme.pausedInk : Theme.ink2)
                        .background(t.paused ? Theme.pausedBg : Theme.panel, in: Capsule())
                    Image(systemName: "chevron.right")
                        .font(.ui(11, weight: .semibold))
                        .foregroundStyle(Theme.faint)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Double-tap for habit stats and full lifetime heatmap")

            ContributionGridView(cells: t.contributions, externalRangeDays: rangeDays, accent: color)

            HStack(spacing: 6) {
                if let banked {
                    Text(banked)
                        .foregroundStyle(Theme.ink2)
                        .fontWeight(.semibold)
                    Text("·")
                }
                let dayWord = breaking ? (rate.done == 1 ? "clean day" : "clean days") : (rate.done == 1 ? "day" : "days")
                Text("\(rate.done) \(dayWord) in \(rangeLabel)")
                if let p = activePhase, p.status == "ready" {
                    Text("· Check ready").foregroundStyle(Theme.accent).fontWeight(.semibold)
                }
                if let next = ms.next {
                    Spacer(minLength: 4)
                    Text("\(next.remaining) to \(next.count)")
                        .foregroundStyle(color)
                        .fontWeight(.medium)
                } else if let top = ms.earned.last {
                    Spacer(minLength: 4)
                    Text("\(top.count)+ ✓")
                        .foregroundStyle(Theme.green)
                        .fontWeight(.semibold)
                }
            }
            .font(.ui(11.5))
            .foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .card()
    }
}

// MARK: - Per-Habit Deep Dive Sheet

private struct HabitMomentumSheet: View {
    let t: MomentumData.HabitTrajectory
    let today: String
    let onEdit: ((Habit) -> Void)?
    let footer: AnyView?

    @Environment(\.dismiss) private var dismiss

    private var sheetTitle: String {
        if let a = t.habit.action?.trimmed.nonEmpty {
            return a.prefix(1).uppercased() + a.dropFirst()
        }
        return TodayState.shortName(t.habit.title)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                HabitMomentumCard(
                    t: t,
                    today: today,
                    onEdit: onEdit.map { edit in
                        { h in
                            dismiss()
                            edit(h)
                        }
                    },
                    footer: footer,
                    showHeaderTitle: false
                )
                .padding(16)
                .padding(.bottom, 24)
            }
            .background(Theme.bg)
            .navigationTitle(sheetTitle)
            .inlineTitle()
            .toolbar {
                if let onEdit {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Edit") {
                            dismiss()
                            onEdit(t.habit)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Full Habit Momentum Card (Used in Deep-Dive Sheet & MacHabitDetail)

struct HabitMomentumCard: View {
    let t: MomentumData.HabitTrajectory
    var today: String = LocalDate.today(tz: TimeZone.current.identifier)
    let onEdit: ((Habit) -> Void)?
    let footer: AnyView?
    var showHeaderTitle = true

    @State private var infoKey: String?

    var body: some View {
        let breaking = t.habit.kind == "break"
        let color = Theme.accent(for: t.habit)
        let last30 = Array(t.contributions.suffix(30))
        let rate30 = RealConsistency.rangeRate(cells: last30, today: today)
        let totalDays = Set((t.habit.logs ?? []).filter(\.isSuccess).map(\.date)).count
        let bankedAll = HabitOutput.summary(for: t.habit)

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                if showHeaderTitle {
                    Button { onEdit?(t.habit) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if breaking {
                                Label("Breaking" + (t.habit.breakMode == "taper" ? " · taper" : ""), systemImage: "shield")
                                    .font(.ui(10, weight: .semibold)).foregroundStyle(Theme.breakAccent)
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.breakAccent.opacity(0.08), in: Capsule())
                            }
                            Text(TodayState.shortName(t.habit.title))
                                .font(.ui(15, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(onEdit == nil)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        if breaking {
                            Label("Breaking" + (t.habit.breakMode == "taper" ? " · taper" : ""), systemImage: "shield")
                                .font(.ui(10, weight: .semibold)).foregroundStyle(Theme.breakAccent)
                                .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.breakAccent.opacity(0.08), in: Capsule())
                        }
                        Text(TodayState.shortName(t.habit.title))
                            .font(.serif(14, italic: true))
                            .foregroundStyle(Theme.ink2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if t.paused {
                    Text("Paused")
                        .font(.ui(12, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(Theme.pausedInk)
                        .background(Theme.pausedBg, in: Capsule())
                }
            }

            // Objective 2-metric summary: 30-day hit rate + real cumulative output (or total days)
            let rateInfo = rate30.scheduled > 0
                ? "Over the last 30 days, this habit was scheduled \(rate30.scheduled) times and you completed it \(rate30.done) times (\(rate30.pct ?? 0)%). Rest days and unlogged today are excluded."
                : "Shows how often you completed this habit on scheduled days over the last 30 days."
            let bankedTitle = bankedAll != nil ? "Banked" : (breaking ? "Clean days" : "Days logged")
            let bankedInfo = bankedAll != nil
                ? (t.habit.kind == "break" && t.habit.breakMode == "taper"
                    ? "Your average daily count across all days where you logged a number."
                    : "Total real output summed across \(totalDays) logged \(totalDays == 1 ? "day" : "days"), using the phase target active on each day (and your 2-minute version on fail-safe days).")
                : "Total distinct days you’ve successfully logged this habit all time."

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(caps("Last 30 days")).font(.ui(9.5, weight: .semibold)).capsTracking(1.0).foregroundStyle(Theme.faint)
                        Spacer(minLength: 0)
                        Button { infoKey = (infoKey == "rate") ? nil : "rate" } label: {
                            Image(systemName: "info.circle").font(.ui(11)).foregroundStyle(Theme.faint).frame(width: 22, height: 22).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Explain Last 30 days")
                        .popover(isPresented: Binding(get: { infoKey == "rate" }, set: { if !$0 { infoKey = nil } }), arrowEdge: .top) {
                            MetricInfoPopover(title: "Last 30 days", message: rateInfo)
                        }
                    }
                    Text(rate30.pct.map { "\($0)%" } ?? "—")
                        .font(.ui(20, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Text(rate30.scheduled > 0 ? "\(rate30.done) of \(rate30.scheduled) scheduled" : "No scheduled days")
                        .font(.ui(11)).foregroundStyle(Theme.faint)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(caps(bankedTitle))
                            .font(.ui(9.5, weight: .semibold)).capsTracking(1.0).foregroundStyle(Theme.faint)
                        Spacer(minLength: 0)
                        Button { infoKey = (infoKey == "banked") ? nil : "banked" } label: {
                            Image(systemName: "info.circle").font(.ui(11)).foregroundStyle(Theme.faint).frame(width: 22, height: 22).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Explain \(bankedTitle)")
                        .popover(isPresented: Binding(get: { infoKey == "banked" }, set: { if !$0 { infoKey = nil } }), arrowEdge: .top) {
                            MetricInfoPopover(title: bankedTitle, message: bankedInfo)
                        }
                    }
                    Text(bankedAll ?? "\(totalDays)")
                        .font(.ui(20, weight: .bold)).monospacedDigit().foregroundStyle(color)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(bankedAll != nil ? "across \(totalDays) \(totalDays == 1 ? "day" : "days")" : "all time")
                        .font(.ui(11)).foregroundStyle(Theme.faint)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            }

            ContributionGridView(cells: t.contributions, accent: color)
            obstacles
            phaseLadder
            HabitMilestonesSection(habit: t.habit, accent: color)
                .padding(.top, 4)
            if let footer { footer }
        }
        .padding(18)
        .card()
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20).fill(color).frame(width: 3)
        }
    }

    @ViewBuilder private var obstacles: some View {
        if !t.topObstacles.isEmpty || t.missPattern != nil {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("What gets in the way")
                if !t.topObstacles.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(t.topObstacles, id: \.self) { o in
                            (Text(o.reason) + Text(" ×\(o.count)").foregroundStyle(Theme.faint))
                                .font(.ui(12)).foregroundStyle(Theme.ink2)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Theme.bg, in: Capsule()).overlay(Capsule().stroke(Theme.line))
                        }
                        if let onEdit, unplanned != nil {
                            Button("Make a plan for this →") { onEdit(t.habit) }
                                .font(.ui(12, weight: .medium)).foregroundStyle(Theme.gold)
                        }
                    }
                }
                if let p = t.missPattern { Text(p).font(.ui(12)).italic().foregroundStyle(Theme.faint) }
            }
        }
    }

    private var unplanned: MomentumData.Obstacle? {
        t.topObstacles.first { o in
            o.count >= 3 && !t.setbackObstacles.contains { s in
                s.lowercased().contains(o.reason.lowercased()) || o.reason.lowercased().contains(s.lowercased())
            }
        }
    }

    private var phaseLadder: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(t.phases.enumerated()), id: \.offset) { i, p in
                HStack(spacing: 6) {
                    if i > 0 { Text("→").foregroundStyle(Theme.faint) }
                    HStack(spacing: 5) {
                        Image(systemName: icon(p.status)).font(.ui(10, weight: .semibold)).foregroundStyle(tone(p.status))
                        Text("Phase \(p.phaseNumber)")
                        if p.status == "ready" { Text("· ready for check").foregroundStyle(Theme.faint) }
                        if p.status == "graduated", let g = p.graduatedAt {
                            Text("· \(g.formatted(.dateTime.month(.abbreviated).day()))").foregroundStyle(Theme.faint)
                        }
                    }
                    .font(.ui(12))
                    .foregroundStyle(p.status == "locked" ? Theme.faint : Theme.ink)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(tone(p.status).opacity(p.status == "locked" ? 0 : 0.1), in: Capsule())
                    .overlay(Capsule().stroke(p.status == "locked" ? Theme.line : tone(p.status).opacity(0.4)))
                }
            }
        }
    }

    private func icon(_ s: String) -> String {
        switch s {
        case "graduated": "checkmark"
        case "ready": "sparkles"
        case "locked": "lock"
        default: "target"
        }
    }

    private func tone(_ s: String) -> Color {
        switch s {
        case "graduated": Theme.green
        case "ready": Theme.amber
        case "locked": Theme.faint
        default: Theme.ink
        }
    }
}

/// The look-back shelf — every past check-in, skipped weeks included.
struct CheckInHistoryView: View {
    let checkIns: [CheckIn]

    var body: some View {
        if !checkIns.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Check-in history", systemImage: "calendar.badge.checkmark").font(.ui(13, weight: .semibold)).foregroundStyle(Theme.ink2)
                ForEach(checkIns) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Week of \(DateText.shortMonthDay(c.weekOf))").font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
                            Spacer()
                            if c.status == "skipped" {
                                Text("Skipped").font(.ui(12)).foregroundStyle(Theme.faint)
                            } else if let r = c.rating {
                                Text("\(r)/10").font(.ui(12, weight: .semibold)).foregroundStyle(Theme.green)
                            }
                        }
                        if let s = c.aiSummary { Text(s).font(.ui(13)).foregroundStyle(Theme.ink2) }
                        if let w = c.tinyVictory { Text("Win: \(w)").font(.ui(12.5)).foregroundStyle(Theme.muted) }
                        if let good = c.workingWell { Text("Working: \(good)").font(.ui(12.5)).foregroundStyle(Theme.muted) }
                        if let bad = c.notWorking { Text("Not working: \(bad)").font(.ui(12.5)).foregroundStyle(Theme.muted) }
                        let plans = JSONText.decode([SetbackPlan].self, c.obstacles, default: []).filter { !$0.obstacle.isEmpty && !$0.plan.isEmpty }
                        if !plans.isEmpty {
                            Text("Plans: " + plans.map { "if \($0.obstacle), then \($0.plan)" }.joined(separator: "; "))
                                .font(.ui(12.5)).foregroundStyle(Theme.muted)
                        }
                        if let note = c.freeform { Text(note).font(.ui(12.5)).foregroundStyle(Theme.faint) }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                }
            }
        }
    }
}

private struct MetricInfoPopover: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.ui(13, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text(message)
                .font(.ui(13))
                .foregroundStyle(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 260, alignment: .leading)
        .background(Theme.card)
        .presentationCompactAdaptation(.popover)
    }
}

// MARK: - Trajectory Sheet (12-Month Real-World Forecast + Milestone ETAs + Compound Curve)

private struct TrajectorySheet: View {
    let habits: [Habit]
    let data: MomentumData?
    let now: Date
    let tz: String

    @Environment(\.dismiss) private var dismiss
    @State private var pace: ForecastPace = .current
    @State private var infoKey: String?

    var body: some View {
        let forecast = TrajectoryForecast.build(habits: habits, now: now, tz: tz, pace: pace)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 1. Interactive pace selector
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader(
                            "Simulate your pace",
                            infoId: "pace",
                            infoTitle: "Pace simulator",
                            infoText: "Compare where your last 30 days of actual consistency take you over the next year versus showing up 1 extra day a week or hitting every scheduled day."
                        )
                        Picker("Pace", selection: $pace.animation(.easeInOut(duration: 0.18))) {
                            ForEach(ForecastPace.allCases) { p in
                                Text(p.label).tag(p)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    // 2. 12 months from now — real cumulative output
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(
                            "12 months from now",
                            infoId: "year",
                            infoTitle: "12-month forecast",
                            infoText: "Multiplies your projected days per week by 52 weeks and by each habit’s current phase target (e.g. 10 minutes or 10 pages). Book estimates use ~250 pages per book."
                        )

                        if forecast.habits.isEmpty {
                            Text("Add an active habit to see your 12-month forecast.")
                                .font(.ui(13.5))
                                .foregroundStyle(Theme.faint)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card()
                        } else {
                            let allZero = pace == .current && forecast.habits.allSatisfy { $0.projectedYearSessions == 0 }
                            if allZero {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("No completed days in the last 30 days yet.")
                                        .font(.serif(16))
                                        .foregroundStyle(Theme.ink)
                                    Text("Switch to ‘+1 day / wk’ or ‘Every due day’ above to preview what showing up adds up to over a year.")
                                        .font(.ui(13))
                                        .foregroundStyle(Theme.ink2)
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card()
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(forecast.habits) { row in
                                        forecastRowCard(row)
                                    }
                                }
                            }
                        }
                    }

                    // 3. Milestone arrival dates
                    if !forecast.milestoneETAs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            sectionHeader(
                                "When your next milestones land",
                                infoId: "eta",
                                infoTitle: "Projected milestone dates",
                                infoText: "Estimates the calendar date you’ll reach each habit’s next vote milestone (10, 25, 50, 100…) at the selected pace, and how much sooner it arrives if you add one day a week."
                            )
                            VStack(spacing: 8) {
                                ForEach(forecast.milestoneETAs) { eta in
                                    milestoneETACard(eta)
                                }
                            }
                        }
                    }

                    // 4. Classic compound curve (quietly below for visualising compounding)
                    if let data {
                        VStack(alignment: .leading, spacing: 10) {
                            sectionHeader(
                                "Compounding view",
                                infoId: "curve",
                                infoTitle: "1.01× Compound curve",
                                infoText: "A visual metaphor from Atomic Habits: each full scheduled day multiplies your curve by 1.01 (a full year of showing up is 1.01^365 = 37.8×). Misses never drop the line; it simply pauses."
                            )
                            CompoundCurveCard(data: data)
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(Theme.bg)
            .navigationTitle("Trajectory")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func sectionHeader(_ title: String, infoId: String, infoTitle: String, infoText: String) -> some View {
        HStack(spacing: 6) {
            Eyebrow(title, color: Theme.ink2)
            Button {
                infoKey = (infoKey == infoId) ? nil : infoId
            } label: {
                Image(systemName: "info.circle")
                    .font(.ui(12))
                    .foregroundStyle(Theme.faint)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Explain \(title)")
            .popover(isPresented: Binding(get: { infoKey == infoId }, set: { if !$0 { infoKey = nil } }), arrowEdge: .top) {
                MetricInfoPopover(title: infoTitle, message: infoText)
            }
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private func forecastRowCard(_ row: HabitForecastRow) -> some View {
        let color = Theme.accent(for: row.habit)
        let paceText = formatPace(row.projectedDaysPerWeek)
        return HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 3.5, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.serif(16))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text("\(paceText) · \(row.projectedYearSessions) \(row.projectedYearSessions == 1 ? "session" : "sessions")/yr")
                    .font(.ui(11.5))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.headlineOutput)
                    .font(.ui(15, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.trailing)
                    .contentTransition(.numericText())
                if let upside = row.upsideText {
                    Text("\(upside) more")
                        .font(.ui(11, weight: .semibold))
                        .foregroundStyle(Theme.green)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .card()
    }

    private func milestoneETACard(_ eta: MilestoneETARow) -> some View {
        let color = Theme.accent(for: eta.habit)
        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: eta.icon)
                .font(.ui(14, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("\(eta.milestoneCount) votes · \(eta.title)")
                    .font(.serif(15))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text("\(eta.remainingVotes) \(eta.remainingVotes == 1 ? "vote" : "votes") to go · \(eta.milestoneNote)")
                    .font(.ui(11.5))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                if let date = eta.etaDate, let days = eta.daysFromNow {
                    Text(days > 300 ? DateText.monthYear(date) : DateText.shortMonthDay(date))
                        .font(.ui(13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    if let sooner = eta.daysSooner {
                        Text(formatSooner(sooner))
                            .font(.ui(11, weight: .semibold))
                            .foregroundStyle(Theme.green)
                    } else {
                        Text(formatInDays(days))
                            .font(.ui(11))
                            .foregroundStyle(Theme.faint)
                    }
                } else {
                    Text("Log to estimate")
                        .font(.ui(11.5))
                        .foregroundStyle(Theme.faint)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .card()
    }

    private func formatPace(_ perWeek: Double) -> String {
        let rounded = (perWeek * 10).rounded() / 10
        let num = rounded.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return "\(num)d / wk"
    }

    private func formatInDays(_ days: Int) -> String {
        if days < 14 { return "in \(days)d" }
        if days < 70 { return "in \(Int((Double(days) / 7.0).rounded())) wks" }
        return "in \(Int((Double(days) / 30.0).rounded())) mos"
    }

    private func formatSooner(_ days: Int) -> String {
        if days >= 14 {
            let wks = Int((Double(days) / 7.0).rounded())
            return "\(wks) \(wks == 1 ? "wk" : "wks") sooner"
        }
        return "\(days)d sooner"
    }
}
