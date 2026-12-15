import CarPlay

/// CarPlay, categoria "voice-based conversation" (iOS 26.4+, entitlement da richiedere ad Apple).
/// Linee guida: si entra direttamente nella conversazione vocale, pochi elementi a schermo,
/// al massimo tre livelli di template, sessione audio attiva solo durante la conversazione.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private let engine = ConversationEngine.shared
    private var observation: Task<Void, Never>?
    private var rootTemplate: CPListTemplate?
    private var alertShown = false

    private static let listeningID = "listening"
    private static let speakingID = "speaking"
    private static let thinkingID = "thinking"
    private static let pausedID = "paused"
    private static let idleID = "idle"

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        let root = makeRootTemplate()
        rootTemplate = root
        interfaceController.setRootTemplate(root, animated: false, completion: nil)
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        observation?.cancel()
        engine.stop()
        self.interfaceController = nil
    }

    /// Voci della lista radice: chiacchierata libera, attualità e, se c'è un punto debole attivo, l'esercizio a voce.
    private func makeRootItems() -> [CPListItem] {
        let free = CPListItem(text: "Chiacchierata libera", detailText: "Proponi tu l'argomento a voce")
        free.handler = { [weak self] _, done in
            self?.startConversation(topic: nil)
            done()
        }
        let news = CPListItem(text: "Attualità", detailText: "Un tema dalle notizie di oggi")
        news.handler = { [weak self] _, done in
            Task { @MainActor in
                do {
                    let topic = try await self?.engine.fetchTopics().first
                    self?.startConversation(topic: topic)
                } catch {
                    self?.showAlert(title: "Notizie non disponibili")
                }
                done()
            }
        }
        var items = [free, news]
        if let proposal = WeakPointRegistry.shared.recommendedExercise(carPlay: true) {
            let exercise = CPListItem(text: "Esercizio a voce", detailText: "\(proposal.shortTitle), 3 minuti")
            exercise.handler = { [weak self] _, done in
                self?.startExercise(proposal)
                done()
            }
            items.append(exercise)
        }
        return items
    }

    private func makeRootTemplate() -> CPListTemplate {
        CPListTemplate(title: "English Tutor", sections: [CPListSection(items: makeRootItems())])
    }

    private func refreshRoot() {
        rootTemplate?.updateSections([CPListSection(items: makeRootItems())])
    }

    private func startConversation(topic: ProxyClient.Topic?) {
        presentVoiceTemplate()
        Task { await engine.start(topic: topic) }
    }

    private func startExercise(_ proposal: ExerciseProposal) {
        presentVoiceTemplate()
        Task { await engine.startExercise(proposal) }
    }

    private func showAlert(title: String) {
        let ok = CPAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.interfaceController?.dismissTemplate(animated: true, completion: nil)
        }
        interfaceController?.presentTemplate(CPAlertTemplate(titleVariants: [title], actions: [ok]), animated: true, completion: nil)
    }

    /// Titolo breve dell'avviso per tipo di errore (il dettaglio è sull'iPhone).
    private func alertTitle(for kind: ProxyError.Kind?) -> String {
        switch kind {
        case .unauthorized, .tokenMissing: "Token non valido"
        case .microphoneDenied: "Microfono disattivato"
        case .offline: "Connessione assente"
        default: "Errore, riprova"
        }
    }

    private func presentVoiceTemplate() {
        let states = [
            CPVoiceControlState(identifier: Self.listeningID, titleVariants: ["Ti ascolto"], image: nil, repeats: true),
            CPVoiceControlState(identifier: Self.thinkingID, titleVariants: ["Ci penso"], image: nil, repeats: true),
            CPVoiceControlState(identifier: Self.speakingID, titleVariants: ["Parla il tutor"], image: nil, repeats: true),
            CPVoiceControlState(identifier: Self.pausedID, titleVariants: ["In pausa"], image: nil, repeats: false),
            CPVoiceControlState(identifier: Self.idleID, titleVariants: ["Pronto"], image: nil, repeats: false),
        ]
        let voice = CPVoiceControlTemplate(voiceControlStates: states)
        interfaceController?.pushTemplate(voice, animated: true, completion: nil)
        alertShown = false

        // Aggiorna lo stato mostrato in auto seguendo il motore; a fine sessione torna alla lista radice.
        observation?.cancel()
        observation = Task { @MainActor [weak self] in
            var wasActive = false
            while !Task.isCancelled {
                guard let self else { return }
                let id: String = switch engine.state {
                case .listening: Self.listeningID
                case .thinking, .starting: Self.thinkingID
                case .speaking: Self.speakingID
                case .paused: Self.pausedID
                case .idle, .error: Self.idleID
                }
                if voice.activeStateIdentifier != id { voice.activateVoiceControlState(withIdentifier: id) }

                if case .error = engine.state, !alertShown {
                    alertShown = true
                    showAlert(title: alertTitle(for: engine.errorKind))
                    engine.stop()
                }
                if engine.state == .idle, wasActive {
                    wasActive = false
                    refreshRoot()
                    interfaceController?.popToRootTemplate(animated: true, completion: nil)
                    return
                }
                if engine.state != .idle { wasActive = true }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}
