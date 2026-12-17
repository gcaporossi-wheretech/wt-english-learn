# Architettura iOS: strato dati, rete e logica

Per chi scrive le schermate di `docs/ux-ui.md`. Tutto ciò che non è una schermata è già fatto; questo documento elenca i tipi pubblici. Dove diverge da `ux-ui.md` vale `docs/contratti.md`. Il codice non è mai stato compilato su questo PC: la prima verifica è la CI.

Tutti i motori sono `@MainActor @Observable`, singleton con `.shared`; le schermate li leggono (`@State private var x = Engine.shared` o `@Environment`) e chiamano i metodi.

## Dati (SwiftData)

Contenitore: `DataStore.shared.container` (già collegato con `.modelContainer(...)` in `EnglishTutorApp`). Nelle viste: `@Query` e `@Environment(\.modelContext)`; fuori: `DataStore.shared.context` (MainActor). Date e JSON grezzi sono quelli del filo (camelCase).

| Modello | Campi (oltre a quelli ovvi) |
|---|---|
| `TutorSession` | `id, startedAt, mode` (`free`/`news`/`exercise`), `topicTitle, endedAt, analysisStatus` (`none/pending/done/failed/tooShort`), `analysisJSON, analysisModel, exerciseJSON, turns`. Calcolati: `orderedTurns, userTurnCount, analysisState: AnalysisStatus, duration, review: SessionReview?, exerciseRecord` |
| `Turn` | `index, role, content, pronunciationJSON, createdAt`; `pronunciation: PronunciationSummary?` |
| `WeakPoint` | `key` (`categoria/pattern`), `category, pattern, label, status` (`candidate/active/monitoring/dormant/resolved`), `stage` (`controlled/guided/free`), `activeSince, lastExerciseAt, lastSeenAt, userOverride` (`active/inactive/nil`), `userOverrideAt`, `score` (ultimo ricalcolo; per ordinare con `@Query`), `occurrences: [ErrorOccurrence], checks: [PointCheck]`, `isActive` |
| `ErrorOccurrence` | `sessionId` (sessione o test), `date, source` (`session/exercise/assessment`), `count, maxSeverity, original, corrected, practiceSentence, explanation, ipa, turnIndex, weakPoint` |
| `PointCheck` | `sessionId, date, status` (`error_seen/used_correctly/no_opportunity`), `evidence, weakPoint` |
| `ExerciseAttempt` | `date, sessionId, weakPointKey, exerciseType, stage, itemsAttempted, firstAttemptCorrect, correctAfterHelp, notCorrected` (`itemsAttempted = 0`: abbandonato o analisi fallita) |
| `AssessmentResult` | `takenAt` (completamento), `kind` (`baseline/periodic`), `formId, formVersion, rubricVersion, scoringVersion, model, status` (`inProgress/completed`), `nextSection` (1-4, 5 = fatte), `startedAt, requestJSON, computedJSON, rawMetricsJSON, profileJSON`. Calcolati: `isCompleted, profile: AssessmentProfile?, rawMetrics: RawMetrics?, isStale()` (in corso da > 7 giorni) |
| `NoiseCalibration` | `computedAt, metricsJSON, rubricVersion, scoringVersion, model`; `metrics: [String: Double]` |

Tipi `Codable` del filo (`Data/WireTypes.swift`): `SessionReview` (`corrections: [Correction]`, `summary: Summary`, `exerciseResult`), `AssessmentProfile` (`areas, overall, speaking, itemScores, listeningOpenScores, activeWeakPoints, criticalSounds, tutorAdvice, reliability`; `level`/`value` sono `nil` quando l'area non è valutabile), `AssessmentForm`, `LevelProfile`, `ExerciseSpec`, `RawMetrics`, `PingResponse`. Tassonomia: `Taxonomy.shared` (`titleIt(id)`, `groupName`, `mixGroup`, `categories`); `ErrorCategory` = `Taxonomy.Category`.

`PronunciationSummary` (`overall, accuracy, fluency, prosody?, words, prosodyIssues`, più `completeness?`): logica e soglie invariate.

## Impostazioni

`SettingsKey` (chiavi) e `AppSettings` (accesso): `onboardingDone`, `defaultTopicMode` (`"voice"`/`"news"`), `reminderEnabled`, `reminderWeeks` (2-8), `hapticsEnabled`, `proxyBaseURLOverride: String?`, `reminderSnoozedUntil`, `initialVoiceSpeed` (`"auto"`/`"normal"`/`"slow"`; `AppSettings.initialVoiceSpeed: SpeechSpeed?`, nil = automatica), `micSensitivity` (`"low"` predefinita / `"medium"` / `"high"`; `AppSettings.micSensitivity: MicSensitivity`, vedi "Microfono e cancello"). Per `@AppStorage` usare le stesse chiavi; i predefiniti sono registrati all'avvio (onboarding false, voice, promemoria off, 4 settimane, aptico on). `AppConfig.proxyBaseURL` applica l'override se è `https://...` o `http://localhost...` (`AppConfig.validatedProxyURL(_:)` per validare il campo). Dopo aver cambiato promemoria: `await ReminderService.shared.refresh()`. Token: `Keychain.get/set("appToken")`.

## Microfono e cancello (`Audio/MicrophoneGate.swift`)

Problema: con microfono e altoparlante del telefono l'app captava rumori e voci lontane. Soluzione: `MicrophoneGate` cattura il microfono con `AVAudioEngine`, voice processing di sistema attivo (eco, rumore) e controllo automatico del guadagno spento, converte in PCM 16 kHz 16 bit mono (`AVAudioConverter`) e lo passa ad Azure con `SPXPushAudioInputStream` + `SPXAudioConfiguration(streamInput:)`. Su ogni buffer misura l'RMS in dBFS: sopra la soglia l'audio passa (con pre-roll di 200 ms), sotto la soglia ad Azure arrivano zeri (il flusso resta continuo). Lo usano `SpeechRecognizerService` (conversazione, esercizi) e `UtteranceCapture` (test di livello).

- **Quando si usa**: sensibilità `low` o `medium` e rotta `AudioSessionManager.currentRouteKind() == .builtInSpeaker` (microfono e altoparlante del telefono). Con cuffie, auricolari, Bluetooth, auto, AirPlay o USB, e con `high`, si resta sul percorso di prima (`SPXAudioConfiguration()`, microfono aperto dall'SDK). Mai nel simulatore.
- **Soglie** (tutte in `MicGateTuning`, un punto solo): apertura `low` -38 dBFS, `medium` -46 dBFS; soglia effettiva = max(assoluta, rumore di fondo + margine 12/9 dB); isteresi 4 dB; tenuta 350 ms; pre-roll 200 ms; +6 dB mentre il tutor parla (eco residua). Il rumore di fondo si misura a cancello chiuso (scende in 0,3 s, sale in 3 s, massimo -45 dBFS).
- **Cambio di rotta**: `SpeechRecognizerService` ascolta `routeChangeNotification` (solo `newDeviceAvailable` e `oldDeviceUnavailable`) e, se cambia la necessità del cancello, riavvia l'ingresso (si perde il parlato in corso). Un `AVAudioEngineConfigurationChange` riavvia l'ingresso, al massimo due volte per avvio; se non arriva nessun buffer entro 1,5 s o la conversione fallisce, il cancello è disattivato fino al prossimo `start`.
- **Ripiego**: se voice processing, engine, convertitore o stream falliscono l'avvio torna al percorso di prima, senza errori all'utente; il motivo è nel log `UITEST ...` (`cancello microfono non disponibile, ripiego: ...`). Un solo gate attivo alla volta (`MicrophoneGate.start` ferma il precedente); `stop()` rimuove tap, ferma l'engine e chiude lo stream in ogni uscita (stop, pausa, errore, riavvio).
- **Livello reale**: `ConversationEngine.inputLevel` (0...1, scala -60...-20 dBFS) e `isGateOpen` vengono letti dal gate ogni 80 ms. Senza cancello `isGateOpen` è sempre `true` e `inputLevel` torna a pulsare con il riconoscimento.
- **Barge-in**: con l'altoparlante servono almeno 2 parole nel parziale e, con il cancello, cancello aperto senza interruzioni da almeno 400 ms (`bargeInMinWords`, `bargeInMinOpenSeconds`). Con le cuffie basta qualunque parziale. I parziali ricevuti mentre il tutor parla e non accettati come barge-in non vengono mostrati (`partialText`).
- **Sessione**: resta `.videoChat` (il volume con `.voiceChat` era troppo basso e non si può verificare senza telefono). Con il cancello si preferisce il microfono inferiore (o frontale) con pattern cardioide (`AudioSessionManager.preferNearFieldMicrophone`), senza errori se non disponibile; il ducking degli altri audio causato dal voice processing è al minimo.
- **Come tarare** (dopo la prova): capta ancora troppo con `low` -> alzare `lowOpenDb` (es. -34) o `playbackExtraDb`; non capta la tua voce o taglia le code delle parole -> abbassare `lowOpenDb` (es. -42) o alzare `holdSeconds` (0,5); il tutor si zittisce da solo -> alzare `playbackExtraDb` e `bargeInMinOpenSeconds`; non riesci a interromperlo -> ridurli. Per vedere i livelli reali: `UITestOptions.log` è già usato per l'avvio; aggiungere un log del `snapshot` nel poller di `ConversationEngine.startLevelDecay` mostra livello e stato del cancello.

## ProxyClient e errori

`ProxyClient.current` (nil se manca il token) oppure `ProxyClient(baseURL:token:)`. Metodi `async throws`: `ping()`/`verify()` (-> `PingResponse`, da usare per "Verifica connessione"), `speechToken()`, `topics()`, `tts(_:speed:voice:) -> Data?`, `analyze(_:)`, `assess(_:)`, `assessmentForms()`, `assessmentFormData(_:)`; stream: `chat(messages:weakPoints:topic:levelProfile:)`, `exercise(messages:exercise:levelProfile:)` (-> `AsyncThrowingStream<ChatEvent, Error>`, eventi `.text, .speed, .end`). Argomento libero: `ProxyClient.Topic.own("testo")`.

Ogni errore è un `ProxyError` (`LocalizedError`, messaggio italiano già pronto); per classificare qualsiasi errore: `ProxyError.from(error)`. `error.kind`:

| `kind` | Che cosa mostrare |
|---|---|
| `.offline` | "Non riesco a raggiungere il tutor" + Riprova |
| `.unauthorized` / `.tokenMissing` | "Token non valido" / "Manca il token" + Apri impostazioni |
| `.microphoneDenied` | "Microfono disattivato" + Apri Impostazioni di iOS |
| `.tooShort` | sessione troppo breve, nessun ritentativo |
| `.rateLimited` | riprova dopo 60 s |
| `.retryable` | Riprova (5xx, timeout, risposta non valida) |
| `.notConfigured`, `.invalid` | errore tecnico |

## Conversazione: `ConversationEngine.shared`

Osservabili (sola lettura): `state: State` (`idle, starting, listening, thinking, speaking, paused, error(String)`), `errorKind: ProxyError.Kind?` (valido in `.error`), `partialText`, `lastPronunciation`, `session: TutorSession?`, `inputLevel` (0-1), `wrapUpState` (`none/speaking/finished`), `lastEndedSession`, `currentExercise: ExerciseProposal?`, `exerciseFinished`, `latenciesMs`, `isActive` (vero anche in pausa).

Metodi:

- `start(topic: ProxyClient.Topic? = nil) async`, `startOwnTopic(_ title:) async`, `startDefault() async` (segue `defaultTopicMode`), `fetchTopics() async throws`.
- `sendUserText(_ text:) async`: turno dell'utente scritto, senza microfono (usato da "Salta" nell'esercizio con `Skip this one, please.`). Vale solo in `listening` o `speaking`: ferma la voce, chiude la risposta in corso (la parte già detta resta nel trascritto), scarta l'ascolto e manda il turno; negli altri stati non fa nulla.
- `pause()`, `resume() async`, `retry()` (dopo un errore di rete con l'ultimo turno dell'utente senza risposta).
- `wrapUp()`: il tutor fa il riepilogo parlato; quando finisce il motore chiude da solo la sessione (`stop()`) e `wrapUpState` diventa `.finished`: a quel punto aprire `SessionSummaryView` con `lastEndedSession`.
- `stop()`: chiude e salva la sessione (`endedAt`), lancia l'analisi in background. "Termina e vai al riepilogo" = `stop()` poi `lastEndedSession`.
- `discardAndStop()`: "Esci senza salvare".
- Esercizio: `startExercise(_ proposal: ExerciseProposal) async`, `startRecommendedExercise(carPlay:) async`. Il tutor chiude con `<end>`: finita la riproduzione il motore chiude la sessione, `exerciseFinished = true`. Il risultato ("n su N") arriva con l'analisi: vedi sotto.

Microfono negato: `state == .error(...)` con `errorKind == .microphoneDenied`. Il permesso si chiede in `start`. Contesto (punti deboli, tema, `levelProfile`) fissato a inizio sessione e mandato identico a ogni turno; la velocità iniziale della voce viene dal profilo del test, oppure dalla scelta in Impostazioni (`initialVoiceSpeed`); vale solo per il primo turno, poi decide il tutor con `<speed>`.

`SpeechPlayer.speakOnce(_:client:voice:speed:allowSystemVoice:) async -> Bool` (per "Ascolta" delle correzioni: usare un `SpeechPlayer()` proprio).

## Analisi e registro

`AnalysisService.shared`: `running: Set<UUID>`, `errors: [UUID: String]`, `isRunning(_:)`, `analyze(_ session:) async` ("Genera adesso" / "Riprova": gestisce da solo troppo breve, errori e salvataggio), `resumePending()` (già chiamato all'avvio). Esito in `session.analysisStatus`; la review in `session.review`. Per l'esito di un esercizio: `ExerciseAttempt` più recente con `sessionId == session.id` (o `session.review?.exerciseResult`).

`WeakPointRegistry.shared`:
- `activePoints() -> [WeakPoint]` (max 3, per punteggio), `weakPointStrings()`, `knownPatterns()`, `recommendedExercise(carPlay:) -> ExerciseProposal?`, `exercise(forKey:carPlay:)` ("Esercitati" su qualsiasi voce), `weakPointString(for:)`.
- `setOverride(key:to:)` (`"active"`, `"inactive"`, `nil`): "Segna come attivo / non più attivo".
- `deleteSession(_:)`: elimina la sessione e ricalcola (usarlo al posto di `modelContext.delete`).
- Il registro si aggiorna da solo dopo analisi e test. Le liste si leggono con `@Query` su `WeakPoint`/`ErrorOccurrence` (si aggiornano da sole).

`ExerciseProposal`: `weakPointKey, label, category, categoryTitleIt, exerciseType, exerciseTitleIt, stage, items, minutes, shortTitle` (e `spec` per il proxy). In CarPlay: stage `controlled`, 5 giri.

`TutorContext.levelProfile() -> LevelProfile?`.

## Test di livello: `AssessmentEngine.shared`

Flusso: `await prepare(restart: false)` (riprende il test in corso o ne crea uno: sceglie la forma, scarica e mette in cache) -> `phase == .intro(section: n)` -> `beginSection()` -> `.running` -> a fine sezione `.intro(section: n+1)` (salvataggio automatico, ripresa possibile) -> dopo la 4 `.computing` -> `.completed` con `completedResult` (profilo salvato, registro e rumore aggiornati, promemoria ripianificato) -> `finish()`.

`Phase`: `idle, preparing, intro(section:), running, sectionError(String), computing, profileFailed(String), failed(String), completed`. In `sectionError`: `retrySection()` (la sezione riparte da capo) o `exit(save:)`. In `profileFailed`: `retryProfile()` ("Le tue risposte sono salvate"). In `failed`: errore di preparazione (`errorKind` per token, rete, microfono).

Stato della sezione in corso: `section`, `stepKind` (`reading, speakingPrep, speaking, listening, question, openQuestion, grammar`), `stepTitle` ("Frase 3 di 6"), `stepIndex/stepCount`, `promptText` (testo da mostrare), `instructionText`, `options: [AssessmentForm.Option]` (`key`, `text`), `activity` (`idle, playing, listening, processing`), `partialText`, `secondsRemaining` (attesa e timer del compito), `outline` (traccia del parlato, 2-3 punti), `canReread/canFinish/canSkip/canReplay/canContinue`, `notices` (es. ascolto saltato), `inProgressResult`, `result`, `form`. `AssessmentEngine.sections` ha titolo e minuti delle 4 sezioni.

Azioni: `reread()` (una volta per frase), `finishSpeaking()` ("Ho finito"), `skip()` ("Non so": item di grammatica, domande chiuse e aperte dell'ascolto; una chiusa saltata ha `chosen: null`), `replayPassage()` / `continueToQuestions()` (dopo il primo ascolto di un brano: "Riascolta", una volta per brano con l'audio già scaricato, oppure "Vai alle domande"; il flag `replayed` finisce in `AssessRequest.ListeningPassage.replayed`, facoltativo), `choose("A")` (risposta chiusa a tocco; si risponde anche a voce), `exit(save: true)` ("Salva e riprendi dopo", il test resta `inProgress`) / `exit(save: false)` ("Annulla il test", lo cancella). Un test fermo da più di 7 giorni: `result.isStale()`, proporre `prepare(restart: true)`. Se parte una conversazione o un esercizio, il test viene salvato e sospeso.

`AssessmentAnalytics` (statico): `completedResults(in:)`, `isCurrent(_:)` / `currentResults(in:)` (solo i test con `scoringVersion == AssessmentScoring.version`: gli altri restano salvati e nei grafici ma non fanno da baseline, né da taratura, né per il promemoria; `nextPlan` riparte da `form-00` se non ce ne sono, e la card "Rifai il test di livello" di `ParlaView` lo propone), `metrics(of:)` (chiavi `overall, pronunciation, fluency, grammar, lexis, listening, prosody, accuracy`; livelli 1,0-5,0 secondo didattica §5.1, grezzi 0-100), `baselineMetrics(in:)`, `currentCalibration(in:)`, `noiseThreshold(_:calibration:)` (provvisorio 0,5/0,25/3 finché `calibration == nil`), `change(metric:from:to:calibration:) -> .up/.down/.stable`. `AssessmentScoring.levels` e `value(forLevel:)`/`level(forValue:)` per i `CEFRBadge`.

## Promemoria

`ReminderService.shared`: `requestAuthorization() async -> Bool`, `refresh() async`, `daysUntilNextTest() -> Int?` (negativo = scaduto, nil = nessun test), `snooze(days:)` ("Più tardi": `AppSettings.reminderSnoozedUntil`). `NotificationRouter.shared.openAssessmentRequested` diventa `true` al tocco sulla notifica: aprire `AssessmentIntroView` e rimetterlo a `false` (va iniettato dalla UI, es. `.onChange`).

## CarPlay

`CarPlaySceneDelegate`: lista radice con chiacchierata libera, attualità e (se c'è un punto debole attivo) esercizio a voce; stati del `CPVoiceControlTemplate` compreso "In pausa"; avvisi `CPAlertTemplate` per gli errori; a fine sessione ritorno alla radice. Nessuna schermata da scrivere.

## Argomenti di lancio per le prove automatiche

Letti da `UITestOptions` (`App/UITestSupport.swift`) da `ProcessInfo.processInfo.arguments`; senza di essi l'app non cambia.

| Argomento | Effetto |
|---|---|
| `-uiTestSkipOnboarding` | `AppRouter` non presenta l'onboarding |
| `-uiTestTab parla\|esercizi\|sessioni\|progressi` | scheda iniziale |
| `-uiTestSettings` | apre subito `SettingsView` come sheet da `RootTabView` (con `-uiTestSkipOnboarding`, perché onboarding e sheet non si presentano insieme) |
| `-uiTestTopicPicker` | apre subito `TopicPickerView` come sheet da `ParlaView`, come il pulsante "Scegli un argomento" (con `-uiTestSkipOnboarding`) |
| `-uiTestSampleData` | `DataStore` crea un `ModelContainer` in memoria e lo riempie con `UITestSupport.seed(into:)`; `AppLaunch.run` salta migrazione e `recompute()` del registro, così i punti deboli restano com'è stato scritto |
| `-uiTestToken <valore>` | `EnglishTutorApp.init` salva il valore nel Keychain (`appToken`), dove lo legge `ProxyClient.current`; il valore non viene mai stampato |
| `-uiTestAutoConversation` | con `-uiTestSkipOnboarding`: `UITestDriver` (in `UITestSupport.swift`, avviato da `RootTabView`) apre la chiacchierata libera come "Chiacchierata libera" e, appena lo stato è `listening` o `speaking` (controllo ogni 0,5 s, massimo 40 s), invia con `sendUserText` il turno "Hello, I work here since ten years. Can you hear me?". Se lo stato non lo consente (es. errore) non fa altro |
| `-uiTestAutoExercise` | con `-uiTestSkipOnboarding` e `-uiTestSampleData`: avvia `recommendedExercise()`; nessun turno inviato, parte col turno sintetico del motore |
| `-uiTestAutoAssessment intro\|reading\|speaking\|listening\|grammar` | con `-uiTestSkipOnboarding` e `-uiTestToken`: `UITestDriver.runAssessment` apre il test di livello (`AppRouter.openAssessment`). `intro` si ferma alla schermata introduttiva. Le altre chiamano `AssessmentEngine.prepare(restart: true)` (forma vera dal proxy), poi `uiTestJump(toSection:)` imposta `nextSection` come in una ripresa, dopo 2,5 s sulla schermata di istruzione parte `beginSection()`. Con `listening` il driver attende il brano (scaricato da `/api/tts` e riprodotto), poi 6 s dopo la comparsa dei pulsanti chiama `replayPassage()` e, se compare ancora, `continueToQuestions()`; si ferma alla prima domanda chiusa. Il motore, solo con l'argomento: tollera microfono negato o sessione audio in errore, tiene ferma ogni registrazione 25 s prima di aprire il microfono (`uiTestHold`) e a fine sezione 4 non chiede il profilo a Opus |

Con `-uiTestAutoAssessment` la diagnostica è `UITEST test fase=<fase> sezione=<n> passo=<tipo> n=<i>/<tot> item=<id> attivita=... opzioni=<n> traccia=<n> nonSo=si|no riascolta=si|no vaiAlleDomande=si|no riascoltoUsato=si|no [audio[...]] [avvisi[...]] [tipoErrore=...]` a ogni cambio (controllo ogni 100 ms); gli errori compaiono nella fase (`sectionError(<messaggio>)`, `failed(<messaggio>)`). `audio[...]` riporta byte, attesa di scaricamento e durata di riproduzione del brano.

Con `-uiTestAutoConversation` o `-uiTestAutoExercise` il motore è anche tollerante: in `begin` microfono negato, sessione audio o riconoscimento Azure in errore vengono registrati e saltati (`prepareInputTolerant`), così la sessione parte comunque. Senza questi argomenti l'avvio è quello di sempre e un errore lì porta allo stato `error` (sessione non creata). Diagnostica su stdout, righe `UITEST ...`: `stato=<stato> turni=<n> testoTutor=si|no voce=si|no [tipoErrore=...]` a ogni cambio (controllo ogni 100 ms), più `microfono permesso=`, `sessione audio`, `token Azure ricevuto`, `riconoscimento Azure avviato|ERRORE`, `errore mostrato:`, `voce partita, latenza=`, `turno testuale inviato`. Nel simulatore concedere prima il microfono (`xcrun simctl privacy booted grant microphone it.wheretech.englishlearn`), altrimenti `requestRecordPermission` può restare in attesa del dialogo di sistema.

Dati d'esempio: 2 sessioni concluse (una libera, una esercizio sul th) con turni, misure di pronuncia e analisi `SessionReview` codificata; 3 punti deboli attivi con occorrenze (alcune collegate alle sessioni); 1 `ExerciseAttempt`; 2 `AssessmentResult` completati a 4 settimane (baseline e periodico) con profilo e grezzi. Costruiti con i tipi reali, senza rete. Esempio: `xcrun simctl launch booted it.wheretech.englishlearn -uiTestSkipOnboarding -uiTestSampleData -uiTestTab progressi`.

## Onboarding

`onboardingDone` diventa vero solo a test completato (`AssessmentFlowView`, fase `.completed`) o con "Più tardi", come in `docs/ux-ui.md` §4.1. "Inizia il test" non lo imposta più: se l'utente esce dal test a metà, l'onboarding ricompare al prossimo avvio.
