import SwiftUI
import SwiftData

// One habit on the Launchpad — a port of client/src/components/habit/HabitCard.tsx.
// Three states: open (hold to vote / yes-no / taper count), voted, and missed.

struct HabitCardView: View {
    let item: HabitToday
    let today: String
    let weekday: Int
    /// True when viewing Tomorrow / Future: inspect details, don't log yet.
    var readOnly = false
    /// False when viewing Yesterday / Past so copy and edit windows stay accurate.
    var isActualToday = true
    /// Real current calendar date in the user's timezone (defaults to `today`).
    var actualToday: String? = nil
    /// MacHabitDetail shows HabitMomentumCard directly below, which already renders milestones.
    var showMilestones = true
    var onEdit: ((Habit) -> Void)?
    /// Called after anything is written, so the Launchpad can replan reminders.
    let onChanged: () -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts

    private enum Sheet: Identifiable {
        case goldilocks, reason(String), edit(String), check, nextPhase
        var id: String {
            switch self {
            case .goldilocks: "g"
            case .reason(let d): "r\(d)"
            case .edit(let d): "e\(d)"
            case .check: "c"
            case .nextPhase: "n"
            }
        }
    }

    @State private var failSafe = false
    @State private var sheet: Sheet?
    @State private var qty = 0
    @State private var holding = false
    @State private var holdProgress: CGFloat = 0
    @State private var confetti = 0
    @State private var voteTick = 0
    @State private var confirmPause = false
    @State private var confirmInduct = false
    /// JSON, habit uid → the day its "never miss twice" banner was waved off.
    /// On this device only; it lasts the rest of that day.
    @AppStorage("never-miss-twice-dismissed") private var bannerDismissals = "{}"

    private static let holdSeconds = 1.3

    private var h: Habit { item.habit }
    /// Habits designed with the sentence flow have an action; older ones
    /// keep their name-led header.
    private var hasSentence: Bool { h.action?.trimmed.nonEmpty != nil }

    /// "21:30" → "9:30 PM", matching the Today row.
    private static func clock(_ raw: String) -> String {
        guard let m = LocalDate.parseHHMM(raw),
              let d = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) else { return raw }
        return d.formatted(date: .omitted, time: .shortened)
    }
    private var breaking: Bool { h.kind == "break" }
    private var taper: Bool { breaking && h.breakMode == "taper" }
    private var yesNo: Bool { !taper && h.checkStyle == "yesno" }
    private var done: Bool { item.todayLog.map { $0.status != "miss" } ?? false }
    private var relapsedToday: Bool { item.todayLog?.status == "miss" }
    private var votedFailSafe: Bool { item.todayLog?.status == "failsafe" }
    private var target: String { item.phase?.targetText ?? "Do the thing" }
    /// Only breaking spells out a finish line ("Clean when …"); a build
    /// habit's sentence already says what done is.
    private var finishLine: String? { breaking ? item.phase?.definitionOfDone?.trimmed.nonEmpty : nil }
    private var reps: Int { item.completedReps }
    private var goal: Int { item.phase?.targetCount ?? 0 }
    private var checkDue: Bool { item.automaticity.eligible && item.automaticity.due }
    /// The final phase graduated and the user tapped "Later" on NextPhaseSheet.
    private var needsNextPhase: Bool { item.phase?.status == "graduated" }
    private var accent: Color { Theme.accent(for: h) }
    private var wp: WeekProgress? { item.weekProgress }
    private var editAnchorToday: String { actualToday ?? today }

    private var isRequiredToday: Bool {
        if let wp { return wp.obligatedToday }
        if case .days(let days) = Schedule(h) { return days.contains(weekday) }
        return true
    }

    /// A weekly habit with reps still to give is open, not off.
    private var isGrayedOut: Bool { wp.map { $0.remaining == 0 && !done } ?? (!isRequiredToday && !done) }
    private var danger: Bool { !readOnly && isRequiredToday && !done && item.wasPreviousMissed && !bannerDismissed }
    private var bannerDismissed: Bool { JSONText.decode([String: String].self, bannerDismissals, default: [:])[h.uid] == today }

    private func dismissBanner() {
        // Only today's entries are worth keeping.
        var m = JSONText.decode([String: String].self, bannerDismissals, default: [:]).filter { $0.value == today }
        m[h.uid] = today
        withAnimation(.easeOut(duration: 0.25)) { bannerDismissals = JSONText.encode(m) }
    }

    var body: some View {
        VStack(spacing: 0) {
            accent.frame(height: 3)
            if danger { neverMissTwice }
            header
            Theme.line.frame(height: 1)
            Group {
                if readOnly {
                    futureZone
                } else if done {
                    votedZone
                } else if relapsedToday {
                    missedZone
                } else {
                    openZone
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
            if showMilestones {
                Theme.line.frame(height: 1)
                    .padding(.horizontal, 24)
                HabitMilestonesSection(habit: h, accent: accent)
                    .padding(.horizontal, 24).padding(.vertical, 14)
            }
            cardFooter
                .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .card()
        .overlay {
            if h.isAnchor {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1.5)
            }
        }
        .opacity(isGrayedOut ? 0.6 : 1)
        .overlay { ConfettiBurst(trigger: confetti) }
        .sensoryFeedback(.success, trigger: voteTick)
        .sheet(item: $sheet) { sheetView($0).macSheet(width: 520, height: 620) }
        .confirmationDialog("Move to the Hall of Fame?", isPresented: $confirmInduct, titleVisibility: .visible) {
            Button("Induct it") {
                write { try DailyLoop.induct(h, ctx: ctx) }
                toasts.show("Into the Hall of Fame. A slot’s free for your next habit.", icon: "trophy.fill")
            }
        } message: {
            Text("It leaves Today and stops reminding you. Every vote stays on your curve, and you can bring it back from Momentum.")
        }
        .confirmationDialog("Pause this habit?", isPresented: $confirmPause, titleVisibility: .visible) {
            Button("Pause") { pause() }
        } message: {
            Text("It’ll drop off your Today list and stop reminding you until you resume it — your history stays put.")
        }
    }

    // MARK: Header

    private var anchorBadge: some View {
        Text(caps("Anchor")).font(.eyebrow).capsTracking(1.6)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Theme.accentSoft, in: Capsule())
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

    private var neverMissTwice: some View {
        VStack(spacing: 6) {
            Eyebrow("Never miss twice", color: Theme.red).frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button { dismissBanner() } label: {
                        Image(systemName: "xmark").font(.ui(11, weight: .semibold)).foregroundStyle(Theme.red.opacity(0.7))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss for today")
                }
            let plans = h.setbackPlanList.filter { !$0.obstacle.isEmpty && !$0.plan.isEmpty }
            if plans.isEmpty {
                if let onEdit {
                    Button("Make a plan for days like this") { onEdit(h) }.buttonStyle(LinkButtonStyle(color: Theme.red))
                }
            } else {
                ForEach(plans.prefix(2), id: \.self) { p in
                    Text("**Your plan:** If \(p.obstacle.trimmed.trimmingSuffix(".")), then \(p.plan.trimmed.trimmingSuffix("."))." )
                        .font(.ui(12.5)).foregroundStyle(Theme.red.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if item.previousMissNeedsReason, let d = item.previousMissDate {
                let yesterday = LocalDate.shift(today, by: -1)
                let label = d == yesterday ? "What got in the way yesterday?" : "What got in the way \(DateText.weekday(d))?"
                Button(label) { sheet = .reason(d) }.buttonStyle(LinkButtonStyle(color: Theme.red))
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
        .background(Theme.redSoft)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                HStack(spacing: 5) {
                    if breaking { Image(systemName: "shield").font(.ui(11, weight: .semibold)) }
                    Text(caps(breaking ? "Leaving behind" : hasSentence ? "Your habit" : "I am becoming")).font(.eyebrow).capsTracking(1.6)
                }
                .foregroundStyle(breaking ? accent : Theme.faint)
                if h.isAnchor { anchorBadge.padding(.leading, 8) }
                Spacer()
                if onEdit != nil {
                    Button { toggleAnchor() } label: {
                        Image(systemName: h.isAnchor ? "pin.fill" : "pin").font(.ui(13))
                            .foregroundStyle(h.isAnchor ? Theme.accent : Theme.faint)
                            .frame(width: 32, height: 32).background(Theme.panel, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(h.isAnchor ? "Stop being an anchor" : "Make this an anchor")
                }
                if let onEdit {
                    Button { onEdit(h) } label: {
                        Image(systemName: "pencil").font(.ui(13)).foregroundStyle(Theme.faint)
                            .frame(width: 32, height: 32).background(Theme.panel, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit habit")
                }
            }
            .padding(.bottom, 12)

            if hasSentence {
                // The habit as it was designed: "I will …, … so that I can become …".
                // Tapping any part opens the editor.
                HabitSentence(d: HabitDraft(h), size: 21) { _ in onEdit?(h) }
            } else {
                Text(h.title).font(.serif(21)).foregroundStyle(Theme.ink).lineLimit(3)
            }
            if let g = h.goal?.title {
                Text("→ \(g)").font(.ui(12.5, weight: .medium)).foregroundStyle(Theme.gold).padding(.top, 4)
            }
            WeekStripView(days: item.weekStrip, accent: accent, onEdit: readOnly ? nil : { sheet = .edit($0) })
            if let wp {
                Text(weekCopy(wp))
                    .font(.ui(12, weight: .medium))
                    .foregroundStyle(wp.remaining > 0 && wp.obligatedToday ? Theme.red : Theme.muted)
                    .padding(.top, 8)
            }
            if let why = h.whyText?.trimmed.nonEmpty, !done {
                quoteBar(why).padding(.top, 16)
            }
            if let cue = cueLine, !hasSentence || breaking { cueView(cue).padding(.top, 16) }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 20)
    }

    private func weekCopy(_ wp: WeekProgress) -> String {
        let target = h.timesPerWeek ?? wp.quota
        if wp.remaining == 0 { return "\(wp.hits) of \(target) this week — done." }
        if wp.obligatedToday {
            if wp.daysLeft == 1 && wp.quota == target {
                return "\(wp.hits) of \(target) — last day to make it \(target)."
            }
            return "\(wp.hits) of \(target) — \(wp.remaining) left, \(wp.daysLeft) \(wp.daysLeft == 1 ? "day" : "days") to do \(wp.remaining == 1 ? "it" : "them") in."
        }
        return "\(wp.hits) of \(target) this week — \(wp.remaining) to go, \(wp.daysLeft) \(wp.daysLeft == 1 ? "day" : "days") left."
    }

    private func quoteBar(_ text: String) -> some View {
        HStack(spacing: 12) {
            Theme.accent.opacity(0.45).frame(width: 2)
            Text(text).font(.serif(14, italic: true)).foregroundStyle(Theme.ink2).lineLimit(4)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Break habits pair the cue with the replacement swap; build habits show
    /// the cue alone.
    private var cueLine: (String, String?)? {
        var phrase: String?
        switch h.cueType {
        case "habit_stack": if let a = h.anchorRoutine?.nonEmpty { phrase = breaking ? "When I \(a)" : "After I \(a)" }
        case "time": if let t = h.cueTime?.nonEmpty.map(Self.clock) { phrase = breaking ? "Around \(t)" : "At \(t)" }
        case "location": if let l = h.cueLocation?.nonEmpty { phrase = breaking ? "At \(l)" : "When I get to \(l)" }
        default: break
        }
        guard let phrase else { return nil }
        guard breaking else { return (phrase, nil) }
        guard let response = (h.replacementAction?.nonEmpty ?? h.failSafeAction.nonEmpty) else { return nil }
        let swap = response.lowercased().replacingOccurrences(of: #"^i will\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        return (phrase, ", I’ll \(swap) instead")
    }

    private func cueView(_ cue: (String, String?)) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "bolt").font(.ui(12)).foregroundStyle(Theme.faint).padding(.top, 2)
            (Text(cue.0).fontWeight(.medium).foregroundStyle(Theme.ink) + Text(cue.1 ?? "").foregroundStyle(Theme.ink2))
                .font(.ui(13))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Action zones

    private var checkCTA: some View {
        Button { sheet = .check } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                (Text("This milestone’s ready — ") + Text("take the Automaticity Check").fontWeight(.semibold) + Text(" to unlock your next step"))
                    .font(.ui(13)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var nextPhaseCTA: some View {
        Button { sheet = .nextPhase } label: {
            HStack(spacing: 8) {
                Image(systemName: "stairs").foregroundStyle(Theme.accent)
                (Text("Phase cleared — ") + Text("choose your next step").fontWeight(.semibold) + Text(" or move to the Hall of Fame"))
                    .font(.ui(13)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var futureZone: some View {
        let line = TodayState.voteLine(action: h.action, target: target)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow("Planned for \(DateText.shortDayMonth(today))", color: Theme.faint)
                Spacer()
                Text("Phase \(item.phase?.phaseNumber ?? 1)").font(.ui(12)).foregroundStyle(Theme.faint)
            }
            .padding(.bottom, 12)
            if let m = h.healthMetric.flatMap(HealthMetric.init(rawValue:)), !breaking {
                Label(m.rule(h.healthThreshold ?? m.defaultThreshold, workoutType: h.healthWorkoutType), systemImage: "heart")
                    .font(.ui(12)).foregroundStyle(Theme.faint).padding(.bottom, 10)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(yesNo ? (h.checkQuestion?.trimmed.nonEmpty ?? target) : taper ? target : line.main)
                    .font(.ui(16.5, weight: .semibold)).foregroundStyle(Theme.ink)
                if !yesNo && !taper, let detail = line.detail {
                    Text(detail).font(.ui(14)).foregroundStyle(Theme.ink2)
                }
                Text("A look ahead — you can log this when the day comes.")
                    .font(.ui(12.5)).foregroundStyle(Theme.muted).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))

            if goal > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Tally(filled: min(reps, goal), total: goal, color: accent)
                    Text("\(min(reps, goal)) of \(goal) \(breaking ? "clean days toward breaking free" : "votes toward who you’re becoming")")
                        .font(.ui(12)).foregroundStyle(Theme.muted)
                }
                .padding(.top, 18)
            }
        }
    }

    private var cardFooter: some View {
        VStack(spacing: 4) {
            Button { confirmPause = true } label: {
                Label("Too much right now? Pause this habit", systemImage: "pause.circle").font(.ui(12))
            }
            .foregroundStyle(Theme.faint).frame(maxWidth: .infinity).padding(.top, 4)
            Button { confirmInduct = true } label: {
                Label("Mastered it? Move to Hall of Fame", systemImage: "trophy").font(.ui(12))
            }
            .foregroundStyle(Theme.faint).frame(maxWidth: .infinity).padding(.top, 4)
        }
    }

    private var votedZone: some View {
        VStack(spacing: 0) {
            Image(systemName: "checkmark").font(.ui(22, weight: .bold)).foregroundStyle(Theme.onStatus)
                .frame(width: 52, height: 52).background(Theme.green, in: Circle())
                .shadow(color: Theme.green.opacity(0.3), radius: 8, y: 6)
                .padding(.bottom, 14)
                .transition(.scale.combined(with: .opacity))
            Text(breaking ? (goal > 0 ? "Clean day #\(reps)" : "Clean day logged") : (goal > 0 ? "Vote #\(reps) cast" : "Vote cast"))
                .font(.serif(21)).foregroundStyle(Theme.ink).padding(.bottom, 6)
            if let why = h.whyText?.trimmed.nonEmpty {
                Eyebrow(breaking ? "This clean day is for" : "This vote is for")
                Text("“\(why)”").font(.serif(14.5, italic: true)).foregroundStyle(Theme.ink2)
                    .multilineTextAlignment(.center).lineLimit(4).padding(.top, 4).frame(maxWidth: 280)
                if let g = h.goal?.title {
                    Text("One step closer to: \(g)").font(.ui(12, weight: .medium)).foregroundStyle(Theme.gold)
                        .multilineTextAlignment(.center).padding(.top, 8).frame(maxWidth: 280)
                }
            } else {
                Text(doneSubtitle).font(.ui(13.5)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center).frame(maxWidth: 270)
            }
            if item.todayLog?.source == "health" {
                Label("Ticked from Apple Health", systemImage: "heart.fill")
                    .font(.ui(12, weight: .medium)).foregroundStyle(Theme.muted).padding(.top, 8)
            }

            if goal > 0 {
                VStack(spacing: 6) {
                    Tally(filled: min(reps, goal), total: goal, color: accent)
                    HStack {
                        Text("\(min(reps, goal)) of \(goal) \(breaking ? "clean days" : "votes")").font(.ui(12)).foregroundStyle(Theme.muted)
                        Spacer()
                        Button("Undo") { clear(today) }.buttonStyle(LinkButtonStyle())
                    }
                }
                .padding(.top, 18)
            } else {
                Button("Undo") { clear(today) }.buttonStyle(LinkButtonStyle()).padding(.top, 12)
            }
            if checkDue { checkCTA.padding(.top, 12) }
            else if needsNextPhase { nextPhaseCTA.padding(.top, 12) }
            if let c = h.celebration?.trimmed.nonEmpty {
                Text("🎉 \(c)").font(.ui(13)).foregroundStyle(Theme.ink2)
                    .frame(maxWidth: .infinity).padding(11).background(Theme.panel, in: RoundedRectangle(cornerRadius: 11))
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var doneSubtitle: String {
        if breaking {
            return votedFailSafe
                ? "You felt the urge and held — that resistance is the vote. Keep stacking the evidence."
                : "\(reps) clean \(reps == 1 ? "day" : "days") voting for who you’re becoming. This is who you are now — keep it going."
        }
        return votedFailSafe
            ? "Fail-safe still counts — showing up is the vote. Keep stacking the evidence."
            : "\(reps) \(reps == 1 ? "vote" : "votes") toward who you’re becoming. This is who you are now — keep stacking the evidence."
    }

    private var missedZone: some View {
        VStack(spacing: 0) {
            Image(systemName: "shield.slash").font(.ui(20, weight: .semibold)).foregroundStyle(Theme.red)
                .frame(width: 52, height: 52).background(Theme.red.opacity(0.1), in: Circle()).padding(.bottom, 14)
            Text(breaking ? "Relapse logged" : "Logged — not today").font(.serif(21)).foregroundStyle(Theme.ink).padding(.bottom, 6)
            Text(breaking
                 ? "One slip doesn’t erase your progress — your \(reps) clean \(reps == 1 ? "day" : "days") still stand. Never miss twice; tomorrow is the comeback."
                 : "An honest no is still data — your \(reps) \(reps == 1 ? "vote" : "votes") still stand. Never miss twice; tomorrow’s a fresh vote.")
                .font(.ui(13.5)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center).frame(maxWidth: 270)
            if !(item.todayLog.map(MissReasons.isExplained) ?? false) {
                Button("What got in the way?") { sheet = .reason(today) }.buttonStyle(LinkButtonStyle(color: Theme.red)).padding(.top, 10)
            }
            if checkDue { checkCTA.padding(.top, 12) }
            else if needsNextPhase { nextPhaseCTA.padding(.top, 12) }
            Button(breaking ? "Undo — that wasn’t a relapse" : "Undo — I actually did it") { clear(today) }
                .buttonStyle(LinkButtonStyle()).padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    private var openZone: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow(sectionLabel, color: failSafe ? Theme.accent : Theme.faint)
                Spacer()
                Text("Phase \(item.phase?.phaseNumber ?? 1)").font(.ui(12)).foregroundStyle(Theme.faint)
            }
            .padding(.bottom, 12)
            if let m = h.healthMetric.flatMap(HealthMetric.init(rawValue:)), !breaking {
                Label(m.rule(h.healthThreshold ?? m.defaultThreshold, workoutType: h.healthWorkoutType), systemImage: "heart")
                    .font(.ui(12)).foregroundStyle(Theme.faint).padding(.bottom, 10)
            }
            if checkDue { checkCTA.padding(.bottom, 12) }
            else if needsNextPhase { nextPhaseCTA.padding(.bottom, 12) }

            if taper { taperPanel } else if yesNo { yesNoPanel } else { holdPanel }

            if goal > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Tally(filled: min(reps, goal), total: goal, color: accent)
                    Text("\(min(reps, goal)) of \(goal) \(breaking ? "clean days toward breaking free" : "votes toward who you’re becoming")")
                        .font(.ui(12)).foregroundStyle(Theme.muted)
                }
                .padding(.top, 18)
            }

            if !taper && !yesNo {
                Toggle(isOn: $failSafe.animation()) {
                    Text(failSafe
                         ? (breaking ? "Used the 2-minute resist today. Back to full strength tomorrow." : "Fail-safe is on for today. Back to the full version tomorrow.")
                         : (breaking ? "Urge hit but you held? Log it as a resist." : "Too much today? Switch to fail-safe."))
                        .font(.ui(12.5)).foregroundStyle(Theme.ink2)
                }
                .toggleStyle(LeadingSwitch(tint: Theme.accent))
                .padding(.top, 16)
            }

            if !taper && !yesNo {
                Button(breaking
                       ? (isActualToday ? "I slipped today — log a relapse" : "Slipped — log a relapse")
                       : (isActualToday ? "Not today — log a miss" : "Didn’t happen — log a miss")) {
                    if breaking { relapse() } else { sayNo() }
                }
                .buttonStyle(LinkButtonStyle(color: Theme.faint)).frame(maxWidth: .infinity).padding(.top, 12)
            }
        }
    }

    private var sectionLabel: String {
        if failSafe { return breaking ? "Resisted · still counts" : "Fail-safe · still counts" }
        if isRequiredToday {
            if isActualToday { return breaking ? "Today’s clean day" : "Today’s vote" }
            let day = DateText.weekday(today)
            return breaking ? "\(day)’s clean day" : "\(day)’s vote"
        }
        if let wp { return wp.remaining > 0 ? (isActualToday ? "Optional today" : "Optional") : "Week complete" }
        return isActualToday ? "Not scheduled today" : "Not scheduled"
    }

    private var holdPanel: some View {
        let line = TodayState.voteLine(action: h.action, target: target)
        return VStack(alignment: .leading, spacing: 0) {
            Text(failSafe ? (h.failSafeAction.trimmed.nonEmpty ?? (breaking ? "Ride out the urge" : "Any small version")) : line.main).font(.ui(16.5, weight: .semibold)).foregroundStyle(Theme.ink).padding(.bottom, 4)
            if !failSafe, let detail = line.detail {
                Text(detail).font(.ui(14)).foregroundStyle(Theme.ink2).padding(.bottom, 4)
            }
            if failSafe {
                Text(breaking ? "Feeling the urge and holding is the vote. The 2-minute resist always counts." : "Showing up is the vote. The 2-minute version never scales away.")
                    .font(.ui(12.5)).foregroundStyle(Theme.accent).padding(.bottom, 16)
            } else if let finishLine {
                Text("Clean when \(finishLine)").font(.ui(12.5)).foregroundStyle(Theme.muted).padding(.bottom, 16)
            } else {
                Spacer().frame(height: 12)
            }
            if !failSafe, let b = h.temptationBundle?.trimmed.nonEmpty {
                Label(breaking ? "The cost: \(b)" : "Only while \(b)", systemImage: "sparkles")
                    .font(.ui(12.5)).foregroundStyle(Theme.pausedInk)
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.pausedBg, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.bottom, 16)
            }
            holdButton
        }
        .padding(18)
        .background(failSafe ? Theme.accentSoft : Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Press and hold for 1.3s — deliberate enough that a vote is never cast by
    /// a stray tap or a scroll.
    private var holdButton: some View {
        ZStack(alignment: .leading) {
            Theme.button
            GeometryReader { g in Color.white.opacity(0.15).frame(width: g.size.width * holdProgress) }
            Label(holding ? "Keep holding…" : breaking ? "Hold to log a clean day" : "Hold to cast your vote", systemImage: "target")
                .font(.ui(15, weight: .semibold)).foregroundStyle(Theme.buttonText)
                .frame(maxWidth: .infinity)
        }
        .frame(height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: Self.holdSeconds, maximumDistance: 24) {
            holding = false
            holdProgress = 0
            complete()
        } onPressingChanged: { pressing in
            holding = pressing
            if pressing {
                withAnimation(.linear(duration: Self.holdSeconds)) { holdProgress = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { holdProgress = 0 }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: holding) { _, new in new }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(breaking ? "Log a clean day" : "Cast your vote")
        .accessibilityAction { complete() }
    }

    private var yesNoPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(h.checkQuestion?.trimmed.nonEmpty ?? target).font(.ui(16.5, weight: .semibold)).foregroundStyle(Theme.ink).padding(.bottom, 4)
            if let finishLine {
                Text("Clean when \(finishLine)").font(.ui(12.5)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                Button { complete() } label: { Label("Yes", systemImage: "checkmark") }.buttonStyle(PrimaryButtonStyle())
                Button { sayNo() } label: { Label("Not this time", systemImage: "xmark") }.buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 14)
        }
        .padding(18)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    private var taperPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(target).font(.ui(16.5, weight: .semibold)).foregroundStyle(Theme.ink).padding(.bottom, 4)
            Text("Limit today: \(item.phase?.dailyLimit ?? 0). Log honestly — under the line is a vote.")
                .font(.ui(12.5)).foregroundStyle(Theme.muted).padding(.bottom, 16)
            Stepper3(value: $qty).frame(maxWidth: .infinity).padding(.bottom, 16)
            Button { logTaper() } label: { Label("Log today’s count", systemImage: "checkmark") }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(18)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        switch s {
        case .goldilocks:
            GoldilocksSheet(onRate: { rate($0) }, onClose: { sheet = nil })
        case .reason(let date):
            let existing = DailyLoop.log(on: h, date: date)
            MissReasonSheet(
                title: date == today && isActualToday ? "What got in the way?" : "What got in the way \(DateText.weekday(date))?",
                chips: MissReasons.chips(setbackPlans: h.setbackPlans),
                initialReasons: JSONText.strings(existing?.missReasons),
                initialNote: existing?.missNote ?? "",
                onSave: { reasons, note in saveReason(date, reasons, note) },
                onClose: {
                    sheet = nil
                    // Skipping yesterday's question is dealing with it, so the banner goes too.
                    if date == item.previousMissDate { dismissBanner() }
                }
            )
        case .edit(let date):
            let log = DailyLoop.log(on: h, date: date)
            EditDaySheet(
                date: date, breaking: breaking, taper: taper, dailyLimit: item.phase?.dailyLimit ?? 0,
                currentStatus: log?.status, currentQuantity: log?.quantity,
                onSetStatus: { status in
                    if write({ try DailyLoop.vote(h, status: status, date: date, today: editAnchorToday, ctx: ctx) }) {
                        // A backfilled miss deserves the same "what got in the way?".
                        sheet = status == "miss" ? .reason(date) : nil
                    }
                },
                onSetCount: { n in
                    if write({ try DailyLoop.vote(h, quantity: n, date: date, today: editAnchorToday, ctx: ctx) }) {
                        sheet = n > (item.phase?.dailyLimit ?? 0) ? .reason(date) : nil
                    }
                },
                onClear: {
                    if write({ try DailyLoop.clear(h, date: date, today: editAnchorToday, ctx: ctx) }) {
                        sheet = nil
                    }
                },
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
                    confetti += 1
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
                habitTitle: h.title, action: h.action,
                taper: taper, initialDailyLimit: max(0, (item.phase?.dailyLimit ?? 1) - 1),
                onSave: { target, count, limit in
                    if write({ try DailyLoop.addPhase(h, targetText: target, definitionOfDone: nil, targetCount: count, dailyLimit: limit, ctx: ctx) }) {
                        toasts.show("Next phase set — onward.")
                        sheet = nil
                    }
                },
                onInduct: {
                    if write({ try DailyLoop.induct(h, ctx: ctx) }) {
                        toasts.show("Into the Hall of Fame. A slot’s free for your next habit.", icon: "trophy.fill")
                        sheet = nil
                    }
                },
                onClose: { sheet = nil }
            )
        }
    }

    // MARK: Actions

    @discardableResult
    private func write(_ body: () throws -> Void) -> Bool {
        do {
            try body()
            onChanged()
            return true
        } catch {
            toasts.error(error.localizedDescription)
            return false
        }
    }

    private func complete() {
        guard !done else { return }
        var ready = false
        guard write({ ready = try DailyLoop.vote(h, status: failSafe ? "failsafe" : "target", date: isActualToday ? nil : today, today: editAnchorToday, ctx: ctx).ready }) else { return }
        voteTick += 1
        confetti += 1
        if ready { toasts.show("This habit might be on autopilot — take the Automaticity Check.", icon: "sparkles") }
        // Calibration is occasional, not per-rep admin: after a fail-safe day
        // (the target may be too big) or every 7th rep.
        if failSafe || (reps + 1) % 7 == 0 { sheet = .goldilocks }
    }

    private func rate(_ g: String) {
        write { try DailyLoop.vote(h, status: failSafe ? "failsafe" : "target", quantity: item.todayLog?.quantity, goldilocks: g, date: isActualToday ? nil : today, today: editAnchorToday, ctx: ctx) }
        sheet = nil
    }

    private func relapse() {
        guard write({ try DailyLoop.vote(h, status: "miss", date: isActualToday ? nil : today, today: editAnchorToday, ctx: ctx) }) else { return }
        toasts.show("Relapse logged. Never miss twice — tomorrow’s clean day is the comeback.", icon: "sunrise")
        sheet = .reason(today)
    }

    private func sayNo() {
        guard write({ try DailyLoop.vote(h, status: "miss", date: isActualToday ? nil : today, today: editAnchorToday, ctx: ctx) }) else { return }
        sheet = .reason(today)
    }

    private func logTaper() {
        let limit = item.phase?.dailyLimit ?? 0
        var ready = false
        guard write({ ready = try DailyLoop.vote(h, quantity: qty, date: isActualToday ? nil : today, today: editAnchorToday, ctx: ctx).ready }) else { return }
        if qty <= limit {
            voteTick += 1
            confetti += 1
            if ready { toasts.show("This habit might be on autopilot — take the Automaticity Check.", icon: "sparkles") }
            if (reps + 1) % 7 == 0 { sheet = .goldilocks }
        } else {
            sheet = .reason(today)
        }
    }

    private func clear(_ date: String) {
        write { try DailyLoop.clear(h, date: date, today: editAnchorToday, ctx: ctx) }
    }

    private func saveReason(_ date: String, _ reasons: [String], _ note: String) {
        guard write({ try DailyLoop.recordReason(h, date: date, reasons: reasons, note: note.nonEmpty, today: editAnchorToday, ctx: ctx) }) else { return }
        sheet = nil
        if date == item.previousMissDate { dismissBanner() }
        toasts.show("Noted. That’s useful data, not a verdict.", icon: "note.text")
    }

    private func pause() {
        guard write({ try DailyLoop.setPaused(h, true, ctx: ctx) }) else { return }
        toasts.show("Paused. Resume it from Today whenever you’re ready.", icon: "pause.circle")
    }
}

/// The vote tally — a tangible row of ticks, one per rep toward graduation.
struct Tally: View {
    let filled: Int
    let total: Int
    let color: Color

    var body: some View {
        GeometryReader { g in
            // Long ladders compress into a bar rather than hairline ticks.
            if total <= 60 {
                HStack(spacing: 3) {
                    ForEach(0..<total, id: \.self) { i in
                        Capsule().fill(i < filled ? color : Theme.rest)
                    }
                }
            } else {
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.rest)
                    Capsule().fill(color).frame(width: g.size.width * CGFloat(filled) / CGFloat(max(total, 1)))
                }
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("\(filled) of \(total)")
    }
}

/// A switch with its label to the right, like the web toggle.
struct LeadingSwitch: ToggleStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                Capsule().fill(configuration.isOn ? tint : Theme.rest)
                    .frame(width: 38, height: 22)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.15), radius: 1, y: 1)
                    }
                configuration.label
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .sensoryFeedback(.selection, trigger: configuration.isOn)
    }
}

extension String {
    func trimmingSuffix(_ s: String) -> String { hasSuffix(s) ? String(dropLast(s.count)) : self }
}
