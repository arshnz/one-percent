import SwiftUI
import SwiftData
import Charts

// Momentum — simple stats and habit heatmaps on the surface; deep dives
// (habit detail, compound curve, AI insights, check-in history) one tap away.
struct MomentumView: View {
    var onEditHabit: ((Habit) -> Void)?
    var onAddHabit: (() -> Void)?
    /// Extra content per habit (the habit-effect card arrives with Body).
    var habitFooter: ((Habit) -> AnyView)?
    /// Rendered inside the Compound Curve / Measured deep dive (used on Mac).
    var measuredExtra: AnyView?
    /// Optional Body view shown as a second segment on iPhone.
    var bodyView: (() -> AnyView)?

    private enum Section { case habits, body }
    private enum DeepDive: String, Identifiable {
        case curve, insights, checkIns, sprints, milestones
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
    #if os(macOS)
    @State private var rangeDays = 182
    #else
    @State private var rangeDays = 91
    #endif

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
        for l in logs { h.combine(l.date); h.combine(l.status); h.combine(l.missReasons) }
        for p in phases { h.combine(p.status) }
        for x in habits { h.combine(x.pausedAt); h.combine(x.archivedAt); h.combine(x.scheduleDays); h.combine(x.scheduleType); h.combine(x.timesPerWeek); h.combine(x.setbackPlans); h.combine(x.accentColor) }
        for c in checkIns { h.combine(c.weekOf); h.combine(c.rating) }
        return h.finalize()
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            if bodyView != nil {
                HStack(alignment: .center, spacing: 10) {
                    Text(section == .habits ? "Momentum" : "Body")
                        .font(.ui(26, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Picker("Momentum section", selection: $section) {
                        Text("Habits").tag(Section.habits)
                        Text("Body").tag(Section.body)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 148)
                    if section == .habits { moreMenu }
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
                    #if os(macOS)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) { moreMenu }
                    }
                    #endif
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
                    onEdit: onEditHabit,
                    footer: habitFooter?(t.habit)
                )
                .macSheet(width: 600, height: 680)
            }
        }
    }

    // MARK: Main Surface (Simple Stats + Heatmaps)

    @ViewBuilder private func content(_ data: MomentumData) -> some View {
        let hasMastered = habits.contains { $0.masteredAt != nil }
        let today = LocalDate.of(now, tz: tz)
        let activeSprint = sprints.first { $0.status == "active" }
        let milestones = Milestones.compute(habits: habits, data: data)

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
            statStrip(data)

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

            quickAccessRow(activeSprint: activeSprint, today: today, earnedMilestones: milestones.earned.count)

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
                        CompactHeatmapCard(t: t, rangeDays: rangeDays, rangeLabel: Self.rangeLabel(rangeDays)) {
                            selectedHabitUid = HabitSelection(uid: t.habit.uid)
                        }
                    }
                }
                #else
                VStack(spacing: 12) {
                    ForEach(data.trajectory) { t in
                        CompactHeatmapCard(t: t, rangeDays: rangeDays, rangeLabel: Self.rangeLabel(rangeDays)) {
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

    @ViewBuilder private func quickAccessRow(activeSprint: Sprint?, today: String, earnedMilestones: Int) -> some View {
        let cachedInsights = JSONText.strings(profiles.first?.momentumInsights)
        let latestCheckIn = checkIns.first { $0.status != "skipped" } ?? checkIns.first
        let pastSprints = sprints.filter { $0.status != "active" }.count
        let sprintDetail: String = {
            if let active = activeSprint {
                let p = Sprints.progress(for: active, habits: habits, today: today, tz: tz)
                return "\(p.completedCount)/\(p.targetDays) active"
            }
            return pastSprints > 0 ? "\(pastSprints) completed" : "Start 7–21d"
        }()

        VStack(alignment: .leading, spacing: 10) {
            if let lead = cachedInsights.first {
                Button { deepDive = .insights } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.ui(13, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Eyebrow("What the data says", color: Theme.faint)
                            Text(lead)
                                .font(.ui(13.5))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.ui(11, weight: .semibold))
                            .foregroundStyle(Theme.faint)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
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

                if cachedInsights.isEmpty {
                    quickLinkChip(
                        icon: "sparkles",
                        title: "Insights",
                        detail: "Read my data",
                        tint: Theme.accent
                    ) { deepDive = .insights }
                }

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

    private func statStrip(_ d: MomentumData) -> some View {
        let multiplier = Compound.progressSeries(d.curveHabits).actual.last?.value ?? 1
        return HStack(spacing: 10) {
            statTile("Showing up", value: "\(d.consistency.rhythm)%")
            statTile("Votes", value: "\(d.totalVotes)")
            Button { deepDive = .curve } label: {
                statTile("Compound", value: Compound.format(multiplier), accent: true, tappable: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Double-tap to open compound curve")
        }
    }

    private func statTile(_ label: String, value: String, accent: Bool = false, tappable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(caps(label))
                    .font(.ui(10, weight: .semibold))
                    .capsTracking(1.1)
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
                if tappable {
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.ui(9, weight: .bold))
                        .foregroundStyle(Theme.accent.opacity(0.75))
                }
            }
            Text(value)
                .font(.ui(24, weight: .bold))
                .monospacedDigit()
                .tracking(-0.5)
                .foregroundStyle(accent ? Theme.accent : Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
    }

    private var moreMenu: some View {
        Menu {
            Button("Compound curve", systemImage: "chart.line.uptrend.xyaxis") { deepDive = .curve }
            Button("Sprints", systemImage: "flag.fill") { deepDive = .sprints }
            Button("Milestones", systemImage: "star.fill") { deepDive = .milestones }
            Button("What the data says", systemImage: "sparkles") { deepDive = .insights }
            if !checkIns.isEmpty {
                Button("Check-in history", systemImage: "calendar.badge.checkmark") { deepDive = .checkIns }
            }
        } label: {
            #if os(iOS)
            Image(systemName: "ellipsis")
                .font(.ui(15, weight: .semibold))
                .foregroundStyle(Theme.ink2)
                .frame(width: 36, height: 36)
                .background(Theme.card, in: Circle())
                .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            #else
            Label("More", systemImage: "ellipsis.circle")
            #endif
        }
        .accessibilityLabel("More Momentum views")
    }

    @ViewBuilder private func deepDiveView(_ kind: DeepDive) -> some View {
        switch kind {
        case .sprints:
            SprintsSheet(sprints: sprints, habits: habits, today: LocalDate.of(now, tz: tz), tz: tz)
        case .milestones:
            let m = data.map { Milestones.compute(habits: habits, data: $0) } ?? (earned: [], nextUp: [])
            MilestonesSheet(earned: m.earned, nextUp: m.nextUp, habits: habits)
        case .curve, .insights, .checkIns:
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let data {
                            switch kind {
                            case .curve:
                                CompoundCurveCard(data: data)
                                detailStats(data)
                                MeasuredSeriesView(data: data, extra: bodyView == nil ? measuredExtra : nil)
                            case .insights:
                                InsightsCardView(profile: profiles.first)
                            case .checkIns:
                                CheckInHistoryView(checkIns: Array(checkIns.prefix(20)))
                            case .sprints, .milestones:
                                EmptyView()
                            }
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
                .background(Theme.bg)
                .navigationTitle(kind == .curve ? "Compound curve" : kind == .insights ? "Insights" : "Check-in history")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { deepDive = nil } }
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func detailStats(_ d: MomentumData) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            smallStat("Same time of day", icon: "clock", value: d.consistency.anchoring.map { "\($0)%" } ?? "—",
                      hint: d.consistency.anchoring == nil ? "building…" : "steady rhythm")
            smallStat("Bounce-backs", icon: "shield", value: "\(d.totalRecoveries)", hint: "never missed twice")
            smallStat("Total votes", icon: "checkmark.circle", value: "\(d.totalVotes)",
                      hint: "across \(d.habitCount) \(d.habitCount == 1 ? "habit" : "habits")")
            smallStat("Top obstacle", icon: "cloud.rain", value: d.topObstacle.map { "\($0.reason) ×\($0.count)" } ?? "—",
                      hint: d.topObstacle == nil ? "none recorded" : "last 30 days")
        }
    }

    private func smallStat(_ label: String, icon: String, value: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(caps(label), systemImage: icon).font(.ui(10, weight: .medium)).foregroundStyle(Theme.faint)
            Text(value).font(.ui(18, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.75)
            Text(hint).font(.ui(11.5)).foregroundStyle(Theme.faint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text("No votes cast yet").font(.serif(18)).foregroundStyle(Theme.ink)
            Text("Create a habit and cast your first vote — your heatmaps start filling in from day one.")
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
    let rangeDays: Int
    let rangeLabel: String
    let onTap: () -> Void

    private var totalVotes: Int { t.contributions.filter { $0.count > 0 }.count }
    private var rangeVotes: Int {
        let slice = rangeDays >= t.contributions.count ? t.contributions : Array(t.contributions.suffix(rangeDays))
        return slice.filter { $0.count > 0 }.count
    }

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
                    Text(t.paused ? "Paused" : "\(t.consistency.rhythm)%")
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
                if rangeVotes == totalVotes {
                    Text("\(totalVotes) \(totalVotes == 1 ? "vote" : "votes")")
                } else {
                    Text("\(rangeVotes) in \(rangeLabel)")
                    Text("·")
                    Text("\(totalVotes) total")
                }
                if let p = activePhase {
                    Text("·")
                    Text("Phase \(p.phaseNumber)")
                    if p.status == "ready" {
                        Text("· Check ready").foregroundStyle(Theme.accent).fontWeight(.semibold)
                    }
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
    let onEdit: ((Habit) -> Void)?
    let footer: AnyView?
    var showHeaderTitle = true

    var body: some View {
        let breaking = t.habit.kind == "break"
        let color = Theme.accent(for: t.habit)
        VStack(alignment: .leading, spacing: 12) {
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
                Text(t.paused ? "Paused" : "Showing up \(t.consistency.rhythm)%")
                    .font(.ui(12))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .foregroundStyle(t.paused ? Theme.pausedInk : Theme.ink2)
                    .background(t.paused ? Theme.pausedBg : Theme.panel, in: Capsule())
            }
            Sparkline(habit: t.curveHabit, color: color)
            ContributionGridView(cells: t.contributions, accent: color)
            obstacles
            phaseLadder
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

/// One habit's own compound curve — the shape and the number are the point.
struct Sparkline: View {
    let habit: Compound.CurveHabit
    let color: Color

    var body: some View {
        let actual = Compound.progressSeries([habit]).actual
        if actual.count >= 2 {
            HStack(spacing: 8) {
                Chart(Array(actual.enumerated()), id: \.offset) { i, p in
                    LineMark(x: .value("d", i), y: .value("v", p.value))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .chartYScale(domain: (actual.map(\.value).min()!)...(max(actual.map(\.value).max()!, actual.map(\.value).min()! + 0.0001)))
                .frame(height: 22)
                .accessibilityHidden(true)
                Text(Compound.format(actual.last!.value)).font(.ui(14, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Habit multiplier \(Compound.format(actual.last!.value))")
        }
    }
}

struct MeasuredSeriesView: View {
    let data: MomentumData
    let extra: AnyView?

    private struct AutoLine: Identifiable {
        let habit: Habit
        let points: [MomentumData.AutomaticityPoint]
        var id: String { habit.uid }
    }

    private var lines: [AutoLine] {
        let byUid = Dictionary(uniqueKeysWithValues: data.trajectory.map { ($0.habit.uid, $0.habit) })
        let grouped = Dictionary(grouping: data.automaticity, by: \.habitUid)
        return grouped.compactMap { uid, pts in byUid[uid].map { AutoLine(habit: $0, points: pts) } }
            .filter { $0.points.count >= 2 }
            .sorted { $0.habit.createdAt < $1.habit.createdAt }
    }

    var body: some View {
        let lines = lines
        let ratings = data.weeklyRatings
        if !lines.isEmpty || ratings.count >= 3 || extra != nil {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow("What you’ve measured", color: Theme.ink2)
                    Text("Not the curve above — these are the raw numbers, drawn straight, nothing modelled.").font(.ui(12)).foregroundStyle(Theme.faint)
                }
                if !lines.isEmpty { automaticity(lines) }
                if ratings.count >= 3 { weekly(ratings) }
                if let extra { extra }
            }
        }
    }

    private func automaticity(_ lines: [AutoLine]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How automatic it feels").font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
            Text("Your SRBAI score each time a phase came up for a check. \(String(format: "%.1f", Automaticity.passThreshold)) graduates it.")
                .font(.ui(12)).foregroundStyle(Theme.faint)
            Chart {
                RuleMark(y: .value("Pass", Automaticity.passThreshold))
                    .foregroundStyle(Theme.green.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .trailing) { Text("pass").font(.ui(8)).foregroundStyle(Theme.green) }
                ForEach(lines) { l in
                    ForEach(l.points, id: \.createdAt) { p in
                        LineMark(x: .value("When", p.createdAt), y: .value("SRBAI", p.mean), series: .value("Habit", l.habit.uid))
                            .foregroundStyle(Theme.accent(for: l.habit))
                        PointMark(x: .value("When", p.createdAt), y: .value("SRBAI", p.mean))
                            .foregroundStyle(p.passed ? Theme.accent(for: l.habit) : Theme.card)
                            .symbol { Circle().stroke(Theme.accent(for: l.habit), lineWidth: 1.5).background(Circle().fill(p.passed ? Theme.accent(for: l.habit) : Theme.card)).frame(width: 7) }
                    }
                }
            }
            .chartYScale(domain: 1...5)
            .chartYAxis { AxisMarks(values: [1, 3, 5]) }
            .frame(height: 130)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Automaticity scores across \(lines.count) \(lines.count == 1 ? "habit" : "habits")")
        }
        .padding(16)
        .card()
    }

    private func weekly(_ ratings: [(weekOf: String, rating: Int)]) -> some View {
        let byWeek = Dictionary(ratings.map { ($0.weekOf, $0.rating) }, uniquingKeysWith: { a, _ in a })
        var slots: [(String, Int?)] = []
        var cursor = ratings.first!.weekOf
        while cursor <= ratings.last!.weekOf && slots.count < 200 {
            slots.append((cursor, byWeek[cursor]))
            cursor = LocalDate.shift(cursor, by: 7)
        }
        let avg = Double(ratings.map(\.rating).reduce(0, +)) / Double(ratings.count)
        let skipped = slots.count - ratings.count
        return VStack(alignment: .leading, spacing: 6) {
            Text("How the week felt").font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
            Text("Your own 1–10 rating at each weekly check-in. Averaging \(String(format: "%.1f", avg))" + (skipped > 0 ? " across \(ratings.count) of \(slots.count) weeks." : "."))
                .font(.ui(12)).foregroundStyle(Theme.faint)
            Chart(slots, id: \.0) { week, rating in
                BarMark(x: .value("Week", week), y: .value("Rating", rating ?? 0))
                    .foregroundStyle(rating == nil ? Color.clear : Theme.green.opacity(0.7))
                    .cornerRadius(3)
            }
            .chartYScale(domain: 0...10)
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: [0, 5, 10]) }
            .frame(height: 110)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Weekly ratings averaging \(String(format: "%.1f", avg)) out of 10 across \(ratings.count) weeks")
            HStack {
                Text(DateText.formatted(slots.first!.0, "MMM yyyy")); Spacer(); Text(DateText.formatted(slots.last!.0, "MMM yyyy"))
            }
            .font(.ui(10)).foregroundStyle(Theme.faint)
        }
        .padding(16)
        .card()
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
