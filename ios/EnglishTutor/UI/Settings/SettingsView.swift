import SwiftData
import SwiftUI

private struct ExportTurn: Codable {
    let role: String
    let content: String
}

private struct ExportSession: Codable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date?
    let mode: String
    let topic: String?
    let turns: [ExportTurn]
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \WeakPoint.score, order: .reverse) private var points: [WeakPoint]
    @Query(sort: \TutorSession.startedAt, order: .reverse) private var sessions: [TutorSession]

    @AppStorage(SettingsKey.defaultTopicMode) private var topicMode = "voice"
    @AppStorage(SettingsKey.reminderEnabled) private var reminderEnabled = false
    @AppStorage(SettingsKey.reminderWeeks) private var reminderWeeks = 4
    @AppStorage(SettingsKey.hapticsEnabled) private var haptics = true
    @AppStorage(SettingsKey.initialVoiceSpeed) private var initialSpeed = "auto"
    @AppStorage(SettingsKey.turnPauseMs) private var turnPauseMs = 2500
    /// "low" | "medium" | "high": la logica sta nel motore, che legge questa chiave.
    @AppStorage("micSensitivity") private var micSensitivity = "low"

    @State private var token = Keychain.get("appToken") ?? ""
    @State private var proxyURL = AppSettings.proxyBaseURLOverride ?? ""
    @State private var verifyState: VerifyState = .idle
    @State private var urlError: String?
    @State private var showDeleteConfirm = false
    @State private var exportURL: URL?
    @State private var exportError: String?

    private enum VerifyState: Equatable {
        case idle
        case checking
        case ok
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                accessSection
                topicSection
                tutorSection
                reminderSection
                feedbackSection
                dataSection
                infoSection
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .listSectionSpacing(.compact)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") { save() }
                }
            }
            .confirmationDialog(
                "Eliminare sessioni, errori e risultati dei test? L'operazione non si annulla.",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Elimina tutti i dati", role: .destructive) { deleteAllData() }
                Button("Annulla", role: .cancel) {}
            }
        }
    }

    // MARK: Sezioni

    private var accessSection: some View {
        Section("Accesso") {
            SecureField("Token di accesso", text: $token)
            TextField("URL del server (vuoto = predefinito)", text: $proxyURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            if let urlError {
                Text(urlError).appFont(.footnote).foregroundStyle(AppColor.bad)
            }
            LabeledContent("Server", value: currentHost)
            Button("Verifica connessione") { verify() }
                .disabled(verifyState == .checking)
            verifyResult
        }
    }

    private var currentHost: String {
        let url: URL = AppConfig.validatedProxyURL(proxyURL) ?? AppConfig.proxyBaseURL
        return url.host ?? url.absoluteString
    }

    @ViewBuilder
    private var verifyResult: some View {
        switch verifyState {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                Text("Verifico…")
            }
        case .ok:
            Label("Connessione riuscita", systemImage: "checkmark.circle.fill")
                .foregroundStyle(AppColor.good)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(AppColor.bad)
        }
    }

    private var topicSection: some View {
        Section("Argomento") {
            Picker("Quando avvio una chiacchierata", selection: $topicMode) {
                Text("Scelgo io a voce").tag("voice")
                Text("Attualità del giorno").tag("news")
            }
        }
    }

    private var tutorSection: some View {
        let active: [WeakPoint] = points.filter { $0.status == "active" }
        return Section {
            if active.isEmpty {
                Text("Nessun punto debole attivo: si calcolano dal test di livello e dalle sessioni.")
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
            }
            ForEach(active, id: \.key) { (p: WeakPoint) in
                Text(p.label).appFont(.callout).englishText()
            }
            Picker("Velocità iniziale della voce", selection: $initialSpeed) {
                Text("Automatica (dal test)").tag("auto")
                Text("Normale").tag("normal")
                Text("Lenta").tag("slow")
            }
            Picker("Pausa prima che il tutor risponda", selection: $turnPauseMs) {
                Text("Breve (1,5 s)").tag(1500)
                Text("Normale (2,5 s)").tag(2500)
                Text("Lunga (4 s): ho tempo per pensare").tag(4000)
            }
            Picker("Sensibilità del microfono", selection: $micSensitivity) {
                Text("Bassa").tag("low")
                Text("Media").tag("medium")
                Text("Alta").tag("high")
            }
            NavigationLink("Gestisci") {
                WeakPointsView(allowsPractice: false)
            }
        } header: {
            Text("Tutor")
        } footer: {
            Text("Sensibilità del microfono. Bassa: solo la mia voce vicina (altoparlante, ambienti rumorosi). Media: intermedia. Alta: come prima (cuffie, stanza silenziosa).")
        }
    }

    private var reminderSection: some View {
        Section("Promemoria") {
            Toggle("Promemoria del test", isOn: $reminderEnabled)
                .onChange(of: reminderEnabled) { _, isOn in reminderToggled(isOn) }
            Stepper("Ogni \(reminderWeeks) settimane", value: $reminderWeeks, in: 2...8)
                .disabled(!reminderEnabled)
                .onChange(of: reminderWeeks) { _, _ in
                    Task { await ReminderService.shared.refresh() }
                }
        }
    }

    private var feedbackSection: some View {
        Section("Interazione") {
            Toggle("Feedback tattile", isOn: $haptics)
        }
    }

    private var dataSection: some View {
        Section("Dati") {
            Button("Esporta sessioni") { prepareExport() }
                .disabled(sessions.isEmpty)
            if let exportURL {
                ShareLink("Condividi l'esportazione", item: exportURL)
            }
            if let exportError {
                Text(exportError).appFont(.footnote).foregroundStyle(AppColor.bad)
            }
            Button("Elimina tutti i dati", role: .destructive) { showDeleteConfirm = true }
        }
    }

    private var infoSection: some View {
        let version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return Section("Informazioni") {
            LabeledContent("Versione", value: version)
            LabeledContent("Build", value: build)
        }
    }

    // MARK: Azioni

    private func trimmedToken() -> String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func verify() {
        let trimmed: String = trimmedToken()
        guard !trimmed.isEmpty else {
            verifyState = .failed("Manca il token di accesso.")
            return
        }
        var base: URL = AppConfig.proxyBaseURL
        let rawURL: String = proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawURL.isEmpty {
            guard let valid = AppConfig.validatedProxyURL(rawURL) else {
                verifyState = .failed("L'URL del server non è valido: serve https:// (o http://localhost).")
                return
            }
            base = valid
        }
        verifyState = .checking
        let client = ProxyClient(baseURL: base, token: trimmed)
        Task {
            do {
                _ = try await client.verify()
                verifyState = .ok
            } catch {
                verifyState = .failed(ProxyError.from(error).localizedDescription)
            }
        }
    }

    private func save() {
        let rawURL: String = proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawURL.isEmpty && AppConfig.validatedProxyURL(rawURL) == nil {
            urlError = "L'URL del server non è valido: serve https:// (o http://localhost)."
            return
        }
        urlError = nil
        Keychain.set(trimmedToken(), for: "appToken")
        AppSettings.proxyBaseURLOverride = rawURL.isEmpty ? nil : rawURL
        dismiss()
    }

    private func reminderToggled(_ isOn: Bool) {
        Task {
            if isOn {
                let granted: Bool = await ReminderService.shared.requestAuthorization()
                if !granted { reminderEnabled = false }
            }
            await ReminderService.shared.refresh()
        }
    }

    private func prepareExport() {
        let items: [ExportSession] = sessions.map { (s: TutorSession) -> ExportSession in
            let turns: [ExportTurn] = s.orderedTurns.map { (t: Turn) -> ExportTurn in
                ExportTurn(role: t.role, content: t.content)
            }
            return ExportSession(id: s.id, startedAt: s.startedAt, endedAt: s.endedAt,
                                 mode: s.mode, topic: s.topicTitle, turns: turns)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data: Data = try encoder.encode(items)
            let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent("sessioni-english-tutor.json")
            try data.write(to: url, options: .atomic)
            exportURL = url
            exportError = nil
        } catch {
            exportURL = nil
            exportError = "Non sono riuscito a preparare il file."
        }
    }

    private func wipe<T: PersistentModel>(_ type: T.Type) {
        let items: [T] = (try? context.fetch(FetchDescriptor<T>())) ?? []
        for item in items { context.delete(item) }
    }

    private func deleteAllData() {
        wipe(ExerciseAttempt.self)
        wipe(ErrorOccurrence.self)
        wipe(PointCheck.self)
        wipe(WeakPoint.self)
        wipe(TutorSession.self)
        wipe(AssessmentResult.self)
        wipe(NoiseCalibration.self)
        try? context.save()
        WeakPointRegistry.shared.recompute()
        ReminderService.shared.cancel()
        AppSettings.reminderSnoozedUntil = nil
        exportURL = nil
    }
}
