import SwiftUI
import SwiftData

// The Launchpad (Today) — fast daily logging via compact rows, with full
// reflection details one tap away in HabitDetailSheet.
struct LaunchpadView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Toasts.self) private var toasts
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var checkIns: [CheckIn]
    @Query private var goals: [Goal]
    @Query private var phases: [Phase]
    @Query private var profiles: [Profile]
    @Query private var ratings: [DomainRating]
    @Query private var values: [LifeValue]
    @Query(sort: \Sprint.createdAt, order: .reverse) private var sprints: [Sprint]

    @State private var now = Date()
    @State private var snoozeTick = 0
    @State private var confetti = 0
    @State private var selectedHabitUid: DetailSelection?
    @State private var pendingEdit: Habit?
    @State private var showNewSprint = false
    @State private var openSprintDetail: SprintSelection?
    @State private var celebratedMilestones: [Milestone] = []
    @State private var showDone = true
    @State private var showRest = false
    @State private var showPaused = false
    /// The day being looked at, relative to today: −6 (the oldest day you can
    /// still log) to +6. Past days log as normal; future days are view-only.
    @State private var dayOffset = 0
    /// Last actual local date seen while active; resets `dayOffset` on a new calendar day.
    @State private var lastActiveDate = ""

    private struct DetailSelection: Identifiable {
        let uid: String
        let dayOffset: Int
        let readOnly: Bool
        var id: String { "\(uid)-\(dayOffset)" }
    }

    private struct SprintSelection: Identifiable {
        let sprint: Sprint
        let date: String?
        var id: String { "\(sprint.uid)-\(date ?? "")" }
    }

    /// The workbook's cap on concurrent habits.
    static let slots = 6

    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        // Reading these keeps the view in step with every write, wherever it lands.
        let _ = (logs.count, phases.map(\.status), checkIns.count, snoozeTick)
        let todayPayload = TodayState.build(habits, now: now, tz: tz)
        let viewDate = LocalDate.shift(todayPayload.date, by: dayOffset)
        let viewNow = dayOffset == 0 ? now : Self.noonDate(for: viewDate, tz: tz)
        // Looking back, a habit only shows from the day it was made.
        let visible = dayOffset < 0 ? habits.filter { LocalDate.of($0.createdAt, tz: tz) <= viewDate } : habits
        let payload = dayOffset == 0 ? todayPayload : TodayState.build(visible, now: viewNow, tz: tz)
        let isToday = dayOffset == 0
        let isFuture = dayOffset > 0
        let pack = CheckInPack.current(habits: habits, checkIns: checkIns, goals: goals, now: now, tz: tz)
        let live = habits.filter { $0.archivedAt == nil }
        let active = live.filter { $0.pausedAt == nil }
        let paused = live.filter { $0.pausedAt != nil }
        let canAdd = active.count < Self.slots
        let onAddHabit: () -> Void = { router.architect = ArchitectSeed() }
        let onEditHabit: (Habit) -> Void = { router.architect = ArchitectSeed(habit: $0) }
        let onOpenCompass: () -> Void = { router.tab = .compass }

        let ordered = TodayState.sorted(payload)
        let isDone: (HabitToday) -> Bool = { $0.todayLog.map { $0.status != "miss" } ?? false }
        let isSkipped: (HabitToday) -> Bool = { $0.todayLog?.status == "miss" }
        let openAnchors = ordered.filter { TodayState.pinned($0, weekday: payload.weekday) && !isDone($0) && !isSkipped($0) }
        let openRest = ordered.filter { !TodayState.pinned($0, weekday: payload.weekday) && TodayState.tier($0, weekday: payload.weekday) < 2 && !isDone($0) && !isSkipped($0) }
        let doneItems = ordered.filter { isDone($0) }
            .sorted { ($0.todayLog?.createdAt ?? .distantFuture) < ($1.todayLog?.createdAt ?? .distantFuture) }
        let offItems = ordered.filter { isSkipped($0) }
            + ordered.filter { TodayState.tier($0, weekday: payload.weekday) == 2 && !isDone($0) && !isSkipped($0) }
        let hasRequired = ordered.contains { TodayState.tier($0, weekday: payload.weekday) == 0 }
        let allVotesCast = !isFuture && hasRequired && TodayState.remaining(payload) == 0 && openRest.isEmpty
        let allSettledWithSkip = !isFuture && hasRequired && !allVotesCast && openAnchors.isEmpty && openRest.isEmpty
        let isPureRestDay = !isFuture && !live.isEmpty && !payload.habits.isEmpty && !hasRequired && openRest.isEmpty && doneItems.isEmpty && !ordered.contains(where: isSkipped)
        let hasOpenHoldable = !isFuture && (openAnchors + openRest).contains { item in
            let h = item.habit
            let taper = h.kind == "break" && h.breakMode == "taper"
            let yesNo = !taper && h.checkStyle == "yesno"
            return !taper && !yesNo && item.todayLog?.status != "miss"
        }

        let activeSprint = sprints.first { $0.status == "active" }
        let activeSprintProgress = activeSprint.map { Sprints.progress(for: $0, habits: habits, today: todayPayload.date, tz: tz) }

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(payload, isFuture: isFuture, canAdd: canAdd, activeSprint: activeSprint, viewDate: viewDate, onAdd: onAddHabit)
                    dayStrip(today: todayPayload.date)

                    if let sp = activeSprintProgress {
                        ActiveSprintBanner(
                            progress: sp,
                            viewDate: viewDate,
                            isFuture: isFuture,
                            onOpen: { date in openSprintDetail = SprintSelection(sprint: sp.sprint, date: date) },
                            onToggleCustom: { date in
                                do {
                                    let done = try Sprints.toggleLog(sp.sprint, date: date, ctx: ctx)
                                    if done { confetti += 1 }
                                    toasts.show(done ? "Sprint day logged" : "Sprint log cleared")
                                } catch { toasts.error(error.localizedDescription) }
                            }
                        )
                    }

                    if isFuture && !live.isEmpty {
                        Text("A look ahead at what’s planned. You can log it when the day comes.")
                            .font(.ui(13)).foregroundStyle(Theme.faint)
                            .padding(.horizontal, 4)
                    }

                    if isToday && pack.isDue {
                        CheckInCardView(pack: pack, onChanged: replan, onSnooze: {
                            CheckInSnooze.snooze(weekOf: pack.weekOf, today: payload.date)
                            snoozeTick += 1
                        })
                    }

                    if isToday && goals.isEmpty {
                        compassNudge(onOpenCompass)
                    }

                    if live.isEmpty {
                        emptyState(onAddHabit)
                    } else if dayOffset < 0 && payload.habits.isEmpty {
                        Text("No habits were active on this day.")
                            .font(.ui(14)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .card()
                    } else if allVotesCast {
                        allDoneCard(isToday ? "All votes cast today" : "All votes cast")
                    } else if allSettledWithSkip {
                        settledWithSkipCard(isToday: isToday)
                    } else if isPureRestDay {
                        Text("Rest day — nothing owed \(isToday ? "today" : "on this day").")
                            .font(.ui(14)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .card()
                    }

                    if !openAnchors.isEmpty {
                        Eyebrow("Anchors · \(openAnchors.count)", color: Theme.accent)
                            .padding(.horizontal, 4)
                            .padding(.top, 4)
                        VStack(spacing: 10) {
                            ForEach(openAnchors) { item in row(item, payload: payload, readOnly: isFuture, onEdit: onEditHabit) }
                        }
                    }

                    if !openRest.isEmpty {
                        Eyebrow(openAnchors.isEmpty ? dayTitle(payload.date) : "Everything else")
                            .padding(.horizontal, 4)
                            .padding(.top, openAnchors.isEmpty ? 4 : 8)
                        VStack(spacing: 10) {
                            ForEach(openRest) { item in row(item, payload: payload, readOnly: isFuture, onEdit: onEditHabit) }
                        }
                    }

                    if hasOpenHoldable {
                        Text("Hold to vote · swipe left for not today · tap for details")
                            .font(.ui(11.5)).foregroundStyle(Theme.faint)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 2)
                    }

                    if !doneItems.isEmpty {
                        disclosureHeader("\(isToday ? "Done today" : "Done") · \(doneItems.count)", expanded: $showDone)
                            .padding(.horizontal, 4)
                            .padding(.top, 8)
                        if showDone {
                            VStack(spacing: 10) {
                                ForEach(doneItems) { item in row(item, payload: payload, readOnly: isFuture, onEdit: onEditHabit) }
                            }
                        }
                    }

                    if !offItems.isEmpty {
                        disclosureHeader("\(isToday ? "Not today" : "Not scheduled") · \(offItems.count)", expanded: $showRest)
                            .padding(.horizontal, 4)
                            .padding(.top, 6)
                        if showRest {
                            VStack(spacing: 10) {
                                ForEach(offItems) { item in row(item, payload: payload, readOnly: isFuture, onEdit: onEditHabit) }
                            }
                        }
                    }

                    if !paused.isEmpty {
                        pausedSection(paused)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 32)
            }
            .background(Theme.bg)
            .overlay { ConfettiBurst(trigger: confetti) }
            .refreshable { now = Date() }
            .hidePhoneNavBar()
        }
        .sheet(item: $selectedHabitUid, onDismiss: {
            if let h = pendingEdit {
                pendingEdit = nil
                onEditHabit(h)
            }
        }) { sel in
            HabitDetailSheet(
                habitUid: sel.uid,
                tz: tz,
                dayOffset: sel.dayOffset,
                readOnly: sel.readOnly,
                onEdit: { pendingEdit = $0 },
                onChanged: replan
            )
            .toasts()
            .macSheet(width: 560, height: 680)
        }
        .sheet(isPresented: $showNewSprint) {
            NewSprintSheet(habits: habits, today: todayPayload.date)
                .toasts()
                .macSheet(width: 520, height: 560)
        }
        .sheet(item: $openSprintDetail) { sel in
            SprintDetailSheet(sprint: sel.sprint, habits: habits, today: todayPayload.date, tz: tz, initialDate: sel.date)
                .toasts()
                .macSheet(width: 560, height: 680)
        }
        .sheet(isPresented: Binding(get: { !celebratedMilestones.isEmpty }, set: { if !$0 { celebratedMilestones = [] } })) {
            MilestoneCelebrationSheet(milestones: celebratedMilestones, habits: habits) {
                celebratedMilestones = []
            }
        }
        .task(id: logs.filter(\.isSuccess).count) {
            guard !habits.isEmpty else { return }
            let mData = Momentum.compute(habits: habits, checkIns: checkIns, now: now, tz: tz, includeUnloggedToday: false)
            let (earned, _) = Milestones.compute(habits: habits, data: mData)
            let fresh = Milestones.checkNewlyEarned(profile: profiles.first, earned: earned, ctx: ctx)
            if !fresh.isEmpty {
                confetti += 1
                celebratedMilestones = fresh
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                _ = WidgetBridge.flushPending(ctx: ctx, tz: tz)
                let currentNow = Date()
                let currentDay = LocalDate.of(currentNow, tz: tz)
                if !lastActiveDate.isEmpty && lastActiveDate != currentDay {
                    dayOffset = 0
                }
                lastActiveDate = currentDay
                now = currentNow
            }
        }
        .onAppear {
            if lastActiveDate.isEmpty { lastActiveDate = LocalDate.of(now, tz: tz) }
        }
        // The home-screen widget reads a snapshot of this screen.
        .task(id: WidgetBridge.snapshot(todayPayload, tz: tz)) { WidgetBridge.publish(todayPayload, tz: tz) }
        // Replan notifications whenever anything they depend on changes.
        .task(id: reminderInputs) {
            let enabled = profiles.first?.remindersEnabled ?? true
            let prefs = Reminders.Prefs(profiles.first)
            let liveValues = Compass.activeValues(values).map(\.text)
            await Reminders.reschedule(
                habits: habits, checkIns: checkIns, tz: tz, enabled: enabled, prefs: prefs,
                ratingNudge: Compass.plannedNudge(profile: profiles.first, ctx: ctx, tz: tz),
                lifePurpose: profiles.first?.lifePurpose,
                values: liveValues
            )
        }
        // Midnight rolls the day over even if the app stays open.
        .task(id: todayPayload.date) {
            let secondsToMidnight = 86_400 - Double(LocalDate.minutesOfDay(Date(), tz: tz) * 60) + 5
            try? await Task.sleep(for: .seconds(secondsToMidnight))
            now = Date()
        }
    }

    // MARK: Components

    private func row(_ item: HabitToday, payload: TodayPayload, readOnly: Bool, onEdit: @escaping (Habit) -> Void) -> some View {
        HabitRowView(
            item: item,
            today: payload.date,
            weekday: payload.weekday,
            readOnly: readOnly,
            isActualToday: dayOffset == 0,
            onOpenDetail: { selectedHabitUid = DetailSelection(uid: $0.uid, dayOffset: dayOffset, readOnly: readOnly) },
            onEdit: onEdit,
            onVoteConfetti: { confetti += 1 },
            onChanged: replan
        )
        .id("\(payload.date)-\(item.habit.uid)")
    }

    // MARK: Day picker

    /// "Today", "Yesterday", "Tomorrow", else the weekday.
    private func dayTitle(_ date: String) -> String {
        switch dayOffset {
        case 0: "Today"
        case -1: "Yesterday"
        case 1: "Tomorrow"
        default: DateText.weekday(date)
        }
    }

    /// Past · Yesterday · Today · Tomorrow · Future. Past and Future step one
    /// more day each tap and show the date they've landed on.
    private func dayStrip(today: String) -> some View {
        let farPast = dayOffset <= -2
        let farFuture = dayOffset >= 2
        let shown = LocalDate.shift(today, by: dayOffset)
        return HStack(spacing: 4) {
            daySlot(farPast ? "‹ \(DateText.shortWeekdayDay(shown))" : "‹ Past", on: farPast,
                    disabled: dayOffset <= -6,
                    a11y: farPast ? DateText.dayMonth(shown) : "Earlier days") {
                dayOffset = max(-6, min(dayOffset, -1) - 1)
            }
            daySlot("Yesterday", on: dayOffset == -1) { dayOffset = -1 }
            daySlot("Today", on: dayOffset == 0) { dayOffset = 0 }
            daySlot("Tomorrow", on: dayOffset == 1) { dayOffset = 1 }
            daySlot(farFuture ? "\(DateText.shortWeekdayDay(shown)) ›" : "Future ›", on: farFuture,
                    disabled: dayOffset >= 6,
                    a11y: farFuture ? DateText.dayMonth(shown) : "Later days") {
                dayOffset = min(6, max(dayOffset, 1) + 1)
            }
        }
        .padding(4)
        .background(Theme.panel, in: Capsule())
        .sensoryFeedback(.selection, trigger: dayOffset)
        .padding(.horizontal, 4)
    }

    private func daySlot(_ label: String, on: Bool, disabled: Bool = false, a11y: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { action() }
        } label: {
            Text(label)
                .font(.ui(13, weight: on ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(on ? Theme.buttonText : Theme.ink2)
                .opacity(disabled && !on ? 0.35 : 1)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(on ? Theme.button : Color.clear, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(a11y ?? label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func header(_ p: TodayPayload, isFuture: Bool, canAdd: Bool, activeSprint: Sprint?, viewDate: String, onAdd: @escaping () -> Void) -> some View {
        let openDue = p.habits.filter { TodayState.tier($0, weekday: p.weekday) == 0 && $0.todayLog == nil }.count
        let missedDue = p.habits.filter { TodayState.tier($0, weekday: p.weekday) == 0 && $0.todayLog?.status == "miss" }.count
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(dayTitle(p.date))
                    .font(.ui(28, weight: .bold))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 5) {
                    Text(DateText.shortDayMonth(p.date))
                        .foregroundStyle(Theme.muted)
                    if !p.habits.isEmpty && !isFuture {
                        Text("·").foregroundStyle(Theme.faint)
                        if openDue > 0 {
                            Text("\(openDue) \(openDue == 1 ? "vote" : "votes") left")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.accent)
                        } else if missedDue == 0 {
                            Text("All votes cast")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.green)
                        } else {
                            Text(dayOffset == 0 ? "Wrapped for today" : "Day wrapped")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
                .font(.ui(13.5))
            }
            Spacer()
            HStack(spacing: 4) {
                Button { router.showCoach = true } label: {
                    Image(systemName: "sparkles")
                        .font(.ui(15, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 38, height: 38)
                        .background(Theme.card, in: Circle())
                        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Habit Coach and Theory")
                Menu {
                    Button {
                        onAdd()
                    } label: {
                        Label(canAdd ? "New habit" : "New habit (6/6 active)", systemImage: "plus.circle")
                    }
                    .disabled(!canAdd)
                    if let active = activeSprint {
                        Button {
                            openSprintDetail = SprintSelection(sprint: active, date: viewDate)
                        } label: {
                            Label("Sprint journal", systemImage: "flag.fill")
                        }
                    } else {
                        Button {
                            showNewSprint = true
                        } label: {
                            Label("Start a sprint", systemImage: "flag")
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.ui(16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 38, height: 38)
                        .background(Theme.card, in: Circle())
                        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Add habit or start a sprint")
                Button { router.showSettings = true } label: {
                    Image(systemName: "gearshape")
                        .font(.ui(16))
                        .foregroundStyle(Theme.ink2)
                        .frame(width: 38, height: 38)
                        .background(Theme.card, in: Circle())
                        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    private func settledWithSkipCard(isToday: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "sunrise.fill")
                .font(.ui(18))
                .foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(isToday ? "Wrapped for today" : "Day wrapped")
                    .font(.serif(17)).fontWeight(.semibold)
                    .foregroundStyle(Theme.ink)
                Text("Never miss twice — tomorrow’s a fresh vote.")
                    .font(.ui(12.5))
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 8, y: 3)
    }

    private func allDoneCard(_ title: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.ui(18, weight: .bold))
                .foregroundStyle(Theme.onStatus)
                .frame(width: 42, height: 42)
                .background(Theme.green, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.serif(19))
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .card()
    }

    private func emptyState(_ onAdd: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One habit, built properly, beats six started at once. Engineer your first — every vote you cast is a step toward who you want to become.")
                .font(.ui(14.5))
                .foregroundStyle(Theme.ink2)
            Button(action: onAdd) {
                Label("Engineer your first habit", systemImage: "plus")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(20)
        .card()
    }

    private func disclosureHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.ui(10, weight: .semibold))
                    .foregroundStyle(Theme.faint)
                    .accessibilityHidden(true)
                Eyebrow(title)
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
        .accessibilityHint("Double-tap to \(expanded.wrappedValue ? "collapse" : "expand")")
    }

    private func compassNudge(_ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "safari").font(.ui(16)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(Theme.button, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set your bearings first").font(.ui(14.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text("Map your values and goals in the Compass.")
                        .font(.ui(12.5)).foregroundStyle(Theme.ink2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.ui(12, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func pausedSection(_ paused: [Habit]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            disclosureHeader("Paused · \(paused.count)", expanded: $showPaused)
                .padding(.horizontal, 4)
            if showPaused {
                ForEach(paused) { h in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(TodayState.shortName(h.title)).font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink2).lineLimit(1)
                            Text("Resting — no votes owed, no streak lost.").font(.ui(12)).foregroundStyle(Theme.faint)
                        }
                        Spacer()
                        Button {
                            do {
                                try DailyLoop.setPaused(h, false, ctx: ctx)
                                toasts.show("Welcome back — this habit’s live again.")
                                replan()
                            } catch { toasts.error(error.localizedDescription) }
                        } label: {
                            Label("Resume", systemImage: "play.circle").font(.ui(13, weight: .semibold))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.ink)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .padding(.top, 6)
    }

    private func replan() { now = Date() }

    /// Noon in `tz` for a given local ISO date, avoiding DST drift from raw ±86,400s math.
    static func noonDate(for iso: String, tz: String) -> Date {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return Date() }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz) ?? .current
        let comps = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12, minute: 0)
        return cal.date(from: comps) ?? Date()
    }

    private var reminderInputs: Int {
        var h = Hasher()
        h.combine(tz)
        h.combine(LocalDate.of(now, tz: tz))
        h.combine(profiles.first?.remindersEnabled)
        h.combine(profiles.first?.habitRemindersEnabled)
        h.combine(profiles.first?.digestEnabled)
        h.combine(profiles.first?.digestTime)
        h.combine(profiles.first?.checkInNudgeEnabled)
        h.combine(profiles.first?.checkInTime)
        h.combine(profiles.first?.ratingNudgeEnabled)
        h.combine(profiles.first?.lifePurpose)
        h.combine(profiles.first?.purposeReminderEnabled)
        h.combine(profiles.first?.purposeReminderTimes)
        h.combine(profiles.first?.purposeReminderDays)
        h.combine(profiles.first?.valuesReminderEnabled)
        h.combine(profiles.first?.valuesReminderTimes)
        h.combine(profiles.first?.valuesReminderDays)
        h.combine(profiles.first?.valuesReminderMode)
        h.combine(ratings.map(\.date).max())
        for v in Compass.activeValues(values) { h.combine(v.uid); h.combine(v.text) }
        for x in habits {
            h.combine(x.uid); h.combine(x.reminderTime); h.combine(x.reminderEnabled); h.combine(x.pausedAt); h.combine(x.archivedAt)
            h.combine(x.scheduleType); h.combine(x.scheduleDays); h.combine(x.timesPerWeek); h.combine(x.title)
            h.combine(x.action); h.combine(x.failSafeAction); h.combine(x.temptationBundle)
            h.combine(x.cueType); h.combine(x.cueTime); h.combine(x.anchorRoutine); h.combine(x.cueLocation)
            h.combine(x.avoidTrigger); h.combine(x.replacementAction)
            if let p = Phases.current(x) {
                h.combine(p.targetText); h.combine(p.status); h.combine(p.dailyLimit)
            }
        }
        for l in logs { h.combine(l.date); h.combine(l.status) }
        for c in checkIns { h.combine(c.weekOf) }
        return h.finalize()
    }

    static func greeting(_ d: Date) -> String {
        let h = Calendar.current.component(.hour, from: d)
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    /// "arshdeep.matharu@x" → "Arshdeep"; "Arsh Matharu" → "Arsh".
    static func firstName(_ s: String?) -> String? {
        guard var base = s?.split(separator: "@").first.map(String.init) else { return nil }
        base = base.split(separator: " ").first.map(String.init) ?? base
        base = base.split(separator: ".").first.map(String.init) ?? base
        guard !base.isEmpty else { return nil }
        return base.prefix(1).uppercased() + base.dropFirst().lowercased()
    }
}
