import SwiftUI
import SwiftData

// Compact Today row for fast daily logging.
// Tap the trailing control to log immediately; tap the row body to open the
// full habit detail sheet; long-press anywhere for quick actions (fail-safe,
// miss, pin anchor, edit, pause).
struct HabitRowView: View {
    let item: HabitToday
    let today: String
    let weekday: Int
    var onOpenDetail: (Habit) -> Void
    var onEdit: ((Habit) -> Void)?
    let onVoteConfetti: () -> Void
    let onChanged: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts

    private enum Sheet: Identifiable {
        case goldilocks(Bool), reason(String), taper, check, nextPhase
        var id: String {
            switch self {
            case .goldilocks(let fs): "g-\(fs)"
            case .reason(let d): "r-\(d)"
            case .taper: "t"
            case .check: "c"
            case .nextPhase: "n"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var voteTick = 0
    @State private var confirmPause = false
    @AppStorage("never-miss-twice-dismissed") private var bannerDismissals = "{}"

    private var h: Habit { item.habit }
    private var breaking: Bool { h.kind == "break" }
    private var taper: Bool { breaking && h.breakMode == "taper" }
    private var yesNo: Bool { !taper && h.checkStyle == "yesno" }
    private var done: Bool { item.todayLog.map { $0.status != "miss" } ?? false }
    private var relapsedToday: Bool { item.todayLog?.status == "miss" }
    private var votedFailSafe: Bool { item.todayLog?.status == "failsafe" }
    private var target: String { item.phase?.targetText ?? "Do the thing" }
    private var reps: Int { item.completedReps }
    private var goal: Int { item.phase?.targetCount ?? 0 }
    private var checkDue: Bool { item.automaticity.eligible && item.automaticity.due }
    private var accent: Color { Theme.accent(for: h) }
    private var wp: WeekProgress? { item.weekProgress }

    private var isRequiredToday: Bool {
        if let wp { return wp.obligatedToday }
        if case .days(let days) = Schedule(h) { return days.contains(weekday) }
        return true
    }

    private var isGrayedOut: Bool { wp.map { $0.remaining == 0 && !done } ?? (!isRequiredToday && !done) }
    private var bannerDismissed: Bool { JSONText.decode([String: String].self, bannerDismissals, default: [:])[h.uid] == today }
    private var danger: Bool { isRequiredToday && !done && item.wasPreviousMissed && !bannerDismissed }

    var body: some View {
        HStack(spacing: 10) {
            // Left + center body: tap opens the full detail sheet.
            VStack(alignment: .leading, spacing: 4) {
                Button { onOpenDetail(h) } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(accent)
                            .frame(width: 3.5)
                            .padding(.vertical, 2)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                if h.isAnchor {
                                    Image(systemName: "pin.fill")
                                        .font(.ui(9.5, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                        .accessibilityHidden(true)
                                } else if breaking {
                                    Image(systemName: "shield.fill")
                                        .font(.ui(10))
                                        .foregroundStyle(accent)
                                        .accessibilityHidden(true)
                                }
                                headline
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                if h.healthMetric != nil {
                                    Image(systemName: "heart.fill")
                                        .font(.ui(10))
                                        .foregroundStyle(Theme.faint)
                                        .accessibilityHidden(true)
                                }
                            }

                            if action == nil || !detailInline {
                                Text(subtitle)
                                    .font(.ui(12.5))
                                    .foregroundStyle(relapsedToday ? Theme.red : Theme.muted)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            if !done, let when = whenInfo {
                                HStack(spacing: 4) {
                                    Image(systemName: when.icon)
                                        .font(.ui(10))
                                        .accessibilityHidden(true)
                                    Text(when.text)
                                        .font(.ui(11.5, weight: .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(Theme.faint)
                                .padding(.top, 1)
                            }

                            if healthHasIt {
                                HStack(spacing: 4) {
                                    Image(systemName: "heart.fill").font(.ui(9.5)).accessibilityHidden(true)
                                    Text("Apple Health says done — tick it")
                                        .font(.ui(11.5, weight: .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(Theme.green)
                            }

                            if action != nil {
                                Text(TodayState.shortName(h.title))
                                    .font(.serif(12.5).italic())
                                    .foregroundStyle(Theme.faint)
                                    .lineLimit(1)
                            }

                            if danger || (wp != nil && !done && (wp?.remaining ?? 0) > 0) {
                                HStack(spacing: 6) {
                                    if danger {
                                        pill("Never miss twice", fg: Theme.red, bg: Theme.redSoft)
                                    }
                                    if let wp, !done, wp.remaining > 0 {
                                        Text(wp.obligatedToday ? "\(wp.hits)/\(wp.quota) · due today" : "\(wp.hits)/\(wp.quota) this week")
                                            .font(.ui(10.5, weight: .medium))
                                            .foregroundStyle(wp.obligatedToday ? Theme.red : Theme.faint)
                                    }
                                }
                                .padding(.top, 2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(rowAccessibilityLabel)
                .accessibilityHint("Double-tap for habit details")
                .accessibilityActions {
                    if !done && !relapsedToday && !taper {
                        Button(breaking ? "Log 2-minute resist" : "Log fail-safe") { complete(failSafe: true) }
                    }
                    Button(h.isAnchor ? "Unpin anchor" : "Make anchor") { toggleAnchor() }
                    if let onEdit { Button("Edit habit") { onEdit(h) } }
                }

                // Separate sibling button (never nested inside the row Button) so
                // VoiceOver focuses and activates Automaticity Check cleanly.
                if checkDue {
                    Button { sheet = .check } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles").font(.ui(10)).accessibilityHidden(true)
                            Text("Automaticity Check ready")
                        }
                        .font(.ui(11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Theme.accentSoft, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 14)
                }
            }

            trailingControl
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
        .overlay {
            if h.isAnchor && !done && !isGrayedOut {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1.25)
            }
        }
        .opacity(done ? 0.72 : isGrayedOut ? 0.6 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu { contextMenuItems }
        .sensoryFeedback(.success, trigger: voteTick)
        .sheet(item: $sheet) { sheetView($0).macSheet(width: 520, height: 620) }
        .confirmationDialog("Pause this habit?", isPresented: $confirmPause, titleVisibility: .visible) {
            Button("Pause") { pause() }
        } message: {
            Text("It’ll drop off your Today list and stop reminding you until you resume it — your history stays put.")
        }
    }

    // MARK: Headline

    /// Health already shows today's line met; it's yours to tick.
    private var healthHasIt: Bool { !done && !relapsedToday && HealthHints.shared.metToday.contains(h.uid) }

    /// The verb the card leads with, when the habit has one.
    private var action: String? { h.action?.trimmed.nonEmpty }

    /// Plain "go do it" state: the target rides on the action line
    /// ("Meditate · 8 minutes"). Yes/no questions, taper caps, relapses and
    /// done states keep their own line under it.
    private var detailInline: Bool { !done && !relapsedToday && !taper && !yesNo }

    /// The target, unless it already starts with the action's verb ("Walk 15
    /// mins" under "Walk") — then the target says it all.
    private var targetRepeatsAction: Bool {
        guard let a = action?.split(separator: " ").first?.lowercased() else { return false }
        return target.lowercased().hasPrefix(a)
    }

    private var headline: Text {
        let style = { (t: Text) in t.font(.serif(16.5)).foregroundStyle(done ? Theme.muted : Theme.ink).strikethrough(done, color: Theme.faint) }
        guard let action else { return style(Text(TodayState.shortName(h.title))) }
        if detailInline && targetRepeatsAction { return style(Text(target)) }
        guard detailInline else { return style(Text(action)) }
        return style(Text(action)) + Text("  ·  \(target)").font(.ui(13)).foregroundStyle(Theme.muted)
    }

    // MARK: Subtitle, Timing & Badges

    private var rowAccessibilityLabel: String {
        var parts: [String] = []
        if h.isAnchor { parts.append("Anchor") }
        parts.append(action ?? TodayState.shortName(h.title))
        parts.append(subtitle)
        if action != nil { parts.append(TodayState.shortName(h.title)) }
        if !done, let when = whenInfo { parts.append(when.text) }
        if healthHasIt { parts.append("Apple Health says done, tick it") }
        if danger { parts.append("Never miss twice") }
        if let wp, !done, wp.remaining > 0 {
            parts.append(wp.obligatedToday ? "\(wp.hits) of \(wp.quota) this week, due today" : "\(wp.hits) of \(wp.quota) this week")
        }
        return parts.joined(separator: ", ")
    }

    /// When during the day this habit happens (cue time/routine/place, with
    /// reminder time appended or used as fallback).
    private var whenInfo: (icon: String, text: String)? {
        let reminder = h.reminderEnabled ? h.reminderTime?.trimmed.nonEmpty.map(Self.formatClock) : nil
        switch h.cueType {
        case "time":
            if let t = h.cueTime?.trimmed.nonEmpty {
                let clock = Self.formatClock(t)
                return ("clock", breaking ? "Around \(clock)" : "At \(clock)")
            }
        case "habit_stack":
            if let a = h.anchorRoutine?.trimmed.nonEmpty {
                let base = breaking ? "When I \(a)" : "After I \(a)"
                return ("repeat", reminder.map { "\(base) · \($0)" } ?? base)
            }
        case "location":
            if let l = h.cueLocation?.trimmed.nonEmpty {
                let base = breaking ? "At \(l)" : "When I get to \(l)"
                return ("mappin", reminder.map { "\(base) · \($0)" } ?? base)
            }
        default:
            break
        }
        if let reminder {
            return ("clock", "At \(reminder)")
        }
        return nil
    }

    private static func formatClock(_ raw: String) -> String {
        guard let mins = LocalDate.parseHHMM(raw) else { return raw }
        let h24 = mins / 60, m = mins % 60
        let period = h24 < 12 ? "AM" : "PM"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return m == 0 ? "\(h12) \(period)" : String(format: "%d:%02d %@", h12, m, period)
    }

    private var subtitle: String {
        if done {
            var base: String
            if votedFailSafe {
                base = breaking ? "Resisted · still counts" : "Fail-safe · still counts"
            } else if goal > 0 {
                base = breaking ? "Clean day #\(reps) of \(goal)" : "Vote #\(reps) of \(goal)"
            } else {
                base = breaking ? "Clean day #\(reps)" : "Vote #\(reps) cast"
            }
            if item.todayLog?.source == "health" { base += " · Apple Health" }
            return base
        }
        if relapsedToday {
            let needsReason = JSONText.strings(item.todayLog?.missReasons).isEmpty
            let base = breaking ? "Relapse logged" : "Not today"
            return needsReason ? "\(base) · tap to note why" : base
        }
        if taper {
            return "Limit today: \(item.phase?.dailyLimit ?? 0)"
        }
        if yesNo {
            return h.checkQuestion?.trimmed.nonEmpty ?? target
        }
        return target
    }

    private func pill(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.ui(10.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(bg, in: Capsule())
    }

    // MARK: Trailing Action Control

    @ViewBuilder private var trailingControl: some View {
        if done {
            Button { clear(today) } label: {
                Image(systemName: votedFailSafe ? "bolt.fill" : "checkmark")
                    .font(.ui(14, weight: .bold))
                    .foregroundStyle(Theme.onStatus)
                    .frame(width: 36, height: 36)
                    .background(votedFailSafe ? Theme.amber : Theme.green, in: Circle())
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel("Undo today’s vote for \(TodayState.shortName(h.title))")
        } else if relapsedToday {
            Button { clear(today) } label: {
                Image(systemName: "xmark")
                    .font(.ui(13, weight: .semibold))
                    .foregroundStyle(Theme.red)
                    .frame(width: 36, height: 36)
                    .background(Theme.redSoft, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.red.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel("Undo missed day")
        } else if taper {
            Button { sheet = .taper } label: {
                Text("Log #")
                    .font(.ui(12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(Theme.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .accessibilityLabel("Log today’s count")
        } else if yesNo {
            HStack(spacing: 0) {
                Button { logMiss() } label: {
                    Image(systemName: "xmark")
                        .font(.ui(12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 34, height: 34)
                        .background(Theme.panel, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Not this time")

                Button { complete(failSafe: false) } label: {
                    Image(systemName: "checkmark")
                        .font(.ui(13, weight: .bold))
                        .foregroundStyle(Theme.buttonText)
                        .frame(width: 36, height: 36)
                        .background(Theme.button, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Yes")
            }
        } else {
            Button { complete(failSafe: false) } label: {
                Circle()
                    .strokeBorder(danger ? Theme.red : Theme.faint.opacity(0.85), lineWidth: 2)
                    .frame(width: 34, height: 34)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(breaking ? "Log a clean day" : "Cast your vote")
        }
    }

    // MARK: Context Menu

    @ViewBuilder private var contextMenuItems: some View {
        Button { onOpenDetail(h) } label: {
            Label("Open Details", systemImage: "info.circle")
        }
        if !done && !relapsedToday {
            if !taper {
                Button { complete(failSafe: true) } label: {
                    Label(breaking ? "Log 2-min Resist" : "Log Fail-Safe (2-min)", systemImage: "bolt.fill")
                }
                Button { logMiss() } label: {
                    Label(breaking ? "Log Relapse" : "Log Miss", systemImage: "xmark.circle")
                }
            } else {
                Button { sheet = .taper } label: {
                    Label("Log Today’s Count", systemImage: "number.circle")
                }
            }
        } else {
            Button { clear(today) } label: {
                Label("Undo Today", systemImage: "arrow.uturn.backward")
            }
        }
        Divider()
        Button { toggleAnchor() } label: {
            Label(h.isAnchor ? "Unpin Anchor" : "Make Anchor", systemImage: h.isAnchor ? "pin.slash" : "pin")
        }
        if let onEdit {
            Button { onEdit(h) } label: {
                Label("Edit Habit", systemImage: "pencil")
            }
        }
        Button(role: .destructive) { confirmPause = true } label: {
            Label("Pause Habit", systemImage: "pause.circle")
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        switch s {
        case .goldilocks(let wasFailSafe):
            GoldilocksSheet(onRate: { rate($0, failSafe: wasFailSafe) }, onClose: { sheet = nil })
        case .reason(let date):
            MissReasonSheet(
                title: date == today ? "What got in the way?" : "What got in the way \(DateText.weekday(date))?",
                chips: MissReasons.chips(setbackPlans: h.setbackPlans),
                onSave: { reasons, note in saveReason(date, reasons, note) },
                onClose: { sheet = nil }
            )
        case .taper:
            TaperCountSheet(
                title: TodayState.shortName(h.title),
                dailyLimit: item.phase?.dailyLimit ?? 0,
                onLog: { qty in logTaper(qty) },
                onClose: { sheet = nil }
            )
        case .check:
            AutomaticityCheckSheet(
                habitTitle: h.title,
                onSubmit: { scores in
                    do { return try DailyLoop.submitCheck(h, scores: scores, ctx: ctx) } catch {
                        toasts.error(error.localizedDescription)
                        return nil
                    }
                },
                onPassed: { advanced in
                    onVoteConfetti()
                    onChanged()
                    if advanced {
                        sheet = nil
                        toasts.show("Phase cleared — your next step is now live.", icon: "stairs")
                    } else {
                        sheet = .nextPhase
                    }
                },
                onClose: { sheet = nil; onChanged() }
            )
        case .nextPhase:
            NextPhaseSheet(
                habitTitle: h.title, nextPhaseNumber: (item.phase?.phaseNumber ?? 1) + 1,
                onSave: { target, done, count in
                    write { try DailyLoop.addPhase(h, targetText: target, definitionOfDone: done, targetCount: count, ctx: ctx) }
                    toasts.show("Next phase set — onward.")
                    sheet = nil
                },
                onClose: { sheet = nil }
            )
        }
    }

    // MARK: Actions

    private func write(_ body: () throws -> Void) {
        do {
            try body()
            onChanged()
        } catch {
            toasts.error(error.localizedDescription)
        }
    }

    private func complete(failSafe: Bool) {
        guard !done else { return }
        var ready = false
        write { ready = try DailyLoop.vote(h, status: failSafe ? "failsafe" : "target", today: today, ctx: ctx).ready }
        voteTick += 1
        onVoteConfetti()
        if ready {
            toasts.show("This habit might be on autopilot — take the Automaticity Check.", icon: "sparkles")
        } else if failSafe {
            toasts.show(breaking ? "Resisted — still counts." : "Fail-safe logged — showing up is the vote.", icon: "bolt.fill")
        } else {
            let n = reps + 1
            toasts.show(breaking ? "Clean day #\(n) logged." : "Vote #\(n) cast.", icon: "checkmark.circle.fill")
        }
        if failSafe || (reps + 1) % 7 == 0 { sheet = .goldilocks(failSafe) }
    }

    private func rate(_ g: String, failSafe: Bool) {
        write { try DailyLoop.vote(h, status: failSafe ? "failsafe" : "target", goldilocks: g, today: today, ctx: ctx) }
        sheet = nil
    }

    private func logMiss() {
        write { try DailyLoop.vote(h, status: "miss", today: today, ctx: ctx) }
        if breaking {
            toasts.show("Relapse logged. Never miss twice — tomorrow’s the comeback.", icon: "sunrise")
        }
        sheet = .reason(today)
    }

    private func logTaper(_ qty: Int) {
        let limit = item.phase?.dailyLimit ?? 0
        write { try DailyLoop.vote(h, quantity: qty, today: today, ctx: ctx) }
        sheet = nil
        if qty <= limit {
            voteTick += 1
            onVoteConfetti()
            toasts.show("Under the line — vote cast.", icon: "checkmark.circle.fill")
            if (reps + 1) % 7 == 0 { sheet = .goldilocks(false) }
        } else {
            sheet = .reason(today)
        }
    }

    private func clear(_ date: String) {
        write { try DailyLoop.clear(h, date: date, today: today, ctx: ctx) }
        toasts.show("Vote undone.")
    }

    private func saveReason(_ date: String, _ reasons: [String], _ note: String) {
        write { try DailyLoop.recordReason(h, date: date, reasons: reasons, note: note.nonEmpty, today: today, ctx: ctx) }
        sheet = nil
        toasts.show("Noted. That’s useful data, not a verdict.", icon: "note.text")
    }

    private func toggleAnchor() {
        do {
            switch try DailyLoop.setAnchor(h, !h.isAnchor, ctx: ctx) {
            case .set: toasts.show("Anchored. This one holds, even on the worst days.", icon: "pin.fill")
            case .cleared: toasts.show("No longer an anchor.")
            case .full(let n): toasts.show("You already have \(n) \(n == 1 ? "anchor" : "anchors"). Unpin one first, or raise the limit in Settings.", icon: "pin")
            }
            onChanged()
        } catch { toasts.error("Could not update this habit") }
    }

    private func pause() {
        write { try DailyLoop.setPaused(h, true, ctx: ctx) }
        toasts.show("Paused. Resume it from Today whenever you’re ready.", icon: "pause.circle")
    }
}

// MARK: - Detail Sheet

/// Full habit view presented when tapping a compact row on Today.
/// Reuses HabitCardView so every reflection cue, 7-day strip, fail-safe switch,
/// setback plan, tally, and sub-sheet stays in one source of truth.
struct HabitDetailSheet: View {
    let habitUid: String
    let tz: String
    let onEdit: (Habit) -> Void
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var phases: [Phase]
    @State private var now = Date()

    var body: some View {
        let _ = (logs.count, phases.map(\.status))
        let payload = TodayState.build(habits, now: now, tz: tz)
        let item = payload.habits.first { $0.habit.uid == habitUid }

        NavigationStack {
            Group {
                if let item {
                    ScrollView {
                        HabitCardView(
                            item: item,
                            today: payload.date,
                            weekday: payload.weekday,
                            onEdit: { h in
                                dismiss()
                                onEdit(h)
                            },
                            onChanged: {
                                now = Date()
                                onChanged()
                            }
                        )
                        .padding(16)
                        .padding(.bottom, 24)
                    }
                    .background(Theme.bg)
                } else {
                    Color.clear.onAppear { dismiss() }
                }
            }
            .navigationTitle(item.map { TodayState.shortName($0.habit.title) } ?? "Habit")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
