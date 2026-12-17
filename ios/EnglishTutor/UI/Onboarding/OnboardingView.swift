import SwiftUI
import UIKit

/// Primo avvio: benvenuto, accesso, microfono, invito al test iniziale.
struct OnboardingView: View {
    @Environment(AppRouter.self) private var router

    @State private var step = 1
    @State private var token = Keychain.get("appToken") ?? ""
    @State private var isVerifying = false
    @State private var verifyError: String?
    @State private var micDenied = false

    private let totalSteps = 4

    var body: some View {
        VStack(spacing: 16) {
            StepIndicator(current: step, total: totalSteps)
                .padding(.top, 16)
            ScrollView {
                stepContent
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .screenBackground()
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 1: welcomeStep
        case 2: accessStep
        case 3: microphoneStep
        default: testStep
        }
    }

    // MARK: Passi

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 44))
                .foregroundStyle(AppColor.accent)
                .accessibilityHidden(true)
            Text("Il tuo tutor di inglese")
                .appFont(.largeTitle, weight: .bold)
                .foregroundStyle(AppColor.fg)
                .accessibilityAddTraits(.isHeader)
            Text("Parli, il tutor ti risponde e ti corregge. Alla fine di ogni sessione vedi cosa migliorare.")
                .appFont(.body)
                .foregroundStyle(AppColor.fg)
        }
    }

    private var accessStep: some View {
        let host: String = AppConfig.proxyBaseURL.host ?? AppConfig.proxyBaseURL.absoluteString
        return VStack(alignment: .leading, spacing: 16) {
            Text("Accesso").appFont(.largeTitle, weight: .bold).foregroundStyle(AppColor.fg)
                .accessibilityAddTraits(.isHeader)
            SecureField("Token di accesso", text: $token)
                .textContentType(.password)
                .padding(12)
                .background(AppColor.surface, in: RoundedRectangle(cornerRadius: 12))
            LabeledContent("Server", value: host)
                .appFont(.callout)
            if let verifyError {
                Label(verifyError, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.bad)
            }
        }
    }

    private var microphoneStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: micDenied ? "mic.slash.fill" : "mic.fill")
                .font(.system(size: 44))
                .foregroundStyle(micDenied ? AppColor.bad : AppColor.accent)
                .accessibilityHidden(true)
            Text("Microfono").appFont(.largeTitle, weight: .bold).foregroundStyle(AppColor.fg)
                .accessibilityAddTraits(.isHeader)
            Text("Per conversare serve il microfono. L'audio viene riconosciuto da Azure Speech e non viene conservato dal server.")
                .appFont(.body)
                .foregroundStyle(AppColor.fg)
            if micDenied {
                Text("Il microfono è disattivato. Senza non posso ascoltarti.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.bad)
                Button("Apri Impostazioni di iOS") { openSystemSettings() }
                    .frame(minHeight: 44)
            }
        }
    }

    private var testStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checklist")
                .font(.system(size: 44))
                .foregroundStyle(AppColor.accent)
                .accessibilityHidden(true)
            Text("Facciamo il test di livello")
                .appFont(.largeTitle, weight: .bold)
                .foregroundStyle(AppColor.fg)
                .accessibilityAddTraits(.isHeader)
            Text("Dura circa 25 minuti e puoi interromperlo e riprenderlo per sezione. Serve a tarare il tutor sul tuo livello.")
                .appFont(.body)
                .foregroundStyle(AppColor.fg)
        }
    }

    // MARK: Azioni

    @ViewBuilder
    private var actions: some View {
        switch step {
        case 1:
            BigActionButton(title: "Inizia", systemImage: "arrow.right") { step = 2 }
        case 2:
            if isVerifying {
                ProgressView("Verifico…").frame(minHeight: 60)
            } else {
                BigActionButton(title: "Verifica e continua", systemImage: "checkmark.shield") { verifyAndContinue() }
            }
        case 3:
            VStack(spacing: 12) {
                if !micDenied {
                    BigActionButton(title: "Consenti il microfono", systemImage: "mic.fill") { requestMicrophone() }
                }
                BigActionButton(title: "Continua", systemImage: "arrow.right", kind: micDenied ? .primary : .secondary) { step = 4 }
            }
        default:
            VStack(spacing: 12) {
                BigActionButton(title: "Inizia il test", systemImage: "play.fill") {
                    // L'onboarding si chiude a test completato (lo segna AssessmentFlowView) o con "Più tardi".
                    router.openAssessment()
                }
                Button("Più tardi") {
                    AppSettings.onboardingDone = true
                    router.closeCover()
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func verifyAndContinue() {
        let trimmed: String = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            verifyError = "Inserisci il token di accesso."
            return
        }
        isVerifying = true
        verifyError = nil
        Task {
            let client = ProxyClient(baseURL: AppConfig.proxyBaseURL, token: trimmed)
            do {
                _ = try await client.verify()
                Keychain.set(trimmed, for: "appToken")
                step = 3
            } catch {
                verifyError = "Token non valido o server non raggiungibile."
            }
            isVerifying = false
        }
    }

    private func requestMicrophone() {
        Task {
            let granted: Bool = await AudioSessionManager.requestMicrophone()
            micDenied = !granted
            if granted { step = 4 }
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
