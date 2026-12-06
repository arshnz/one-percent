import SwiftUI
import SwiftData
import UserNotifications

// The Compass, as one page: values at the roots, your anchors as the trunk,
// one row per area of life (how it's going now, where it's heading, and the
// habits that serve it), then anything not yet linked. Everything writes
// straight to the store — there's no draft to sync.
struct CompassView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query private var profiles: [Profile]
    @Query(sort: \Goal.createdAt) private var goals: [Goal]
    @Query(filter: #Predicate<Habit> { $0.archivedAt == nil }, sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var domains: [LifeDomain]
    @Query private var ratings: [DomainRating]
    @Query private var values: [LifeValue]

    private enum Sheet: Identifiable {
        case domains
        case snapshots
        case reminder(CompassReminderKind)

        var id: String {
            switch self {
            case .domains: "domains"
            case .snapshots: "snapshots"
            case .reminder(let k): "reminder-\(k.rawValue)"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var expanded: Set<String> = []
    @State private var confirmReset = false
    @State private var valuePrompt: ValuePrompt?
    @State private var valueText = ""
    @State private var goalFor: LifeDomain?
    @State private var goalTitle = ""

    private enum ValuePrompt: Identifiable {
        case add, edit(LifeValue)
        var id: String { if case .edit(let v) = self { return v.uid } else { return "add" } }
    }

    private var profile: Profile? { profiles.first }
    private var tz: String { profile?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        let latest = Compass.latest(ratings)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header.phoneOnly()
                    LifePurposeCard(profile: profile, onConfigureReminder: { sheet = .reminder(.purpose) })
                    valuesCard
                    anchorsCard
                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow("Areas of life")
                        ForEach(Compass.active(domains)) { d in
                            DomainCard(
                                domain: d,
                                latest: latest[d.uid],
                                goals: goals.filter { $0.domain == d.uid },
                                habits: habits,
                                values: values,
                                tz: tz,
                                expanded: Binding(
                                    get: { expanded.contains(d.uid) },
                                    set: { if $0 { expanded.insert(d.uid) } else { expanded.remove(d.uid) } }
                                ),
                                onAddGoal: { goalTitle = ""; goalFor = d }
                            )
                        }
                        Button { sheet = .domains } label: {
                            Label("Manage areas", systemImage: "slider.horizontal.3").font(.ui(13, weight: .medium))
                        }
                        .foregroundStyle(Theme.ink2).padding(.top, 2)
                    }
                    unassignedCard
                    HowYouWorkCard()
                    CompassAISlot.make()
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .background(Theme.bg)
            .scrollDismissesKeyboard(.interactively)
            .hidePhoneNavBar()
            #if os(macOS)
            .toolbar { ToolbarItem(placement: .primaryAction) { menu } }
            #endif
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .domains: ManageDomainsSheet().macSheet(width: 520, height: 560)
            case .snapshots: SnapshotsSheet().macSheet(width: 560, height: 620)
            case .reminder(let kind):
                CompassReminderSheet(kind: kind, profile: profile, values: values)
                    .macSheet(width: 500, height: 620)
            }
        }
        .confirmationDialog("Start your Compass fresh?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Start fresh", role: .destructive) { reset() }
        } message: {
            Text("Your values are archived, your goals shelved and “how you work” cleared. Habits keep running, and your rating history and snapshots stay.")
        }
        .alert(valuePromptTitle, isPresented: Binding(get: { valuePrompt != nil }, set: { if !$0 { valuePrompt = nil } })) {
            TextField("e.g. Family", text: $valueText)
            Button("Save") { saveValue() }
            if case .edit(let v) = valuePrompt {
                Button("Remove", role: .destructive) { archive(v) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A word or short phrase for something that matters most to you.")
        }
        .alert("New goal for \(goalFor?.name ?? "")", isPresented: Binding(get: { goalFor != nil }, set: { if !$0 { goalFor = nil } })) {
            TextField("e.g. Run a half marathon", text: $goalTitle)
            Button("Add") { addGoal() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Where do you want this area to go? Concrete beats vague.")
        }
    }

    // MARK: Header & menu

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "safari").font(.ui(12))
                Eyebrow("The Compass")
                Spacer()
                menu
            }
            .foregroundStyle(Theme.faint)
            Text("Set your bearings").font(.ui(26, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.ink)
            Text("What matters, how each part of life is going, where it’s heading — and the habits that get it there.")
                .font(.ui(14)).foregroundStyle(Theme.ink2)
        }
        .padding(.top, 12)
    }

    private var menu: some View {
        Menu {
            Button("Manage areas", systemImage: "slider.horizontal.3") { sheet = .domains }
            Button("Saved snapshots", systemImage: "clock.arrow.circlepath") { sheet = .snapshots }
            Divider()
            Button("Start fresh…", systemImage: "arrow.counterclockwise", role: .destructive) { confirmReset = true }
        } label: {
            Image(systemName: "ellipsis.circle").font(.ui(17)).foregroundStyle(Theme.ink2)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Compass options")
    }

    // MARK: Values

    private var valuePromptTitle: String {
        if case .edit = valuePrompt { return "Edit value" }
        return "Add a value"
    }

    private var valuesCard: some View {
        let prefs = Reminders.Prefs(profile)
        return SectionCard(title: "Values", icon: "leaf", trailing: {
            CompassReminderButton(
                reminder: prefs.values,
                masterEnabled: profile?.remindersEnabled ?? true,
                accessibilityName: "Values reminder"
            ) {
                sheet = .reminder(.values)
            }
        }) {
            let live = Compass.activeValues(values)
            if live.isEmpty {
                Text("What matters most to you? A handful of words — family, health, craft — that your goals can hang their “why” on.")
                    .font(.ui(13)).foregroundStyle(Theme.faint)
            }
            FlowLayout(spacing: 8) {
                ForEach(live) { v in
                    Button { valueText = v.text; valuePrompt = .edit(v) } label: {
                        Text(v.text).font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Theme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button { valueText = ""; valuePrompt = .add } label: {
                    Label("Add", systemImage: "plus").font(.ui(13, weight: .medium)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func saveValue() {
        do {
            switch valuePrompt {
            case .edit(let v):
                guard let t = valueText.trimmed.nonEmpty else { return }
                v.text = t
                try ctx.save()
            default:
                try Compass.addValue(valueText, ctx: ctx)
            }
            Task { await Reminders.reschedule(ctx: ctx) }
        } catch { toasts.error("Could not save that value.") }
    }

    private func archive(_ v: LifeValue) {
        v.archivedAt = Date()
        try? ctx.save()
        Task { await Reminders.reschedule(ctx: ctx) }
        toasts.show("Value removed. Goals that used it still show it, greyed out.")
    }

    // MARK: Anchors

    private var anchorsCard: some View {
        SectionCard(title: "Anchors", icon: "pin") {
            let anchors = habits.filter(\.isAnchor)
            Text("Your non-negotiables — the trunk that holds everything else up.").font(.ui(12)).foregroundStyle(Theme.faint)
            if anchors.isEmpty {
                Text("None yet. Tap a habit on Today to pin it as an anchor.").font(.ui(13)).foregroundStyle(Theme.faint)
            }
            ForEach(anchors) { h in HabitLinkRow(habit: h) }
        }
    }

    // MARK: Unassigned

    @ViewBuilder private var unassignedCard: some View {
        let loose = Compass.unassigned(habits)
        if !loose.isEmpty {
            let active = goals.filter { $0.status == "active" && !$0.title.trimmed.isEmpty }
            let names = Dictionary(domains.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
            SectionCard(title: "Unassigned habits", icon: "link") {
                Text("Not serving an active goal yet. Habits stick better when they’re heading somewhere — pick one.")
                    .font(.ui(12)).foregroundStyle(Theme.faint)
                ForEach(loose) { h in
                    HStack {
                        Text(h.title).font(.ui(13)).foregroundStyle(Theme.ink).lineLimit(2)
                        if h.pausedAt != nil { Text("paused").font(.ui(11)).foregroundStyle(Theme.faint) }
                        Spacer()
                        Menu("Link…") {
                            ForEach(active) { g in
                                Button("\(names[g.domain].map { "\($0): " } ?? "")\(g.title)") {
                                    h.goal = g
                                    h.updatedAt = Date()
                                    try? ctx.save()
                                    toasts.show("Linked to \(g.title).")
                                }
                            }
                        }
                        .font(.ui(13))
                        .disabled(active.isEmpty)
                    }
                }
                if active.isEmpty {
                    Text("Add a goal to one of your areas first.").font(.ui(12)).foregroundStyle(Theme.faint)
                }
            }
        }
    }

    // MARK: Actions

    private func addGoal() {
        guard let d = goalFor, let title = goalTitle.trimmed.nonEmpty else { return }
        do {
            try Compass.addGoal(title, domainUid: d.uid, ctx: ctx)
            expanded.insert(d.uid)
        } catch { toasts.error("Could not add the goal.") }
    }

    private func reset() {
        guard let p = profile else { return }
        do {
            try Compass.reset(profile: p, ctx: ctx)
            toasts.show("Starting fresh. Your habits are still running.")
        } catch { toasts.error("Could not start fresh.") }
    }
}

// MARK: - Life purpose

private struct LifePurposeCard: View {
    let profile: Profile?
    let onConfigureReminder: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @State private var text = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var savedValue: String { profile?.lifePurpose?.trimmed ?? "" }
    private var isDirty: Bool { loaded && text.trimmed != savedValue }

    var body: some View {
        let prefs = Reminders.Prefs(profile)
        SectionCard(title: "Life purpose", icon: "sparkles", trailing: {
            CompassReminderButton(
                reminder: prefs.purpose,
                masterEnabled: profile?.remindersEnabled ?? true,
                accessibilityName: "Life purpose reminder",
                action: onConfigureReminder
            )
        }) {
            TextField("What are you here for? Write your life purpose…", text: $text, axis: .vertical)
                .font(.serif(16))
                .foregroundStyle(Theme.ink)
                .lineLimit(2...6)
                .focused($focused)
                .padding(12)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
            if isDirty {
                HStack {
                    Spacer()
                    Button { save() } label: {
                        Text("Save")
                            .font(.ui(13.5, weight: .semibold))
                            .foregroundStyle(Theme.buttonText)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                            .background(Theme.button, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { sync() }
        .onChange(of: profile?.lifePurpose) { if !focused { sync() } }
    }

    private func sync() {
        text = profile?.lifePurpose ?? ""
        loaded = true
    }

    private func save() {
        guard let p = profile else { return }
        p.lifePurpose = text.trimmed.nonEmpty
        text = p.lifePurpose ?? ""
        focused = false
        do {
            try ctx.save()
            Task { await Reminders.reschedule(ctx: ctx) }
            toasts.show(p.lifePurpose == nil ? "Life purpose cleared." : "Life purpose saved.")
        } catch {
            toasts.error("Could not save your life purpose.")
        }
    }
}

// MARK: - One area of life

private struct DomainCard: View {
    let domain: LifeDomain
    let latest: DomainRating?
    /// Every goal in this area, active and shelved.
    let goals: [Goal]
    let habits: [Habit]
    let values: [LifeValue]
    let tz: String
    @Binding var expanded: Bool
    let onAddGoal: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query private var profiles: [Profile]
    @State private var note = ""
    @State private var noteLoaded = false
    @State private var noteTask: Task<Void, Never>?
    @State private var showShelved = false

    private var active: [Goal] { goals.filter { $0.status == "active" } }
    private var shelved: [Goal] { goals.filter { $0.status != "active" } }
    /// Habits serving this area's active goals — anchors included in the count.
    private var serving: [Habit] { habits.filter { h in h.goal.map { g in active.contains { $0 === g } } ?? false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() } } label: { summary }
                .buttonStyle(.plain)
            if expanded {
                Theme.line.frame(height: 1).padding(.vertical, 12)
                detail
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
        .onAppear { syncNote() }
        .onChange(of: latest?.uid) { syncNote() }
        .onChange(of: note) { scheduleNoteSave() }
        .onDisappear { flushNoteSave() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(domain.name).font(.ui(17, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                if let r = latest {
                    Text("Now \(r.score)/5").font(.ui(13, weight: .semibold)).foregroundStyle(Theme.accent)
                } else {
                    Text("Rate").font(.ui(13, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.ui(11, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            Text(active.isEmpty ? "No heading yet" : active.map { "“\($0.title)”" }.joined(separator: " · "))
                .font(.ui(13.5)).foregroundStyle(active.isEmpty ? Theme.faint : Theme.ink2)
                .multilineTextAlignment(.leading).lineLimit(3)
            if !serving.isEmpty {
                let s = Compass.showUp(serving, now: Date(), tz: tz)
                let pct = s.scheduled > 0 ? " · \(Int((Double(s.hits) / Double(s.scheduled) * 100).rounded()))% last 4 weeks" : ""
                Text("\(serving.count) \(serving.count == 1 ? "habit" : "habits")\(pct)").font(.ui(12)).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("How’s it going right now?").font(.ui(13, weight: .medium)).foregroundStyle(Theme.ink)
                HStack(spacing: 6) {
                    ForEach(1...5, id: \.self) { n in
                        Button { rate(n) } label: {
                            Text("\(n)").font(.ui(14, weight: .semibold)).frame(width: 40, height: 40)
                                .foregroundStyle(latest?.score == n ? Theme.buttonText : Theme.ink2)
                                .background(latest?.score == n ? Theme.button : Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Rate \(domain.name) \(n) out of 5")
                        .accessibilityAddTraits(latest?.score == n ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: latest?.score)
                if let r = latest {
                    TextField("A line on why (optional)", text: $note, axis: .vertical).font(.ui(14))
                        .padding(10).background(Theme.bg, in: RoundedRectangle(cornerRadius: 10))
                        .onSubmit { rate(r.score) }
                    Text("Rated \(DateText.long(r.date))").font(.ui(11)).foregroundStyle(Theme.faint)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Where it’s heading").font(.ui(13, weight: .medium)).foregroundStyle(Theme.ink)
                ForEach(active) { g in
                    GoalEditor(goal: g, values: values, habits: habits.filter { $0.goal === g })
                }
                Button(action: onAddGoal) { Label("Add a goal", systemImage: "plus").font(.ui(13, weight: .medium)) }
                    .foregroundStyle(Theme.accent)
                if !shelved.isEmpty {
                    Button { withAnimation { showShelved.toggle() } } label: {
                        Label("Shelved · \(shelved.count)", systemImage: showShelved ? "chevron.up" : "chevron.down").font(.ui(12))
                    }
                    .foregroundStyle(Theme.faint)
                    if showShelved {
                        ForEach(shelved) { g in
                            HStack {
                                Text(g.title).font(.ui(13)).foregroundStyle(Theme.muted)
                                Spacer()
                                Button("Restore") { try? Compass.setStatus(g, active: true, ctx: ctx) }.font(.ui(12, weight: .medium))
                            }
                        }
                    }
                }
            }
        }
    }

    private func rate(_ n: Int) {
        noteTask?.cancel()
        noteTask = nil
        let today = LocalDate.today(tz: tz)
        let sameDay = latest?.date == today
        do {
            try Compass.rate(domain.uid, score: n, note: sameDay ? note : nil, profile: profiles.first, tz: tz, ctx: ctx)
            if !sameDay {
                noteLoaded = false
                note = ""
                DispatchQueue.main.async { noteLoaded = true }
            }
        } catch { toasts.error("Could not save the rating.") }
    }

    private func syncNote() {
        noteLoaded = false
        note = latest?.note ?? ""
        DispatchQueue.main.async { noteLoaded = true }
    }

    private func scheduleNoteSave() {
        guard noteLoaded, let r = latest, note != (r.note ?? "") else { return }
        noteTask?.cancel()
        noteTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            flushNoteSave()
        }
    }

    private func flushNoteSave() {
        noteTask?.cancel()
        noteTask = nil
        guard noteLoaded, let r = latest, note != (r.note ?? "") else { return }
        // Update the existing rating's note in place rather than creating a new rating dated today.
        r.note = note.trimmed.nonEmpty
        try? ctx.save()
    }
}

// MARK: - A goal, edited in place

private struct GoalEditor: View {
    @Bindable var goal: Goal
    let values: [LifeValue]
    let habits: [Habit]

    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts

    private var value: LifeValue? { goal.valueUid.flatMap { uid in values.first { $0.uid == uid } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                TextField("Goal", text: $goal.title, axis: .vertical).font(.ui(15.5, weight: .medium))
                Menu {
                    Button("Shelve this goal", systemImage: "archivebox") {
                        try? Compass.setStatus(goal, active: false, ctx: ctx)
                        toasts.show("Shelved. Its habits keep running and move to Unassigned.")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.ui(14)).foregroundStyle(Theme.faint)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Goal options")
            }
            HStack(spacing: 10) {
                Menu {
                    let activeValues = Compass.activeValues(values)
                    if activeValues.isEmpty {
                        Text("Add a value at the top of Compass first")
                    } else {
                        ForEach(activeValues) { v in
                            Button(v.text) { goal.valueUid = v.uid; touch() }
                        }
                    }
                    if goal.valueUid != nil {
                        Divider()
                        Button("No value") { goal.valueUid = nil; touch() }
                    }
                } label: {
                    valueLabel
                }
                TextField("by when?", text: Binding(get: { goal.timeframe ?? "" }, set: { goal.timeframe = $0.isEmpty ? nil : $0; touch() }))
                    .font(.ui(13)).foregroundStyle(Theme.ink2)
                    .onSubmit {
                        let cleaned = goal.timeframe?.trimmed.nonEmpty
                        if cleaned != goal.timeframe { goal.timeframe = cleaned; touch() }
                    }
            }
            if let why = goal.whyText?.trimmed.nonEmpty {
                Text("Your earlier why: \(why)").font(.ui(12)).italic().foregroundStyle(Theme.faint)
            }
            ForEach(habits) { h in
                HabitLinkRow(habit: h) {
                    h.goal = nil
                    h.updatedAt = Date()
                    try? ctx.save()
                    toasts.show("Unlinked from \(goal.title).")
                }
            }
            Button {
                router.architect = ArchitectSeed(goal: goal)
            } label: { Label("Design a habit", systemImage: "hammer").font(.ui(13, weight: .semibold)).foregroundStyle(Theme.buttonText) }
                .buttonStyle(.borderedProminent).tint(Theme.button)
                .disabled(goal.title.trimmed.isEmpty)
        }
        .padding(12)
        .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: goal.title) { touch() }
    }

    @ViewBuilder private var valueLabel: some View {
        if let v = value {
            // An archived value still shows, greyed, until a new one is picked.
            Label(v.text, systemImage: "leaf").font(.ui(12.5, weight: .medium))
                .foregroundStyle(v.archivedAt == nil ? Theme.accent : Theme.faint)
                .strikethrough(v.archivedAt != nil)
        } else {
            Label("Pick a value", systemImage: "leaf").font(.ui(12.5)).foregroundStyle(Theme.faint)
        }
    }

    private func touch() {
        goal.updatedAt = Date()
        try? ctx.save()
    }
}

/// A habit you can tap to open in the Architect.
private struct HabitLinkRow: View {
    let habit: Habit
    var onUnlink: (() -> Void)? = nil
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button { router.architect = ArchitectSeed(habit: habit) } label: {
            HStack(spacing: 8) {
                if habit.isAnchor {
                    Image(systemName: "pin.fill").font(.ui(10)).foregroundStyle(Theme.accent)
                } else {
                    Circle().fill(Theme.accent(for: habit)).frame(width: 7, height: 7)
                }
                Text(habit.action?.trimmed.nonEmpty ?? TodayState.shortName(habit.title))
                    .font(.ui(13.5)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                if habit.pausedAt != nil { Text("paused").font(.ui(11)).foregroundStyle(Theme.faint) }
                Spacer()
                Image(systemName: "arrow.up.right").font(.ui(11)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit habit", systemImage: "pencil") { router.architect = ArchitectSeed(habit: habit) }
            if let onUnlink {
                Button("Unlink from goal", systemImage: "link.badge.plus", role: .destructive) { onUnlink() }
            }
        }
    }
}

// MARK: - How you work

private struct HowYouWorkCard: View {
    private struct StickyRow: Identifiable, Equatable {
        let id = UUID()
        var habit: String
        var whyItStuck: String
    }

    @Environment(\.modelContext) private var ctx
    @Query private var profiles: [Profile]
    @State private var open = false
    @State private var hours = ""
    @State private var sticky: [StickyRow] = []
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation { open.toggle() } } label: {
                HStack {
                    Image(systemName: "bolt").font(.ui(12))
                    Eyebrow("How you work", color: Theme.ink2)
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.ui(11, weight: .semibold))
                }
                .foregroundStyle(Theme.ink2).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Text("The Architect reads these when it designs a habit with you.").font(.ui(12)).foregroundStyle(Theme.faint)
                Field("Your best hours — everyone gets only a few genuinely high-quality hours a day") {
                    TextField("e.g. 6–8am before the house wakes", text: $hours, axis: .vertical)
                        .padding(10).background(Theme.bg, in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Past sticky habits").font(.ui(13, weight: .medium)).foregroundStyle(Theme.ink)
                Text("Habits that stuck before — and why. Gold for the next one.").font(.ui(12)).foregroundStyle(Theme.faint)
                ForEach($sticky) { $row in
                    HStack {
                        VStack(spacing: 6) {
                            TextField("The habit", text: $row.habit)
                            TextField("Why it stuck", text: $row.whyItStuck)
                        }
                        .font(.ui(14))
                        Button {
                            let id = row.id
                            sticky.removeAll { $0.id == id }
                        } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                            .foregroundStyle(Theme.faint)
                            .accessibilityLabel("Remove sticky habit")
                    }
                    .padding(10).background(Theme.bg, in: RoundedRectangle(cornerRadius: 10))
                }
                Button { sticky.append(StickyRow(habit: "", whyItStuck: "")) } label: { Label("Add one", systemImage: "plus").font(.ui(13)) }
            }
        }
        .padding(16)
        .card()
        .onAppear(perform: load)
        .onChange(of: profiles.first?.compassDraft) { if saveTask == nil { load() } }
        .onChange(of: hours) { scheduleSave() }
        .onChange(of: sticky) { scheduleSave() }
        .onDisappear { flushSave() }
    }

    private func load() {
        guard let p = profiles.first else { return }
        let a = Compass.load(p).assessment
        loaded = false
        hours = a.highQualityHours ?? ""
        sticky = (a.pastStickyHabits ?? []).map { StickyRow(habit: $0.habit, whyItStuck: $0.whyItStuck) }
        DispatchQueue.main.async { loaded = true }
    }

    private func scheduleSave() {
        guard loaded else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            flushSave()
        }
    }

    private func flushSave() {
        saveTask?.cancel()
        saveTask = nil
        guard loaded, let p = profiles.first else { return }
        let items = sticky.map { CompassDraft.StickyHabit(habit: $0.habit, whyItStuck: $0.whyItStuck) }
        try? Compass.saveHowYouWork(hours: hours, sticky: items, profile: p, ctx: ctx)
    }
}

// MARK: - Manage areas

struct ManageDomainsSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts
    @Query private var domains: [LifeDomain]
    @Query private var goals: [Goal]
    @State private var newName = ""
    @State private var archiving: LifeDomain?

    var body: some View {
        let live = Compass.active(domains)
        let archived = domains.filter { $0.archivedAt != nil }.sorted { $0.name < $1.name }
        NavigationStack {
            List {
                Section {
                    ForEach(live) { d in DomainNameRow(domain: d) }
                        .onMove { from, to in
                            var order = live
                            order.move(fromOffsets: from, toOffset: to)
                            try? Compass.reorder(order, ctx: ctx)
                        }
                        .onDelete { idx in if let i = idx.first { askArchive(live[i]) } }
                    HStack {
                        TextField("Add an area", text: $newName).onSubmit(add)
                        Button("Add", action: add).disabled(newName.trimmed.isEmpty)
                    }
                } header: {
                    Text("Your areas")
                } footer: {
                    Text("Rename by tapping a name. Drag to reorder. Swipe to archive — its goals are shelved, but their habits keep running.")
                }
                if !archived.isEmpty {
                    Section("Archived") {
                        ForEach(archived) { d in
                            HStack {
                                Text(d.name).foregroundStyle(Theme.muted)
                                Spacer()
                                Button("Restore") { try? Compass.restoreDomain(d, ctx: ctx) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Areas of life")
            .inlineTitle()
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                #endif
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Archive \(archiving?.name ?? "this area")?", isPresented: Binding(get: { archiving != nil }, set: { if !$0 { archiving = nil } }), titleVisibility: .visible) {
                Button("Archive", role: .destructive) {
                    if let d = archiving { try? Compass.archiveDomain(d, ctx: ctx) }
                    archiving = nil
                }
            } message: {
                Text("Its active goals will be shelved. Their habits keep running and move to Unassigned. You can restore the area later.")
            }
        }
    }

    private func askArchive(_ d: LifeDomain) {
        if goals.contains(where: { $0.domain == d.uid && $0.status == "active" }) {
            archiving = d
        } else {
            try? Compass.archiveDomain(d, ctx: ctx)
        }
    }

    private func add() {
        do {
            try Compass.addDomain(newName, ctx: ctx)
            newName = ""
        } catch { toasts.error("Could not add that area.") }
    }
}

private struct DomainNameRow: View {
    @Bindable var domain: LifeDomain
    @Environment(\.modelContext) private var ctx

    var body: some View {
        TextField("Name", text: $domain.name)
            .onSubmit {
                if domain.name.trimmed.isEmpty { domain.name = "Untitled" }
                try? ctx.save()
            }
    }
}

// MARK: - Snapshots

struct SnapshotsSheet: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts
    @Query private var profiles: [Profile]
    @Query(sort: \CompassSnapshot.createdAt, order: .reverse) private var snapshots: [CompassSnapshot]
    @State private var label = ""
    @State private var viewing: CompassSnapshot?
    @State private var confirmRestore: CompassSnapshot?
    @State private var confirmDelete: CompassSnapshot?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Label, e.g. Winter reset", text: $label)
                    Button("Save a snapshot now", systemImage: "square.and.arrow.down") { save() }
                } footer: {
                    Text("Freezes a read-only copy of your values, ratings, goals and how you work.")
                }
                Section("Saved") {
                    if snapshots.isEmpty { Text("No snapshots yet.").foregroundStyle(Theme.faint) }
                    ForEach(snapshots) { s in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.label ?? "Untitled").font(.ui(15, weight: .medium))
                                let n = Compass.state(of: s).goals.count
                                Text("\(s.createdAt.formatted(date: .abbreviated, time: .omitted)) · \(n) goal\(n == 1 ? "" : "s")")
                                    .font(.ui(12)).foregroundStyle(Theme.faint)
                            }
                            Spacer()
                            Menu {
                                Button("View", systemImage: "eye") { viewing = s }
                                Button("Restore…", systemImage: "arrow.uturn.backward") { confirmRestore = s }
                                Button("Delete…", systemImage: "trash", role: .destructive) { confirmDelete = s }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("Snapshot options for \(s.label ?? "Untitled")")
                        }
                    }
                }
            }
            .navigationTitle("Snapshots")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheet(item: $viewing) { SnapshotViewer(snapshot: $0).macSheet(width: 620, height: 700) }
        .confirmationDialog("Restore this snapshot?", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }), titleVisibility: .visible) {
            Button("Restore") { if let s = confirmRestore { restore(s) } }
        } message: {
            Text("Its values and goals become your live ones; anything else is archived or shelved, never deleted. Your rating history isn’t touched.")
        }
        .confirmationDialog("Delete this snapshot?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let s = confirmDelete { ctx.delete(s); try? ctx.save() }
                confirmDelete = nil
            }
        } message: {
            Text("This can’t be undone.")
        }
    }

    private func save() {
        guard let p = profiles.first else { return }
        do {
            try Compass.snapshot(label: label, profile: p, ctx: ctx)
            label = ""
            toasts.show("Snapshot saved.")
        } catch { toasts.error("Could not save the snapshot.") }
    }

    private func restore(_ s: CompassSnapshot) {
        guard let p = profiles.first else { return }
        do {
            try Compass.restore(s, profile: p, ctx: ctx)
            toasts.show("Restored.")
            dismiss()
        } catch { toasts.error("Could not restore.") }
    }
}

struct SnapshotViewer: View {
    let snapshot: CompassSnapshot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let st = Compass.state(of: snapshot)
        let old = Compass.draft(of: snapshot)
        NavigationStack {
            List {
                if !st.values.isEmpty {
                    Section("Values") { Text(st.values.joined(separator: " · ")) }
                }
                if !st.ratings.isEmpty {
                    Section("How life was going") {
                        ForEach(st.ratings, id: \.domainUid) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(r.domain) · \(r.score)/5").font(.ui(15, weight: .medium))
                                if let n = r.note { Text(n).font(.ui(13)).foregroundStyle(Theme.ink2) }
                            }
                        }
                    }
                }
                Section("Goals") {
                    if st.goals.isEmpty { Text("None").foregroundStyle(Theme.faint) }
                    ForEach(st.goals, id: \.uid) { g in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.title).font(.ui(15, weight: .medium))
                            Text([g.domain, g.value, g.timeframe].compactMap { $0?.nonEmpty }.joined(separator: " · "))
                                .font(.ui(12)).foregroundStyle(Theme.faint)
                        }
                    }
                }
                if st.highQualityHours != nil || !st.pastStickyHabits.isEmpty {
                    Section("How you worked") {
                        line("Best hours", st.highQualityHours?.nonEmpty)
                        line("Sticky habits", st.pastStickyHabits.map(\.habit).filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty)
                    }
                }
                if snapshot.state == nil {
                    // Saved by the old worksheet — show what it held.
                    Section("From the old worksheet") {
                        line("Personal life", old.assessment.contentmentPersonal.map { "\($0)/5" })
                        line("Professional life", old.assessment.contentmentProfessional.map { "\($0)/5" })
                        line("Priorities", old.assessment.priorities?.filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty)
                        line("Obstacles", old.assessment.obstacles?.filter { !$0.isEmpty }.joined(separator: " · ").nonEmpty)
                        line("Dream big", old.vision.dreamBig?.nonEmpty)
                        line("Success", old.vision.successMeaning?.nonEmpty)
                        line("Ideal identity", old.vision.idealIdentity?.nonEmpty)
                    }
                }
            }
            .navigationTitle(snapshot.label ?? "Snapshot")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private func line(_ label: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.ui(12)).foregroundStyle(Theme.faint)
                Text(value).font(.ui(15))
            }
        }
    }
}

/// Where the Compass's "talk it through" AI helper plugs in.
enum CompassAISlot {
    @MainActor static var factory: (() -> AnyView)?

    @MainActor @ViewBuilder static func make() -> some View {
        if let f = factory { f() }
    }
}

// MARK: - Compass Reminders (Purpose & Values)

enum CompassReminderKind: String, Identifiable {
    case purpose
    case values
    var id: String { rawValue }

    var title: String {
        switch self {
        case .purpose: "Purpose reminder"
        case .values: "Values reminder"
        }
    }

    var toggleLabel: String {
        switch self {
        case .purpose: "Remind me about my purpose"
        case .values: "Remind me about my values"
        }
    }
}

private struct CompassReminderButton: View {
    let reminder: Reminders.CompassReminder
    let masterEnabled: Bool
    let accessibilityName: String
    let action: () -> Void

    private var active: Bool { reminder.enabled && masterEnabled && !reminder.times.isEmpty && !reminder.days.isEmpty }

    private var compactLabel: String {
        guard reminder.enabled, !reminder.times.isEmpty, !reminder.days.isEmpty else { return "Remind" }
        if !masterEnabled { return "Muted" }
        if reminder.times.count == 1 {
            return Reminders.formatClock(reminder.times[0])
        }
        return "\(reminder.times.count)×/day"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: active ? "bell.fill" : "bell")
                    .font(.ui(11, weight: .semibold))
                Text(compactLabel)
                    .font(.ui(11.5, weight: .medium))
            }
            .foregroundStyle(active ? Theme.accent : Theme.faint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? Theme.accentSoft : Theme.panel, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(accessibilityName): \(active ? Reminders.summaryLine(reminder) : "Off")")
    }
}

struct CompassReminderSheet: View {
    let kind: CompassReminderKind
    let profile: Profile?
    let values: [LifeValue]
    var onSaved: (() -> Void)? = nil

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    @State private var enabled = false
    @State private var times: [Date] = []
    @State private var days: Set<Int> = Set(0...6)
    @State private var rotateValues = true
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var loaded = false
    @State private var savedOnDismiss = false

    private static let maxTimesPerDay = 4
    private static let suggestedMinutes = [8 * 60 + 30, 12 * 60 + 30, 16 * 60 + 30, 20 * 60]
    /// Mon–Sun display order, mapping to LocalDate weekday (0 = Sun ... 6 = Sat).
    private static let weekdayButtons: [(day: Int, short: String, name: String)] = [
        (1, "M", "Monday"), (2, "T", "Tuesday"), (3, "W", "Wednesday"),
        (4, "T", "Thursday"), (5, "F", "Friday"), (6, "S", "Saturday"), (0, "S", "Sunday"),
    ]

    private var activeValues: [String] { Compass.activeValues(values).map(\.text) }
    private var purposeText: String? { profile?.lifePurpose?.trimmed.nonEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(kind.toggleLabel, isOn: $enabled).tint(Theme.accent)

                    if enabled, let p = profile, !p.remindersEnabled {
                        HStack {
                            Text("All notifications are currently turned off in Settings.")
                                .font(.ui(12.5)).foregroundStyle(Theme.amber)
                            Spacer()
                            Button("Turn on") {
                                p.remindersEnabled = true
                                try? ctx.save()
                            }
                            .font(.ui(12.5, weight: .semibold))
                        }
                    }

                    #if os(iOS)
                    if enabled && notificationStatus == .denied {
                        Button("Notifications are off for One Percent — open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .font(.ui(13))
                    }
                    #endif

                    if enabled && kind == .purpose && purposeText == nil {
                        Text("Write your life purpose in the Compass first — reminders will start as soon as it’s saved.")
                            .font(.ui(12.5)).foregroundStyle(Theme.muted)
                    }
                    if enabled && kind == .values && activeValues.isEmpty {
                        Text("Add at least one value in the Compass first — reminders will start as soon as you have one.")
                            .font(.ui(12.5)).foregroundStyle(Theme.muted)
                    }
                } footer: {
                    #if os(macOS)
                    Text("Your schedule syncs via iCloud and delivers on your iPhone so nothing notifies twice.")
                    #else
                    Text(kind == .purpose
                         ? "Keep your purpose top of mind during the day — especially helpful while a new purpose is taking root."
                         : "Gentle check-ins to bring your core values into the middle of an ordinary day.")
                    #endif
                }

                if enabled {
                    Section {
                        ForEach(times.indices, id: \.self) { i in
                            HStack {
                                DatePicker(
                                    times.count == 1 ? "Time" : "Time \(i + 1)",
                                    selection: Binding(
                                        get: { times[i] },
                                        set: { times[i] = $0 }
                                    ),
                                    displayedComponents: .hourAndMinute
                                )
                                if times.count > 1 {
                                    Button {
                                        times.remove(at: i)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(Theme.faint)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove time \(i + 1)")
                                }
                            }
                        }

                        if times.count < Self.maxTimesPerDay {
                            Button {
                                addTime()
                            } label: {
                                Label("Add another time", systemImage: "plus.circle")
                                    .font(.ui(14, weight: .medium))
                            }
                            .foregroundStyle(Theme.accent)
                        }
                    } header: {
                        Text("When")
                    } footer: {
                        Text("Add up to \(Self.maxTimesPerDay) times if you’d like a few gentle touchpoints during the day.")
                    }

                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                presetChip("Every day", target: Set(0...6))
                                presetChip("Weekdays", target: [1, 2, 3, 4, 5])
                                presetChip("Weekends", target: [0, 6])
                            }
                            HStack(spacing: 6) {
                                ForEach(Self.weekdayButtons, id: \.day) { item in
                                    let on = days.contains(item.day)
                                    Button {
                                        toggleDay(item.day)
                                    } label: {
                                        Text(item.short)
                                            .font(.ui(13, weight: .semibold))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 36)
                                            .foregroundStyle(on ? Theme.buttonText : Theme.ink2)
                                            .background(on ? Theme.button : Theme.panel, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(item.name)
                                    .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    } header: {
                        Text("Days")
                    }

                    if kind == .values {
                        Section {
                            Picker("Show", selection: $rotateValues) {
                                Text("One value at a time").tag(true)
                                Text("All values together").tag(false)
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } header: {
                            Text("Style")
                        } footer: {
                            Text(rotateValues
                                 ? "Rotates through your values so each notification gives you one clear focus."
                                 : "Shows all of your active values together in one reminder.")
                        }
                    }

                    Section {
                        previewCard
                            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    } header: {
                        Text("Notification preview")
                    }
                }
            }
            .navigationTitle(kind.title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        savedOnDismiss = true
                        save()
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            loadIfNeeded()
            Task {
                notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            }
        }
        .onDisappear {
            if loaded && !savedOnDismiss { save() }
        }
    }

    private var previewTitle: String {
        switch kind {
        case .purpose:
            return "Your life purpose"
        case .values:
            if activeValues.isEmpty { return "Your value · Family" }
            if rotateValues || activeValues.count == 1 { return "Your value · \(activeValues[0])" }
            return "Your values"
        }
    }

    private var previewBody: String {
        switch kind {
        case .purpose:
            return purposeText ?? "Your saved life purpose will appear here."
        case .values:
            if rotateValues || activeValues.count <= 1 {
                return "Pause for a moment — let this guide your next choice."
            }
            return activeValues.joined(separator: " · ")
        }
    }

    private var previewCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: kind == .purpose ? "sparkles" : "leaf.fill")
                .font(.ui(15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(previewTitle)
                        .font(.ui(13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text(times.first.map { Reminders.formatClock(Self.minutes(of: $0)) } ?? "now")
                        .font(.ui(11))
                        .foregroundStyle(Theme.faint)
                }
                Text(previewBody)
                    .font(.ui(13))
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }

    private func presetChip(_ label: String, target: Set<Int>) -> some View {
        let selected = days == target
        return Button {
            days = target
        } label: {
            Text(label)
                .font(.ui(12, weight: .medium))
                .foregroundStyle(selected ? Theme.accent : Theme.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(selected ? Theme.accentSoft : Theme.panel, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func toggleDay(_ d: Int) {
        if days.contains(d) {
            if days.count > 1 { days.remove(d) }
        } else {
            days.insert(d)
        }
    }

    private func addTime() {
        let existing = Set(times.map(Self.minutes(of:)))
        let nextMins = Self.suggestedMinutes.first { !existing.contains($0) } ?? ((existing.max() ?? 12 * 60) + 120) % 1440
        times.append(Self.date(fromMinutes: nextMins))
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let prefs = Reminders.Prefs(profile)
        let config = kind == .purpose ? prefs.purpose : prefs.values
        enabled = config.enabled
        times = config.times.map(Self.date(fromMinutes:))
        if times.isEmpty {
            let def = kind == .purpose ? Reminders.defaultPurposeMinutes : Reminders.defaultValuesMinutes
            times = [Self.date(fromMinutes: def)]
        }
        days = config.days.isEmpty ? Set(0...6) : config.days
        rotateValues = config.rotateValues
    }

    private func save() {
        guard let p = profile else { return }
        let sortedUnique = Array(Set(times.map(Self.minutes(of:)))).sorted()
        let hhmmList = sortedUnique.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
        let dayList = days.sorted()

        switch kind {
        case .purpose:
            p.purposeReminderEnabled = enabled
            p.purposeReminderTimes = JSONText.encode(hhmmList)
            p.purposeReminderDays = JSONText.encode(dayList)
        case .values:
            p.valuesReminderEnabled = enabled
            p.valuesReminderTimes = JSONText.encode(hhmmList)
            p.valuesReminderDays = JSONText.encode(dayList)
            p.valuesReminderMode = rotateValues ? "rotate" : "all"
        }
        try? ctx.save()
        let onSaved = onSaved
        Task {
            await Reminders.reschedule(ctx: ctx)
            onSaved?()
        }
    }

    private static func minutes(of d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private static func date(fromMinutes mins: Int) -> Date {
        let clamped = max(0, min(1439, mins))
        return Calendar.current.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: Date()) ?? Date()
    }
}

private struct SectionCard<Trailing: View, Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    init(title: String, icon: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.ui(12))
                Eyebrow(title, color: Theme.ink2)
                Spacer()
                trailing
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

extension SectionCard where Trailing == EmptyView {
    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, icon: icon, trailing: { EmptyView() }, content: content)
    }
}
