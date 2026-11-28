import SwiftUI
import SwiftData

struct RootView: View {
    @Query private var profiles: [Profile]
    @State private var toasts = Toasts()
    /// The rocket splash, once per cold launch (iPhone only).
    @State private var splash = true

    var body: some View {
        ZStack {
            Group {
                if profiles.isEmpty {
                    ImportView()
                } else {
                    #if os(macOS)
                    MacMainView()
                    #else
                    MainTabView()
                    #endif
                }
            }
            #if os(iOS)
            if splash {
                SplashView { withAnimation(.easeOut(duration: 0.35)) { splash = false } }
                    .transition(.opacity)
                    .zIndex(1)
            }
            #endif
        }
        // The overlay reads Toasts from the environment, so it must sit inside it.
        .toasts()
        .environment(toasts)
        #if os(macOS)
        .tint(Theme.accent)
        #else
        .tint(Theme.ink)
        #endif
    }
}

/// App-wide navigation: the selected tab and the sheets any screen can open.
@Observable final class AppRouter {
    enum TabKey: Hashable { case today, compass, learn, momentum, body }

    var tab: TabKey = .today
    var architect: ArchitectSeed?
    var showSettings = false
}

struct MainTabView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("Today", systemImage: "sun.max", value: AppRouter.TabKey.today) {
                LaunchpadView().macColumn()
            }
            Tab("Compass", systemImage: "safari", value: AppRouter.TabKey.compass) {
                CompassView().macColumn()
            }
            Tab("Learn", systemImage: "graduationcap", value: AppRouter.TabKey.learn) {
                LearningView().macColumn()
            }
            Tab("Momentum", systemImage: "chart.line.uptrend.xyaxis", value: AppRouter.TabKey.momentum) {
                MomentumView(
                    onEditHabit: { router.architect = ArchitectSeed(habit: $0) },
                    onAddHabit: { router.architect = ArchitectSeed() },
                    habitFooter: HabitFooterSlot.factory,
                    measuredExtra: AnyView(WearableSeriesView())
                )
                .macColumn()
            }
            BodyTabSlot.make()
        }
        .macSidebarTabs()
        .sheet(item: $router.architect) { ArchitectView(seed: $0).environment(router).macSheet(width: 640, height: 760) }
        .sheet(isPresented: $router.showSettings) { SettingsView().macSheet(width: 560, height: 720) }
        .onAppear { NotificationTaps.shared.router = router }
        #if os(iOS)
        // Health-linked habits catch up each time the app comes forward.
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active else { return }
            Task {
                let ticked = await HealthHabits.run(ctx)
                if !ticked.isEmpty { toasts.show("Ticked from Apple Health: \(ticked.joined(separator: ", "))", icon: "heart") }
            }
        }
        #endif
    }
}

/// Where the Body tab plugs in (the Health layer registers it).
enum BodyTabSlot {
    @MainActor static var factory: (() -> AnyView)?

    @MainActor @TabContentBuilder<AppRouter.TabKey> static func make() -> some TabContent<AppRouter.TabKey> {
        if let f = factory {
            Tab("Body", systemImage: "heart.text.square", value: AppRouter.TabKey.body) { f().macColumn() }
        }
    }
}
