import SwiftUI
import SwiftData

// The Hall of Fame: habits that became who you are. A habit gets in by passing
// its final Automaticity Check (or by hand, from its details). It leaves Today
// and frees a slot, but its sentence and history live on here. Tap one to
// bring it back if it slips.

struct HallOfFameSection: View {
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query(filter: #Predicate<Habit> { $0.masteredAt != nil }) private var inducted: [Habit]
    @State private var returning: Habit?

    private var mastered: [Habit] {
        inducted.sorted { ($0.masteredAt ?? .distantPast) > ($1.masteredAt ?? .distantPast) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "trophy.fill").font(.ui(11)).foregroundStyle(Theme.gold)
                Eyebrow("Hall of Fame", color: Theme.ink2)
                Spacer()
                if !mastered.isEmpty {
                    Text("\(mastered.count) mastered").font(.ui(12)).foregroundStyle(Theme.faint)
                }
            }
            .padding(.horizontal, 2)

            if mastered.isEmpty {
                Text("Habits you’ve mastered land here, freeing a slot for the next one. Pass a habit’s final Automaticity Check — or move it in from its details.")
                    .font(.ui(13)).foregroundStyle(Theme.faint)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(mastered) { h in
                    Button { returning = h } label: { HallOfFameCard(habit: h) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Double-tap to bring it back to Today")
                }
            }
        }
        .confirmationDialog("Bring this habit back to Today?", isPresented: Binding(get: { returning != nil }, set: { if !$0 { returning = nil } }),
                            titleVisibility: .visible, presenting: returning) { h in
            Button("Bring it back") {
                do {
                    try DailyLoop.bringBack(h, ctx: ctx)
                    toasts.show("Back on Today, history and all.", icon: "arrow.uturn.backward")
                } catch {
                    toasts.error(error.localizedDescription)
                }
            }
        } message: { _ in
            Text("It returns to Today with every vote it’s earned. It takes one of your six slots.")
        }
    }
}

/// One mastered habit: its sentence, when it got in, and what it took.
private struct HallOfFameCard: View {
    let habit: Habit

    /// The habit as it ended: the last step's amount, not a blank one.
    private var sentence: String {
        var d = HabitDraft(habit)
        if d.targetText.trimmed.isEmpty, let last = habit.sortedPhases.last?.targetText.trimmed,
           last.caseInsensitiveCompare(d.action.trimmed) != .orderedSame {
            d.targetText = last
        }
        return HabitSentence.plainText(d)
    }

    private var stats: String {
        var bits: [String] = []
        if let m = habit.masteredAt {
            bits.append("Mastered \(m.formatted(.dateTime.day().month(.abbreviated).year()))")
            let days = max(1, Calendar.current.dateComponents([.day], from: habit.createdAt, to: m).day ?? 1)
            bits.append("\(days) \(days == 1 ? "day" : "days")")
        }
        let votes = (habit.logs ?? []).filter(\.isSuccess).count
        bits.append("\(votes) \(votes == 1 ? "vote" : "votes")")
        let steps = habit.sortedPhases.filter { $0.status == "graduated" }.count
        if steps > 0 { bits.append("\(steps) \(steps == 1 ? "step" : "steps") climbed") }
        return bits.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "laurel.leading")
                .font(.ui(20)).foregroundStyle(Theme.gold)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(sentence)
                    .font(.serif(16))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(stats).font(.ui(12)).foregroundStyle(Theme.faint)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.gold.opacity(0.35)))
    }
}
