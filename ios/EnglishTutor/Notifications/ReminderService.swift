import Foundation
import Observation
import SwiftData
import UserNotifications

/// Promemoria locale del test periodico: una notifica `reminderWeeks` settimane dopo l'ultimo test completato.
@MainActor
final class ReminderService {
    static let shared = ReminderService()
    static let identifier = "levelTestReminder"

    private init() {}

    /// Chiede il permesso di inviare notifiche (da mostrare dopo il testo "Vuoi un promemoria ogni 4 settimane?").
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Riallinea la notifica a impostazioni e ultimo test. Da chiamare all'avvio, dopo ogni test completato e
    /// dopo ogni modifica di `reminderEnabled` / `reminderWeeks`.
    func refresh() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        guard AppSettings.reminderEnabled else { return }
        let results = AssessmentAnalytics.completedResults(in: DataStore.shared.context)
        guard let last = results.last else { return }

        let weeks = AppSettings.reminderWeeks
        var interval = last.takenAt.addingTimeInterval(Double(weeks) * 7 * 86400).timeIntervalSinceNow
        if let snooze = AppSettings.reminderSnoozedUntil, snooze > Date() { interval = max(interval, snooze.timeIntervalSinceNow) }
        interval = max(interval, 60)

        let content = UNMutableNotificationContent()
        content.title = "Test di livello"
        content.body = "Sono passate \(weeks) settimane: 20 minuti per vedere i tuoi progressi."
        content.sound = .default
        content.userInfo = ["action": "openAssessment"]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))
    }

    func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }

    /// Quanti giorni mancano al prossimo test consigliato (negativo se scaduto); nil se non c'è mai stato un test.
    func daysUntilNextTest(now: Date = Date()) -> Int? {
        guard let last = AssessmentAnalytics.completedResults(in: DataStore.shared.context).last else { return nil }
        let due = last.takenAt.addingTimeInterval(Double(AppSettings.reminderWeeks) * 7 * 86400)
        return Int((due.timeIntervalSince(now) / 86400).rounded(.up))
    }

    /// "Più tardi" della card promemoria: rimanda di 3 giorni.
    func snooze(days: Int = 3) {
        AppSettings.reminderSnoozedUntil = Date().addingTimeInterval(Double(days) * 86400)
    }
}

/// Riceve il tocco sulla notifica: `openAssessmentRequested` diventa true e la UI apre `AssessmentIntroView`
/// e lo rimette a false.
@MainActor
@Observable
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    var openAssessmentRequested = false

    private override init() { super.init() }

    /// Da chiamare una volta all'avvio.
    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    // Le due funzioni sono nonisolated: il framework le chiama su un thread qualsiasi.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.notification.request.content.userInfo["action"] as? String
        if action == "openAssessment" {
            await MainActor.run { NotificationRouter.shared.openAssessmentRequested = true }
        }
    }
}
