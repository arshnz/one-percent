import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

// Compact Today row for daily logging.
// Press and hold anywhere on an open card to cast the vote — the card fills
// from the left and the ring closes; a quick tap opens the habit's detail
// sheet (fail-safe, miss, edit, pause live there). Yes/no, taper, done and
// missed cards keep their buttons and the long-press quick menu.
struct HabitRowView: View {
    let item: HabitToday
    /// The day this row logs against — today, or an earlier day picked on Today.
    let today: String
    let weekday: Int
    /// A future day: show what's planned, but nothing can be logged yet.
    var readOnly = false
    /// False when Today is showing another day, so copy says "due", not "due today".
    var isActualToday = true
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
    @State private var holding = false
    @State private var holdProgress: CGFloat = 0
    /// When the current press began. Letting go of a hold early also fires the
    /// tap gesture, so a press longer than a quick tap mustn't open details.
    @State private var pressStart: Date?
    @State private var ignoreTapUntil = Date.distantPast
    /// The ticks that speed up under the thumb while holding.
    @State private var buildUp: Task<Void, Never>?
    /// Short delay so quick taps and scrolls don't flash the fill bar or fire haptics.
    @State private var holdDelay: Task<Void, Never>?
    /// The beat between the fill completing and the card moving to Done:
    /// the fill flashes and the ring pops into a check.
    @State private var landed = false
    /// Horizontal swipe-left state for quick "Not today".
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeRevealed = false
    @State private var swipingHorizontally: Bool? = nil
    @State private var swipeArmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Long enough that a vote is never cast by accident, short enough to
    /// feel like a squeeze rather than a wait.
    private static let holdSeconds = 1.0
    private static let revealWidth: CGFloat = 104
    private static let fullSwipeThreshold: CGFloat = 136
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
    /// The final phase graduated and the user tapped "Later" on NextPhaseSheet.
    private var needsNextPhase: Bool { item.phase?.status == "graduated" }
    private var accent: Color { Theme.accent(for: h) }
    private var wp: WeekProgress? { item.weekProgress }

    private var isRequiredToday: Bool {
        if let wp { return wp.obligatedToday }
        if case .days(let days) = Schedule(h) { return days.contains(weekday) }
        return true
    }

    /// The plain "go do it" card: hold anywhere to cast the vote. Yes/no,
    /// taper, done and missed cards keep their buttons and the quick menu.
    private var holdable: Bool { !readOnly && !done && !relapsedToday && !taper && !yesNo }
    /// Any open, unlogged habit can be swiped left to mark "Not today".
    private var swipeable: Bool { !readOnly && !done && !relapsedToday }

    private var isGrayedOut: Bool { wp.map { $0.remaining == 0 && !done } ?? (!isRequiredToday && !done) }
    private var bannerDismissed: Bool { JSONText.decode([String: String].self, bannerDismissals, default: [:])[h.uid] == today }
    private var danger: Bool { !readOnly && isRequiredToday && !done && item.wasPreviousMissed && !bannerDismissed }

    var body: some View {
        ZStack(alignment: .trailing) {
            if swipeable && swipeOffset < -1 {
                swipeNotTodayTray
            }
            cardContent
                .offset(x: swipeOffset)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
        .simultaneousGesture(swipeNotTodayGesture)
        .onDisappear {
            cancelHold()
        }
        .modifier(QuickMenu(enabled: !holdable && !readOnly) { contextMenuItems })
        .sensoryFeedback(.success, trigger: voteTick)
        .sheet(item: $sheet) { sheetView($0).macSheet(width: 520, height: 620) }
        .confirmationDialog("Pause this habit?", isPresented: $confirmPause, titleVisibility: .visible) {
            Button("Pause") { pause() }
        } message: {
            Text("It’ll drop off your Today list and stop reminding you until you resume it — your history stays put.")
        }
    }

    private var cardContent: some View {
        HStack(spacing: 10) {
            // Left + center body: tap opens the full detail sheet.
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(accent)
                            .frame(width: 3.5)
                            .padding(.vertical, 2)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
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
                            }

                            if let who = identityLine {
                                Text("So that I can become \(who).")
                                    .font(.serif(14.5, italic: true))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            if action == nil || !detailInline {
                                Text(subtitle)
                                    .font(.ui(12.5))
                                    .foregroundStyle(relapsedToday ? Theme.red : Theme.muted)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            if danger {
                                pill("Never miss twice", fg: Theme.red, bg: Theme.redSoft)
                                    .padding(.top, 2)
                            }

                            if !done && hasMetaRow {
                                metaRow
                                    .padding(.top, 1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(rowAccessibilityLabel)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Double-tap for habit details")
                .accessibilityAction { onOpenDetail(h) }
                .accessibilityActions {
                    if holdable {
                        Button(breaking ? "Log a clean day" : "Cast your vote") { complete(failSafe: false) }
                    }
                    if !readOnly && !done && !relapsedToday && !taper {
                        Button(breaking ? "Log 2-minute resist" : "Log fail-safe") { complete(failSafe: true) }
                    }
                    if swipeable {
                        Button(isActualToday ? "Not today" : "Not this day") { triggerQuickNotToday() }
                    }
                    Button(h.isAnchor ? "Unpin anchor" : "Make anchor") { toggleAnchor() }
                    if let onEdit { Button("Edit habit") { onEdit(h) } }
                }

                // Separate sibling button (never nested inside the row Button) so
                // VoiceOver focuses and activates Automaticity Check cleanly.
                if checkDue && !readOnly {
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
                } else if needsNextPhase && !readOnly {
                    Button { sheet = .nextPhase } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stairs").font(.ui(10)).accessibilityHidden(true)
                            Text("Choose next step")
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
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 16)
        .background {
            // The hold fills the card from the left in the habit's colour.
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack(alignment: .leading) {
                Theme.card
                GeometryReader { g in
                    accent.opacity(landed ? 0.5 : 0.28)
                        .frame(width: g.size.width * holdProgress)
                }
            }
            .clipShape(shape)
        }
        .overlay {
            if h.isAnchor && !done && !isGrayedOut {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1.25)
            }
        }
        .opacity(done || relapsedToday ? 0.72 : isGrayedOut ? 0.6 : 1)
        .scaleEffect(holding ? 0.985 : landed && !reduceMotion ? 1.015 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: holding)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            if swipeRevealed {
                closeSwipe()
                return
            }
            guard Date() >= ignoreTapUntil else { return }
            onOpenDetail(h)
        }
        .onLongPressGesture(minimumDuration: Self.holdSeconds, maximumDistance: 24) {
            guard holdable, !landed, !swipeRevealed, swipeOffset == 0 else { return }
            land()
        } onPressingChanged: { pressing in
            if pressing {
                pressStart = Date()
            } else if let start = pressStart {
                if Date().timeIntervalSince(start) > 0.3 { ignoreTapUntil = Date().addingTimeInterval(0.4) }
                pressStart = nil
            }
            guard holdable, !landed, !swipeRevealed, swipeOffset == 0 else { return }
            if pressing {
                holdDelay?.cancel()
                holdDelay = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.15))
                    guard !Task.isCancelled, !landed, swipeOffset == 0 else { return }
                    holding = true
                    withAnimation(.linear(duration: max(0.2, Self.holdSeconds - 0.15))) { holdProgress = 1 }
                    buildUp = HoldHaptics.buildUp(over: max(0.2, Self.holdSeconds - 0.15))
                }
            } else {
                cancelHold()
            }
        }
    }

    // MARK: Headline

    /// The verb the card leads with, when the habit has one.
    private var action: String? { h.action?.trimmed.nonEmpty }

    /// Plain "go do it" state: the target rides on the action line
    /// ("Meditate · 8 minutes"). Yes/no questions, taper caps, relapses and
    /// done states keep their own line under it.
    private var detailInline: Bool { !done && !relapsedToday && !taper && !yesNo }

    /// Open cards read as the first half of the habit sentence:
    /// "Meditate for 8 minutes, after I brush my teeth". The identity half
    /// lives in the detail sheet.
    private var sentenceHeadline: Bool { action != nil && detailInline }

    /// The sentence's second half on open cards: "So that I can become …".
    private var identityLine: String? {
        sentenceHeadline ? HabitSentence.identityText(h.title) : nil
    }

    /// The cue, phrased to follow the action in a sentence.
    private var cuePhrase: String? {
        switch h.cueType {
        case "time": return h.cueTime?.trimmed.nonEmpty.map { (breaking ? "around " : "at ") + Self.formatClock($0) }
        case "habit_stack": return h.anchorRoutine?.trimmed.nonEmpty.map { (breaking ? "when I " : "after I ") + $0 }
        case "location": return h.cueLocation?.trimmed.nonEmpty.map { (breaking ? "at " : "when I get to ") + $0 }
        default: return nil
        }
    }

    private var headline: Text {
        let style = { (t: Text) in t.font(.serif(16.5)).foregroundStyle(done ? Theme.muted : Theme.ink).strikethrough(done, color: Theme.faint) }
        guard action != nil else { return style(Text(TodayState.shortName(h.title))) }
        if sentenceHeadline {
            let line = TodayState.voteLine(action: action, target: target)
            let what = line.main + (TodayState.amountPhrase(line.detail) ?? "")
            var t = Text(what).font(.serif(16.5)).fontWeight(.semibold).foregroundStyle(Theme.ink)
            if let cue = cuePhrase {
                t = t + Text(", \(cue)").font(.serif(16.5)).foregroundStyle(Theme.ink2)
            }
            if identityLine != nil { t = t + Text(".").font(.serif(16.5)).foregroundStyle(Theme.ink2) }
            return t
        }
        return style(Text(TodayState.voteLine(action: action, target: "").main))
    }

    // MARK: Subtitle, Timing & Badges

    private var rowAccessibilityLabel: String {
        var parts: [String] = []
        if h.isAnchor { parts.append("Anchor") }
        if sentenceHeadline {
            let line = TodayState.voteLine(action: action, target: target)
            parts.append(line.main + (TodayState.amountPhrase(line.detail) ?? "") + (cuePhrase.map { ", \($0)" } ?? ""))
            if let who = identityLine { parts.append("so that I can become \(who)") }
        } else {
            parts.append(action ?? TodayState.shortName(h.title))
        }
        parts.append(subtitle)
        if !done, let when = whenInfo {
            parts.append(sentenceHeadline ? "Reminder \(when.text)" : when.text)
        }
        if !done && h.healthMetric != nil { parts.append("Linked to Apple Health") }
        if danger { parts.append("Never miss twice") }
        if let wp, !done, wp.remaining > 0 {
            let weeklyTarget = h.timesPerWeek ?? wp.quota
            parts.append(wp.obligatedToday ? "\(wp.hits) of \(weeklyTarget) this week, due\(isActualToday ? " today" : "")" : "\(wp.hits) of \(weeklyTarget) this week")
        }
        return parts.joined(separator: ", ")
    }

    private var hasWeeklyMeta: Bool {
        if let wp, wp.remaining > 0 { return true }
        return false
    }

    private var hasMetaRow: Bool {
        hasWeeklyMeta || whenInfo != nil || h.healthMetric != nil
    }

    /// Single consistent metadata row under open cards: weekly progress,
    /// reminder/cue time, and Apple Health link on one baseline.
    private var metaRow: some View {
        let showQuota = hasWeeklyMeta
        let when = whenInfo
        let showHealth = h.healthMetric != nil
        return HStack(spacing: 6) {
            if let wp, showQuota {
                let weeklyTarget = h.timesPerWeek ?? wp.quota
                Text(wp.obligatedToday ? "\(wp.hits)/\(weeklyTarget) · due\(isActualToday ? " today" : "")" : "\(wp.hits)/\(weeklyTarget) this week")
                    .foregroundStyle(wp.obligatedToday ? Theme.red : Theme.faint)
                    .lineLimit(1)
            }
            if let when {
                if showQuota { Text("·").foregroundStyle(Theme.faint).accessibilityHidden(true) }
                HStack(spacing: 4) {
                    Image(systemName: when.icon)
                        .font(.ui(10))
                        .accessibilityHidden(true)
                    Text(when.text)
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.faint)
            }
            if showHealth {
                if showQuota || when != nil { Text("·").foregroundStyle(Theme.faint).accessibilityHidden(true) }
                HStack(spacing: 3) {
                    Image(systemName: "heart.fill")
                        .font(.ui(9.5))
                        .accessibilityHidden(true)
                    Text("Health")
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.faint)
            }
        }
        .font(.ui(11.5, weight: .medium))
    }

    /// When during the day this habit happens (cue time/routine/place, with
    /// reminder time appended or used as fallback).
    private var whenInfo: (icon: String, text: String)? {
        let reminder = h.reminderEnabled ? h.reminderTime?.trimmed.nonEmpty.map(Self.formatClock) : nil
        // The sentence headline already says when; show the reminder consistently whenever enabled.
        if sentenceHeadline {
            guard let reminder else { return nil }
            return ("bell", reminder)
        }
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
            let needsReason = !(item.todayLog.map(MissReasons.isExplained) ?? false)
            let base = breaking ? "Relapse logged" : (isActualToday ? "Not today" : "Not this day")
            return needsReason ? "\(base) · tap to note why" : base
        }
        if taper {
            return isActualToday ? "Limit today: \(item.phase?.dailyLimit ?? 0)" : "Limit: \(item.phase?.dailyLimit ?? 0)"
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
        if readOnly {
            Circle()
                .strokeBorder(Theme.faint.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: 34, height: 34)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        } else if done {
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
            // Not a button any more: the whole card is held. The ring fills
            // alongside the card so the thumb sees it too.
            ZStack {
                Circle()
                    .strokeBorder(danger ? Theme.red : Theme.faint.opacity(0.85), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: holdProgress)
                    .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1)
                if landed {
                    Circle()
                        .fill(accent)
                        .overlay {
                            Image(systemName: "checkmark")
                                .font(.ui(14, weight: .bold))
                                .foregroundStyle(Theme.onStatus)
                        }
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .frame(width: 34, height: 34)
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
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
                    Label(breaking ? "Log Relapse" : (isActualToday ? "Not Today" : "Not This Day"), systemImage: "xmark.circle")
                }
            } else {
                Button { sheet = .taper } label: {
                    Label(isActualToday ? "Log Today’s Count" : "Log Count", systemImage: "number.circle")
                }
            }
        } else {
            Button { clear(today) } label: {
                Label(isActualToday ? "Undo Today" : "Undo", systemImage: "arrow.uturn.backward")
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
            let existing = DailyLoop.log(on: h, date: date)
            MissReasonSheet(
                title: date == today && isActualToday ? "What got in the way?" : "What got in the way \(DateText.weekday(date))?",
                chips: MissReasons.chips(setbackPlans: h.setbackPlans),
                initialReasons: JSONText.strings(existing?.missReasons),
                initialNote: existing?.missNote ?? "",
                onSave: { reasons, note in saveReason(date, reasons, note) },
                onClose: { sheet = nil }
            )
        case .taper:
            TaperCountSheet(
                title: TodayState.shortName(h.title),
                dailyLimit: item.phase?.dailyLimit ?? 0,
                isActualToday: isActualToday,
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

    // MARK: Swipe-left "Not today"

    private var swipeNotTodayTray: some View {
        let armed = swipeArmed
        return HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                triggerQuickNotToday()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.ui(18, weight: .semibold))
                    Text(isActualToday ? "Not today" : "Not this day")
                        .font(.ui(11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(armed ? Theme.onStatus : Theme.red)
                .frame(width: Self.revealWidth)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isActualToday ? "Mark not today" : "Mark not this day")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(armed ? Theme.red : Theme.redSoft)
        .animation(.easeOut(duration: 0.14), value: armed)
    }

    private var swipeNotTodayGesture: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onChanged { value in
                guard swipeable else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if swipingHorizontally == nil {
                    if abs(dx) > abs(dy) * 1.35 && (dx < 0 || swipeRevealed) {
                        swipingHorizontally = true
                    } else if abs(dy) > 10 || abs(dx) > 10 {
                        swipingHorizontally = false
                    }
                }
                guard swipingHorizontally == true else { return }
                cancelHold()
                ignoreTapUntil = Date().addingTimeInterval(0.35)
                let base: CGFloat = swipeRevealed ? -Self.revealWidth : 0
                let raw = base + dx
                let next: CGFloat
                if raw >= 0 {
                    next = 0
                } else if raw >= -Self.fullSwipeThreshold {
                    next = raw
                } else {
                    next = -Self.fullSwipeThreshold + (raw + Self.fullSwipeThreshold) * 0.35
                }
                let crossed = next <= -Self.fullSwipeThreshold
                if crossed != swipeArmed {
                    swipeArmed = crossed
                    #if canImport(UIKit)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                }
                swipeOffset = next
            }
            .onEnded { value in
                let wasHorizontal = swipingHorizontally == true
                swipingHorizontally = nil
                guard swipeable, wasHorizontal else {
                    swipeArmed = false
                    return
                }
                let fastFlick = value.predictedEndTranslation.width <= -180 && swipeOffset <= -55
                if swipeOffset <= -Self.fullSwipeThreshold || fastFlick {
                    triggerQuickNotToday()
                } else if swipeOffset <= -48 {
                    swipeArmed = false
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        swipeOffset = -Self.revealWidth
                        swipeRevealed = true
                    }
                } else {
                    closeSwipe()
                }
            }
    }

    private func cancelHold() {
        holdDelay?.cancel()
        holdDelay = nil
        holding = false
        buildUp?.cancel()
        buildUp = nil
        if holdProgress != 0 {
            withAnimation(.easeOut(duration: 0.16)) { holdProgress = 0 }
        }
    }

    private func closeSwipe() {
        swipeArmed = false
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            swipeOffset = 0
            swipeRevealed = false
        }
    }

    private func triggerQuickNotToday() {
        swipeArmed = false
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            swipeOffset = 0
            swipeRevealed = false
            _ = write({ try DailyLoop.vote(h, status: "miss", today: today, ctx: ctx) })
        }
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        if breaking {
            toasts.show("Marked not today — tomorrow’s a fresh vote.", icon: "sunrise")
        } else {
            toasts.show(
                isActualToday ? "Marked not today. Open “Not today” below to undo." : "Marked not this day.",
                icon: "xmark.circle"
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

    /// The hold finished: thump, flash the fill, pop the ring into a check,
    /// then let the card settle into Done.
    private func land() {
        buildUp?.cancel()
        buildUp = nil
        holding = false
        HoldHaptics.thump()
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.5)) { landed = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.3 : 0.55))
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
                complete(failSafe: false, haptic: false)
            }
            landed = false
            holdProgress = 0
        }
    }

    private func complete(failSafe: Bool, haptic: Bool = true) {
        guard !done else { return }
        var ready = false
        guard write({ ready = try DailyLoop.vote(h, status: failSafe ? "failsafe" : "target", today: today, ctx: ctx).ready }) else { return }
        if haptic { voteTick += 1 }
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
        write { try DailyLoop.vote(h, status: failSafe ? "failsafe" : "target", quantity: item.todayLog?.quantity, goldilocks: g, today: today, ctx: ctx) }
        sheet = nil
    }

    private func logMiss() {
        guard write({ try DailyLoop.vote(h, status: "miss", today: today, ctx: ctx) }) else { return }
        if breaking {
            toasts.show("Relapse logged. Never miss twice — tomorrow’s the comeback.", icon: "sunrise")
        }
        sheet = .reason(today)
    }

    private func logTaper(_ qty: Int) {
        let limit = item.phase?.dailyLimit ?? 0
        var ready = false
        guard write({ ready = try DailyLoop.vote(h, quantity: qty, today: today, ctx: ctx).ready }) else { return }
        sheet = nil
        if qty <= limit {
            voteTick += 1
            onVoteConfetti()
            if ready {
                toasts.show("This habit might be on autopilot — take the Automaticity Check.", icon: "sparkles")
            } else {
                toasts.show("Under the line — vote cast.", icon: "checkmark.circle.fill")
            }
            if (reps + 1) % 7 == 0 { sheet = .goldilocks(false) }
        } else {
            sheet = .reason(today)
        }
    }

    private func clear(_ date: String) {
        guard write({ try DailyLoop.clear(h, date: date, today: today, ctx: ctx) }) else { return }
        toasts.show("Vote undone.")
    }

    private func saveReason(_ date: String, _ reasons: [String], _ note: String) {
        guard write({ try DailyLoop.recordReason(h, date: date, reasons: reasons, note: note.nonEmpty, today: today, ctx: ctx) }) else { return }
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
        guard write({ try DailyLoop.setPaused(h, true, ctx: ctx) }) else { return }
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
    var dayOffset = 0
    var readOnly = false
    let onEdit: (Habit) -> Void
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var logs: [HabitLog]
    @Query private var phases: [Phase]
    @State private var now = Date()

    var body: some View {
        let _ = (logs.count, phases.map(\.status))
        let actualToday = LocalDate.of(now, tz: tz)
        let viewDate = LocalDate.shift(actualToday, by: dayOffset)
        let viewNow = dayOffset == 0 ? now : LaunchpadView.noonDate(for: viewDate, tz: tz)
        let payload = TodayState.build(habits, now: viewNow, tz: tz)
        let item = payload.habits.first { $0.habit.uid == habitUid }

        NavigationStack {
            Group {
                if let item {
                    ScrollView {
                        HabitCardView(
                            item: item,
                            today: payload.date,
                            weekday: payload.weekday,
                            readOnly: readOnly,
                            isActualToday: dayOffset == 0,
                            actualToday: actualToday,
                            onEdit: { h in
                                onEdit(h)
                                dismiss()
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
            .navigationTitle(item.map { $0.habit.action?.trimmed.nonEmpty.map { TodayState.voteLine(action: $0, target: "").main } ?? TodayState.shortName($0.habit.title) } ?? "Habit")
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

/// The long-press quick menu, only where a long press isn't the vote.
private struct QuickMenu<Items: View>: ViewModifier {
    let enabled: Bool
    @ViewBuilder let items: () -> Items

    func body(content: Content) -> some View {
        if enabled { content.contextMenu { items() } } else { content }
    }
}

/// The hold's feel under the thumb: soft taps that quicken and firm up as the
/// fill crosses the card, then one solid thump when it lands.
@MainActor
enum HoldHaptics {
    #if canImport(UIKit)
    private static let tick = UIImpactFeedbackGenerator(style: .soft)
    private static let landing = UIImpactFeedbackGenerator(style: .heavy)
    #endif

    static func buildUp(over seconds: Double) -> Task<Void, Never> {
        Task { @MainActor in
            #if canImport(UIKit)
            tick.prepare()
            landing.prepare()
            let start = Date()
            while !Task.isCancelled {
                let p = Date().timeIntervalSince(start) / seconds
                if p >= 0.95 { break }
                tick.impactOccurred(intensity: 0.35 + 0.6 * p)
                // ~0.25s apart at the start, ~0.06s near the end.
                try? await Task.sleep(for: .seconds(0.05 + 0.2 * (1 - p)))
            }
            #endif
        }
    }

    static func thump() {
        #if canImport(UIKit)
        landing.impactOccurred(intensity: 1)
        #endif
    }
}
