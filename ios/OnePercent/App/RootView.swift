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
    var showCoach = false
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
            Tab("Compass", systemImage: "safari", value: AppRouter.TabKey.compass) {
                CompassView().macColumn()
            }
            Tab("Today", systemImage: "sun.max", value: AppRouter.TabKey.today) {
                LaunchpadView().macColumn()
            }
            Tab("Momentum", systemImage: "chart.line.uptrend.xyaxis", value: AppRouter.TabKey.momentum) {
                MomentumView(
                    onEditHabit: { router.architect = ArchitectSeed(habit: $0) },
                    onAddHabit: { router.architect = ArchitectSeed() },
                    habitFooter: HabitFooterSlot.factory,
                    measuredExtra: AnyView(WearableSeriesView()),
                    bodyView: BodyTabSlot.factory
                )
                .macColumn()
            }
        }
        .macSidebarTabs()
        .onChange(of: router.tab) { _, new in
            if new == .learn {
                router.tab = .today
                router.showCoach = true
            } else if new == .body {
                router.tab = .momentum
            }
        }
        .sheet(item: $router.architect) { ArchitectView(seed: $0).environment(router).toasts().macSheet(width: 640, height: 760) }
        .sheet(isPresented: $router.showCoach) { LearningView(inSheet: true).toasts().macSheet(width: 600, height: 740) }
        .sheet(isPresented: $router.showSettings) { SettingsView().toasts().macSheet(width: 560, height: 720) }
        .onAppear { NotificationTaps.shared.router = router }
        #if os(iOS)
        // Flush interactive widget votes and catch up Health-linked habits on foreground.
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active else { return }
            let tz = (try? ctx.fetch(FetchDescriptor<Profile>()).first?.timezone) ?? TimeZone.current.identifier
            _ = WidgetBridge.flushPending(ctx: ctx, tz: tz)
            Task {
                let ticked = await HealthHabits.run(ctx)
                if !ticked.isEmpty { toasts.show("Apple Health saved your chain: \(ticked.joined(separator: ", "))", icon: "heart") }
                await ActionBackfill.run(ctx)
            }
        }
        #endif
    }
}

/// Where the Body view plugs in (the Health layer registers it).
enum BodyTabSlot {
    @MainActor static var factory: (() -> AnyView)?
}
