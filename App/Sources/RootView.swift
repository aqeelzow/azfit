import SwiftUI

/// First run until onboarding saves the person (or signing in restores them from the Mac), then the main app.
struct RootView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var router = Router()

    private var isOnboarded: Bool { environment.profile != nil }

    var body: some View {
        Group {
            if isOnboarded {
                MainView(router: router).transition(.opacity)
            } else {
                OnboardingFlow {}
            }
        }
        .id(router.logoutGeneration)
        // Widget and Control Center taps (azfit://eat, azfit://train, azfit://quickadd).
        .onOpenURL { url in
            guard WidgetLink.isWidgetLink(url) else { return }
            switch url.host() {
            case WidgetLink.eat.host(): router.show(.eat)
            case WidgetLink.train.host(): router.show(.train)
            default:
                router.show(.home)
                withAnimation(.snappy(duration: 0.28)) { router.isQuickAddOpen = true }
            }
        }
    }
}

/// Four tabs (Home, Train, Eat, Body) under one navigation stack, with the system tab bar and quick add beside it.
/// Div lives behind its avatar and notes on every screen, not in a tab.
struct MainView: View {
    @Bindable var router: Router
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        NavigationStack(path: $router.path) {
            TabView(selection: tabSelection) {
                Tab("Home", systemImage: "house", value: TabSelection.tab(.home)) { HomeView().tabPage() }
                Tab("Train", systemImage: "dumbbell", value: TabSelection.tab(.train)) { TrainView().tabPage() }
                Tab("Eat", systemImage: "fork.knife", value: TabSelection.tab(.eat)) { EatView().tabPage() }
                Tab("Body", systemImage: "person", value: TabSelection.tab(.body)) { BodyView().tabPage() }
                // The search role makes the system draw this as its own glass button beside the bar.
                Tab("Quick Add", systemImage: router.isQuickAddOpen ? "xmark" : "plus", value: TabSelection.quickAdd, role: .search) {
                    Color.clear
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .overlay { QuickAddOverlay(router: router) }
            .azScreen()
            .navigationDestination(for: Router.Route.self) { route in destination(route).modifier(WorkoutStrip()) }
        }
        .environment(router)
        // Div reviews finished workouts whenever it can: right away, or once the Mac is back.
        .onChange(of: environment.bridge.isReady, initial: true) { _, ready in
            if ready { environment.reviewFinishedWorkouts() }
        }
        #if os(iOS)
        .fullScreenCover(item: $router.cover) { cover in coverView(cover) }
        #else
        .sheet(item: $router.cover) { cover in coverView(cover) }
        #endif
    }

    /// What the system tab bar selects: a screen, or the quick add button, which never becomes the selection.
    private enum TabSelection: Hashable {
        case tab(Router.Tab)
        case quickAdd
    }

    private var tabSelection: Binding<TabSelection> {
        Binding(
            get: { .tab(router.tab) },
            set: { new in
                switch new {
                case .quickAdd:
                    withAnimation(.snappy(duration: 0.28)) { router.isQuickAddOpen.toggle() }
                case .tab(let tab):
                    withAnimation(.snappy(duration: 0.2)) { router.show(tab) }
                }
            })
    }

    @ViewBuilder
    private func destination(_ route: Router.Route) -> some View {
        switch route {
        case .session(let id): SessionView(sessionID: id)
        case .workout(let id): WorkoutView(sessionID: id)
        case .workoutDone: WorkoutDoneView()
        case .swapExercise(let exerciseID): SwapExerciseView(replacing: exerciseID)
        case .exercise(let exerciseID): ExerciseView(exerciseID: exerciseID)
        case .chat: DivChatView()
        case .divLog: DivLogView()
        case .memory: MemoryView()
        case .connectMac: ConnectMacView()
        case .addFood(let slot): AddFoodView(slot: slot ?? .at(.now))
        case .food(let food, let slot): FoodDetailView(food: food, slot: slot)
        case .foodHit(let hit, let slot): DatabaseFoodView(hit: hit, slot: slot)
        case .createFood(let slot, let barcode): CreateFoodView(slot: slot, barcode: barcode)
        case .quickAdd(let slot): DescribeMealView(slot: slot)
        case .mealEstimate(let photo): MealView(photo: photo)
        case .calorieTarget: CalorieTargetView()
        case .editTargets: EditTargetsView()
        case .weighIn: WeighInView()
        case .measurements: ScanResultView()
        case .progress: BodyProgressView()
        case .scan(let id): ScanView(scanID: id)
        case .compareScans(let id): CompareScansView(scanID: id)
        }
    }

    @ViewBuilder
    private func coverView(_ cover: Router.Cover) -> some View {
        Group {
            switch cover {
            case .snap: SnapMealView()
            case .voice: VoiceView()
            case .scan: BodyScanView()
            }
        }
        .environment(router)
        .preferredColorScheme(.dark)
    }
}

#Preview("First run") {
    RootView().environment(AppEnvironment.preview())
}

#Preview("Main") {
    MainView(router: Router()).environment(AppEnvironment.preview())
}

extension View {
    /// A tab's content: the workout strip on top, and the design background full bleed (the system tab view's own is pure
    /// black, which would show every row as a box). The glass tab bar floats over it as before.
    fileprivate func tabPage() -> some View {
        modifier(WorkoutStrip()).background(AZColor.background.ignoresSafeArea())
    }
}

/// The workout still running, as a strip under the status bar on every screen, reserving its own space (a top safe area inset) so
/// content sits below it. Applied inside each tab, since a TabView does not pass its insets down to tab content.
/// Pushed screens cover anything placed at the bottom. Hidden on the workout screen itself, where it would only repeat what's shown.
private struct WorkoutStrip: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            if environment.live.isActive, !isOnWorkout {
                WorkoutBar()
                    .padding(.horizontal, AZSpacing.gutter)
                    .padding(.bottom, 8)
            }
        }
    }

    private var isOnWorkout: Bool {
        if case .workout = router.path.last { return true }
        return false
    }
}
