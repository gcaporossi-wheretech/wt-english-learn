import SwiftData
import SwiftUI

@main
struct EnglishTutorApp: App {
    @State private var engine = ConversationEngine.shared

    init() {
        AppSettings.registerDefaults()
        UITestOptions.applyToken()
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
        // Con i dati d'esempio delle prove automatiche il registro resta com'è stato scritto.
        if !UITestOptions.sampleData {
            registry.migrateLegacyWeakPoints()
            registry.recompute()
        }
        await ReminderService.shared.refresh()
        // Sessioni chiuse con analisi in attesa o fallita: si rilanciano.
        await AnalysisService.shared.resumePending()
    }
}
