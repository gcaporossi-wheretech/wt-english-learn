import SwiftData
import SwiftUI

@main
struct EnglishTutorApp: App {
    @State private var engine = ConversationEngine.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(engine)
        }
        .modelContainer(DataStore.shared.container)
    }
}
