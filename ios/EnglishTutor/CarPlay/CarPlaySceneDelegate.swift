import CarPlay

/// CarPlay, categoria "voice-based conversation" (iOS 26.4+, entitlement da richiedere ad Apple).
/// Linee guida: si entra direttamente nella conversazione vocale, pochi elementi a schermo,
/// al massimo tre livelli di template, sessione audio attiva solo durante la conversazione.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private let engine = ConversationEngine.shared
    private var observation: Task<Void, Never>?

    private static let listeningID = "listening"
    private static let speakingID = "speaking"
    private static let thinkingID = "thinking"
    private static let idleID = "idle"

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        interfaceController.setRootTemplate(makeRootTemplate(), animated: false, completion: nil)
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        observation?.cancel()
        engine.stop()
        self.interfaceController = nil
    }

    private func makeRootTemplate() -> CPTemplate {
        let free = CPListItem(text: "Chiacchierata libera", detailText: "Proponi tu l'argomento a voce")
        free.handler = { [weak self] _, done in
            self?.startConversation(topic: nil)
            done()
        }
        let news = CPListItem(text: "Attualità", detailText: "Un tema dalle notizie di oggi")
        news.handler = { [weak self] _, done in
            Task { @MainActor in
                let topic = try? await self?.engine.fetchTopics().first
                self?.startConversation(topic: topic)
                done()
            }
        }
        let template = CPListTemplate(title: "English Tutor", sections: [CPListSection(items: [free, news])])
        return template
    }

    private func startConversation(topic: ProxyClient.Topic?) {
        let states = [
            CPVoiceControlState(identifier: Self.listeningID, titleVariants: ["Ti ascolto"], image: nil, repeats: true),
            CPVoiceControlState(identifier: Self.thinkingID, titleVariants: ["Ci penso"], image: nil, repeats: true),
            CPVoiceControlState(identifier: Self.speakingID, titleVariants: ["Parla il tutor"], image: nil, repeats: true),
            CPVoiceControlState(identifier: Self.idleID, titleVariants: ["Pronto"], image: nil, repeats: false),
        ]
        let voice = CPVoiceControlTemplate(voiceControlStates: states)
        interfaceController?.pushTemplate(voice, animated: true, completion: nil)
        Task { await engine.start(topic: topic) }

        // Aggiorna lo stato mostrato in auto seguendo il motore della conversazione.
        observation?.cancel()
        observation = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let id: String = switch engine.state {
                case .listening: Self.listeningID
                case .thinking, .starting: Self.thinkingID
                case .speaking: Self.speakingID
                case .idle, .error: Self.idleID
                }
                if voice.activeStateIdentifier != id { voice.activateVoiceControlState(withIdentifier: id) }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}
