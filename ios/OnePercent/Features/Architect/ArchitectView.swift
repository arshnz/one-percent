import SwiftUI
import SwiftData

// The Architect — design one habit in two steps.
//   1. The sentence: "I will [action], [when/where] so that I can become [who]."
//      Three tappable blanks, nothing else. That's the habit.
//   2. The details: target, schedule, Automaticity Check, 2-minute version,
//      reminder, goal, and Fine-tune for everything optional.
// Editing an existing habit opens straight onto the details, with the
// sentence still tappable at the top. Claude can help through a copy-paste
// hand-off that carries every field.

struct ArchitectSeed: Identifiable {
    var habit: Habit?
    var goal: Goal?
    let id = UUID()
}

/// The three blanks in the habit sentence.
enum SentenceBlank: String, Identifiable {
    case action, amount, cue, identity
    var id: String { rawValue }
}

struct ArchitectView: View {
    let seed: ArchitectSeed

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts
    @Query(sort: \Goal.createdAt) private var goals: [Goal]
    @Query(filter: #Predicate<Habit> { $0.archivedAt == nil && $0.pausedAt == nil }) private var live: [Habit]
    @Query private var profiles: [Profile]

    @State private var d = HabitDraft()
    @State private var removedPhaseUids: [String] = []
    @State private var confirmDelete = false
    @State private var confirmPause = false
    @State private var confirmDiscard = false
    @State private var initialSnapshot = ""
    @State private var loaded = false
    @State private var showFineTune = false
    @State private var showDetails = false
    @State private var editingBlank: SentenceBlank?
    @State private var goToDetails = false
    @State private var handOff: HandOff?
    @State private var showNextPhase = false

    private var editing: Habit? { seed.habit }
    private var breaking: Bool { d.breaking }
    private var taper: Bool { d.taper }
    private var needsTarget: Bool { editing == nil || editing.flatMap(HabitDesign.editingPhase) != nil }
    private var activeGoals: [Goal] { goals.filter { $0.status == "active" } }
    private var atCap: Bool { editing == nil && live.count >= HabitDesign.maxHabits }
    private var valid: Bool {
        HabitDesign.isValid(finished(d), editing: editing, liveCount: live.count) && sentenceMissing.isEmpty
    }

    /// The draft as it will be saved: the action starts with a capital (the
    /// composer types lowercase so the sentence reads well), and a blank
    /// starting amount falls back to the action — "Go to bed on time" needs no
    /// separate target, and the Today card shows just the action.
    private func finished(_ draft: HabitDraft) -> HabitDraft {
        var out = draft
        let action = out.action.trimmed
        if !action.isEmpty { out.action = action.prefix(1).uppercased() + action.dropFirst() }
        if out.targetText.trimmed.isEmpty {
            out.targetText = out.action.trimmed.nonEmpty ?? TodayState.shortName(out.title)
        }
        // A later step left blank is simply dropped.
        out.extraPhases = out.extraPhases.filter { !$0.targetText.trimmed.isEmpty }
        return out
    }
    private var reps: String { breaking ? "clean days" : "reps" }

    var body: some View {
        NavigationStack {
            Group {
                if editing == nil { sentenceStep } else { detailsStep }
            }
            .navigationDestination(isPresented: $showDetails) { detailsStep }
        }
        .onAppear(perform: load)
        .interactiveDismissDisabled(hasUnsavedChanges)
        .sheet(item: $editingBlank, onDismiss: {
            // Finishing the last blank of a new habit moves straight on.
            if goToDetails {
                goToDetails = false
                if d.breaking && d.replacementAction.trimmed.isEmpty && !d.action.trimmed.isEmpty {
                    d.replacementAction = d.action.trimmed
                }
                showDetails = true
            }
        }) { blank in
            BlankEditor(start: blank, d: $d, existingActions: existingActions, allowAmount: needsTarget) {
                if editing == nil && sentenceMissing.isEmpty && !atCap { goToDetails = true }
            }
        }
        .sheet(item: $handOff) { h in
            HandOffSheet(handOff: h) { pasted in applyPasted(pasted) }
        }
        .sheet(isPresented: $showNextPhase) {
            if let h = editing {
                let last = h.sortedPhases.last
                NextPhaseSheet(
                    habitTitle: h.title, action: h.action,
                    taper: h.kind == "break" && h.breakMode == "taper",
                    initialDailyLimit: max(0, (last?.dailyLimit ?? 1) - 1),
                    onSave: { target, count, limit in
                        do {
                            try DailyLoop.addPhase(h, targetText: target, definitionOfDone: nil, targetCount: count, dailyLimit: limit, ctx: ctx)
                            d = HabitDraft(h)
                            toasts.show("Next phase set — onward.")
                            showNextPhase = false
                        } catch { toasts.error(error.localizedDescription) }
                    },
                    onInduct: {
                        do {
                            try DailyLoop.induct(h, ctx: ctx)
                            toasts.show("Into the Hall of Fame. A slot’s free for your next habit.", icon: "trophy.fill")
                            showNextPhase = false
                            dismiss()
                        } catch { toasts.error(error.localizedDescription) }
                    },
                    onClose: { showNextPhase = false }
                )
            }
        }
        .confirmationDialog("Delete this habit?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete habit", role: .destructive) { archive() }
        } message: {
            Text("It leaves Today and Momentum. Every vote you already cast stays on your compound curve.")
        }
        .confirmationDialog(editing?.pausedAt != nil ? "Resume this habit?" : "Pause this habit?", isPresented: $confirmPause, titleVisibility: .visible) {
            Button(editing?.pausedAt != nil ? "Resume" : "Pause") { togglePause() }
        } message: {
            Text(editing?.pausedAt != nil
                 ? "It’ll return to Today and resume reminding you."
                 : "It’ll drop off Today and stop reminding you until you resume it — any unsaved edits in this sheet won’t be kept.")
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
        }
    }

    // MARK: - Step 1: the sentence

    private var sentenceStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Kind", selection: $d.kind.animation()) {
                Text("Build a habit").tag("build")
                Text("Break a habit").tag("break")
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.top, 8)

            Spacer(minLength: 24)
            HabitSentence(d: d, size: 32) { editingBlank = $0 }
            Spacer(minLength: 24)

            VStack(alignment: .leading, spacing: 10) {
                Text(breaking
                     ? "To break a habit, decide what you’ll do instead, name the moment it usually strikes, and who you’ll be without it."
                     : "A habit that lasts has three parts: what you’ll do, when and where it happens, and who it makes you.")
                    .font(.ui(15)).foregroundStyle(Theme.ink2)
                Text("Tap any underlined part to fill it in.")
                    .font(.ui(13)).foregroundStyle(Theme.faint)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()

            Button { handOff = makeHandOff() } label: {
                Label("Or design it with Claude", systemImage: "arrow.up.forward.app")
                    .font(.ui(14, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .foregroundStyle(Theme.accent)
            .padding(.top, 6)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.bg)
        .navigationTitle(breaking ? "Break a habit" : "New habit")
        .inlineTitle()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { requestCancel() } } }
        .safeAreaInset(edge: .bottom) {
            bottomBar(missing: [], label: sentenceMissing.isEmpty ? "Next: the details" : "Fill in your habit", enabled: !atCap,
                      note: atCap ? "You’re already running \(HabitDesign.maxHabits) habits — pause or archive one first." : nil) {
                if let first = firstEmptyBlank {
                    editingBlank = first
                } else {
                    if d.breaking && d.replacementAction.trimmed.isEmpty && !d.action.trimmed.isEmpty {
                        d.replacementAction = d.action.trimmed
                    }
                    showDetails = true
                }
            }
        }
    }

    private var firstEmptyBlank: SentenceBlank? {
        if d.action.trimmed.isEmpty && editing == nil { return .action }
        if !breaking && needsTarget && !d.amountSettled && d.targetText.trimmed.isEmpty { return .amount }
        if !HabitSentence.cueFilled(d) { return .cue }
        if d.title.trimmed.isEmpty { return .identity }
        return nil
    }

    /// Live habits' actions, to stack a new habit onto ("after I meditate").
    private var existingActions: [String] {
        live.filter { $0.pausedAt == nil && $0 !== editing }.compactMap { $0.action?.trimmed.nonEmpty?.lowercased() }
    }

    /// The sentence's blanks that are still empty.
    private var sentenceMissing: [String] {
        var out: [String] = []
        if editing == nil && d.action.trimmed.isEmpty { out.append(breaking ? "what you’ll do instead" : "what you’ll do") }
        if !HabitSentence.cueFilled(d) { out.append(breaking ? "when it strikes" : "when and where") }
        if d.title.trimmed.isEmpty { out.append("who you’ll become") }
        return out
    }

    // MARK: - Step 2: the details

    private var detailsStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HabitSentence(d: d, size: 22) { editingBlank = $0 }
                    Text("Tap an underlined part to change it.").font(.ui(12)).foregroundStyle(Theme.faint)
                }
                .padding(.bottom, 8)

                if breaking { breakSection }
                targetSection
                repeatSection
                if needsTarget { checkSection }
                reminderSection
                if !activeGoals.isEmpty || d.goal != nil { goalSection }
                fineTuneSection
                claudeRow.padding(.top, 20)
                if editing != nil { editActions.padding(.top, 12) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(editing == nil ? "Details" : "Edit habit")
        .inlineTitle()
        .toolbar {
            if editing != nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { requestCancel() } } }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar(missing: missing, label: editing == nil ? (breaking ? "Start breaking this habit" : "Create habit") : "Save changes",
                      enabled: valid, note: nil) { save() }
        }
    }

    /// One detail section: a bold label, its controls, a rule underneath.
    private func section<C: View>(_ title: String, trailing: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.ui(16, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                if let trailing { Text(trailing).font(.ui(13)).foregroundStyle(Theme.faint) }
            }
            content()
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private var breakSection: some View {
        section("Breaking it") {
            Picker("", selection: $d.breakMode) {
                Text("Quit entirely").tag("abstain")
                Text("Taper down").tag("taper")
            }
            .pickerStyle(.segmented).labelsHidden()
            label("The trigger to remove")
            TextField("My phone within reach in bed", text: $d.avoidTrigger, axis: .vertical).inputBox()
            label("When the urge hits, I’ll instead…")
            TextField("read one page of a paper book", text: $d.replacementAction, axis: .vertical).inputBox()
            label("And if it’s strong, my 2-minute resist is… (optional)")
            failSafeField
        }
    }

    /// Build habits: the amount lives in the sentence, so this is just the
    /// hard-day version. Break habits keep their milestone or cap here — it
    /// doesn't read inside "I will skip the scroll…".
    @ViewBuilder private var targetSection: some View {
        if !breaking {
            if needsTarget {
                section("How much", trailing: "Optional") {
                    Button { editingBlank = .amount } label: {
                        HStack {
                            Text(d.targetText.trimmed.nonEmpty ?? "No amount set — tap to add (e.g. 10 minutes)")
                                .font(.ui(15))
                                .foregroundStyle(d.targetText.trimmed.isEmpty ? Theme.faint : Theme.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.ui(12, weight: .semibold)).foregroundStyle(Theme.faint)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                    }
                    .buttonStyle(.plain)
                }
            }
            section("On a hard day", trailing: "Optional") {
                label("The 2-minute version")
                failSafeField
            }
        } else if editing != nil && !needsTarget {
            section("Milestone") {
                Text("This habit’s current phase has graduated.")
                    .font(.ui(13)).foregroundStyle(Theme.faint)
                Button { showNextPhase = true } label: {
                    Label("Choose next step", systemImage: "stairs")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        } else {
            section(taper ? "Daily cap" : "Milestone", trailing: "Optional") {
                TextField(taper ? "≤2 a day" : "Stay scroll-free after 10pm", text: $d.targetText, axis: .vertical)
                    .inputBox()
                if taper {
                    Stepper("Daily limit: \(d.dailyLimit)", value: $d.dailyLimit, in: 0...1000).font(.ui(14))
                }
                Text("Leave it blank and every clean day counts the same.")
                    .font(.ui(12)).foregroundStyle(Theme.faint)
            }
        }
    }

    private var repeatSection: some View {
        section("Repeat", trailing: repeatSummary) {
            Picker("How often", selection: $d.scheduleType) {
                Text("Specific days").tag("days")
                Text("Times per week").tag("weekly")
            }
            .pickerStyle(.segmented).labelsHidden()

            if d.scheduleType == "days" {
                let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        let on = d.days.contains(i)
                        chip(["S", "M", "T", "W", "T", "F", "S"][i], on: on) {
                            if on { d.days.removeAll { $0 == i } } else { d.days = (d.days + [i]).sorted() }
                        }
                        .accessibilityLabel(dayNames[i])
                        .frame(maxWidth: .infinity)
                    }
                }
                .sensoryFeedback(.selection, trigger: d.days)
            } else {
                HStack(spacing: 0) {
                    ForEach(1...6, id: \.self) { n in
                        chip("\(n)", on: d.timesPerWeek == n) { d.timesPerWeek = n }
                            .accessibilityLabel("\(n) \(n == 1 ? "time" : "times") per week")
                            .frame(maxWidth: .infinity)
                    }
                }
                .sensoryFeedback(.selection, trigger: d.timesPerWeek)
            }
        }
    }

    private var repeatSummary: String {
        if d.scheduleType == "weekly" { return "\(d.timesPerWeek)× a week, any days" }
        switch d.days.count {
        case 0: return "Choose at least 1 day"
        case 7: return "Every day"
        default: return "\(d.days.count) days a week"
        }
    }

    private var checkSection: some View {
        section("Automaticity Check") {
            HStack(spacing: 6) {
                ForEach(checkOptions, id: \.self) { n in
                    pill(n == 0 ? "Lifelong" : "\(n)", on: d.targetCount == n) { d.targetCount = n }
                        .accessibilityLabel(n == 0 ? "Lifelong, no check" : "After \(n) \(reps)")
                }
            }
            .sensoryFeedback(.selection, trigger: d.targetCount)
            Text(d.ongoing
                 ? "No check, no end date. For habits you keep for life — sleep on time, say."
                 : "After \(d.targetCount) \(reps) you’ll check whether it feels automatic, then step up.")
                .font(.ui(12)).foregroundStyle(Theme.faint)
            if d.ongoing && !d.extraPhases.isEmpty {
                Text("Switching to Lifelong will remove your \(d.extraPhases.count) planned later \(d.extraPhases.count == 1 ? "step" : "steps") when you save.")
                    .font(.ui(12)).foregroundStyle(Theme.amber)
            }
        }
    }

    /// The usual lengths, plus whatever this habit already has.
    private var checkOptions: [Int] {
        var opts = [14, 21, 30, 66]
        if d.targetCount > 0 && !opts.contains(d.targetCount) { opts.append(d.targetCount); opts.sort() }
        return opts + [0]
    }

    /// The 2-minute version (or, breaking, the 2-minute resist). Optional: the
    /// fail-safe vote works either way; naming it just makes it easier to reach for.
    @ViewBuilder private var failSafeField: some View {
        TextField(breaking ? "put my phone face-down, 3 slow breaths" : "put on my running shoes", text: $d.failSafeAction, axis: .vertical)
            .inputBox()
        if !d.failSafeAction.trimmed.isEmpty && !Concreteness.failSafeIsTiny(d.failSafeAction) {
            Text("That looks bigger than two minutes — shrink it to one tiny action.")
                .font(.ui(12)).foregroundStyle(Theme.amber)
        } else {
            Text(breaking ? "Feeling the urge and holding still counts as a clean day."
                 : "The tiny version that still counts as a vote, so a rough day never breaks the chain.")
                .font(.ui(12)).foregroundStyle(Theme.faint)
        }
    }

    private var reminderSection: some View {
        section("Send reminder") {
            Toggle(isOn: $d.reminderEnabled) {
                Text(d.reminderEnabled ? "A nudge at the moment you decided to act." : "No reminder.")
                    .font(.ui(13)).foregroundStyle(Theme.faint)
            }
            .tint(Theme.accent)
            if d.reminderEnabled {
                HStack {
                    TimeField(text: Binding(get: { reminderShown }, set: { d.reminderTime = $0 }))
                    Spacer()
                    Text(d.cueType == "time" && d.reminderTime.trimmed.isEmpty ? "At the habit time" : "On scheduled days")
                        .font(.ui(12)).foregroundStyle(Theme.faint)
                }
            }
        }
    }

    /// The reminder time the picker shows — and, on save, the one that's kept.
    private var reminderShown: String {
        d.reminderTime.trimmed.nonEmpty ?? (d.cueType == "time" ? d.cueTime.trimmed.nonEmpty : nil) ?? Self.defaultReminder
    }
    private static let defaultReminder = "08:00"

    private var goalSection: some View {
        // A Menu, not a menu-style Picker: the Picker's label can't be held to
        // one line, so a long goal title spilled out.
        HStack(spacing: 12) {
            Text("Goal").font(.ui(16, weight: .semibold)).foregroundStyle(Theme.ink).layoutPriority(1)
            Spacer(minLength: 0)
            Menu {
                Picker("Goal", selection: Binding(get: { d.goal?.uid ?? "" }, set: { uid in d.goal = goals.first { $0.uid == uid } })) {
                    Text("None").tag("")
                    ForEach(activeGoals) { Text($0.title).tag($0.uid) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Text(d.goal?.title ?? "None").lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down").font(.ui(11, weight: .semibold))
                }
                .font(.ui(14))
                .foregroundStyle(Theme.ink2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Goal")
            .accessibilityValue(d.goal?.title ?? "None")
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.ui(13, weight: .medium)).foregroundStyle(Theme.ink2)
    }

    // MARK: Bottom bar

    /// What still blocks saving, in plain words — so a greyed button explains itself.
    private var missing: [String] {
        var out = sentenceMissing
        if breaking && d.avoidTrigger.trimmed.isEmpty { out.append("the trigger to remove") }
        if d.scheduleType == "days" && d.days.isEmpty { out.append("at least one day") }
        return out
    }

    private func bottomBar(missing: [String], label: String, enabled: Bool, note: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            if let note {
                Text(note).font(.ui(12)).foregroundStyle(Theme.amber).frame(maxWidth: .infinity, alignment: .leading)
            } else if !enabled && !missing.isEmpty {
                Text("Still needed: " + ListFormatter.localizedString(byJoining: missing))
                    .font(.ui(12)).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(label, action: action)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!enabled).opacity(enabled ? 1 : 0.4)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: Chips

    private func chip(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.ui(14, weight: .medium))
                .frame(width: 40, height: 40)
                .foregroundStyle(on ? Theme.buttonText : Theme.ink2)
                .background(on ? Theme.button : Theme.panel, in: Circle())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pill(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.ui(14, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(on ? Theme.buttonText : Theme.ink2)
                .background(on ? Theme.button : Theme.panel, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Claude hand-off

    private var claudeRow: some View {
        Button { handOff = makeHandOff() } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.up.forward.app").font(.ui(16)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Design it with Claude").font(.ui(15, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text("Copies a prompt with everything here. Paste Claude’s reply back to fill it in.")
                        .font(.ui(12)).foregroundStyle(Theme.faint)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.ui(12, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            .padding(16)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func makeHandOff() -> HandOff {
        let others = live.filter { $0.pausedAt == nil && $0 !== editing }.map { ($0.action?.nonEmpty ?? $0.title) }
        let body = Prompts.habitDesignBody(d, goalTitle: d.goal?.title, personalContext: profiles.first?.personalContext,
                                           assessment: profiles.first?.assessment, otherHabits: others)
        return HandOff(title: "Design it with Claude", prompt: HandOff.compose(system: Prompts.habitDesignSystem(kind: d.kind), body: body),
                       pasteLabel: "Paste Claude’s JSON reply")
    }

    private func applyPasted(_ text: String) {
        guard let pasted = PastedHabitDesign.parse(text) else {
            toasts.error("That didn’t look like the habit JSON — copy Claude’s whole reply.")
            return
        }
        let before = Set(d.extraPhases.compactMap(\.uid))
        pasted.apply(to: &d)
        removedPhaseUids += before.subtracting(d.extraPhases.compactMap(\.uid))
        toasts.show("Filled in from Claude — review before saving.", icon: "sparkles")
    }

    // MARK: Fine-tune (optional depth)

    private var fineTuneCount: Int {
        var n = 0
        if !d.whyText.trimmed.isEmpty { n += 1 }
        if breaking && !d.definitionOfDone.trimmed.isEmpty { n += 1 }
        if !d.temptationBundle.trimmed.isEmpty { n += 1 }
        if !d.celebration.trimmed.isEmpty { n += 1 }
        if breaking && !d.frictionDevice.trimmed.isEmpty { n += 1 }
        if !d.ongoing && !d.extraPhases.isEmpty { n += 1 }
        if !d.setbacks.isEmpty { n += 1 }
        if !d.healthMetric.isEmpty { n += 1 }
        return n
    }

    private var fineTuneSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showFineTune.toggle() }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Fine-tune").font(.ui(16, weight: .semibold)).foregroundStyle(Theme.ink)
                            if fineTuneCount > 0 {
                                Text("\(fineTuneCount) set")
                                    .font(.ui(11, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Theme.accentSoft, in: Capsule())
                            }
                        }
                        Text(breaking ? "Optional — why, what counts as clean, later milestones, setback plans" : "Optional — why, later steps, setback plans, Apple Health")
                            .font(.ui(12)).foregroundStyle(Theme.faint)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: showFineTune ? "chevron.up" : "chevron.down")
                        .font(.ui(12, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                .padding(.vertical, 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }

            if showFineTune {
                accentColourPicker
                section("Your why") {
                    TextField(breaking ? "What life are you voting for by quitting?" : "Why does this matter?", text: $d.whyText, axis: .vertical)
                        .lineLimit(2...).inputBox()
                }
                // Build habits: the sentence says what done is. Breaking still
                // needs a clean day spelled out.
                if needsTarget && breaking {
                    section("What counts as a clean day") {
                        TextField("No scrolling in bed after 10pm", text: $d.definitionOfDone, axis: .vertical)
                            .inputBox()
                    }
                }
                section(breaking ? "The real cost" : "Temptation bundle") {
                    TextField(breaking ? "steals the calm sleep I actually want" : "only while listening to my favourite podcast", text: $d.temptationBundle, axis: .vertical)
                        .inputBox()
                }
                section(breaking ? "Accountability if I slip" : "Celebration") {
                    TextField(breaking ? "text my partner that I caved" : "fist-pump and say “that’s like me”", text: $d.celebration, axis: .vertical)
                        .inputBox()
                }
                if breaking {
                    section("Friction — what makes it harder") {
                        TextField("phone charges in the kitchen overnight", text: $d.frictionDevice, axis: .vertical).inputBox()
                    }
                }
                if needsTarget && !d.ongoing {
                    laterSteps
                } else {
                    section(breaking ? "Later milestones" : "Later steps") {
                        Text(d.ongoing
                             ? "Lifelong habits don’t step up, so there are no later steps. Pick a check length — 14, 21, 30 or 66 — to add some."
                             : "Every step so far has graduated.")
                            .font(.ui(12)).foregroundStyle(Theme.faint)
                        if !d.ongoing && editing != nil {
                            Button { showNextPhase = true } label: {
                                Label("Choose next step", systemImage: "stairs")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
                setbackPlans
                #if os(iOS)
                if !breaking && HealthSync.isAvailable {
                    section("Apple Health backup") { healthLink }
                }
                #endif
            }
        }
    }

    private var laterSteps: some View {
        section(breaking ? "Later milestones" : "Later steps") {
            ForEach($d.extraPhases) { $step in
                let i = d.extraPhases.firstIndex { $0.id == step.id } ?? 0
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Step \(i + 2) — unlocks after the check", systemImage: "lock")
                            .font(.ui(14, weight: .semibold))
                        Spacer()
                        Button(role: .destructive) {
                            if let uid = step.uid { removedPhaseUids.append(uid) }
                            d.extraPhases.removeAll { $0.id == step.id }
                        } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                        .foregroundStyle(Theme.faint)
                        .accessibilityLabel("Remove step \(i + 2)")
                    }
                    if breaking {
                        Field(taper ? "Daily cap" : "Milestone") {
                            TextField(taper ? "≤1 a day" : "Stay scroll-free 30 days", text: $step.targetText, axis: .vertical)
                        }
                        if taper {
                            Stepper("Daily limit: \(step.dailyLimit)", value: $step.dailyLimit, in: 0...1000).font(.ui(14))
                        }
                    } else {
                        // The same amount the sentence asks for, so the step reads
                        // straight into it: "I will meditate for 10 minutes".
                        Field("How much") {
                            TextField("e.g. 10 minutes", text: $step.targetText)
                        }
                        if let preview = stepPreview(step.targetText) {
                            Text(preview).font(.serif(14, italic: true)).foregroundStyle(Theme.faint)
                        }
                    }
                    Stepper("Check after \(step.targetCount) \(reps)", value: $step.targetCount, in: 1...365)
                        .font(.ui(13.5))
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
            }
            if d.extraPhases.count < 4 {
                Button { d.extraPhases.append(LadderStep()) } label: {
                    Label("Add a later step", systemImage: "plus").font(.ui(14, weight: .medium)).frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
                .foregroundStyle(Theme.ink2)
            }
            Text("Each step goes live once the one before passes its Automaticity Check.")
                .font(.ui(12)).foregroundStyle(Theme.faint)
        }
    }

    /// "I will meditate for 10 minutes" — how a later step will read.
    private func stepPreview(_ amount: String) -> String? {
        guard let phrase = TodayState.amountPhrase(amount), let a = d.action.trimmed.nonEmpty else { return nil }
        return "I will \(a.prefix(1).lowercased() + a.dropFirst())\(phrase)"
    }

    private var accentColourPicker: some View {
        let autoSwatch: Theme.HabitSwatch = {
            if let h = editing { return Theme.defaultSwatch(for: h) }
            let id = breaking ? "indigo" : Theme.nextUnusedSwatch(avoiding: live)
            return Theme.swatch(for: id) ?? Theme.habitSwatches[0]
        }()
        let activeId = d.accentColor ?? autoSwatch.id
        let activeName = Theme.swatch(for: d.accentColor)?.name ?? "Auto · \(autoSwatch.name)"

        return section("Colour") {
            HStack(spacing: 4) {
                ForEach(Theme.habitSwatches) { sw in
                    let picked = activeId == sw.id
                    Button {
                        d.accentColor = (d.accentColor == sw.id) ? nil : sw.id
                    } label: {
                        ZStack {
                            Circle()
                                .fill(sw.color)
                                .frame(width: 28, height: 28)
                            if picked {
                                Circle()
                                    .strokeBorder(Theme.ink, lineWidth: 2)
                                    .frame(width: 34, height: 34)
                                Image(systemName: "checkmark")
                                    .font(.ui(11, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(sw.name)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                }
            }
            HStack {
                Text(activeName)
                    .font(.ui(12))
                    .foregroundStyle(Theme.faint)
                Spacer()
                if d.accentColor != nil {
                    Button("Reset to auto") { d.accentColor = nil }
                        .font(.ui(12, weight: .medium))
                        .foregroundStyle(Theme.ink2)
                }
            }
        }
    }

    private var setbackPlans: some View {
        section("Setback plans") {
            Text("When you miss a day, your if–then plan shows up in the habit’s detail.")
                .font(.ui(12)).foregroundStyle(Theme.faint)
            ForEach(Array(d.setbacks.enumerated()), id: \.offset) { i, _ in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        InlineField(prefix: "If", placeholder: "the day gets away from me", text: Binding(
                            get: { i < d.setbacks.count ? d.setbacks[i].obstacle : "" },
                            set: { if i < d.setbacks.count { d.setbacks[i].obstacle = $0 } }
                        ))
                        InlineField(prefix: "then I will", placeholder: "do the 2-minute version before bed", text: Binding(
                            get: { i < d.setbacks.count ? d.setbacks[i].plan : "" },
                            set: { if i < d.setbacks.count { d.setbacks[i].plan = $0 } }
                        ))
                    }
                    Button(role: .destructive) {
                        if i < d.setbacks.count { d.setbacks.remove(at: i) }
                    } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                        .foregroundStyle(Theme.faint)
                        .accessibilityLabel("Remove setback plan")
                }
                .padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            }
            if d.setbacks.count < 3 {
                Button { d.setbacks.append(SetbackPlan(obstacle: "", plan: "")) } label: {
                    Label(d.setbacks.isEmpty ? "Add an if–then plan" : "Add another plan", systemImage: "plus")
                        .font(.ui(14, weight: .medium)).frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
                .foregroundStyle(Theme.ink2)
            }
        }
    }

    #if os(iOS)
    /// Link the habit to something Apple Health records. You tick today
    /// yourself; Health fills in past days you forgot to log.
    private var healthLink: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Metric").font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                Menu {
                    Button("Off") {
                        d.healthMetric = ""
                        d.healthWorkoutType = ""
                    }
                    ForEach(HealthMetric.allCases) { m in
                        Button {
                            d.healthMetric = m.rawValue
                            d.healthWorkoutType = ""
                            d.healthThreshold = m.defaultThreshold
                            Task {
                                do { try await HealthSync.requestAccess() }
                                catch { toasts.error("Couldn’t access Apple Health — check permissions in Settings.") }
                            }
                        } label: { Label(m.label, systemImage: m.icon) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(HealthMetric(rawValue: d.healthMetric)?.label ?? "Off")
                            .font(.ui(14)).foregroundStyle(d.healthMetric.isEmpty ? Theme.faint : Theme.ink2)
                        Image(systemName: "chevron.up.chevron.down").font(.ui(10)).foregroundStyle(Theme.faint)
                    }
                    .frame(minHeight: 36)
                }
            }
            if let m = HealthMetric(rawValue: d.healthMetric) {
                if m == .workout {
                    HStack(spacing: 12) {
                        Text("Workout type").font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Menu {
                            Button("Any workout") { d.healthWorkoutType = "" }
                            ForEach(HealthMetric.workoutTypes, id: \.key) { wt in
                                Button(wt.label) { d.healthWorkoutType = wt.key }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(HealthMetric.workoutTypes.first { $0.key == d.healthWorkoutType }?.label ?? "Any workout")
                                    .font(.ui(14)).foregroundStyle(Theme.ink2)
                                Image(systemName: "chevron.up.chevron.down").font(.ui(10)).foregroundStyle(Theme.faint)
                            }
                            .frame(minHeight: 36)
                        }
                    }
                }
                if m.hasThreshold {
                    Stepper(value: $d.healthThreshold, in: m.range, step: m.step) {
                        Text(m.format(d.healthThreshold)).font(.ui(14, weight: .medium))
                    }
                }
                Text("\(m.rule(d.healthThreshold, workoutType: d.healthWorkoutType.nonEmpty)). You tick today; Health fills in past days you forgot.")
                    .font(.ui(12)).foregroundStyle(Theme.faint)
            } else {
                Text("Let Apple Health fill in days you forgot to log.").font(.ui(12)).foregroundStyle(Theme.faint)
            }
        }
    }
    #endif

    private var editActions: some View {
        HStack {
            Button { confirmPause = true } label: {
                Label(editing?.pausedAt != nil ? "Resume habit" : "Pause habit", systemImage: editing?.pausedAt != nil ? "play.circle" : "pause.circle")
                    .frame(minHeight: 44)
            }
            Spacer()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete habit", systemImage: "trash").frame(minHeight: 44) }
        }
        .font(.ui(14))
        .foregroundStyle(Theme.ink2)
        .padding(.horizontal, 4)
    }

    // MARK: Actions

    private func draftFingerprint(_ x: HabitDraft) -> String {
        [
            x.kind, x.title, x.action, x.targetText, x.whyText, x.cueType, x.anchorRoutine, x.cueTime, x.cueLocation,
            x.failSafeAction, x.celebration, x.temptationBundle, x.avoidTrigger, x.replacementAction, x.frictionDevice,
            x.scheduleType, "\(x.days)", "\(x.timesPerWeek)", "\(x.targetCount)", "\(x.dailyLimit)",
            x.reminderTime, "\(x.reminderEnabled)", x.healthMetric, "\(x.healthThreshold)", x.healthWorkoutType,
            x.accentColor ?? "", x.goal?.uid ?? "", "\(x.setbacks)", "\(x.extraPhases.map { "\($0.targetText)|\($0.targetCount)|\($0.dailyLimit)" })",
        ].joined(separator: "§")
    }

    private var hasUnsavedChanges: Bool {
        loaded && draftFingerprint(d) != initialSnapshot
    }

    private func requestCancel() {
        if hasUnsavedChanges { confirmDiscard = true } else { dismiss() }
    }

    private func togglePause() {
        guard let h = editing else { return }
        do {
            let pausing = h.pausedAt == nil
            try DailyLoop.setPaused(h, pausing, ctx: ctx)
            toasts.show(pausing ? "Paused. Resume it anytime from Today." : "Resumed — this habit’s live again.")
            dismiss()
        } catch { toasts.error(error.localizedDescription) }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let h = editing {
            d = HabitDraft(h)
        } else {
            d.goal = seed.goal
        }
        initialSnapshot = draftFingerprint(d)
    }

    private func save() {
        guard valid else { return }
        var out = finished(d)
        // Saved later steps that were emptied out go too.
        let emptied = d.extraPhases.filter { $0.targetText.trimmed.isEmpty }.compactMap(\.uid)
        // The reminder picker always shows a time; keep the one it shows.
        if out.reminderEnabled && out.reminderTime.trimmed.isEmpty && !(out.cueType == "time" && !out.cueTime.trimmed.isEmpty) {
            out.reminderTime = reminderShown
        }
        var removed = removedPhaseUids + emptied
        // A lifelong habit has no later steps — they'd never unlock.
        if out.ongoing {
            removed += out.extraPhases.compactMap(\.uid)
            out.extraPhases = []
        }
        do {
            if let h = editing {
                try HabitDesign.update(h, with: out, removedPhaseUids: removed, ctx: ctx)
                toasts.show("Habit updated.")
            } else {
                if out.accentColor == nil && !out.breaking {
                    out.accentColor = Theme.nextUnusedSwatch(avoiding: live)
                }
                try HabitDesign.create(out, ctx: ctx)
                toasts.show("Habit created. Time to vote.", icon: "checkmark.circle.fill")
            }
            #if os(iOS)
            if !out.healthMetric.isEmpty { Task { await HealthHabits.run(ctx) } }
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

// MARK: - The habit sentence

/// "I will [action] [how much], [when/where], so that I can become [who]."
/// Each blank is a link; tapping it opens that blank's editor. The amount is
/// optional and build-only: once asked for and skipped, the gap closes up.
struct HabitSentence: View {
    let d: HabitDraft
    let size: CGFloat
    /// The blank being edited, if any — shown highlighted.
    var active: SentenceBlank? = nil
    let onTap: (SentenceBlank) -> Void

    var body: some View {
        Text(attributed)
            .font(.serif(size))
            .foregroundStyle(Theme.faint)
            .tint(Theme.ink)
            .lineSpacing(size * 0.12)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                if let b = SentenceBlank(rawValue: url.host() ?? "") { onTap(b) }
                return .handled
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(plain)
            .accessibilityActions {
                Button(d.breaking ? "Edit what you’ll do instead" : "Edit what you’ll do") { onTap(.action) }
                if !d.breaking { Button("Edit how much") { onTap(.amount) } }
                Button("Edit when and where") { onTap(.cue) }
                Button("Edit who you’ll become") { onTap(.identity) }
            }
    }

    private var parts: (action: String?, cue: String?, identity: String?) {
        (d.action.trimmed.nonEmpty, Self.cueText(d), Self.identityText(d.title))
    }

    private var placeholders: (String, String, String) {
        d.breaking
            ? ("what you’ll do instead", "when the urge strikes", "who you’ll be without it")
            : ("habit", "time / place", "type of person you want to be")
    }

    private var attributed: AttributedString {
        let (pa, pc, pi) = placeholders
        var s = AttributedString("I will ")
        s += blank(.action, parts.action, pa)
        if let (joiner, words) = amountWords {
            s += AttributedString(joiner)
            s += blank(.amount, words, "")
        } else if showAmountSlot {
            s += AttributedString(" ")
            s += blank(.amount, nil, "(how much?)")
        }
        s += AttributedString(", ")
        s += blank(.cue, parts.cue, pc)
        s += AttributedString(", so that I can become ")
        s += blank(.identity, parts.identity, pi)
        return s
    }

    private var plain: String {
        let (pa, pc, pi) = placeholders
        let amount = amountWords.map { $0.0 + $0.1 } ?? ""
        return "I will \(parts.action ?? pa)\(amount), \(parts.cue ?? pc), so that I can become \(parts.identity ?? pi)"
    }

    /// The filled-in sentence as plain text; missing parts are left out.
    static func plainText(_ d: HabitDraft) -> String {
        var s = "I will " + (d.action.trimmed.nonEmpty.map { $0.prefix(1).lowercased() + $0.dropFirst() } ?? "show up")
        s += TodayState.amountPhrase(amountText(d)) ?? ""
        if let cue = cueText(d) { s += ", \(cue)" }
        if let who = identityText(d.title) { s += ", so that I can become \(who)" }
        return s + "."
    }

    /// An empty amount slot shows until the composer has asked for it.
    private var showAmountSlot: Bool { !d.breaking && !d.amountSettled }

    /// The amount as it joins the action: (" ", "for 5 minutes"), (" ", "10
    /// pages"), or (" · ", "start at 9:30pm") for free text.
    private var amountWords: (String, String)? {
        guard let phrase = TodayState.amountPhrase(Self.amountText(d)) else { return nil }
        if phrase.hasPrefix(" · ") { return (" · ", String(phrase.dropFirst(3))) }
        return (" ", phrase.trimmed)
    }

    /// The draft's amount, minus anything that just repeats the action.
    static func amountText(_ d: HabitDraft) -> String? {
        guard !d.breaking else { return nil }
        let t = d.targetText.trimmed, a = d.action.trimmed
        guard !t.isEmpty, t.caseInsensitiveCompare(a) != .orderedSame else { return nil }
        if !a.isEmpty, t.lowercased().hasPrefix(a.lowercased()) { return String(t.dropFirst(a.count)).trimmed.nonEmpty }
        return t
    }

    private func blank(_ b: SentenceBlank, _ value: String?, _ placeholder: String) -> AttributedString {
        var a = AttributedString(value.map { $0.prefix(1).lowercased() + $0.dropFirst() } ?? placeholder)
        a.link = URL(string: "onepercent-blank://\(b.rawValue)")
        a.underlineStyle = Text.LineStyle(pattern: value == nil ? .dot : .solid, color: Theme.accent)
        if value == nil { a.font = .serif(size, italic: true) }
        if b == active { a.backgroundColor = Theme.accentSoft }
        return a
    }

    /// "after I pour my coffee", "at 7:00 AM", "when I get to the gym".
    static func cueText(_ d: HabitDraft) -> String? {
        switch d.cueType {
        case "time":
            guard let m = LocalDate.parseHHMM(d.cueTime),
                  let date = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) else { return nil }
            return "at " + date.formatted(date: .omitted, time: .shortened)
        case "location":
            return d.cueLocation.trimmed.nonEmpty.map { "when I get to \($0)" }
        default:
            return d.anchorRoutine.trimmed.nonEmpty.map { "after I \($0)" }
        }
    }

    static func cueFilled(_ d: HabitDraft) -> Bool { cueText(d) != nil }

    /// Older habits were named "I am someone who…"; read them as "someone who…".
    static func identityText(_ title: String) -> String? {
        var t = title.trimmed
        for o in ["I am ", "I’m ", "I'm "] where t.hasPrefix(o) { t = String(t.dropFirst(o.count)); break }
        while t.hasSuffix(".") { t = String(t.dropLast()).trimmed }
        return t.nonEmpty
    }
}

/// Walks through the sentence's blanks one at a time: the sentence live at the
/// top, a question, suggestions to tap, and an input pinned above the keyboard
/// with back / next arrows.
struct BlankEditor: View {
    let start: SentenceBlank
    @Binding var d: HabitDraft
    /// The user's other habits, offered as anchors to stack onto.
    var existingActions: [String] = []
    /// False when the habit's amount can't be edited here (a graduated phase).
    var allowAmount = true
    /// Called when the last blank is done (not when the sheet is swiped away).
    var onFinish: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var step: SentenceBlank = .action
    @State private var showHelp = false

    private var breaking: Bool { d.breaking }
    /// Build habits ask how much; break habits keep their milestone in the details.
    private var order: [SentenceBlank] {
        !breaking && allowAmount ? [.action, .amount, .cue, .identity] : [.action, .cue, .identity]
    }
    private var index: Int { order.firstIndex(of: step) ?? 0 }
    private var isLast: Bool { index == order.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Eyebrow(eyebrow, color: Theme.ink2)
                Text("\(index + 1) of \(order.count)").font(.ui(12)).foregroundStyle(Theme.faint)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").font(.ui(15, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Theme.panel, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20).padding(.top, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HabitSentence(d: d, size: 26, active: step) { go(to: $0) }
                        .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(question).font(.ui(17, weight: .semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Button { withAnimation { showHelp.toggle() } } label: {
                                Image(systemName: showHelp ? "questionmark.circle.fill" : "questionmark.circle")
                                    .font(.ui(18)).foregroundStyle(Theme.ink2).frame(width: 44, height: 32)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showHelp ? "Hide tip" : "Why this matters")
                        }
                        if showHelp {
                            Text(help).font(.ui(14)).foregroundStyle(Theme.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 4)
                    .overlay(alignment: .bottom) { Theme.line.frame(height: 1).offset(y: 10) }

                    if step == .cue {
                        Picker("Cue", selection: $d.cueType) {
                            Text("After a habit").tag("habit_stack")
                            Text("At a time").tag("time")
                            Text("At a place").tag("location")
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        .padding(.top, 6)
                    }

                    Text("Pick one or type your own").font(.ui(14, weight: .medium)).foregroundStyle(Theme.faint)
                        .padding(.top, step == .cue ? 0 : 6)

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(suggestions, id: \.self) { s in
                            let on = isCurrent(s)
                            Button { pick(s) } label: {
                                Text(chipLabel(s)).font(.ui(16))
                                    .foregroundStyle(on ? Theme.buttonText : Theme.ink)
                                    .padding(.horizontal, 18).padding(.vertical, 12)
                                    .background(on ? Theme.button : Theme.card, in: Capsule())
                                    .overlay(Capsule().stroke(Theme.line, lineWidth: on ? 0 : 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.never)
        }
        .background(Theme.bg)
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .sensoryFeedback(.selection, trigger: step)
        .onAppear {
            step = order.contains(start) ? start : .action
            focusIfTyping()
        }
        .onChange(of: d.cueType) { _, _ in focusIfTyping() }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
    }

    // MARK: Input bar

    private var inputBar: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Theme.accent.opacity(0.9), Theme.accent.opacity(0.35)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 2)
            HStack(spacing: 10) {
                input
                Spacer(minLength: 4)
                if index > 0 {
                    arrow("chevron.left", label: "Previous") { go(to: order[index - 1]) }
                }
                arrow(isLast ? "checkmark" : "chevron.right", label: isLast ? "Done" : "Next") { advance() }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Theme.card)
    }

    @ViewBuilder private var input: some View {
        switch step {
        case .action:
            field(breaking ? "what you’ll do instead" : "your habit", $d.action, prefix: nil)
        case .amount:
            field("e.g. 5 minutes", $d.targetText, prefix: nil)
        case .identity:
            field(breaking ? "who you’ll be" : "who you’re becoming", $d.title, prefix: nil)
        case .cue:
            switch d.cueType {
            case "time":
                HStack(spacing: 8) {
                    Text("at").font(.serif(20)).foregroundStyle(Theme.faint)
                    TimeField(text: $d.cueTime, fillOnAppear: true)
                }
            case "location":
                field("a specific place", $d.cueLocation, prefix: "when I get to")
            default:
                field("a daily routine", $d.anchorRoutine, prefix: "after I")
            }
        }
    }

    private func field(_ placeholder: String, _ text: Binding<String>, prefix: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let prefix { Text(prefix).font(.serif(20)).foregroundStyle(Theme.faint).fixedSize() }
            TextField(placeholder, text: text)
                .font(.serif(20))
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .submitLabel(isLast ? .done : .next)
                .onSubmit { advance() }
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }
    }

    private func arrow(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ui(17, weight: .semibold))
                .foregroundStyle(Theme.buttonText)
                .frame(width: 48, height: 48)
                .background(Theme.button, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Moving between blanks

    private func go(to blank: SentenceBlank) {
        // Leaving the amount step settles it, filled or not.
        if step == .amount { d.amountSettled = true }
        withAnimation(.easeInOut(duration: 0.2)) { step = blank; showHelp = false }
        focusIfTyping()
    }

    private func advance() {
        if step == .amount { d.amountSettled = true }
        if isLast {
            onFinish()
            dismiss()
        } else {
            go(to: order[index + 1])
        }
    }

    private func focusIfTyping() {
        focused = !(step == .cue && d.cueType == "time")
    }

    // MARK: Suggestions

    private func pick(_ s: String) {
        switch step {
        case .action: d.action = s
        case .amount:
            if s == Self.noAmount {
                d.targetText = ""
                advance()
            } else {
                d.targetText = s
            }
        case .identity: d.title = s
        case .cue:
            switch d.cueType {
            case "time": d.cueTime = s
            case "location": d.cueLocation = s
            default: d.anchorRoutine = s
            }
        }
    }

    private func isCurrent(_ s: String) -> Bool {
        let current: String = switch step {
        case .action: d.action
        case .amount: d.targetText
        case .identity: d.title
        case .cue: d.cueType == "time" ? d.cueTime : d.cueType == "location" ? d.cueLocation : d.anchorRoutine
        }
        return current.trimmed.caseInsensitiveCompare(s) == .orderedSame
    }

    /// Times are stored as HH:MM but shown as "7:00 AM".
    private func chipLabel(_ s: String) -> String {
        guard step == .cue, d.cueType == "time", let m = LocalDate.parseHHMM(s),
              let date = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) else { return s }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static let noAmount = "No amount — just do it"

    private var suggestions: [String] {
        switch step {
        case .amount:
            return ["2 minutes", "5 minutes", "10 minutes", "15 minutes", "30 minutes", "10 pages", Self.noAmount]
        case .action:
            return breaking
                ? ["skip the scroll", "leave my phone in another room", "drink a glass of water instead", "take three slow breaths", "go for a short walk"]
                : ["go for a walk", "meditate", "read", "stretch", "journal", "practise guitar", "lift weights"]
        case .identity:
            return breaking
                ? ["someone who sleeps screen-free", "someone in charge of my phone", "a non-smoker", "someone who eats mindfully", "someone who stays calm under pressure"]
                : ["an active person", "a reader", "a mindful person", "a writer", "someone who sleeps well", "someone who is wise with money", "a dedicated musician"]
        case .cue:
            switch d.cueType {
            case "time":
                return ["06:30", "07:00", "12:30", "18:00", "21:30"]
            case "location":
                return breaking ? ["my bed", "the couch", "the kitchen", "my desk"] : ["the gym", "my desk", "the kitchen", "the park", "the train"]
            default:
                let base = breaking
                    ? ["get into bed", "sit on the couch after dinner", "open my laptop", "pick up my phone"]
                    : ["pour my morning coffee", "brush my teeth", "get home from work", "finish lunch", "sit down at my desk", "get into bed"]
                // Stack onto habits already running — the strongest anchor there is.
                let stacked = existingActions.filter { a in !base.contains(a) && a != d.action.trimmed.lowercased() }
                return Array((stacked + base).prefix(8))
            }
        }
    }

    // MARK: Copy

    private var eyebrow: String {
        switch step {
        case .action: breaking ? "What you’ll do instead" : "Define the habit"
        case .amount: "How much"
        case .cue: "Get specific"
        case .identity: "Ground it in an identity"
        }
    }

    private var question: String {
        switch step {
        case .action: breaking ? "What will you do instead? Keep it small." : "What’s the habit? Keep it small and specific."
        case .amount: "How much, to start? This one’s optional."
        case .cue: breaking ? "When does the urge usually strike?" : "When will you do it?"
        case .identity: breaking ? "Who will you be without it?" : "Who does this habit make you?"
        }
    }

    private var help: String {
        switch step {
        case .action:
            breaking
                ? "Fighting an urge with willpower alone rarely lasts. Give it somewhere to go: a small, specific thing you’ll do in its place."
                : "Name a clear action you could picture yourself doing. Keep it to the verb — the amount comes next."
        case .amount:
            "Start smaller than feels useful. Each time you pass an Automaticity Check the amount steps up, and the sentence grows with it. Skip it if there’s no amount, like going to bed on time."
        case .cue:
            breaking
                ? "Most bad habits run off the same few cues. Name the moment, and you can plan for it or set a reminder just before."
                : "People who decide when and where they’ll act follow through far more often. Stacking onto something you already do every day is the most reliable cue of all."
        case .identity:
            "Every time you show up, you cast a vote for the kind of person you are. The aim isn’t to finish one run, it’s to become a runner."
        }
    }
}

extension View {
    /// The bordered input well the Architect's text fields sit in.
    func inputBox() -> some View {
        self.font(.ui(16))
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
    }
}

// MARK: - Form pieces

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
    /// Write the shown time into an empty field, so what you see is what's saved.
    var fillOnAppear = false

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
        }
        .onAppear { if fillOnAppear && text.isEmpty { text = "07:00" } }
    }
}
