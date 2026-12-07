#if os(macOS)
import SwiftUI
import SwiftData

// The Mac's own window. The iPhone puts its screens behind a tab bar; a Mac
// window has room for a sidebar that lists both where you can go and what
// you're building — your habits — with the screen itself beside it.
//
// Only the frame is Mac-specific. Every screen inside it is the shared view
// (or, for Today, the shared habit card + sprint banner + milestone sheet),
// so the iPhone and Mac stay in full feature parity.

enum MacDestination: Hashable {
    case section(AppRouter.TabKey)
    case habit(String)
}

private func macPrimaryTitle(_ h: Habit) -> String {
    if let a = h.action?.trimmed.nonEmpty {
        return a.prefix(1).uppercased() + a.dropFirst()
    }
    return TodayState.shortName(h.title)
}

struct MacMainView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var profiles: [Profile]
    @Query(sort: \Sprint.createdAt, order: .reverse) private var sprints: [Sprint]

    @State private var selection: MacDestination? = .section(.today)
    @State private var archiving: Habit?
    @State private var inducting: Habit?
    @State private var openSprint: Sprint?

    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        @Bindable var router = router
        let live = habits.filter { $0.archivedAt == nil }
        let running = live.filter { $0.pausedAt == nil }
        let paused = live.filter { $0.pausedAt != nil }
        let today = LocalDate.today(tz: tz)
        let activeSprint = sprints.first { $0.status == "active" }
        let _ = logs.count
        let orderedRunning = TodayState.sorted(TodayState.build(running, now: Date(), tz: tz)).map(\.habit)

        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    sectionRow(.today, "Today", "sun.max")
                    sectionRow(.compass, "Compass", "safari")
                    sectionRow(.learn, "Learn", "graduationcap")
                    sectionRow(.momentum, "Momentum", "chart.line.uptrend.xyaxis")
                    if BodyTabSlot.factory != nil { sectionRow(.body, "Body", "heart.text.square") }
                }
                if !orderedRunning.isEmpty {
                    Section("Habits") {
                        ForEach(orderedRunning) { h in habitRow(h, today: today) }
                    }
                }
                if !paused.isEmpty {
                    Section("Paused") {
                        ForEach(paused) { h in habitRow(h, today: today) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        router.architect = ArchitectSeed()
                    } label: {
                        Label(running.count >= LaunchpadView.slots ? "New Habit (6/6 active)" : "New Habit", systemImage: "plus.circle")
                    }
                    .disabled(running.count >= LaunchpadView.slots)

                    if let activeSprint {
                        Button {
                            openSprint = activeSprint
                        } label: {
                            Label("Sprint Journal", systemImage: "flag.fill")
                        }
                    } else {
                        Button {
                            router.showNewSprint = true
                        } label: {
                            Label("Start a Sprint…", systemImage: "flag")
                        }
                    }
                } label: {
                    Label("New", systemImage: "plus")
                }
                .help("New habit (⌘N) or start a sprint (⇧⌘N)")
            }
        }
        // ⌘1–5 in the Go menu set the router's tab; follow it here.
        .onChange(of: router.tab) { selection = .section(router.tab) }
        .onChange(of: selection) {
            if case .section(let t) = selection, router.tab != t { router.tab = t }
        }
        .onAppear { NotificationTaps.shared.router = router }
        .sheet(item: $router.architect) { ArchitectView(seed: $0).toasts().macSheet(width: 640, height: 760) }
        .sheet(isPresented: $router.showSettings) { SettingsView().toasts().macSheet(width: 560, height: 720) }
        .sheet(isPresented: $router.showNewSprint) {
            NewSprintSheet(habits: habits, today: today)
                .toasts()
                .macSheet(width: 520, height: 560)
        }
        .sheet(item: $openSprint) { s in
            SprintDetailSheet(sprint: s, habits: habits, today: today, tz: tz)
                .toasts()
                .macSheet(width: 560, height: 680)
        }
        .confirmationDialog("Archive this habit?", isPresented: Binding(get: { archiving != nil }, set: { if !$0 { archiving = nil } }), titleVisibility: .visible) {
            Button("Archive", role: .destructive) {
                guard let h = archiving else { return }
                do {
                    try HabitDesign.archive(h, ctx: ctx)
                    if selection == .habit(h.uid) { selection = .section(.today) }
                    toasts.show("Habit archived")
                } catch { toasts.error("Could not archive habit") }
                archiving = nil
            }
        } message: {
            Text("It leaves your habits and frees a slot. Its history stays in Momentum.")
        }
        .confirmationDialog("Move to the Hall of Fame?", isPresented: Binding(get: { inducting != nil }, set: { if !$0 { inducting = nil } }), titleVisibility: .visible) {
            Button("Induct it") {
                guard let h = inducting else { return }
                do {
                    try DailyLoop.induct(h, ctx: ctx)
                    if selection == .habit(h.uid) { selection = .section(.today) }
                    toasts.show("Into the Hall of Fame. A slot’s free for your next habit.", icon: "trophy.fill")
                } catch { toasts.error(error.localizedDescription) }
                inducting = nil
            }
        } message: {
            Text("It leaves Today and frees a slot. Every vote stays on your curve, and you can bring it back from Momentum.")
        }
    }

    private func sectionRow(_ tab: AppRouter.TabKey, _ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).tag(MacDestination.section(tab))
    }

    private func habitRow(_ h: Habit, today: String) -> some View {
        let log = (h.logs ?? []).first { $0.date == today }
        return Label {
            Text(macPrimaryTitle(h)).lineLimit(1)
        } icon: {
            Image(systemName: h.kind == "break" ? "shield.fill" : "circle.fill")
                .foregroundStyle(Theme.accent(for: h))
                .imageScale(.small)
        }
        .badge(log.map { $0.status == "miss" ? Text(Image(systemName: "xmark")) : Text(Image(systemName: "checkmark")) })
        .help(h.title)
        .tag(MacDestination.habit(h.uid))
        .contextMenu { MacHabitMenu(habit: h, onInduct: { inducting = h }, onArchive: { archiving = h }) }
    }

    @ViewBuilder private var detail: some View {
        switch selection ?? .section(.today) {
        case .section(.today):
            MacTodayView(onSelectHabit: { selection = .habit($0) })
        case .section(.compass):
            CompassView().macColumn()
                .navigationTitle("Compass").navigationSubtitle("Where you are, where you’re heading")
        case .section(.learn):
            LearningView().macColumn()
                .navigationTitle("Learn")
        case .section(.momentum):
            MomentumView(
                onEditHabit: { router.architect = ArchitectSeed(habit: $0) },
                onAddHabit: { router.architect = ArchitectSeed() },
                habitFooter: HabitFooterSlot.factory
            )
            .macColumn(1120)
            .navigationTitle("Momentum").navigationSubtitle("Who you’re becoming")
        case .section(.body):
            (BodyTabSlot.factory?() ?? AnyView(EmptyView())).macColumn(1120)
                .navigationTitle("Body").navigationSubtitle("What your body recorded")
        case .habit(let uid):
            if let h = habits.first(where: { $0.uid == uid }) {
                MacHabitDetail(habit: h, onInduct: { inducting = h }, onArchive: { archiving = h })
            } else {
                ContentUnavailableView("Habit not found", systemImage: "questionmark.circle")
            }
        }
    }
}

/// The same actions wherever a habit is right-clicked.
struct MacHabitMenu: View {
    let habit: Habit
    var onInduct: (() -> Void)? = nil
    var onArchive: () -> Void

    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts

    var body: some View {
        Button("Edit Habit…", systemImage: "pencil") { router.architect = ArchitectSeed(habit: habit) }
        if habit.pausedAt == nil {
            Button("Pause", systemImage: "pause.circle") { setPaused(true) }
        } else {
            Button("Resume", systemImage: "play.circle") { setPaused(false) }
        }
        Button(habit.isAnchor ? "Unpin Anchor" : "Make Anchor", systemImage: habit.isAnchor ? "pin.slash" : "pin") { toggleAnchor() }
        if let onInduct, habit.masteredAt == nil {
            Button("Move to Hall of Fame…", systemImage: "trophy", action: onInduct)
        }
        Divider()
        Button("Archive…", systemImage: "archivebox", role: .destructive, action: onArchive)
    }

    private func toggleAnchor() {
        do {
            if case .full(let n) = try DailyLoop.setAnchor(habit, !habit.isAnchor, ctx: ctx) {
                toasts.show("You already have \(n) \(n == 1 ? "anchor" : "anchors"). Unpin one first, or raise the limit in Settings.", icon: "pin")
            }
        } catch { toasts.error("Could not update this habit") }
    }

    private func setPaused(_ paused: Bool) {
        do {
            try DailyLoop.setPaused(habit, paused, ctx: ctx)
            toasts.show(paused ? "Paused — no votes owed while it rests." : "Welcome back — this habit’s live again.")
        } catch { toasts.error("Could not update this habit") }
    }
}

// MARK: - Today

/// Today on the Mac: Past/Future day strip, the day's habits sorted
/// chronologically by alarm/cue time on the left, and the active sprint,
/// check-in, and full habit card beside it.
struct MacTodayView: View {
    var onSelectHabit: (String) -> Void

    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var ctx
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Toasts.self) private var toasts
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var checkIns: [CheckIn]
    @Query private var goals: [Goal]
    @Query private var phases: [Phase]
    @Query private var profiles: [Profile]
    @Query(sort: \Sprint.createdAt, order: .reverse) private var sprints: [Sprint]

    @State private var now = Date()
    @State private var snoozeTick = 0
    @State private var confetti = 0
    @State private var dayOffset = 0
    @State private var lastActiveDate = ""
    @State private var selected: String?
    @State private var archiving: Habit?
    @State private var inducting: Habit?
    @State private var openSprintDetail: SprintSelection?
    @State private var celebratedMilestones: [Milestone] = []

    private struct SprintSelection: Identifiable {
        let sprint: Sprint
        let date: String?
        var id: String { "\(sprint.uid)-\(date ?? "")" }
    }

    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        let _ = (logs.count, phases.map(\.status), checkIns.count, snoozeTick)
        let todayPayload = TodayState.build(habits, now: now, tz: tz)
        let viewDate = LocalDate.shift(todayPayload.date, by: dayOffset)
        let viewNow = dayOffset == 0 ? now : Self.noonDate(for: viewDate, tz: tz)
        let visible = dayOffset < 0 ? habits.filter { LocalDate.of($0.createdAt, tz: tz) <= viewDate } : habits
        let payload = dayOffset == 0 ? todayPayload : TodayState.build(visible, now: viewNow, tz: tz)
        let isToday = dayOffset == 0
        let isFuture = dayOffset > 0

        let items = TodayState.sorted(payload)
        let pack = CheckInPack.current(habits: habits, checkIns: checkIns, goals: goals, now: now, tz: tz)
        let left = TodayState.remaining(payload)
        let current = items.first { $0.habit.uid == selected } ?? defaultItem(items, payload)
        let activeSprint = sprints.first { $0.status == "active" }
        let activeSprintProgress = activeSprint.map { Sprints.progress(for: $0, habits: habits, today: todayPayload.date, tz: tz) }

        HStack(spacing: 0) {
            VStack(spacing: 0) {
                dayStrip(today: todayPayload.date)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                Divider()
                list(items, payload, current)
            }
            .frame(width: 316)
            .background(Theme.bg)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if isFuture && !habits.filter({ $0.archivedAt == nil }).isEmpty {
                        Text("A look ahead at what’s planned. You can log it when the day comes.")
                            .font(.ui(13)).foregroundStyle(Theme.faint)
                    } else if isToday {
                        HStack(spacing: 12) {
                            Theme.accent.opacity(0.5).frame(width: 2)
                            Text("“\(Quotes.ofTheDay(now))”").font(.serif(15, italic: true)).foregroundStyle(Theme.ink2)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }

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

                    if isToday && pack.isDue {
                        CheckInCardView(pack: pack, onChanged: replan, onSnooze: {
                            CheckInSnooze.snooze(weekOf: pack.weekOf, today: payload.date)
                            snoozeTick += 1
                        })
                    }
                    if isToday && goals.isEmpty {
                        GroupBox {
                            HStack {
                                Text("Habits stick when they serve something bigger. Ten minutes in the Compass maps where you are and where you’re heading.")
                                    .font(.ui(13)).foregroundStyle(Theme.ink2)
                                Spacer()
                                Button("Open Compass") { router.tab = .compass }
                            }
                        } label: { Label("Set your bearings first", systemImage: "safari") }
                    }
                    if let current {
                        HabitCardView(
                            item: current,
                            today: payload.date,
                            weekday: payload.weekday,
                            readOnly: isFuture,
                            isActualToday: isToday,
                            actualToday: todayPayload.date,
                            onEdit: { router.architect = ArchitectSeed(habit: $0) },
                            onChanged: replan
                        )
                        .id("\(payload.date)-\(current.habit.uid)")
                    } else if dayOffset < 0 {
                        ContentUnavailableView("No habits were active on this day", systemImage: "calendar")
                            .padding(.top, 60)
                    } else {
                        ContentUnavailableView {
                            Label("No habits yet", systemImage: "sparkles")
                        } description: {
                            Text("One habit, built properly, beats six started at once.")
                        } actions: {
                            Button("New Habit") { router.architect = ArchitectSeed() }.buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 60)
                    }
                }
                .frame(maxWidth: 620)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.bg)
            .overlay { ConfettiBurst(trigger: confetti) }
        }
        .navigationTitle(navTitle(isToday: isToday, date: payload.date))
        .navigationSubtitle(navSubtitle(payload: payload, isFuture: isFuture, left: left))
        .onChange(of: scenePhase) {
            if scenePhase == .active {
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
        .task(id: todayPayload.date) {
            let mins = LocalDate.minutesOfDay(Date(), tz: tz)
            let secs = Double(86_400 - mins * 60 + 5)
            try? await Task.sleep(for: .seconds(secs))
            now = Date()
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
        .sheet(item: $openSprintDetail) { sel in
            SprintDetailSheet(sprint: sel.sprint, habits: habits, today: todayPayload.date, tz: tz, initialDate: sel.date)
                .toasts()
                .macSheet(width: 560, height: 680)
        }
        .sheet(isPresented: Binding(get: { !celebratedMilestones.isEmpty }, set: { if !$0 { celebratedMilestones = [] } })) {
            MilestoneCelebrationSheet(milestones: celebratedMilestones, habits: habits) {
                celebratedMilestones = []
            }
            .macSheet(width: 440, height: 380)
        }
        .confirmationDialog("Archive this habit?", isPresented: Binding(get: { archiving != nil }, set: { if !$0 { archiving = nil } }), titleVisibility: .visible) {
            Button("Archive", role: .destructive) {
                if let h = archiving {
                    do {
                        try HabitDesign.archive(h, ctx: ctx)
                        toasts.show("Habit archived")
                    } catch { toasts.error("Could not archive habit") }
                }
                archiving = nil
            }
        }
        .confirmationDialog("Move to the Hall of Fame?", isPresented: Binding(get: { inducting != nil }, set: { if !$0 { inducting = nil } }), titleVisibility: .visible) {
            Button("Induct it") {
                if let h = inducting {
                    do {
                        try DailyLoop.induct(h, ctx: ctx)
                        toasts.show("Into the Hall of Fame. A slot’s free for your next habit.", icon: "trophy.fill")
                    } catch { toasts.error(error.localizedDescription) }
                }
                inducting = nil
            }
        }
    }

    private func navTitle(isToday: Bool, date: String) -> String {
        guard isToday else { return dayTitle(date) }
        let suffix = LaunchpadView.firstName(profiles.first?.name).map { ", \($0)" } ?? ""
        return LaunchpadView.greeting(now) + suffix
    }

    private func navSubtitle(payload: TodayPayload, isFuture: Bool, left: Int) -> String {
        let base = DateText.long(payload.date)
        guard !payload.habits.isEmpty && !isFuture else { return base }
        let openDue = payload.habits.filter { TodayState.tier($0, weekday: payload.weekday) == 0 && $0.todayLog == nil }.count
        if openDue > 0 { return base + " · \(openDue) \(openDue == 1 ? "vote" : "votes") left" }
        if left == 0 { return base + " · All votes cast" }
        return base + (dayOffset == 0 ? " · Wrapped for today" : " · Day wrapped")
    }

    private func dayTitle(_ date: String) -> String {
        switch dayOffset {
        case 0: "Today"
        case -1: "Yesterday"
        case 1: "Tomorrow"
        default: DateText.weekday(date)
        }
    }

    private func dayStrip(today: String) -> some View {
        let farPast = dayOffset <= -2
        let farFuture = dayOffset >= 2
        let shown = LocalDate.shift(today, by: dayOffset)
        return HStack(spacing: 3) {
            daySlot(farPast ? "‹ \(DateText.shortWeekdayDay(shown))" : "‹ Past", on: farPast, disabled: dayOffset <= -6) {
                dayOffset = max(-6, min(dayOffset, -1) - 1)
            }
            daySlot("Yest", on: dayOffset == -1) { dayOffset = -1 }
            daySlot("Today", on: dayOffset == 0) { dayOffset = 0 }
            daySlot("Tmrw", on: dayOffset == 1) { dayOffset = 1 }
            daySlot(farFuture ? "\(DateText.shortWeekdayDay(shown)) ›" : "Future ›", on: farFuture, disabled: dayOffset >= 6) {
                dayOffset = min(6, max(dayOffset, 1) + 1)
            }
        }
        .padding(3)
        .background(Theme.panel, in: Capsule())
    }

    private func daySlot(_ label: String, on: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.ui(11.5, weight: on ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(on ? Theme.buttonText : Theme.ink2)
                .opacity(disabled && !on ? 0.35 : 1)
                .frame(maxWidth: .infinity, minHeight: 26)
                .background(on ? Theme.button : Color.clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func list(_ items: [HabitToday], _ p: TodayPayload, _ current: HabitToday?) -> some View {
        let isDone: (HabitToday) -> Bool = { $0.todayLog.map { $0.status != "miss" } ?? false }
        let isSkipped: (HabitToday) -> Bool = { $0.todayLog?.status == "miss" }
        let openAnchors = items.filter { TodayState.pinned($0, weekday: p.weekday) && !isDone($0) && !isSkipped($0) }
        let openDue = items.filter { !TodayState.pinned($0, weekday: p.weekday) && TodayState.tier($0, weekday: p.weekday) < 2 && !isDone($0) && !isSkipped($0) }
        let doneItems = items.filter { isDone($0) }
            .sorted { ($0.todayLog?.createdAt ?? .distantFuture) < ($1.todayLog?.createdAt ?? .distantFuture) }
        let off = items.filter { isSkipped($0) }
            + items.filter { TodayState.tier($0, weekday: p.weekday) == 2 && !isDone($0) && !isSkipped($0) }

        return List(selection: Binding(get: { current?.habit.uid }, set: { selected = $0 })) {
            if !openAnchors.isEmpty {
                Section("Anchors") { ForEach(openAnchors) { row($0, p) } }
            }
            if !openDue.isEmpty {
                Section(openAnchors.isEmpty ? dayTitle(p.date) : "Everything else") { ForEach(openDue) { row($0, p) } }
            }
            if !doneItems.isEmpty {
                Section(dayOffset == 0 ? "Done today" : "Done") { ForEach(doneItems) { row($0, p) } }
            }
            if !off.isEmpty {
                Section(dayOffset == 0 ? "Not today" : "Not scheduled") { ForEach(off) { row($0, p) } }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
    }

    private func row(_ item: HabitToday, _ p: TodayPayload) -> some View {
        let h = item.habit
        let log = item.todayLog
        let done = log.map { $0.status != "miss" } ?? false
        let danger = TodayState.tier(item, weekday: p.weekday) == 0 && log == nil && item.wasPreviousMissed
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.accent(for: h)).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if h.isAnchor { Image(systemName: "pin.fill").font(.ui(10)).foregroundStyle(Theme.accent) }
                    Text(macPrimaryTitle(h))
                        .font(.serif(14.5))
                        .foregroundStyle(done ? Theme.muted : Theme.ink)
                        .strikethrough(done, color: Theme.faint)
                        .lineLimit(1)
                }
                Text(subtitle(item)).font(.ui(11.5)).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            Spacer(minLength: 6)
            Group {
                if let log, log.status != "miss" {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green)
                } else if log?.status == "miss" {
                    Image(systemName: "xmark.circle").foregroundStyle(Theme.red)
                } else if danger {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.amber)
                        .help("You missed last time — never miss twice.")
                } else {
                    Image(systemName: "circle").foregroundStyle(Theme.faint)
                }
            }
            .font(.system(size: 15))
        }
        .padding(.vertical, 4)
        .tag(h.uid)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if dayOffset <= 0 {
                if log == nil {
                    Button {
                        markNotToday(h, date: p.date)
                    } label: {
                        Label(dayOffset == 0 ? "Not today" : "Not this day", systemImage: "xmark.circle")
                    }
                    .tint(Theme.red)
                } else if log?.status == "miss" {
                    Button {
                        clearDay(h, date: p.date)
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                    }
                    .tint(Theme.accent)
                }
            }
        }
        .contextMenu {
            if dayOffset <= 0 {
                if log == nil {
                    Button(dayOffset == 0 ? "Not Today" : "Not This Day", systemImage: "xmark.circle") {
                        markNotToday(h, date: p.date)
                    }
                    Divider()
                } else if log?.status == "miss" {
                    Button("Undo Not Today", systemImage: "arrow.uturn.backward") {
                        clearDay(h, date: p.date)
                    }
                    Divider()
                }
            }
            Button("Open Habit Page", systemImage: "arrow.right.circle") { onSelectHabit(h.uid) }
            MacHabitMenu(habit: h, onInduct: { inducting = h }, onArchive: { archiving = h })
        }
    }

    private func markNotToday(_ h: Habit, date: String) {
        do {
            try DailyLoop.vote(h, status: "miss", today: date, ctx: ctx)
            now = Date()
            toasts.show(dayOffset == 0 ? "Marked not today." : "Marked not this day.", icon: "xmark.circle")
        } catch { toasts.error(error.localizedDescription) }
    }

    private func clearDay(_ h: Habit, date: String) {
        do {
            try DailyLoop.clear(h, date: date, today: date, ctx: ctx)
            now = Date()
            toasts.show("Undone.")
        } catch { toasts.error(error.localizedDescription) }
    }

    private func subtitle(_ item: HabitToday) -> String {
        var parts: [String] = []
        if let cue = WidgetBridge.cueLabel(for: item.habit) { parts.append(cue) }
        if let wp = item.weekProgress {
            parts.append("\(wp.hits) of \(item.habit.timesPerWeek ?? wp.quota) this week")
        } else if let target = item.phase?.targetText.trimmed.nonEmpty,
                  target.caseInsensitiveCompare(macPrimaryTitle(item.habit)) != .orderedSame {
            parts.append(target)
        }
        return parts.joined(separator: " · ")
    }

    /// The first habit still owed today, else the first on the list.
    private func defaultItem(_ items: [HabitToday], _ p: TodayPayload) -> HabitToday? {
        items.first { TodayState.tier($0, weekday: p.weekday) == 0 && ($0.todayLog == nil || $0.todayLog?.status == "miss") } ?? items.first
    }

    private static func noonDate(for iso: String, tz: String) -> Date {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return Date() }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz) ?? .current
        return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date()
    }

    private func replan() { now = Date() }
}

// MARK: - One habit

/// A habit's own page: today's card, its momentum, milestones, and what it's
/// doing to your body, in one place.
struct MacHabitDetail: View {
    let habit: Habit
    var onInduct: (() -> Void)? = nil
    var onArchive: () -> Void

    @Environment(AppRouter.self) private var router
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var phases: [Phase]
    @Query(sort: \CheckIn.weekOf, order: .reverse) private var checkIns: [CheckIn]
    @Query private var profiles: [Profile]
    @State private var now = Date()
    @State private var trajectory: MomentumData.HabitTrajectory?

    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        let _ = (logs.count, phases.map(\.status))
        let payload = TodayState.build(habits, now: now, tz: tz)
        let item = payload.habits.first { $0.habit.uid == habit.uid }

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let item {
                    HabitCardView(
                        item: item,
                        today: payload.date,
                        weekday: payload.weekday,
                        showMilestones: false,
                        onEdit: { router.architect = ArchitectSeed(habit: $0) },
                        onChanged: { now = Date() }
                    )
                } else if habit.pausedAt != nil {
                    GroupBox {
                        HStack {
                            Text("Resting — no votes owed, no streak lost.").foregroundStyle(Theme.ink2)
                            Spacer()
                        }
                    } label: { Label("Paused", systemImage: "pause.circle") }
                }
                if let trajectory {
                    HabitMomentumCard(t: trajectory, today: payload.date, onEdit: { router.architect = ArchitectSeed(habit: $0) },
                                      footer: HabitFooterSlot.factory?(habit))
                }
            }
            .frame(maxWidth: 680)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
        .navigationTitle(macPrimaryTitle(habit))
        .navigationSubtitle(habit.activePhase.map { "Phase \($0.phaseNumber) · \($0.targetText)" } ?? TodayState.shortName(habit.title))
        .toolbar {
            ToolbarItem {
                Button { router.architect = ArchitectSeed(habit: habit) } label: { Label("Edit Habit", systemImage: "pencil") }
                    .help("Edit this habit in the Architect")
            }
            ToolbarItem {
                Menu { MacHabitMenu(habit: habit, onInduct: onInduct, onArchive: onArchive) } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .task(id: "\(habit.uid)-\(logs.count)-\(phases.count)-\(habit.accentColor ?? "")") {
            let data = Momentum.compute(habits: habits, checkIns: checkIns, now: now, tz: tz, includeUnloggedToday: false)
            trajectory = data.trajectory.first { $0.habit.uid == habit.uid }
        }
    }
}
#endif
