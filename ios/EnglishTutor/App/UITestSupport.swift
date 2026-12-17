import Foundation
import SwiftData

/// Argomenti di lancio per le prove automatiche (schermate catturate nel simulatore in CI).
/// Senza questi argomenti l'app si comporta come sempre.
///
/// - `-uiTestSkipOnboarding`: non presenta l'onboarding.
/// - `-uiTestTab parla|esercizi|sessioni|progressi`: scheda iniziale.
/// - `-uiTestSettings`: apre subito le Impostazioni (da usare insieme a `-uiTestSkipOnboarding`).
/// - `-uiTestTopicPicker`: apre subito la scelta dell'argomento, come il pulsante "Scegli un argomento" (da usare insieme
///   a `-uiTestSkipOnboarding`).
/// - `-uiTestSampleData`: archivio SwiftData in memoria con dati d'esempio (vedi `UITestSupport`).
/// - `-uiTestToken <valore>`: salva il valore come token di accesso nel Keychain (mai stampato).
/// - `-uiTestAutoConversation`: apre da sola la chiacchierata libera e invia un turno testuale (vedi `UITestDriver`).
/// - `-uiTestAutoExercise`: avvia da solo l'esercizio consigliato (serve `-uiTestSampleData`).
/// - `-uiTestAutoAssessment intro|reading|speaking|listening|grammar`: apre da solo il test di livello e lo porta
///   all'inizio di quella sezione (serve `-uiTestSkipOnboarding`; vedi `UITestDriver`).
/// Con uno dei `-uiTestAuto...` il motore scrive su stdout righe `UITEST ...` a ogni cambio di stato.
enum UITestOptions {
    private static let arguments: [String] = ProcessInfo.processInfo.arguments

    static var skipOnboarding: Bool { arguments.contains("-uiTestSkipOnboarding") }
    static var openSettings: Bool { arguments.contains("-uiTestSettings") }
    /// Apre da sola la scelta dell'argomento; richiede `-uiTestSkipOnboarding`.
    static var openTopicPicker: Bool { arguments.contains("-uiTestTopicPicker") && skipOnboarding }
    static var sampleData: Bool { arguments.contains("-uiTestSampleData") }
    static var autoConversation: Bool { arguments.contains("-uiTestAutoConversation") }
    static var autoExercise: Bool { arguments.contains("-uiTestAutoExercise") }
    /// Sezione del test di livello da aprire (`intro`, `reading`, `speaking`, `listening`, `grammar`); nil se assente o non valido.
    static var autoAssessment: String? {
        guard let index = arguments.firstIndex(of: "-uiTestAutoAssessment"), index + 1 < arguments.count else { return nil }
        let value: String = arguments[index + 1]
        let valid: [String] = ["intro", "reading", "speaking", "listening", "grammar"]
        return valid.contains(value) ? value : nil
    }
    /// Vero solo con uno degli argomenti automatici: attiva diagnostica e tolleranza del microfono.
    static var diagnostics: Bool { autoConversation || autoExercise || autoAssessment != nil }

    /// Riga di diagnostica per il log del simulatore. Non fa nulla senza gli argomenti automatici.
    static func log(_ message: String) {
        // Scrittura diretta: print su file è bufferizzato e le righe andrebbero perse se l'app viene chiusa.
        if diagnostics { FileHandle.standardOutput.write(Data(("UITEST " + message + "\n").utf8)) }
    }

    /// Salva il token passato con `-uiTestToken` nel Keychain, dove lo legge `ProxyClient.current`.
    static func applyToken() {
        guard let index = arguments.firstIndex(of: "-uiTestToken"), index + 1 < arguments.count else { return }
        let value: String = arguments[index + 1]
        guard !value.isEmpty else { return }
        Keychain.set(value, for: "appToken")
        FileHandle.standardOutput.write(Data("UITEST token impostato (lunghezza \(value.count))\n".utf8))
    }

    static var initialTab: AppTab? {
        guard let index = arguments.firstIndex(of: "-uiTestTab"), index + 1 < arguments.count else { return nil }
        let value: String = arguments[index + 1]
        if value == "parla" { return AppTab.talk }
        if value == "esercizi" { return AppTab.exercises }
        if value == "sessioni" { return AppTab.sessions }
        if value == "progressi" { return AppTab.progress }
        return nil
    }
}

/// Guida le conversazioni automatiche delle prove in CI e ne scrive lo stato su stdout (`UITEST ...`).
@MainActor
enum UITestDriver {
    private static let userTurn: String = "Hello, I work here since ten years. Can you hear me?"

    private static func describe(_ state: ConversationEngine.State) -> String {
        switch state {
        case .idle: return "idle"
        case .starting: return "starting"
        case .listening: return "listening"
        case .thinking: return "thinking"
        case .speaking: return "speaking"
        case .paused: return "paused"
        case .error(let message): return "error(" + message + ")"
        }
    }

    static func run(router: AppRouter) async {
        guard UITestOptions.diagnostics else { return }
        if let target = UITestOptions.autoAssessment {
            await runAssessment(target: target, router: router)
            return
        }
        let engine: ConversationEngine = ConversationEngine.shared
        Task { await monitor(engine) }
        guard UITestOptions.skipOnboarding else {
            UITestOptions.log("serve -uiTestSkipOnboarding: nessun avvio automatico")
            return
        }
        try? await Task.sleep(for: .seconds(1.5))

        if UITestOptions.autoExercise {
            guard let proposal = WeakPointRegistry.shared.recommendedExercise() else {
                UITestOptions.log("nessun esercizio consigliato (serve -uiTestSampleData)")
                return
            }
            UITestOptions.log("avvio esercizio " + proposal.weakPointKey)
            router.startExercise(proposal)
            return
        }

        UITestOptions.log("avvio chiacchierata libera")
        router.startConversation(topic: nil, useDefault: true)
        var sent = false
        for _ in 0..<80 {
            let state: ConversationEngine.State = engine.state
            if state == .listening || state == .speaking {
                await engine.sendUserText(userTurn)
                sent = true
                break
            }
            if case .error = state { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        if sent {
            UITestOptions.log("turno testuale inviato, turni=" + String(engine.session?.turns.count ?? 0))
        } else {
            UITestOptions.log("turno NON inviato: stato=" + describe(engine.state))
        }
    }

    // MARK: Test di livello

    private static func describe(_ phase: AssessmentEngine.Phase) -> String {
        switch phase {
        case .idle: return "idle"
        case .preparing: return "preparing"
        case .intro(let section): return "intro(" + String(section) + ")"
        case .running: return "running"
        case .sectionError(let message): return "sectionError(" + message + ")"
        case .computing: return "computing"
        case .profileFailed(let message): return "profileFailed(" + message + ")"
        case .failed(let message): return "failed(" + message + ")"
        case .completed: return "completed"
        }
    }

    private static func runAssessment(target: String, router: AppRouter) async {
        guard UITestOptions.skipOnboarding else {
            UITestOptions.log("test serve -uiTestSkipOnboarding: nessun avvio automatico")
            return
        }
        let engine: AssessmentEngine = AssessmentEngine.shared
        Task { await monitorAssessment(engine) }
        try? await Task.sleep(for: .seconds(1.5))
        UITestOptions.log("test avvio test di livello, sezione richiesta=" + target)
        router.openAssessment()
        if target == "intro" { return }

        var number: Int = 1
        if target == "speaking" { number = 2 }
        if target == "listening" { number = 3 }
        if target == "grammar" { number = 4 }

        try? await Task.sleep(for: .seconds(1))
        await engine.prepare(restart: true)
        guard case .intro = engine.phase else {
            UITestOptions.log("test preparazione NON riuscita: fase=" + describe(engine.phase))
            return
        }
        UITestOptions.log("test forma scaricata: " + (engine.form?.formId ?? "?") + " versione=" + String(engine.form?.version ?? 0))
        engine.uiTestJump(toSection: number)
        try? await Task.sleep(for: .seconds(2.5))
        UITestOptions.log("test inizio sezione " + String(number))
        engine.beginSection()
        if target == "listening" { await driveListening(engine) }
    }

    /// Brano d'ascolto: lo lascia suonare, poi usa i metodi pubblici del motore come i pulsanti della vista.
    private static func driveListening(_ engine: AssessmentEngine) async {
        var replayDone: Bool = false
        for _ in 0..<1200 {
            try? await Task.sleep(for: .milliseconds(500))
            if engine.stepKind == AssessmentEngine.StepKind.question {
                UITestOptions.log("test prima domanda chiusa visibile: " + engine.currentItemId)
                return
            }
            if case .sectionError = engine.phase { return }
            if case .failed = engine.phase { return }
            if engine.canReplay || engine.canContinue {
                // Si lascia visibile la schermata con i pulsanti prima di toccarli.
                try? await Task.sleep(for: .seconds(6))
                if engine.canReplay && !replayDone {
                    replayDone = true
                    UITestOptions.log("test simulo Riascolta")
                    engine.replayPassage()
                } else if engine.canContinue {
                    UITestOptions.log("test simulo Vai alle domande")
                    engine.continueToQuestions()
                }
            }
        }
    }

    /// Controlla il motore del test ogni 100 ms e scrive una riga a ogni cambiamento (mai il token).
    private static func monitorAssessment(_ engine: AssessmentEngine) async {
        var last: String = ""
        while !Task.isCancelled {
            var line: String = "test fase=" + describe(engine.phase)
            line += " sezione=" + String(engine.section)
            line += " passo=" + engine.stepKind.rawValue
            line += " n=" + String(engine.stepIndex + 1) + "/" + String(engine.stepCount)
            line += " item=" + (engine.currentItemId.isEmpty ? "-" : engine.currentItemId)
            line += " attivita=" + String(describing: engine.activity)
            line += " opzioni=" + String(engine.options.count)
            line += " traccia=" + String(engine.outline.count)
            line += " nonSo=" + (engine.canSkip ? "si" : "no")
            line += " riascolta=" + (engine.canReplay ? "si" : "no")
            line += " vaiAlleDomande=" + (engine.canContinue ? "si" : "no")
            line += " riascoltoUsato=" + (engine.uiTestReplayUsed ? "si" : "no")
            if !engine.uiTestAudioNote.isEmpty { line += " audio[" + engine.uiTestAudioNote + "]" }
            if !engine.notices.isEmpty { line += " avvisi[" + engine.notices.joined(separator: " | ") + "]" }
            if let kind = engine.errorKind { line += " tipoErrore=" + String(describing: kind) }
            if line != last {
                UITestOptions.log(line)
                last = line
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Controlla il motore ogni 100 ms e scrive una riga a ogni cambiamento.
    private static func monitor(_ engine: ConversationEngine) async {
        var last: String = ""
        while !Task.isCancelled {
            let turns: Int = engine.session?.turns.count ?? 0
            var tutorText: Bool = false
            if let session = engine.session {
                tutorText = session.turns.contains { (turn: Turn) -> Bool in turn.role == "assistant" && !turn.content.isEmpty }
            }
            var line: String = "stato=" + describe(engine.state)
            line += " turni=" + String(turns)
            line += " testoTutor=" + (tutorText ? "si" : "no")
            line += " voce=" + (engine.latenciesMs.isEmpty ? "no" : "si")
            if let kind = engine.errorKind { line += " tipoErrore=" + String(describing: kind) }
            if line != last {
                UITestOptions.log(line)
                last = line
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

/// Dati d'esempio per le schermate Sessioni, Esercizi e Progressi. Costruiti con i tipi reali
/// (modelli SwiftData e tipi Codable del filo), senza rete e senza passare da `WeakPointRegistry`.
@MainActor
enum UITestSupport {
    private static func daysAgo(_ days: Double) -> Date {
        Date().addingTimeInterval(-days * 86400)
    }

    private static func addTurn(_ session: TutorSession, _ role: String, _ text: String, pronunciation: PronunciationSummary? = nil) {
        let turn = Turn(index: session.turns.count, role: role, content: text, pronunciation: pronunciation)
        turn.createdAt = session.startedAt.addingTimeInterval(Double(session.turns.count) * 25)
        session.turns.append(turn)
    }

    private static func addOccurrence(
        _ point: WeakPoint, context: ModelContext, sessionId: UUID, date: Date, source: String, count: Int,
        severity: String, original: String, corrected: String, practice: String, explanation: String,
        ipa: String?, turnIndex: Int?
    ) {
        let occurrence = ErrorOccurrence(
            sessionId: sessionId, date: date, source: source, count: count, maxSeverity: severity,
            original: original, corrected: corrected, practiceSentence: practice, explanation: explanation,
            ipa: ipa, turnIndex: turnIndex
        )
        context.insert(occurrence)
        occurrence.weakPoint = point
    }

    private static func criterion(_ level: String, _ evidence: String) -> AssessmentProfile.Criterion {
        AssessmentProfile.Criterion(level: level, value: AssessmentScoring.value(forLevel: level), evidence: evidence)
    }

    static func seed(into context: ModelContext) {
        let patternPerfect = "present_perfect_for_since"
        let patternArticle = "missing_article"
        let patternTh = "th_voiceless"
        let keyPerfect = "grammar_present_perfect_vs_past/" + patternPerfect
        let keyArticle = "grammar_articles/" + patternArticle
        let keyTh = "pronunciation_th/" + patternTh
        let labelPerfect = "Present perfect with for and since"
        let labelArticle = "Missing article before singular nouns"
        let labelTh = "Voiceless th in think and three"

        // MARK: Sessione 1: conversazione libera, analizzata

        let sessionA = TutorSession(mode: "free", topicTitle: nil)
        sessionA.startedAt = daysAgo(9)
        sessionA.endedAt = sessionA.startedAt.addingTimeInterval(11 * 60)
        sessionA.analysisStatus = "done"
        sessionA.analysisModel = "sample"
        context.insert(sessionA)

        let pronA1 = PronunciationSummary(
            overall: 72, accuracy: 74, fluency: 80, prosody: 68,
            words: [
                PronunciationSummary.Word(word: "three", accuracy: 52, error: "Mispronunciation",
                                          phonemes: [PronunciationSummary.Phoneme(p: "θ", score: 38)]),
                PronunciationSummary.Word(word: "geodatabase", accuracy: 71, error: "None",
                                          phonemes: [PronunciationSummary.Phoneme(p: "dʒ", score: 63)]),
            ],
            prosodyIssues: []
        )
        let pronA3 = PronunciationSummary(
            overall: 78, accuracy: 80, fluency: 83, prosody: 72,
            words: [
                PronunciationSummary.Word(word: "authentication", accuracy: 64, error: "Mispronunciation",
                                          phonemes: [PronunciationSummary.Phoneme(p: "θ", score: 45),
                                                     PronunciationSummary.Phoneme(p: "ɛ", score: 58)]),
            ],
            prosodyIssues: ["unexpected pause before \"schema\""]
        )
        let pronA5 = PronunciationSummary(
            overall: 84, accuracy: 86, fluency: 85, prosody: 79,
            words: [],
            prosodyIssues: []
        )
        addTurn(sessionA, "assistant", "Hi Gianluca! Let's talk about your week. What have you been working on?")
        addTurn(sessionA, "user", "I work on the new geodatabase migration since three weeks.", pronunciation: pronA1)
        addTurn(sessionA, "assistant", "Got it, a migration that has been running for three weeks. How is it going?")
        addTurn(sessionA, "user", "It is going well, but we have problem with the authentication.", pronunciation: pronA3)
        addTurn(sessionA, "assistant", "A problem with authentication can be tricky. What exactly is failing?")
        addTurn(sessionA, "user", "The users cannot log in when they use single sign-on from the portal.", pronunciation: pronA5)
        addTurn(sessionA, "assistant", "I see. Check the token lifetime first. Good work today, see you next time.")

        let correctionPerfect = SessionReview.Correction(
            turnIndex: 1,
            original: "I work on the new geodatabase migration since three weeks.",
            corrected: "I have been working on the new geodatabase migration for three weeks.",
            category: "grammar_present_perfect_vs_past", pattern: patternPerfect, patternLabel: labelPerfect,
            explanation: "Use the present perfect continuous with for or since for an action that started in the past and continues now.",
            explanationIt: "Per un'azione iniziata nel passato e ancora in corso si usa il present perfect continuous con for o since.",
            severity: "high", confidence: "high", occurrencesInSession: 2, ipa: nil,
            practiceSentence: "We have been testing the service for two days."
        )
        let correctionArticle = SessionReview.Correction(
            turnIndex: 3,
            original: "we have problem with the authentication",
            corrected: "we have a problem with authentication",
            category: "grammar_articles", pattern: patternArticle, patternLabel: labelArticle,
            explanation: "Singular countable nouns need an article, and authentication is uncountable here, so no article.",
            explanationIt: "I nomi singolari numerabili vogliono l'articolo; authentication qui è non numerabile e non lo vuole.",
            severity: "medium", confidence: "high", occurrencesInSession: 1, ipa: nil,
            practiceSentence: "We have an issue with the portal."
        )
        let summaryA = SessionReview.Summary(
            topics: ["Geodatabase migration", "Single sign-on problem"],
            overallComment: "Conversazione chiara e scorrevole. Le due forme da curare sono il present perfect con for e l'articolo davanti a problem.",
            strengths: ["Spiega bene il problema tecnico", "Buon ritmo e poche esitazioni"],
            reviewPriorities: [
                SessionReview.ReviewPriority(category: "grammar_present_perfect_vs_past", pattern: patternPerfect,
                                             advice: "Con for e since per un'azione ancora in corso: have been working."),
            ],
            vocabularyUsedWell: [
                SessionReview.VocabularyUsed(expression: "single sign-on", quote: "when they use single sign-on from the portal"),
            ],
            expressionsToLearn: [
                SessionReview.ExpressionToLearn(expression: "token lifetime", meaning: "durata di validità del token",
                                                insteadOf: "how long the token lives"),
            ],
            pronunciationFocus: [
                SessionReview.PronunciationFocus(target: "three", category: "pronunciation_th", ipa: "θ",
                                                 evidence: "three, authentication"),
            ],
            deliveryComment: "Una pausa fuori posto prima di schema.",
            activePointsCheck: [
                SessionReview.PointCheck(key: keyPerfect, status: "error_seen", evidence: "since three weeks"),
                SessionReview.PointCheck(key: keyArticle, status: "error_seen", evidence: "we have problem"),
            ],
            nextSessionSuggestion: "Racconta una demo che hai fatto di recente usando il present perfect."
        )
        let reviewA = SessionReview(
            corrections: [correctionPerfect, correctionArticle],
            summary: summaryA,
            exerciseResult: SessionReview.ExerciseResult(itemsAttempted: 0, firstAttemptCorrect: 0, correctAfterHelp: 0, notCorrected: 0)
        )
        sessionA.analysisJSON = try? JSONEncoder().encode(reviewA)

        // MARK: Sessione 2: esercizio sul suono th, analizzata

        let sessionB = TutorSession(mode: "exercise", topicTitle: Taxonomy.shared.titleIt("pronunciation_th"))
        sessionB.startedAt = daysAgo(3)
        sessionB.endedAt = sessionB.startedAt.addingTimeInterval(5 * 60)
        sessionB.analysisStatus = "done"
        sessionB.analysisModel = "sample"
        let record = ExerciseRecord(weakPointKey: keyTh, exerciseType: "minimal_pairs", stage: "guided", items: 6)
        sessionB.exerciseJSON = try? JSONEncoder().encode(record)
        context.insert(sessionB)

        let pronB2 = PronunciationSummary(
            overall: 60, accuracy: 58, fluency: 80, prosody: nil,
            words: [PronunciationSummary.Word(word: "sink", accuracy: 55, error: "Mispronunciation", phonemes: [])],
            prosodyIssues: []
        )
        let pronB6 = PronunciationSummary(
            overall: 62, accuracy: 60, fluency: 82, prosody: nil,
            words: [PronunciationSummary.Word(word: "tree", accuracy: 50, error: "Mispronunciation", phonemes: [])],
            prosodyIssues: []
        )
        addTurn(sessionB, "user", "I'm ready, let's start.")
        addTurn(sessionB, "assistant", "Quick drill on the th sound, about five minutes. Say it after me: think.")
        addTurn(sessionB, "user", "Sink.", pronunciation: pronB2)
        addTurn(sessionB, "assistant", "Almost. Put your tongue between your teeth: think. Again.")
        addTurn(sessionB, "user", "Think.")
        addTurn(sessionB, "assistant", "That's it. Now: three.")
        addTurn(sessionB, "user", "Tree.", pronunciation: pronB6)
        addTurn(sessionB, "assistant", "Not quite. Three. Once more.")
        addTurn(sessionB, "user", "Three.")
        addTurn(sessionB, "assistant", "Good. Use it in your next meeting with the vendor.")

        let correctionThA = SessionReview.Correction(
            turnIndex: 2, original: "Sink", corrected: "Think",
            category: "pronunciation_th", pattern: patternTh, patternLabel: labelTh,
            explanation: "The th is made with the tongue between the teeth, not with s.",
            explanationIt: "Il th si fa con la lingua tra i denti, non con la s.",
            severity: "medium", confidence: "high", occurrencesInSession: 1, ipa: "θ",
            practiceSentence: "I think the third thing is the thread."
        )
        let correctionThB = SessionReview.Correction(
            turnIndex: 6, original: "Tree", corrected: "Three",
            category: "pronunciation_th", pattern: patternTh, patternLabel: labelTh,
            explanation: "Do not replace th with t.",
            explanationIt: "Non sostituire il th con la t.",
            severity: "medium", confidence: "high", occurrencesInSession: 1, ipa: "θ",
            practiceSentence: "Three thousand features were thoroughly tested."
        )
        let summaryB = SessionReview.Summary(
            topics: ["Suono th"],
            overallComment: "Il th migliora dopo l'aiuto, ma al primo tentativo torna la s o la t.",
            strengths: ["Corregge bene al secondo tentativo"],
            reviewPriorities: [
                SessionReview.ReviewPriority(category: "pronunciation_th", pattern: patternTh,
                                             advice: "Lingua tra i denti, senza spingere l'aria come per la s."),
            ],
            vocabularyUsedWell: [],
            expressionsToLearn: [],
            pronunciationFocus: [
                SessionReview.PronunciationFocus(target: "think", category: "pronunciation_th", ipa: "θ", evidence: "sink, tree"),
            ],
            deliveryComment: nil,
            activePointsCheck: [
                SessionReview.PointCheck(key: keyTh, status: "error_seen", evidence: "sink for think"),
            ],
            nextSessionSuggestion: "Ripeti l'esercizio tra un paio di giorni."
        )
        let reviewB = SessionReview(
            corrections: [correctionThA, correctionThB],
            summary: summaryB,
            exerciseResult: SessionReview.ExerciseResult(itemsAttempted: 3, firstAttemptCorrect: 1, correctAfterHelp: 2, notCorrected: 0)
        )
        sessionB.analysisJSON = try? JSONEncoder().encode(reviewB)

        // MARK: Test di livello: due risultati completati a 4 settimane

        let test1 = makeTest(kind: "baseline", takenAt: daysAgo(29), levels: ["B1+", "B1+", "B2", "B1+", "B2", "B1+"],
                             values: (82, 74, 70, 66), keyPerfect: keyPerfect, patternPerfect: patternPerfect,
                             labelPerfect: labelPerfect)
        let test2 = makeTest(kind: "periodic", takenAt: daysAgo(1), levels: ["B2", "B2", "B2", "B2", "B2", "B2"],
                             values: (86, 79, 75, 71), keyPerfect: keyPerfect, patternPerfect: patternPerfect,
                             labelPerfect: labelPerfect)
        context.insert(test1)
        context.insert(test2)

        // MARK: Punti deboli attivi, con occorrenze

        let pointPerfect = WeakPoint(key: keyPerfect, category: "grammar_present_perfect_vs_past", pattern: patternPerfect, label: labelPerfect)
        let pointTh = WeakPoint(key: keyTh, category: "pronunciation_th", pattern: patternTh, label: labelTh)
        let pointArticle = WeakPoint(key: keyArticle, category: "grammar_articles", pattern: patternArticle, label: labelArticle)
        let points: [WeakPoint] = [pointPerfect, pointTh, pointArticle]
        let scores: [Double] = [2.6, 2.1, 1.5]
        let stages: [String] = ["guided", "guided", "controlled"]
        for (i, point) in points.enumerated() {
            point.status = "active"
            point.stage = stages[i]
            point.score = scores[i]
            point.activeSince = daysAgo(28)
            point.lastSeenAt = daysAgo(i == 1 ? 3 : 9)
            point.userOverride = "active"
            point.userOverrideAt = daysAgo(2)
            context.insert(point)
        }
        pointTh.lastExerciseAt = sessionB.endedAt

        addOccurrence(pointPerfect, context: context, sessionId: UUID(), date: daysAgo(27), source: "session", count: 1,
                      severity: "high", original: "I live here since 2019.", corrected: "I have lived here since 2019.",
                      practice: "We have supported this client since 2021.", explanation: "Use the present perfect with since.",
                      ipa: nil, turnIndex: 2)
        addOccurrence(pointPerfect, context: context, sessionId: test1.id, date: daysAgo(29), source: "assessment", count: 1,
                      severity: "high", original: "I work here since two years.", corrected: "I have worked here for two years.",
                      practice: "I have been working with GIS for ten years.", explanation: "",
                      ipa: nil, turnIndex: nil)
        addOccurrence(pointPerfect, context: context, sessionId: sessionA.id, date: daysAgo(9), source: "session", count: 2,
                      severity: "high", original: correctionPerfect.original, corrected: correctionPerfect.corrected,
                      practice: correctionPerfect.practiceSentence, explanation: correctionPerfect.explanation,
                      ipa: nil, turnIndex: 1)
        addOccurrence(pointArticle, context: context, sessionId: sessionA.id, date: daysAgo(9), source: "session", count: 1,
                      severity: "medium", original: correctionArticle.original, corrected: correctionArticle.corrected,
                      practice: correctionArticle.practiceSentence, explanation: correctionArticle.explanation,
                      ipa: nil, turnIndex: 3)
        addOccurrence(pointArticle, context: context, sessionId: test1.id, date: daysAgo(29), source: "assessment", count: 1,
                      severity: "medium", original: "I need update the layer.", corrected: "I need to update the layer.",
                      practice: "We need a new service for the portal.", explanation: "",
                      ipa: nil, turnIndex: nil)
        addOccurrence(pointArticle, context: context, sessionId: UUID(), date: daysAgo(16), source: "session", count: 2,
                      severity: "medium", original: "She sent me report yesterday.", corrected: "She sent me a report yesterday.",
                      practice: "Please send me a summary.", explanation: "A singular countable noun needs an article.",
                      ipa: nil, turnIndex: 4)
        addOccurrence(pointTh, context: context, sessionId: sessionB.id, date: daysAgo(3), source: "exercise", count: 1,
                      severity: "medium", original: correctionThA.original, corrected: correctionThA.corrected,
                      practice: correctionThA.practiceSentence, explanation: correctionThA.explanation,
                      ipa: "θ", turnIndex: 2)
        addOccurrence(pointTh, context: context, sessionId: sessionB.id, date: daysAgo(3), source: "exercise", count: 1,
                      severity: "medium", original: correctionThB.original, corrected: correctionThB.corrected,
                      practice: correctionThB.practiceSentence, explanation: correctionThB.explanation,
                      ipa: "θ", turnIndex: 6)
        addOccurrence(pointTh, context: context, sessionId: test2.id, date: daysAgo(1), source: "assessment", count: 1,
                      severity: "medium", original: "tree thousand", corrected: "three thousand",
                      practice: "The third thing is the thread.", explanation: "",
                      ipa: "θ", turnIndex: nil)

        // MARK: Tentativo di esercizio

        context.insert(ExerciseAttempt(
            date: sessionB.endedAt ?? daysAgo(3), sessionId: sessionB.id, weakPointKey: keyTh,
            exerciseType: "minimal_pairs", stage: "guided",
            itemsAttempted: 3, firstAttemptCorrect: 1, correctAfterHelp: 2, notCorrected: 0
        ))

        try? context.save()
    }

    /// Un test completato con profilo, misure grezze e esito del calcolo.
    /// `levels`: complessivo, pronuncia, fluenza, grammatica, lessico, ascolto.
    /// `values`: percentuali grezze (lettura, parlato, ascolto chiuso, grammatica).
    private static func makeTest(
        kind: String, takenAt: Date, levels: [String], values: (Double, Double, Double, Double),
        keyPerfect: String, patternPerfect: String, labelPerfect: String
    ) -> AssessmentResult {
        let result = AssessmentResult(kind: kind, formId: "sample-form", formVersion: 1)
        result.takenAt = takenAt
        result.startedAt = takenAt.addingTimeInterval(-20 * 60)
        result.status = "completed"
        result.nextSection = 5
        result.rubricVersion = "sample"
        result.scoringVersion = AssessmentScoring.version
        result.model = "sample"

        let overallLevel: String = levels[0]
        let areas = AssessmentProfile.Areas(
            pronunciation: criterion(levels[1], "Pronuncia chiara, con qualche errore sul th."),
            fluency: criterion(levels[2], "Parlato scorrevole con poche esitazioni."),
            grammar: criterion(levels[3], "Qualche errore sul present perfect e sugli articoli."),
            lexis: criterion(levels[4], "Lessico professionale adeguato."),
            listening: criterion(levels[5], "Comprende bene le conversazioni di lavoro.")
        )
        let overall = AssessmentProfile.Overall(level: overallLevel, value: AssessmentScoring.value(forLevel: overallLevel))
        let speakingCriteria = AssessmentProfile.SpeakingCriteria(
            range: criterion(levels[4], "Buona varietà."),
            grammaticalAccuracy: criterion(levels[3], "Qualche errore ricorrente."),
            fluencyCoherence: criterion(levels[2], "Discorso coerente."),
            interaction: criterion(levels[2], "Risponde in modo pertinente."),
            professionalLexis: criterion(levels[4], "Termini tecnici corretti.")
        )
        let task = AssessmentProfile.TaskResult(
            taskId: "speaking-1", insufficient: false,
            scores: AssessmentProfile.TaskScores(range: 3.5, grammaticalAccuracy: 3.0, fluencyCoherence: 3.5,
                                                 interaction: 3.5, professionalLexis: 3.5)
        )
        let profile = AssessmentProfile(
            areas: areas,
            overall: overall,
            speaking: AssessmentProfile.Speaking(criteria: speakingCriteria, tasks: [task]),
            itemScores: [AssessmentProfile.ItemScore(id: "gram-3", score: 0, note: "Present perfect con for", pattern: patternPerfect)],
            listeningOpenScores: [AssessmentProfile.ListeningOpenScore(id: "listen-open-1", score: 0.7)],
            activeWeakPoints: [
                AssessmentProfile.ActiveWeakPoint(
                    category: "grammar_present_perfect_vs_past", pattern: patternPerfect, patternLabel: labelPerfect,
                    exampleOriginal: "I work here since two years.", exampleCorrected: "I have worked here for two years.",
                    severity: "high", practiceSentence: "I have been working with GIS for ten years."
                ),
            ],
            criticalSounds: [
                AssessmentProfile.CriticalSound(ipa: "θ", words: ["think", "three", "thousand"], category: "pronunciation_th"),
            ],
            tutorAdvice: AssessmentProfile.TutorAdvice(startSpeed: "normal", vocabularyComplexity: "b2",
                                                       pronunciationEmphasis: "medium", notes: nil),
            reliability: AssessmentProfile.Reliability(flags: [], insufficientSections: [])
        )
        result.profileJSON = try? JSONEncoder().encode(profile)

        let raw = RawMetrics(
            reading: RawMetrics.Reading(accuracy: values.0, fluency: values.1, completeness: 98, prosody: values.1 - 4),
            speaking: RawMetrics.Speaking(accuracy: values.0 - 3, fluency: values.1 + 2, prosody: values.1 - 6),
            listeningClosedPercent: values.2,
            gramItemsPercent: values.3,
            lexisItemsPercent: values.3 + 4,
            listeningOpenPercent: values.2 - 5
        )
        result.rawMetricsJSON = try? JSONEncoder().encode(raw)
        return result
    }
}
