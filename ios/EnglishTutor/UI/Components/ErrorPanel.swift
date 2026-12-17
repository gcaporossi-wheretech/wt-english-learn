import SwiftUI
import UIKit

/// Errore del proxy o del microfono con le azioni previste dalla tabella degli stati trasversali (ux-ui §4).
struct ErrorPanel: View {
    let kind: ProxyError.Kind?
    let message: String
    var onRetry: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var onSecondary: (() -> Void)? = nil

    @Environment(\.openURL) private var openURL
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbolName)
                .appFont(.largeTitle)
                .foregroundStyle(AppColor.bad)
                .accessibilityHidden(true)
            Text(titleText)
                .appFont(.headline)
                .foregroundStyle(AppColor.fg)
                .multilineTextAlignment(.center)
            Text(message)
                .appFont(.callout)
                .foregroundStyle(AppColor.fgMuted)
                .multilineTextAlignment(.center)
            actions
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showSettings) { SettingsView() }
    }

    @ViewBuilder
    private var actions: some View {
        let k: ProxyError.Kind = kind ?? .invalid
        VStack(spacing: 12) {
            if k == .unauthorized || k == .tokenMissing {
                BigActionButton(title: "Apri impostazioni", systemImage: "gearshape") { showSettings = true }
            } else if k == .microphoneDenied {
                BigActionButton(title: "Apri Impostazioni di iOS", systemImage: "gear") { openSystemSettings() }
            } else if let onRetry {
                BigActionButton(title: "Riprova", systemImage: "arrow.clockwise", action: onRetry)
            }
            if let secondaryTitle, let onSecondary {
                BigActionButton(title: secondaryTitle, systemImage: "xmark", kind: .secondary, action: onSecondary)
            }
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private var symbolName: String {
        switch kind ?? .invalid {
        case .microphoneDenied: return "mic.slash.fill"
        case .offline: return "wifi.exclamationmark"
        default: return "exclamationmark.triangle.fill"
        }
    }

    private var titleText: String {
        switch kind ?? .invalid {
        case .offline: return "Non riesco a raggiungere il tutor"
        case .unauthorized: return "Token non valido"
        case .tokenMissing: return "Manca il token"
        case .microphoneDenied: return "Microfono disattivato"
        case .rateLimited: return "Troppe richieste"
        case .retryable: return "Qualcosa non ha funzionato"
        case .tooShort: return "Sessione troppo breve"
        case .notConfigured, .invalid: return "Errore"
        }
    }
}
