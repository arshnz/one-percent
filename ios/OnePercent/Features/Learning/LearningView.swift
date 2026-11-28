import SwiftUI

// Learning — the coach and the theory, side by side. Presented as a sheet from
// Today on iPhone and as a sidebar section on Mac.
struct LearningView: View {
    var inSheet = false

    enum Page: String { case coach, theory }
    @State private var page: Page = .coach
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    picker.pickerStyle(.segmented).labelsHidden().padding(.top, inSheet ? 4 : 12).phoneOnly()
                    switch page {
                    case .coach: CoachSlot.make()
                    case .theory: TheoryView()
                    }
                }
                .padding(16)
                .padding(.bottom, 32)
            }
            .background(Theme.bg)
            .modifier(LearningChrome(inSheet: inSheet, title: page == .coach ? "Habit Coach" : "Theory", dismiss: { dismiss() }))
            .macToolbarPicker { picker }
        }
    }

    private var picker: some View {
        Picker("Learning", selection: $page) {
            Text("Habit Coach").tag(Page.coach)
            Text("Theory").tag(Page.theory)
        }
    }
}

private struct LearningChrome: ViewModifier {
    let inSheet: Bool
    let title: String
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        if inSheet {
            content
                .navigationTitle(title)
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: dismiss)
                    }
                }
        } else {
            content.hidePhoneNavBar()
        }
    }
}

/// Where the AI habit coach plugs in.
enum CoachSlot {
    @MainActor static var factory: (() -> AnyView)?

    @MainActor @ViewBuilder static func make() -> some View {
        if let f = factory {
            f()
        } else {
            Text("The habit coach arrives with the on-device AI.").font(.ui(14)).foregroundStyle(Theme.faint)
        }
    }
}
