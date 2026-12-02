import SwiftUI
import SwiftData

// The Architect — design a habit without drowning in a 25-field worksheet.
// Essentials up front (identity, target, when/schedule, 2-minute fallback);
// deeper behaviour-design levers (why, check style, temptation bundle,
// celebration, phase ladder, setback plans) live inside Fine-tune.

struct ArchitectSeed: Identifiable {
    var habit: Habit?
    var goal: Goal?
    /// A rough sentence handed over by the Compass, for the blueprint interview.
    var interviewSeed: String?
    let id = UUID()
}

struct ArchitectView: View {
    let seed: ArchitectSeed

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts
    @Query(sort: \Goal.createdAt) private var goals: [Goal]
    @Query(filter: #Predicate<Habit> { $0.archivedAt == nil }) private var live: [Habit]

    @State private var d = HabitDraft()
    @State private var removedPhaseUids: [String] = []
    @State private var confirmDelete = false
    @State private var loaded = false
    @State private var showFineTune = false

    private var editing: Habit? { seed.habit }
    private var breaking: Bool { d.breaking }
    private var taper: Bool { d.taper }
    private var needsTarget: Bool { editing == nil || editing.flatMap(HabitDesign.editingPhase) != nil }
    private var activeGoals: [Goal] { goals.filter { $0.status == "active" } }
    private var runningCount: Int { live.filter { $0.pausedAt == nil }.count }
    private var atCap: Bool { editing == nil && live.count >= HabitDesign.maxHabits }
    private var valid: Bool { HabitDesign.isValid(d, editing: editing, liveCount: live.count) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if editing == nil && runningCount >= 2 && !atCap {
                        (Text("A word on focus: ").fontWeight(.semibold).foregroundStyle(Theme.ink)
                         + Text("you’re already running \(runningCount) habits. One personal and one professional tends to stick best — consider pausing one before adding another."))
                            .font(.ui(13)).foregroundStyle(Theme.ink2)
                            .padding(.horizontal, 14).padding(.vertical, 11)
                            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent.opacity(0.3)))
                    }
                    if editing == nil { kindPicker }
                    if editing == nil, let interview = BlueprintSlot.make(kind: d.kind, goal: d.goal, seed: seed.interviewSeed, apply: applyBlueprint) {
                        interview
                    }
                    essentialsCard
                    whenAndScheduleCard
                    fallbackCard
                    fineTuneSection
                    hints
                    if atCap {
                        Text("You’re already running 6 habits — that’s the ceiling, and one at a time sticks best. Pause or archive one before engineering another.")
                            .font(.ui(14)).foregroundStyle(Theme.ink)
                            .padding(14).background(Theme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    if editing != nil { editActions }
                }
                .padding(16)
                .padding(.bottom, 80)
            }
            .background(Theme.bg)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(editing == nil ? (breaking ? "Break a habit" : "New habit") : "Edit habit")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Save" : "Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!valid)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(editing == nil ? (breaking ? "Start breaking this habit" : "Create habit") : "Save changes") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!valid).opacity(valid ? 1 : 0.4)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.bar)
            }
        }
        .onAppear(perform: load)
        .confirmationDialog("Delete this habit?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete habit", role: .destructive) { archive() }
        } message: {
            Text("It leaves Today and Momentum. Every vote you already cast stays on your compound curve.")
        }
    }

    // MARK: Kind picker

    private var kindPicker: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                kindButton("build", "Build a habit", "Grow a good one", "leaf")
                kindButton("break", "Break a habit", "Quit a bad one", "nosign")
            }
            if breaking {
                HStack {
                    Text("How will you beat it?").font(.ui(13, weight: .medium)).foregroundStyle(Theme.ink2)
                    Picker("", selection: $d.breakMode) {
                        Text("Quit entirely").tag("abstain")
                        Text("Taper down").tag("taper")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
            }
        }
        .padding(8)
        .card()
    }

    private func kindButton(_ value: String, _ label: String, _ sub: String, _ icon: String) -> some View {
        let on = d.kind == value
        return Button { withAnimation { d.kind = value } } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.ui(14, weight: .semibold))
                    Text(sub).font(.ui(12)).opacity(0.8)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Theme.buttonText : Theme.ink2)
            .padding(12)
            .background(on ? Theme.button : Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: 1. Essentials

    private var essentialsCard: some View {
        SectionCard(title: breaking ? "What you’re breaking" : "The habit", icon: "pin") {
            Field(breaking ? "Habit you’re breaking" : "Habit (identity or name)") {
                TextField(breaking ? "I am someone who is free of late-night scrolling" : "I am someone who moves every day", text: $d.title, axis: .vertical)
            }
            Field(breaking ? "Action (what you do instead)" : "Action (a verb, shown on Today)") {
                TextField(breaking ? "Skip the scroll" : "Go for a walk", text: $d.action)
            }

            if editing != nil && !needsTarget {
                Text("This habit’s current phase has graduated. Define the next \(breaking ? "milestone" : "target") from its detail card on Today.")
                    .font(.ui(13)).foregroundStyle(Theme.faint)
            } else {
                Field(breaking ? (taper ? "Daily cap (in words)" : "Daily milestone") : "Daily target") {
                    TextField(breaking ? (taper ? "≤2 a day" : "Stay scroll-free after 10pm") : "Walk 15 mins on the treadmill", text: $d.targetText, axis: .vertical)
                }
                if taper {
                    Stepper("Daily limit: \(d.dailyLimit)", value: $d.dailyLimit, in: 0...1000).font(.ui(14))
                }
                Stepper("\(d.targetCount) \(breaking ? "clean days" : "reps") before Automaticity Check", value: $d.targetCount, in: 1...1000)
                    .font(.ui(13.5))
                    .foregroundStyle(Theme.ink2)
            }

            if !activeGoals.isEmpty {
                Divider()
                // A Menu, not a menu-style Picker: the Picker's label can't be
                // held to one line, so a long goal title spilled out of the card.
                HStack(spacing: 12) {
                    Text("Goal").font(.ui(13.5, weight: .medium)).foregroundStyle(Theme.ink2)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    Menu {
                        Picker("Goal", selection: Binding(get: { d.goal?.uid ?? "" }, set: { uid in d.goal = goals.first { $0.uid == uid } })) {
                            Text("None").tag("")
                            ForEach(activeGoals) { Text($0.title).tag($0.uid) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 4) {
                            Text(d.goal?.title ?? "None")
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Image(systemName: "chevron.up.chevron.down").font(.ui(11, weight: .semibold))
                        }
                        .font(.ui(14))
                        .foregroundStyle(Theme.ink)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Goal")
                    .accessibilityValue(d.goal?.title ?? "None")
                }
            }
        }
    }

    // MARK: 2. When & schedule

    private var whenAndScheduleCard: some View {
        SectionCard(title: "When & how often", icon: "clock") {
            if breaking {
                Field("The trigger to remove") {
                    TextField("My phone within reach in bed", text: $d.avoidTrigger, axis: .vertical)
                }
            }

            Text(breaking ? "When does the urge usually strike?" : "When will you do it?")
                .font(.ui(12, weight: .medium)).foregroundStyle(Theme.ink2)
            Picker("Cue", selection: $d.cueType) {
                Label("After a habit", systemImage: "repeat").tag("habit_stack")
                Label("At a time", systemImage: "clock").tag("time")
                Label("At a place", systemImage: "mappin").tag("location")
            }
            .pickerStyle(.segmented).labelsHidden()

            VStack(alignment: .leading, spacing: 8) {
                switch d.cueType {
                case "time":
                    HStack {
                        Text("At").font(.serif(18))
                        TimeField(text: $d.cueTime)
                    }
                case "location":
                    InlineField(prefix: "When I get to", placeholder: "a specific place", text: $d.cueLocation)
                default:
                    InlineField(prefix: "After I", placeholder: "existing reliable routine", text: $d.anchorRoutine)
                }
                if breaking {
                    InlineField(prefix: "I will instead", placeholder: "a better thing to do", text: $d.replacementAction)
                }
            }

            Divider()

            Picker("How often", selection: $d.scheduleType) {
                Text("Specific days").tag("days")
                Text("Times per week").tag("weekly")
            }
            .pickerStyle(.segmented).labelsHidden()

            if d.scheduleType == "days" {
                let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
                HStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { i in
                        let on = d.days.contains(i)
                        Button { if on { d.days.removeAll { $0 == i } } else { d.days = (d.days + [i]).sorted() } } label: {
                            Text(["S", "M", "T", "W", "T", "F", "S"][i]).font(.ui(14, weight: .medium))
                                .frame(width: 38, height: 38)
                                .foregroundStyle(on ? Theme.buttonText : Theme.faint)
                                .background(on ? Theme.button : Theme.panel, in: Circle())
                                .frame(minWidth: 42, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(dayNames[i])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: d.days)
            } else {
                HStack(spacing: 2) {
                    ForEach(1...6, id: \.self) { n in
                        Button { d.timesPerWeek = n } label: {
                            Text("\(n)").font(.ui(14, weight: .medium)).frame(width: 38, height: 38)
                                .foregroundStyle(d.timesPerWeek == n ? Theme.buttonText : Theme.faint)
                                .background(d.timesPerWeek == n ? Theme.button : Theme.panel, in: Circle())
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(n) \(n == 1 ? "time" : "times") per week")
                        .accessibilityAddTraits(d.timesPerWeek == n ? .isSelected : [])
                    }
                }
                Text("\(d.timesPerWeek)× a week, any days. Pressure only shows once the week runs short.")
                    .font(.ui(12)).foregroundStyle(Theme.faint)
            }

            Divider()

            Toggle(isOn: $d.reminderEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reminder").font(.ui(14, weight: .medium))
                    Text("A nudge at the moment you decided to act.").font(.ui(12)).foregroundStyle(Theme.faint)
                }
            }
            .tint(Theme.accent)
            if d.reminderEnabled {
                HStack {
                    Image(systemName: "clock").foregroundStyle(Theme.faint)
                    TimeField(text: Binding(get: { d.reminderTime.isEmpty && d.cueType == "time" ? d.cueTime : d.reminderTime }, set: { d.reminderTime = $0 }))
                    Text(d.cueType == "time" && d.reminderTime.trimmed.isEmpty ? "Matches cue time" : "On scheduled days")
                        .font(.ui(12)).foregroundStyle(Theme.faint)
                }
            }

            #if os(iOS)
            if !breaking && HealthSync.isAvailable {
                Divider()
                healthLink
            }
            #endif
        }
    }

    #if os(iOS)
    /// Link the habit to something Apple Health records, so it ticks itself.
    private var healthLink: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Auto-tick from Apple Health").font(.ui(12, weight: .medium)).foregroundStyle(Theme.ink2)
            Picker("Apple Health", selection: Binding(get: { d.healthMetric }, set: { new in
                d.healthMetric = new
                d.healthWorkoutType = ""
                guard let m = HealthMetric(rawValue: new) else { return }
                d.healthThreshold = m.defaultThreshold
                Task { try? await HealthSync.requestAccess() }
            })) {
                Text("Off — I’ll log it myself").tag("")
                ForEach(HealthMetric.allCases) { Label($0.label, systemImage: $0.icon).tag($0.rawValue) }
            }
            .pickerStyle(.menu)
            if let m = HealthMetric(rawValue: d.healthMetric) {
                if m == .workout {
                    Picker("Workout type", selection: $d.healthWorkoutType) {
                        Text("Any workout").tag("")
                        ForEach(HealthMetric.workoutTypes, id: \.key) { Text($0.label).tag($0.key) }
                    }
                    .pickerStyle(.menu)
                }
                if m.hasThreshold {
                    Stepper(value: $d.healthThreshold, in: m.range, step: m.step) {
                        Text(m.format(d.healthThreshold)).font(.ui(14, weight: .medium))
                    }
                }
                Text("\(m.rule(d.healthThreshold, workoutType: d.healthWorkoutType.nonEmpty)). If Health has nothing, the day stays open for you to log.")
                    .font(.ui(12)).foregroundStyle(Theme.faint)
            }
        }
    }
    #endif

    // MARK: 3. 2-minute fallback

    private var fallbackCard: some View {
        SectionCard(title: breaking ? "2-minute resist" : "2-minute fail-safe", icon: "shield") {
            Field(breaking ? "When the urge hits, my tiny resist is…" : "On hard days, my 2-minute version is…") {
                TextField(breaking ? "Put phone face-down and take 3 breaths" : "Put on running shoes and step outside", text: $d.failSafeAction, axis: .vertical)
            }
            Text(breaking ? "Feeling the urge and holding still counts as a clean day."
                 : "Showing up is the vote. This tiny version never scales away.")
                .font(.ui(12)).foregroundStyle(Theme.faint)
            if !d.failSafeAction.trimmed.isEmpty && !Concreteness.failSafeIsTiny(d.failSafeAction) {
                Text("That looks bigger than two minutes — shrink it to one tiny gateway action.")
                    .font(.ui(12)).foregroundStyle(Theme.amber)
            }
        }
    }

    // MARK: 4. Fine-tune (optional depth)

    private var fineTuneCount: Int {
        var n = 0
        if !d.whyText.trimmed.isEmpty { n += 1 }
        if !d.definitionOfDone.trimmed.isEmpty { n += 1 }
        if !d.temptationBundle.trimmed.isEmpty { n += 1 }
        if !d.celebration.trimmed.isEmpty { n += 1 }
        if d.checkStyle == "yesno" { n += 1 }
        if !d.extraPhases.isEmpty { n += 1 }
        if !d.setbacks.isEmpty { n += 1 }
        return n
    }

    private var fineTuneSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showFineTune.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3").font(.ui(13)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Fine-tune").font(.ui(15, weight: .semibold)).foregroundStyle(Theme.ink)
                            if fineTuneCount > 0 {
                                Text("\(fineTuneCount) set")
                                    .font(.ui(11, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Theme.accentSoft, in: Capsule())
                            }
                        }
                        Text("Why, finish line, check style, celebration, phase ladder, setback plans")
                            .font(.ui(12)).foregroundStyle(Theme.faint)
                    }
                    Spacer()
                    Image(systemName: showFineTune ? "chevron.up" : "chevron.down")
                        .font(.ui(12, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                .padding(16)
                .card()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showFineTune {
                SectionCard(title: "Meaning & finish line", icon: "sparkles") {
                    Field("Your why (optional)") {
                        TextField(breaking ? "What life are you voting for by quitting?" : "Why does this matter?", text: $d.whyText, axis: .vertical)
                            .lineLimit(2...)
                    }
                    if needsTarget {
                        Field(breaking ? "What counts as a clean day (optional)" : "Done when… (optional)") {
                            TextField(breaking ? "No scrolling in bed after 10pm" : "Both shoes on and 15 mins logged", text: $d.definitionOfDone, axis: .vertical)
                        }
                    }
                    Field(breaking ? "The real cost (optional)" : "Temptation bundle — only while… (optional)") {
                        TextField(breaking ? "steals the calm sleep I actually want" : "listening to my favourite podcast", text: $d.temptationBundle, axis: .vertical)
                    }
                    Field(breaking ? "Accountability if I slip (optional)" : "Celebration (optional)") {
                        TextField(breaking ? "text my partner that I caved" : "fist-pump and say “that’s like me”", text: $d.celebration, axis: .vertical)
                    }
                    if !taper {
                        Divider()
                        Text("How you’ll check in each day").font(.ui(12, weight: .medium)).foregroundStyle(Theme.ink2)
                        Picker("Check style", selection: $d.checkStyle) {
                            Text("Tap to log").tag("hold")
                            Text("Yes-or-no question").tag("yesno")
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        if d.checkStyle == "yesno" {
                            Field("The question to ask") { TextField("Did I sleep 8 hours last night?", text: $d.checkQuestion) }
                        }
                    }
                }

                if needsTarget {
                    SectionCard(title: breaking ? "Upcoming milestones" : "Phase ladder", icon: "stairs") {
                        ForEach($d.extraPhases) { $step in
                            let i = d.extraPhases.firstIndex { $0.id == step.id } ?? 0
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label(editing != nil ? "Upcoming milestone \(i + 1)" : "Phase \(i + 2) — locked", systemImage: "lock")
                                        .font(.ui(14, weight: .semibold))
                                    Spacer()
                                    Button(role: .destructive) {
                                        if let uid = step.uid { removedPhaseUids.append(uid) }
                                        d.extraPhases.removeAll { $0.id == step.id }
                                    } label: { Image(systemName: "trash") }
                                    .foregroundStyle(Theme.faint)
                                    .accessibilityLabel("Remove upcoming step")
                                }
                                Field(breaking ? (taper ? "Daily cap (in words)" : "Milestone") : "Daily target") {
                                    TextField("Walk 25 mins on the treadmill", text: $step.targetText, axis: .vertical)
                                }
                                if taper {
                                    Stepper("Daily limit: \(step.dailyLimit)", value: $step.dailyLimit, in: 0...1000).font(.ui(14))
                                }
                                Field("Done when… (optional)") {
                                    TextField("Back inside after 25 mins", text: $step.definitionOfDone, axis: .vertical)
                                }
                                Stepper("\(step.targetCount) \(breaking ? "clean days" : "reps") before check", value: $step.targetCount, in: 1...1000)
                                    .font(.ui(13.5))
                            }
                            .padding(12)
                            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                        }
                        if d.extraPhases.count < 5 {
                            Button { d.extraPhases.append(LadderStep()) } label: {
                                Label("Add the next step", systemImage: "plus").font(.ui(14, weight: .medium)).frame(maxWidth: .infinity, minHeight: 42)
                                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            }
                            .foregroundStyle(Theme.ink2)
                        }
                        Text("Each step unlocks automatically when the previous phase passes its Automaticity Check.")
                            .font(.ui(12)).foregroundStyle(Theme.faint)
                    }
                }

                SectionCard(title: "Setback plans", icon: "arrow.uturn.backward") {
                    Text("When you miss a day, your if–then plan shows up inside the habit detail.")
                        .font(.ui(12)).foregroundStyle(Theme.faint)
                    ForEach(d.setbacks.indices, id: \.self) { i in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) {
                                InlineField(prefix: "If", placeholder: "the day gets away from me", text: $d.setbacks[i].obstacle)
                                InlineField(prefix: "then I will", placeholder: "do the 2-minute version before bed", text: $d.setbacks[i].plan)
                            }
                            Button(role: .destructive) { d.setbacks.remove(at: i) } label: { Image(systemName: "trash") }
                                .foregroundStyle(Theme.faint)
                                .accessibilityLabel("Remove setback plan")
                        }
                        .padding(12).background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if d.setbacks.count < 3 {
                        Button { d.setbacks.append(SetbackPlan(obstacle: "", plan: "")) } label: {
                            Label(d.setbacks.isEmpty ? "Add an if–then plan" : "Add another plan", systemImage: "plus")
                                .font(.ui(14, weight: .medium)).frame(maxWidth: .infinity, minHeight: 42)
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                        }
                        .foregroundStyle(Theme.ink2)
                    }
                }
            }
        }
    }

    /// Only the checks still fuzzy — disappears once the habit is concrete.
    @ViewBuilder private var hints: some View {
        let failing = Concreteness.checks(d, needsTarget: needsTarget)
            .filter { !$0.passed && $0.key != "friction" }
        if !failing.isEmpty {
            SectionCard(title: "Ways to sharpen it", icon: "leaf") {
                ForEach(failing, id: \.key) { c in
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(Theme.accent.opacity(0.5)).frame(width: 6, height: 6).padding(.top, 7)
                        (Text(c.label + ". ").fontWeight(.medium).foregroundStyle(Theme.ink) + Text(c.hint).foregroundStyle(Theme.ink2)).font(.ui(13.5))
                    }
                }
                Text("Nudges, not gates — you can save whenever you’re ready.").font(.ui(12)).foregroundStyle(Theme.faint)
            }
        }
    }

    private var editActions: some View {
        HStack {
            Button {
                guard let h = editing else { return }
                do {
                    let pausing = h.pausedAt == nil
                    try DailyLoop.setPaused(h, pausing, ctx: ctx)
                    toasts.show(pausing ? "Paused. Resume it anytime from Today." : "Resumed — this habit’s live again.")
                    dismiss()
                } catch { toasts.error("Could not update this habit") }
            } label: {
                Label(editing?.pausedAt != nil ? "Resume habit" : "Pause habit", systemImage: editing?.pausedAt != nil ? "play.circle" : "pause.circle")
            }
            Spacer()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete habit", systemImage: "trash") }
        }
        .font(.ui(14))
        .foregroundStyle(Theme.ink2)
        .padding(.horizontal, 4)
    }

    // MARK: Actions

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let h = editing {
            d = HabitDraft(h)
        } else {
            d.goal = seed.goal
        }
    }

    /// The blueprint interview hands back a whole draft — drop it into the form.
    private func applyBlueprint(_ b: HabitDraft) {
        let keepGoal = d.goal
        d = b
        if d.goal == nil { d.goal = keepGoal }
        toasts.show("Draft ready — review and tweak before saving.", icon: "sparkles")
    }

    private func save() {
        guard valid else { return }
        do {
            if let h = editing {
                try HabitDesign.update(h, with: d, removedPhaseUids: removedPhaseUids, ctx: ctx)
                toasts.show("Habit updated.")
            } else {
                try HabitDesign.create(d, ctx: ctx)
                toasts.show("Habit created. Time to vote.", icon: "checkmark.circle.fill")
            }
            #if os(iOS)
            if !d.healthMetric.isEmpty { Task { await HealthHabits.run(ctx) } }
            #endif
            dismiss()
        } catch {
            toasts.error(error.localizedDescription)
        }
    }

    private func archive() {
        guard let h = editing else { return }
        do {
            try HabitDesign.archive(h, ctx: ctx)
            dismiss()
        } catch { toasts.error("Could not archive habit") }
    }
}

/// Where the AI blueprint interview plugs in (the AI layer registers it).
enum BlueprintSlot {
    @MainActor static var factory: ((String, Goal?, String?, @escaping (HabitDraft) -> Void) -> AnyView)?

    @MainActor static func make(kind: String, goal: Goal?, seed: String?, apply: @escaping (HabitDraft) -> Void) -> AnyView? {
        factory?(kind, goal, seed, apply)
    }
}

// MARK: - Form pieces

struct SectionCard<Content: View>: View {
    var title: String?
    var icon: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 6) {
                    if let icon { Image(systemName: icon).font(.ui(12)) }
                    Eyebrow(title, color: Theme.ink2)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct Field<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.ui(12, weight: .medium)).foregroundStyle(Theme.ink2)
            content
                .font(.ui(16))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Theme.bg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
        }
    }
}

/// "After I ___" — the implementation-intention sentence, typed inline.
struct InlineField: View {
    let prefix: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(prefix).font(.serif(18)).foregroundStyle(Theme.ink)
            VStack(spacing: 2) {
                TextField(placeholder, text: $text, axis: .vertical).font(.ui(16))
                Theme.accent.frame(height: 2)
            }
        }
    }
}

/// An "HH:MM" string edited with the native time wheel.
struct TimeField: View {
    @Binding var text: String

    var body: some View {
        HStack {
            DatePicker("", selection: Binding(
                get: {
                    let m = LocalDate.parseHHMM(text) ?? 7 * 60
                    return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
                },
                set: {
                    let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                    text = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
                }
            ), displayedComponents: .hourAndMinute)
            .labelsHidden()
            if text.isEmpty { Text("not set").font(.ui(12)).foregroundStyle(Theme.faint) }
        }
    }
}
