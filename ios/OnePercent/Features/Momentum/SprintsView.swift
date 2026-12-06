import SwiftUI
import SwiftData

// Short-term Sprints UI:
// - ActiveSprintBanner: calm, slim progress & quick-log strip on Today/Momentum
// - SprintDetailSheet: interactive day grid + daily text journal logbook + wrap-up
// - NewSprintSheet: fast 7/14/21-day sprint creator
// - SprintsSheet: Momentum hub showing active sprint + completed chapters

struct ActiveSprintBanner: View {
    let progress: SprintProgress
    /// The day currently shown on Today (defaults to real today).
    let viewDate: String
    let isFuture: Bool
    let onOpen: (String?) -> Void
    let onToggleCustom: (String) -> Void

    private var accent: Color {
        progress.targetReached ? Theme.green : Theme.accent
    }

    var body: some View {
        let sprint = progress.sprint
        let isCustom = sprint.kind == SprintKind.custom.rawValue
        let viewDay = progress.day(on: viewDate)
        let statusLine: String = {
            if progress.targetReached { return "Target reached · finish anytime" }
            if progress.isPastEnd { return "Sprint ended · wrap up" }
            if progress.daysRemaining == 1 { return "Final day" }
            return "\(progress.daysRemaining) days left"
        }()

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Button { onOpen(viewDay?.date) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "flag.fill")
                                .font(.ui(10))
                                .foregroundStyle(accent)
                            Text(caps("Sprint · \(statusLine)"))
                                .font(.ui(10, weight: .semibold))
                                .capsTracking(1.1)
                                .foregroundStyle(progress.targetReached ? Theme.green : Theme.faint)
                                .lineLimit(1)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(sprint.title)
                                .font(.serif(17))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(progress.completedCount)/\(progress.targetDays)")
                                .font(.ui(13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Quick journal button — jumps straight to today's sprint note.
                Button {
                    onOpen(viewDay?.date ?? progress.todayDay?.date)
                } label: {
                    let hasNote = !(viewDay?.note?.isEmpty ?? true)
                    Image(systemName: hasNote ? "note.text" : "square.and.pencil")
                        .font(.ui(14, weight: .medium))
                        .foregroundStyle(hasNote ? Theme.accent : Theme.ink2)
                        .frame(width: 34, height: 34)
                        .background(Theme.panel, in: Circle())
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open sprint journal")

                // Custom sprints get a direct 1-tap check button right on Today.
                if isCustom, !isFuture, let day = viewDay {
                    Button { onToggleCustom(day.date) } label: {
                        Image(systemName: day.done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 24))
                            .foregroundStyle(day.done ? Theme.green : Theme.faint)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.done ? "Undo sprint log for this day" : "Log sprint done for this day")
                }
            }

            // Compact day-by-day pill strip across the sprint window.
            HStack(spacing: 3) {
                ForEach(progress.days) { d in
                    VStack(spacing: 2) {
                        Capsule()
                            .fill(dotFill(d))
                            .frame(height: d.isToday ? 6 : 4.5)
                            .overlay {
                                if d.isToday && !d.done {
                                    Capsule().stroke(Theme.ink.opacity(0.45), lineWidth: 1)
                                }
                            }
                        Circle()
                            .fill(d.note != nil ? Theme.gold : Color.clear)
                            .frame(width: 3, height: 3)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen(viewDay?.date) }
            .accessibilityHidden(true)

            if progress.targetReached || progress.isPastEnd {
                Button { onOpen(nil) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: progress.targetReached ? "trophy.fill" : "checkmark.circle")
                            .font(.ui(11))
                        Text(progress.targetReached ? "Target met — wrap up & claim reward" : "Sprint finished — add closing reflection")
                            .font(.ui(12, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.ui(10, weight: .bold))
                    }
                    .foregroundStyle(progress.targetReached ? Theme.green : Theme.accent)
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .card()
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20)
                .fill(accent)
                .frame(width: 3)
        }
    }

    private func dotFill(_ d: SprintDay) -> Color {
        if d.done { return accent }
        if d.isFuture { return Theme.rest.opacity(0.6) }
        return Theme.line
    }
}

// MARK: - Sprint Detail & Daily Journal Logbook

struct SprintDetailSheet: View {
    let sprint: Sprint
    let habits: [Habit]
    let today: String
    let tz: String
    var initialDate: String? = nil

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    @State private var selectedDate = ""
    @State private var noteDraft = ""
    @State private var showFinishPrompt = false
    @State private var closingDraft = ""
    @State private var confirmDelete = false
    @FocusState private var noteFocused: Bool

    private var isActive: Bool { sprint.status == "active" }
    private var isCustom: Bool { sprint.kind == SprintKind.custom.rawValue }

    var body: some View {
        let progress = Sprints.progress(for: sprint, habits: habits, today: today, tz: tz)
        let selected = progress.day(on: selectedDate) ?? progress.todayDay ?? progress.days.last
        let savedNote = selected?.note ?? ""
        let noteDirty = noteDraft.trimmed != savedNote.trimmed

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summaryCard(progress)

                    // Day-by-day grid
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Eyebrow("Days & logs", color: Theme.ink2)
                            Spacer()
                            Text("Gold dot = journal note")
                                .font(.ui(11))
                                .foregroundStyle(Theme.faint)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                            ForEach(progress.days) { d in
                                dayCell(d, selected: d.date == selected?.date) {
                                    selectDay(d)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .card()

                    // Selected day journal editor
                    if let day = selected {
                        dayJournalCard(day, noteDirty: noteDirty, progress: progress)
                    }

                    // Full chronological logbook of written notes
                    if !progress.entriesWithNotes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow("Sprint journal · \(progress.entriesWithNotes.count)", color: Theme.ink2)
                                .padding(.horizontal, 2)
                            ForEach(progress.entriesWithNotes) { entry in
                                Button { selectDay(entry) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 6) {
                                            Text("Day \(entry.dayNumber)")
                                                .font(.ui(12, weight: .semibold))
                                                .foregroundStyle(Theme.ink)
                                            Text("· \(DateText.shortDayMonth(entry.date))")
                                                .font(.ui(12))
                                                .foregroundStyle(Theme.faint)
                                            Spacer()
                                            if entry.done {
                                                Label("Done", systemImage: "checkmark.circle.fill")
                                                    .font(.ui(11, weight: .semibold))
                                                    .foregroundStyle(Theme.green)
                                            }
                                        }
                                        Text(entry.note ?? "")
                                            .font(.serif(15))
                                            .foregroundStyle(Theme.ink2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .card()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Closing reflection (on archived sprints)
                    if !isActive, let closing = sprint.closingNote?.trimmed.nonEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Eyebrow("Closing reflection", color: Theme.ink2)
                            Text(closing)
                                .font(.serif(15.5))
                                .foregroundStyle(Theme.ink)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                    }

                    // Active sprint wrap-up actions
                    if isActive {
                        VStack(spacing: 10) {
                            Button {
                                closingDraft = sprint.closingNote ?? ""
                                showFinishPrompt = true
                            } label: {
                                Label(
                                    progress.targetReached ? "Complete sprint" : "Finish sprint",
                                    systemImage: progress.targetReached ? "trophy.fill" : "flag.checkered"
                                )
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(PrimaryButtonStyle())

                            Button(role: .destructive) { confirmDelete = true } label: {
                                Text("Delete sprint")
                                    .font(.ui(13, weight: .medium))
                                    .foregroundStyle(Theme.red)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Delete from history")
                                .font(.ui(13, weight: .medium))
                                .foregroundStyle(Theme.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(Theme.bg)
            .navigationTitle(sprint.title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if noteDirty, let day = selected { saveNote(for: day.date) }
                        dismiss()
                    }
                }
            }
            .onAppear {
                let targetDate = initialDate ?? progress.todayDay?.date ?? progress.days.last?.date ?? today
                if let d = progress.day(on: targetDate) ?? progress.days.last {
                    selectedDate = d.date
                    noteDraft = d.note ?? ""
                }
            }
            .sheet(isPresented: $showFinishPrompt) {
                finishSheet(progress)
                    .presentationDetents([.medium])
                    .macSheet(width: 480, height: 360)
            }
            .confirmationDialog("Delete this sprint?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete sprint", role: .destructive) {
                    do {
                        try Sprints.delete(sprint, ctx: ctx)
                        toasts.show("Sprint deleted")
                        dismiss()
                    } catch { toasts.error(error.localizedDescription) }
                }
            } message: {
                Text("This removes the sprint and its journal notes. Your regular habit votes stay untouched.")
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func summaryCard(_ p: SprintProgress) -> some View {
        let color = p.targetReached || sprint.status == "completed" ? Theme.green : Theme.accent
        let kindLabel: String = {
            if sprint.kind == SprintKind.habit.rawValue,
               let h = habits.first(where: { $0.uid == sprint.habitUid }) {
                let name = h.action?.trimmed.nonEmpty ?? TodayState.shortName(h.title)
                return "Tracking \(name)"
            }
            return SprintKind(rawValue: sprint.kind)?.label ?? "Sprint"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(kindLabel)
                    .font(.ui(12, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
                Spacer()
                Text("\(DateText.shortMonthDay(sprint.startDate)) – \(DateText.shortMonthDay(p.endDate))")
                    .font(.ui(12))
                    .foregroundStyle(Theme.faint)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(p.completedCount)")
                    .font(.ui(32, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                Text("of \(p.targetDays) target days")
                    .font(.ui(14))
                    .foregroundStyle(Theme.ink2)
                Spacer()
                if isActive {
                    Text(p.daysRemaining == 0 ? "Ended" : "\(p.daysRemaining)d left")
                        .font(.ui(12, weight: .semibold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundStyle(color)
                        .background(color.opacity(0.12), in: Capsule())
                } else {
                    Text(sprint.status == "completed" ? "Completed" : "Ended")
                        .font(.ui(12, weight: .semibold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundStyle(color)
                        .background(color.opacity(0.12), in: Capsule())
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.rest)
                    if p.progressRatio > 0 {
                        Capsule().fill(color).frame(width: max(6, geo.size.width * p.progressRatio))
                    }
                }
            }
            .frame(height: 6)

            if let reward = sprint.reward?.trimmed.nonEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "gift").font(.ui(12)).foregroundStyle(Theme.gold)
                    Text("Reward: \(reward)").font(.ui(12.5)).foregroundStyle(Theme.ink2)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .card()
    }

    private func dayCell(_ d: SprintDay, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text("D\(d.dayNumber)")
                    .font(.ui(11, weight: selected || d.isToday ? .bold : .medium))
                    .foregroundStyle(d.done ? Theme.onStatus : (d.isFuture ? Theme.faint : Theme.ink))
                Circle()
                    .fill(d.note != nil ? (d.done ? Theme.onStatus.opacity(0.85) : Theme.gold) : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                d.done ? Theme.green : (d.isFuture ? Theme.panel.opacity(0.5) : Theme.panel),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.ink, lineWidth: 2)
                } else if d.isToday {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Day \(d.dayNumber), \(DateText.shortDayMonth(d.date)), \(d.done ? "done" : "not done")")
    }

    private func dayJournalCard(_ day: SprintDay, noteDirty: Bool, progress: SprintProgress) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Day \(day.dayNumber) · \(day.isToday ? "Today" : DateText.shortDayMonth(day.date))")
                        .font(.ui(14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    if !isCustom {
                        Text(day.done ? "Auto-logged from your votes" : (day.isFuture ? "Upcoming day" : "Auto-tracks when you vote on Today"))
                            .font(.ui(11.5))
                            .foregroundStyle(Theme.faint)
                    }
                }
                Spacer()
                if isCustom && isActive && !day.isFuture {
                    Button {
                        do {
                            let nowDone = try Sprints.toggleLog(sprint, date: day.date, ctx: ctx)
                            toasts.show(nowDone ? "Day \(day.dayNumber) logged" : "Day \(day.dayNumber) cleared")
                        } catch { toasts.error(error.localizedDescription) }
                    } label: {
                        Label(day.done ? "Done" : "Mark done", systemImage: day.done ? "checkmark.circle.fill" : "circle")
                            .font(.ui(12.5, weight: .semibold))
                            .foregroundStyle(day.done ? Theme.onStatus : Theme.ink)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(day.done ? Theme.green : Theme.panel, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if day.done {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(.ui(12, weight: .semibold))
                        .foregroundStyle(Theme.green)
                }
            }

            if !day.isFuture {
                TextField("Journal entry for Day \(day.dayNumber) — wins, urges, energy, what worked…", text: $noteDraft, axis: .vertical)
                    .font(.serif(15))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3...8)
                    .focused($noteFocused)
                    .padding(12)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))

                if noteDirty {
                    HStack {
                        Spacer()
                        Button("Save note") {
                            saveNote(for: day.date)
                            noteFocused = false
                        }
                        .font(.ui(13, weight: .semibold))
                        .foregroundStyle(Theme.buttonText)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.button, in: Capsule())
                    }
                }
            }
        }
        .padding(16)
        .card()
    }

    private func finishSheet(_ p: SprintProgress) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(p.targetReached
                     ? "You hit \(p.completedCount) of \(p.targetDays) days — well earned."
                     : "You logged \(p.completedCount) of \(p.targetDays) days. Every vote still counts.")
                    .font(.serif(17))
                    .foregroundStyle(Theme.ink)
                if let r = sprint.reward?.trimmed.nonEmpty, p.targetReached {
                    Label("Reward unlocked: \(r)", systemImage: "gift.fill")
                        .font(.ui(13.5, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                }
                TextField("Closing reflection (optional) — what worked or surprised you?", text: $closingDraft, axis: .vertical)
                    .font(.serif(15))
                    .lineLimit(3...6)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                Spacer()
                Button {
                    do {
                        try Sprints.finish(sprint, completed: p.targetReached, closingNote: closingDraft, ctx: ctx)
                        toasts.show(p.targetReached ? "Sprint completed! Saved to Momentum." : "Sprint archived to Momentum.", icon: "flag.checkered")
                        showFinishPrompt = false
                        dismiss()
                    } catch { toasts.error(error.localizedDescription) }
                } label: {
                    Text(p.targetReached ? "Complete & archive sprint" : "End & archive sprint")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(20)
            .background(Theme.bg)
            .navigationTitle("Wrap up sprint")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showFinishPrompt = false } }
            }
        }
    }

    private func selectDay(_ day: SprintDay) {
        if !selectedDate.isEmpty {
            let current = Sprints.notesMap(for: sprint)[selectedDate]?.trimmed ?? ""
            if noteDraft.trimmed != current {
                saveNote(for: selectedDate, silent: true)
            }
        }
        selectedDate = day.date
        noteDraft = day.note ?? ""
    }

    private func saveNote(for date: String, silent: Bool = false) {
        do {
            try Sprints.setNote(sprint, date: date, text: noteDraft, ctx: ctx)
            if !silent { toasts.show("Journal note saved") }
        } catch {
            toasts.error(error.localizedDescription)
        }
    }
}

// MARK: - New Sprint Creator

struct NewSprintSheet: View {
    let habits: [Habit]
    let today: String
    var onCreated: ((Sprint) -> Void)? = nil

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    @State private var kind: SprintKind = .custom
    @State private var selectedHabitUid = ""
    @State private var title = ""
    @State private var durationDays = 14
    @State private var targetDays = 12
    @State private var reward = ""

    private var liveHabits: [Habit] {
        habits.filter { $0.archivedAt == nil && $0.pausedAt == nil }
    }

    private static let customIdeas = ["No sugar", "No phone in bed", "Cold shower", "Evening walk", "No alcohol"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Track", selection: $kind) {
                        ForEach(SprintKind.allCases) { k in
                            Text(k.label).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(kind.hint)
                        .font(.ui(12))
                        .foregroundStyle(Theme.faint)
                } header: { Text("What are you focusing on?") }

                if kind == .habit {
                    Section("Habit") {
                        if liveHabits.isEmpty {
                            Text("Create an active habit first, or switch to Custom challenge.")
                                .font(.ui(13)).foregroundStyle(Theme.faint)
                        } else {
                            Picker("Habit", selection: $selectedHabitUid) {
                                ForEach(liveHabits) { h in
                                    let name = h.action?.trimmed.nonEmpty.map { $0.prefix(1).uppercased() + $0.dropFirst() }
                                        ?? TodayState.shortName(h.title)
                                    Text(name).tag(h.uid)
                                }
                            }
                        }
                    }
                }

                Section {
                    TextField(placeholder, text: $title)
                    if kind == .custom {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Self.customIdeas, id: \.self) { idea in
                                    Button(idea) { title = "\(durationDays)-day \(idea)" }
                                        .font(.ui(12, weight: .medium))
                                        .foregroundStyle(Theme.ink2)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Theme.panel, in: Capsule())
                                        .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: { Text("Sprint name") }

                Section {
                    Picker("Length", selection: $durationDays) {
                        ForEach(Sprints.presetDurations, id: \.days) { p in
                            Text(p.label).tag(p.days)
                        }
                    }
                    .pickerStyle(.segmented)
                    Stepper("Target: \(targetDays) of \(durationDays) days", value: $targetDays, in: 1...durationDays)
                } header: { Text("Finish line") } footer: {
                    Text("A forgiving target lets one messy day happen without ruining the sprint.")
                }

                Section {
                    TextField("e.g. Nice dinner, new book, massage", text: $reward)
                } header: { Text("Finish-line reward (optional)") }
            }
            .navigationTitle("Start a sprint")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { startSprint() }
                        .disabled(!canStart)
                }
            }
            .onAppear {
                if selectedHabitUid.isEmpty, let first = liveHabits.first {
                    selectedHabitUid = first.uid
                }
            }
            .onChange(of: durationDays) { _, new in
                if let preset = Sprints.presetDurations.first(where: { $0.days == new }) {
                    targetDays = preset.defaultTarget
                } else {
                    targetDays = min(targetDays, new)
                }
                refreshAutoTitle()
            }
            .onChange(of: kind) { _, _ in refreshAutoTitle() }
            .onChange(of: selectedHabitUid) { _, _ in refreshAutoTitle() }
        }
    }

    private var placeholder: String {
        switch kind {
        case .habit: "e.g. \(durationDays)-day Meditate"
        case .allHabits: "e.g. \(durationDays)-day Full Focus"
        case .custom: "e.g. \(durationDays)-day No Sugar"
        }
    }

    private var canStart: Bool {
        if kind == .habit && selectedHabitUid.isEmpty { return false }
        return !effectiveTitle.isEmpty
    }

    private var effectiveTitle: String {
        if !title.trimmed.isEmpty { return title.trimmed }
        switch kind {
        case .habit:
            guard let h = liveHabits.first(where: { $0.uid == selectedHabitUid }) else { return "" }
            let name = h.action?.trimmed.nonEmpty.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? TodayState.shortName(h.title)
            return "\(durationDays)-day \(name)"
        case .allHabits:
            return "\(durationDays)-day Clean Focus"
        case .custom:
            return ""
        }
    }

    private func refreshAutoTitle() {
        // Only auto-update when the user hasn't typed a custom title.
        guard title.trimmed.isEmpty else { return }
        if kind == .allHabits {
            title = "\(durationDays)-day Clean Focus"
        }
    }

    private func startSprint() {
        do {
            let s = try Sprints.create(
                title: effectiveTitle,
                kind: kind,
                habitUid: kind == .habit ? selectedHabitUid : nil,
                durationDays: durationDays,
                targetDays: targetDays,
                reward: reward,
                today: today,
                ctx: ctx
            )
            toasts.show("Sprint started — \(durationDays) days on the clock.", icon: "flag.fill")
            onCreated?(s)
            dismiss()
        } catch {
            toasts.error(error.localizedDescription)
        }
    }
}

// MARK: - Momentum Sprints Hub Sheet

struct SprintsSheet: View {
    let sprints: [Sprint]
    let habits: [Habit]
    let today: String
    let tz: String

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    @State private var showNew = false
    @State private var openSprint: Sprint?

    private var active: Sprint? { sprints.first { $0.status == "active" } }
    private var past: [Sprint] {
        sprints.filter { $0.status != "active" }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let active {
                        let p = Sprints.progress(for: active, habits: habits, today: today, tz: tz)
                        VStack(alignment: .leading, spacing: 8) {
                            Eyebrow("Active sprint", color: Theme.accent)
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
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow("Short-term focus", color: Theme.ink2)
                            Text("Run a 7, 14, or 21-day sprint")
                                .font(.serif(20))
                                .foregroundStyle(Theme.ink)
                            Text("Pick one habit, all your due habits, or a standalone experiment. Log daily notes along the way and keep a forgiving finish line.")
                                .font(.ui(13.5))
                                .foregroundStyle(Theme.ink2)
                            Button { showNew = true } label: {
                                Label("Start a sprint", systemImage: "flag.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .padding(.top, 4)
                        }
                        .padding(18)
                        .card()
                    }

                    if !past.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow("Completed chapters · \(past.count)", color: Theme.ink2)
                            ForEach(past) { s in
                                let p = Sprints.progress(for: s, habits: habits, today: today, tz: tz)
                                Button { openSprint = s } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(s.title)
                                                .font(.serif(16.5))
                                                .foregroundStyle(Theme.ink)
                                            Spacer()
                                            Text("\(p.completedCount)/\(p.targetDays)")
                                                .font(.ui(12, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(s.status == "completed" ? Theme.green : Theme.muted)
                                        }
                                        HStack(spacing: 6) {
                                            Text("\(DateText.shortMonthDay(s.startDate)) – \(DateText.shortMonthDay(p.endDate))")
                                            if !p.entriesWithNotes.isEmpty {
                                                Text("·")
                                                Label("\(p.entriesWithNotes.count) \(p.entriesWithNotes.count == 1 ? "note" : "notes")", systemImage: "note.text")
                                            }
                                        }
                                        .font(.ui(11.5))
                                        .foregroundStyle(Theme.faint)
                                        if let note = s.closingNote?.trimmed.nonEmpty {
                                            Text(note)
                                                .font(.serif(14, italic: true))
                                                .foregroundStyle(Theme.ink2)
                                                .lineLimit(2)
                                        }
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .card()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .background(Theme.bg)
            .navigationTitle("Sprints")
            .inlineTitle()
            .toolbar {
                if active == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("New") { showNew = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showNew) {
                NewSprintSheet(habits: habits, today: today)
                    .toasts()
                    .macSheet(width: 520, height: 560)
            }
            .sheet(item: $openSprint) { s in
                SprintDetailSheet(sprint: s, habits: habits, today: today, tz: tz)
                    .toasts()
                    .macSheet(width: 560, height: 680)
            }
        }
        .presentationDragIndicator(.visible)
    }
}
