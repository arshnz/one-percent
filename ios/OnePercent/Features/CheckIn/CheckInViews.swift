import SwiftUI
import SwiftData

// The weekly check-in — a port of CheckInCard.tsx. A compact card on the
// Launchpad; the full review opens as a sheet. The reflective AI conversation
// arrives with the AI phase; everything else is here.

struct CheckInCardView: View {
    let pack: CheckInPack
    let onChanged: () -> Void
    let onSnooze: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query private var checkIns: [CheckIn]
    @State private var open = false

    private var green: Color { Theme.green }

    var body: some View {
        HStack(spacing: 10) {
            Button { open = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.ui(15, weight: .semibold))
                        .foregroundStyle(green)
                    Text("Weekly check-in ready")
                        .font(.ui(13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text("Review →")
                        .font(.ui(12.5, weight: .semibold))
                        .foregroundStyle(green)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button("Snooze until tomorrow", systemImage: "moon.zzz", action: onSnooze)
                Button("Skip this week", systemImage: "forward") {
                    do {
                        try CheckInPack.skip(weekOf: pack.weekOf, existing: checkIns, ctx: ctx)
                        toasts.show("Skipped this week — see you Monday.")
                        onChanged()
                    } catch { toasts.error("Could not skip the check-in.") }
                }
            } label: {
                Image(systemName: "xmark").font(.ui(12, weight: .semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss the check-in")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(green.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(green.opacity(0.25)))
        .sheet(isPresented: $open) {
            CheckInSheet(pack: pack, onSaved: { open = false; onChanged() }).toasts().macSheet(width: 600, height: 760)
        }
    }
}

struct CheckInSheet: View {
    let pack: CheckInPack
    let onSaved: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts
    @Query private var checkIns: [CheckIn]
    @Query private var profiles: [Profile]

    private struct ObstacleRow: Identifiable {
        let id = UUID()
        var obstacle: String
        var plan: String
    }

    @State private var draft = CheckInPack.Draft()
    @State private var obstacleRows: [ObstacleRow] = []
    @State private var messages: [ChatMessage] = []
    @State private var saving = false
    @State private var pulling = false
    @State private var showManual = false
    @Query private var habits: [Habit]
    @Query private var goals: [Goal]
    /// "What got in the way?" sweep picks, keyed habit|date.
    @State private var sweep: [String: (reasons: [String], note: String)] = [:]
    @State private var savedMisses: Set<String> = []

    private var green: Color { Theme.green }
    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        NavigationStack {
            Form {
                if !pack.summary.isEmpty {
                    Section("This week, habit by habit") {
                        ForEach(Array(pack.summary.enumerated()), id: \.offset) { _, s in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.title).font(.ui(14, weight: .medium)).foregroundStyle(Theme.ink)
                                    if !s.redDots.isEmpty {
                                        Text("Missed: \(s.redDots.joined(separator: ", "))").font(.ui(12)).foregroundStyle(Theme.muted)
                                    }
                                }
                                Spacer()
                                Text("\(s.hits)/\(s.scheduled) \(s.scheduleType == "weekly" ? "sessions" : "days")")
                                    .font(.ui(12, weight: .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .foregroundStyle(s.hits >= s.scheduled ? green : Theme.muted)
                                    .background((s.hits >= s.scheduled ? green.opacity(0.12) : Color.black.opacity(0.06)), in: Capsule())
                            }
                        }
                    }
                }

                let misses = pack.unexplainedMisses.filter { !savedMisses.contains($0.id) }
                if !misses.isEmpty {
                    Section {
                        ForEach(misses) { m in missRow(m) }
                        let answered = misses.filter { row($0.id).reasons.count > 0 || !row($0.id).note.trimmed.isEmpty }
                        if !answered.isEmpty {
                            Button("Save \(answered.count == 1 ? "this reason" : "\(answered.count) reasons")") { saveReasons(answered) }
                        }
                    } header: {
                        Text("What got in the way?")
                    } footer: {
                        Text("A few scheduled days slipped by — naming why helps next week’s plan. Skip any you like.")
                    }
                }

                Section {
                    GuidedChatView(messages: $messages, modelName: "Companion", system: {
                        Prompts.checkinSystemWithPack(Prompts.checkinPack(habits: habits, goals: goals, now: Date(), tz: tz, compass: Compass.aiLines(ctx)))
                    }, placeholder: "Reflect honestly...")
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    if messages.contains(where: { $0.role == "user" }) && AIEngine.status.isAvailable {
                        Button { pullFromChat() } label: {
                            Label(pulling ? "Pulling into check-in…" : "Pull answers into check-in", systemImage: "sparkles")
                                .font(.ui(14, weight: .semibold))
                        }
                        .disabled(pulling)
                    }
                } header: {
                    Text("Talk it through")
                } footer: {
                    Text("Optional. Talk through your week and pull your answers into the form — or write them below.")
                }

                Section("Overall, how did the week feel?") {
                    HStack(spacing: 4) {
                        ForEach(1...10, id: \.self) { n in
                            let on = draft.rating == n
                            Button { draft.rating = on ? nil : n } label: {
                                Text("\(n)").font(.ui(14, weight: .semibold))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .foregroundStyle(on ? Theme.onStatus : Theme.ink)
                                    .background(on ? green : Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Rate week \(n) out of 10")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .sensoryFeedback(.selection, trigger: draft.rating)
                }

                Section {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showManual.toggle() }
                    } label: {
                        HStack {
                            Label(showManual ? "Hide written notes" : "Write it out yourself", systemImage: "square.and.pencil")
                                .font(.ui(14, weight: .medium))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            if filledNoteCount > 0 && !showManual {
                                Text("\(filledNoteCount) filled")
                                    .font(.ui(12, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                            }
                            Image(systemName: showManual ? "chevron.up" : "chevron.down")
                                .font(.ui(12, weight: .semibold))
                                .foregroundStyle(Theme.faint)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if showManual {
                    Section("One tiny victory") {
                        TextField("However small — it counts.", text: $draft.tinyVictory, axis: .vertical)
                    }
                    Section("What’s working") { TextField("", text: $draft.workingWell, axis: .vertical).lineLimit(2...) }
                    Section("What’s not working") { TextField("", text: $draft.notWorking, axis: .vertical).lineLimit(2...) }

                    Section {
                        ForEach($obstacleRows) { $row in
                            VStack(alignment: .leading, spacing: 6) {
                                TextField("If… the week gets busy", text: $row.obstacle)
                                TextField("…then I’ll do the 2-minute version", text: $row.plan)
                            }
                        }
                        .onDelete { obstacleRows.remove(atOffsets: $0) }
                        if obstacleRows.count < 5 {
                            Button("Add an if-then plan", systemImage: "plus") { obstacleRows.append(ObstacleRow(obstacle: "", plan: "")) }
                        }
                    } header: {
                        Text("Plans for next week’s obstacles")
                    } footer: {
                        if !pack.priorObstacles.isEmpty {
                            Text("Last time: " + pack.priorObstacles.map { "if \($0.obstacle), then \($0.plan)" }.joined(separator: "; "))
                        }
                    }

                    Section("Anything else") { TextField("", text: $draft.freeform, axis: .vertical).lineLimit(2...) }
                }

                Section {
                    Button(saving ? "Saving…" : pack.existing.map { $0.status != "skipped" } == true ? "Update this week’s check-in" : "Save this week’s check-in") { save() }
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                        .disabled(saving || !hasContent)
                }
            }
            .navigationTitle("Week of \(DateText.monthDay(pack.weekOf))")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear {
            if let e = pack.existing {
                draft = CheckInPack.Draft(e)
                obstacleRows = draft.obstacles.map { ObstacleRow(obstacle: $0.obstacle, plan: $0.plan) }
                if filledNoteCount > 0 { showManual = true }
            }
            guard messages.isEmpty else { return }
            let wins = pack.summary.filter { $0.scheduled > 0 }
            let opener = wins.isEmpty
                ? "Let's look back on your week together — an honest, no-guilt review."
                : "You showed up \(wins.reduce(0) { $0 + $1.hits }) times across \(wins.count) \(wins.count == 1 ? "habit" : "habits") this week. Let's look back together — no scores, just an honest look."
            messages = [ChatMessage(role: "model", text: "\(opener) First: overall, how did the week feel, roughly 1 to 10?")]
        }
    }

    private var filledNoteCount: Int {
        var n = 0
        if !draft.tinyVictory.trimmed.isEmpty { n += 1 }
        if !draft.workingWell.trimmed.isEmpty { n += 1 }
        if !draft.notWorking.trimmed.isEmpty { n += 1 }
        if !obstacleRows.filter({ !$0.obstacle.trimmed.isEmpty && !$0.plan.trimmed.isEmpty }).isEmpty { n += 1 }
        if !draft.freeform.trimmed.isEmpty { n += 1 }
        return n
    }

    private var hasPendingReasons: Bool {
        pack.unexplainedMisses.contains { m in
            !savedMisses.contains(m.id) && (row(m.id).reasons.count > 0 || !row(m.id).note.trimmed.isEmpty)
        }
    }

    private var hasContent: Bool {
        draft.rating != nil
            || filledNoteCount > 0
            || messages.contains(where: { $0.role == "user" })
            || hasPendingReasons
            || !savedMisses.isEmpty
    }

    private func pullFromChat() {
        pulling = true
        let transcript = AIEngine.clip(Prompts.transcript(messages, model: "COMPANION"), to: AIEngine.promptBudget)
        Task {
            do {
                let out = try await AIEngine.generate(
                    CheckInOut.self,
                    system: "Extract the user's own weekly check-in answers from this transcript. Quote their words directly; leave anything they didn't mention empty or 0.",
                    prompt: transcript
                )
                // Only fill blanks — never overwrite what the user already typed.
                if draft.rating == nil && (1...10).contains(out.rating) { draft.rating = out.rating }
                if draft.tinyVictory.trimmed.isEmpty, let v = out.tinyVictory.trimmed.nonEmpty { draft.tinyVictory = v }
                if draft.workingWell.trimmed.isEmpty, let v = out.workingWell.trimmed.nonEmpty { draft.workingWell = v }
                if draft.notWorking.trimmed.isEmpty, let v = out.notWorking.trimmed.nonEmpty { draft.notWorking = v }
                if obstacleRows.isEmpty {
                    let plans = out.obstacles.compactMap { o -> ObstacleRow? in
                        guard let ob = o.obstacle.trimmed.nonEmpty, let pl = o.plan.trimmed.nonEmpty else { return nil }
                        return ObstacleRow(obstacle: ob, plan: pl)
                    }
                    if !plans.isEmpty { obstacleRows = plans }
                }
                withAnimation { showManual = true }
                toasts.show("Pulled into your check-in — review before saving.", icon: "sparkles")
            } catch {
                toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn’t pull answers from the chat.")
            }
            pulling = false
        }
    }

    private func row(_ id: String) -> (reasons: [String], note: String) { sweep[id] ?? ([], "") }

    private func missRow(_ m: CheckInPack.UnexplainedMiss) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(m.habit.title) — \(m.weekdayName)").font(.ui(13.5, weight: .medium)).foregroundStyle(Theme.ink)
            ChipFlow(items: MissReasons.chips(setbackPlans: nil, extra: m.obstacles), label: { $0 }, isOn: { row(m.id).reasons.contains($0) }) { chip in
                var r = row(m.id)
                if let i = r.reasons.firstIndex(of: chip) { r.reasons.remove(at: i) } else if r.reasons.count < 5 { r.reasons.append(chip) }
                sweep[m.id] = r
            }
            TextField("Anything else? (optional)", text: Binding(get: { row(m.id).note }, set: { var r = row(m.id); r.note = String($0.prefix(500)); sweep[m.id] = r }))
                .font(.ui(13.5))
        }
        .padding(.vertical, 4)
    }

    private func saveReasons(_ answered: [CheckInPack.UnexplainedMiss]) {
        let today = LocalDate.today(tz: tz)
        do {
            for m in answered {
                let r = row(m.id)
                try DailyLoop.recordReason(m.habit, date: m.date, reasons: r.reasons, note: r.note.trimmed.nonEmpty, today: today, ctx: ctx)
                savedMisses.insert(m.id)
                sweep[m.id] = nil
            }
            toasts.show("Noted — that’s next week’s plan taking shape.")
        } catch { toasts.error("Could not save those reasons.") }
    }

    private func save() {
        saving = true
        Task {
            var d = draft
            d.obstacles = obstacleRows.map { SetbackPlan(obstacle: $0.obstacle, plan: $0.plan) }
            // Persist any unsaved miss reasons so nothing the user picked gets dropped.
            let pendingMisses = pack.unexplainedMisses.filter { m in
                !savedMisses.contains(m.id) && (row(m.id).reasons.count > 0 || !row(m.id).note.trimmed.isEmpty)
            }
            if !pendingMisses.isEmpty {
                let today = LocalDate.today(tz: tz)
                for m in pendingMisses {
                    let r = row(m.id)
                    try? DailyLoop.recordReason(m.habit, date: m.date, reasons: r.reasons, note: r.note.trimmed.nonEmpty, today: today, ctx: ctx)
                    savedMisses.insert(m.id)
                    sweep[m.id] = nil
                }
            }
            // Distil the conversation to two sentences the coach will remember.
            if messages.contains(where: { $0.role == "user" }) {
                let summary = try? await AIEngine.respond(
                    system: Prompts.checkinSummarySystem,
                    prompt: AIEngine.clip(Prompts.transcript(messages, model: "COMPANION"), to: AIEngine.promptBudget)
                )
                if let text = summary?.trimmed.nonEmpty { d.aiSummary = text }
            }
            do {
                try CheckInPack.save(weekOf: pack.weekOf, d, existing: checkIns, ctx: ctx)
                toasts.show("Check-in saved. See you next week.")
                onSaved()
                // Refresh the Momentum insights in the background — a bonus, so
                // a failure here never blocks or toasts.
                Task { try? await Insights.regenerate(ctx) }
            } catch { toasts.error("Could not save your check-in.") }
            saving = false
        }
    }
}
