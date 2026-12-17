import SwiftData
import SwiftUI

/// Radice dell'app: 4 schede e una sola cover a tutto schermo per conversazione, esercizio, riepilogo, test e onboarding.
struct RootTabView: View {
    @State private var router = AppRouter()
    @State private var notifications = NotificationRouter.shared
    /// Solo con l'argomento di lancio `-uiTestSettings`.
    @State private var showUITestSettings = UITestOptions.openSettings

    var body: some View {
        TabView(selection: $router.selectedTab) {
            ParlaView()
                .tabItem { Label("Parla", systemImage: "bubble.left.and.bubble.right.fill") }
                .tag(AppTab.talk)
            ExercisesView()
                .tabItem { Label("Esercizi", systemImage: "dumbbell.fill") }
                .tag(AppTab.exercises)
            SessionsListView()
                .tabItem { Label("Sessioni", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.sessions)
            ProgressTabView()
                .tabItem { Label("Progressi", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(AppTab.progress)
        }
        .tint(AppColor.accent)
        .capDynamicType()
        .environment(router)
        .fullScreenCover(isPresented: coverBinding) {
            CoverHost()
                .capDynamicType()
                .environment(router)
        }
        .sheet(isPresented: $showUITestSettings) { SettingsView().capDynamicType() }
        .onChange(of: notifications.openAssessmentRequested) { _, requested in
            if requested { handleNotificationTap() }
        }
        .onAppear {
            if notifications.openAssessmentRequested { handleNotificationTap() }
        }
        .task { await UITestDriver.run(router: router) }
    }

    private var coverBinding: Binding<Bool> {
        Binding<Bool>(
            get: { router.cover != nil },
            set: { (isPresented: Bool) in
                if !isPresented { router.cover = nil }
            }
        )
    }

    /// Tocco sulla notifica del promemoria: apre il test e rimette a falso il flag.
    private func handleNotificationTap() {
        notifications.openAssessmentRequested = false
        if router.cover == nil { router.openAssessment() }
    }
}

/// Contenuto della cover: cambia in base alla fase, senza ripresentarla.
struct CoverHost: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        Group {
            switch router.cover {
            case .onboarding:
                OnboardingView()
            case .conversation:
                ConversationView()
            case .exercise(let proposal):
                ExerciseRunView(proposal: proposal)
            case .summary(let session):
                SessionSummaryView(session: session, asCover: true)
            case .assessment:
                AssessmentFlowView()
            case .none:
                Color.clear
            }
        }
        .id(router.coverGeneration)
    }
}
