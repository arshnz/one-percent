import SwiftUI

// Quiet Identity Milestones:
// - MilestonesSheet: Momentum shelf showing "Next up" progress + earned plaques
// - MilestoneCelebrationSheet: calm serif celebration when a vote crosses a milestone

struct MilestonesSheet: View {
    let earned: [Milestone]
    let nextUp: [UpcomingMilestone]
    let habits: [Habit]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !nextUp.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Eyebrow("Next \(nextUp.count) coming up", color: Theme.ink2)
                                .padding(.horizontal, 2)
                            ForEach(nextUp) { item in
                                upcomingCard(item)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Eyebrow("Earned · \(earned.count)", color: Theme.ink2)
                            Spacer()
                        }
                        .padding(.horizontal, 2)

                        if earned.isEmpty {
                            Text("Quiet milestones land here as you cross 10, 25, 50, and 100 votes, compound multiples (1.5×, 2×, 5×), and ‘never missed twice’ recoveries.")
                                .font(.ui(13.5))
                                .foregroundStyle(Theme.faint)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .card()
                        } else {
                            ForEach(earned) { m in
                                earnedPlaque(m)
                            }
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(Theme.bg)
            .navigationTitle("Milestones")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func tint(for m: Milestone) -> Color {
        if let uid = m.habitUid, let h = habits.first(where: { $0.uid == uid }) {
            return Theme.accent(for: h)
        }
        switch m.category {
        case .habitVotes: return Theme.accent
        case .compound: return Theme.gold
        case .resilience: return Theme.green
        }
    }

    private func upcomingCard(_ item: UpcomingMilestone) -> some View {
        let color = tint(for: item.milestone)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: item.milestone.icon)
                    .font(.ui(13, weight: .semibold))
                    .foregroundStyle(color)
                Text(item.milestone.title)
                    .font(.serif(16))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(item.remainingText)
                    .font(.ui(11.5, weight: .semibold))
                    .foregroundStyle(Theme.faint)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.rest)
                    if item.progress > 0 {
                        Capsule().fill(color).frame(width: max(6, geo.size.width * min(1, item.progress)))
                    }
                }
            }
            .frame(height: 5)
        }
        .padding(14)
        .card()
    }

    private func earnedPlaque(_ m: Milestone) -> some View {
        let color = tint(for: m)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: m.icon)
                .font(.ui(16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title)
                    .font(.serif(16))
                    .foregroundStyle(Theme.ink)
                Text(m.subtitle)
                    .font(.ui(12.5))
                    .foregroundStyle(Theme.ink2)
            }
            Spacer(minLength: 6)
            if let date = m.achievedDate {
                Text(DateText.shortMonthDay(date))
                    .font(.ui(11))
                    .foregroundStyle(Theme.faint)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

struct MilestoneCelebrationSheet: View {
    let milestones: [Milestone]
    let habits: [Habit]
    let onDismiss: () -> Void

    var body: some View {
        let lead = milestones.first
        let color: Color = {
            if let uid = lead?.habitUid, let h = habits.first(where: { $0.uid == uid }) {
                return Theme.accent(for: h)
            }
            return Theme.gold
        }()

        VStack(spacing: 18) {
            Spacer(minLength: 8)
            Image(systemName: lead?.icon ?? "sparkles")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 68, height: 68)
                .background(color.opacity(0.14), in: Circle())

            Eyebrow(milestones.count == 1 ? "Milestone reached" : "Milestones reached", color: Theme.faint)

            VStack(spacing: 10) {
                ForEach(milestones) { m in
                    VStack(spacing: 4) {
                        Text(m.title)
                            .font(.serif(24))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.center)
                        Text(m.subtitle)
                            .font(.ui(14.5))
                            .foregroundStyle(Theme.ink2)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .padding(.horizontal, 12)

            Spacer(minLength: 8)

            Button("Keep going", action: onDismiss)
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// Compact per-habit milestone view shown inside a habit's detail card (both Momentum and Today):
/// earned vote badges + the next upcoming threshold with a progress bar.
struct HabitMilestonesSection: View {
    let habit: Habit
    let accent: Color

    var body: some View {
        let status = Milestones.forHabit(habit)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Milestones", color: Theme.ink2)
                Spacer()
                if !status.earned.isEmpty {
                    Text("\(status.earned.count) gained")
                        .font(.ui(11.5, weight: .medium))
                        .foregroundStyle(Theme.faint)
                }
            }

            if !status.earned.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(status.earned) { m in
                        HStack(spacing: 5) {
                            Image(systemName: m.icon)
                                .font(.ui(10, weight: .semibold))
                                .foregroundStyle(accent)
                            Text("\(m.count)")
                                .font(.ui(12, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                            Text("· \(DateText.shortMonthDay(m.date))")
                                .font(.ui(11))
                                .foregroundStyle(Theme.faint)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.11), in: Capsule())
                        .overlay(Capsule().stroke(accent.opacity(0.3)))
                    }
                }
            }

            if let next = status.next {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: next.icon)
                            .font(.ui(11, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("Next: \(next.count) votes")
                            .font(.ui(12.5, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        Text("· \(next.note)")
                            .font(.ui(12))
                            .foregroundStyle(Theme.faint)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(next.remaining) to go")
                            .font(.ui(11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.ink2)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.rest)
                            if next.progress > 0 {
                                Capsule()
                                    .fill(accent)
                                    .frame(width: max(5, geo.size.width * next.progress))
                            }
                        }
                    }
                    .frame(height: 4.5)

                    let later = Array(status.upcoming.dropFirst())
                    if !later.isEmpty {
                        HStack(spacing: 6) {
                            Text("Later:")
                                .font(.ui(11))
                                .foregroundStyle(Theme.faint)
                            ForEach(later) { step in
                                Text("\(step.count)")
                                    .font(.ui(11, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.faint)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Theme.panel, in: Capsule())
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            } else {
                Text("Every vote milestone earned (\(status.totalVotes) votes).")
                    .font(.ui(12))
                    .foregroundStyle(Theme.green)
            }
        }
    }
}
