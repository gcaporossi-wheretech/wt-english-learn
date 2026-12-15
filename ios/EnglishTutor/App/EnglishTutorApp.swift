import SwiftData
import SwiftUI

@main
struct EnglishTutorApp: App {
    @State private var engine = ConversationEngine.shared

    init() {
        AppSettings.registerDefaults()
        NotificationRouter.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(engine)
                .task { await AppLaunch.run() }
        }
        .modelContainer(DataStore.shared.container)
    }
}

/// Operazioni da fare una volta all'apertura dell'app.
@MainActor
enum AppLaunch {
    static func run() async {
        let registry = WeakPointRegistry.shared
        registry.migrateLegacyWeakPoints()
        registry.recompute()
        await ReminderService.shared.refresh()
        // Sessioni chiuse con analisi in attesa o fallita: si rilanciano.
        await AnalysisService.shared.resumePending()
    }
}
