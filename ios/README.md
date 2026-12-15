# App iOS (SwiftUI + CarPlay)

Il prodotto è l'app nativa: conversazione a mani libere con il tutor, anche in auto con CarPlay. Usa lo stesso proxy su App Runner della PWA (`backend/`), che resta il banco di prova.

## Cosa c'è

| Cartella | Contenuto |
|---|---|
| `EnglishTutor/App` | Entry point, `ConversationEngine` (stati, turni, barge-in, salvataggio), configurazione |
| `EnglishTutor/Speech` | Azure Speech: riconoscimento continuo, Pronunciation Assessment non scriptato con prosodia, fine turno dopo 1,2 s di silenzio |
| `EnglishTutor/Tutor` | Client del proxy (SSE, TTS, attualità, token Azure), divisione in frasi, coda audio con prefetch |
| `EnglishTutor/Audio` | Sessione audio `.playAndRecord` / `.voiceChat` (cancellazione d'eco per il barge-in), Bluetooth |
| `EnglishTutor/Data` | Modelli SwiftData: sessioni, turni con misure di pronuncia, risultati dei test di livello |
| `EnglishTutor/UI` | Schermata principale, attualità, impostazioni (APP_TOKEN nel Keychain) |
| `EnglishTutor/Learning` | Registro errori: `WeakPointEngine` (logica pura), `WeakPointText` (stringhe `weakPoints`, scelta dell'esercizio), `WeakPointRegistry` (SwiftData), `AnalysisService` (analisi di fine sessione) |
| `EnglishTutor/Assessment` | Test di livello: `AssessmentEngine` (4 sezioni, ripresa), `AssessmentScoring` (conversioni, `version`), `AssessmentAnalytics` (rumore, forma successiva), cache delle forme |
| `EnglishTutor/Notifications` | Promemoria del test periodico e gestione del tocco sulla notifica |
| `EnglishTutor/CarPlay` | Scena CarPlay: lista (libera, attualità, esercizio a voce) e `CPVoiceControlTemplate` che segue lo stato della conversazione |

L'elenco dei tipi pubblici per chi scrive le schermate è in `ARCHITETTURA.md`.

Il codice compila, parte nel simulatore di GitHub Actions ed è su TestFlight (15/12/2026, Xcode 26.6), ma **non è ancora stato provato su un dispositivo**: ascolto, barge-in, voce e CarPlay vanno verificati sul telefono.

## Come si usa: conversazione, non percorsi

Si parla liberamente con il tutor, su un argomento tuo o su un tema di attualità. Il tutor corregge al volo (una cosa per volta, con riformulazione), nomina le parole pronunciate male e le parole deboli compaiono a schermo con i suoni da curare. In qualunque momento puoi chiedere a voce:

| Dici | Succede |
|---|---|
| "Slower, please" / "Too fast" | La voce rallenta (TTS a 0,8×) e il tutor usa frasi più semplici, finché non chiedi "normal speed" o "faster" |
| "Sorry?" / "Say that again" | Ripete l'ultima battuta, più piano |
| "What does *X* mean?" | Spiega la parola in inglese semplice, con un esempio e la pronuncia; in italiano solo se lo chiedi |
| "How do you say *…* in English?" | Ti dà il modo più naturale per dirlo, anche partendo dall'italiano |
| "How do I pronounce *X*?" | La dice piano, spiega il suono difficile e te la fa ripetere |
| "Was that correct?" / "Correct me" | Corregge tutto l'ultimo turno, grammatica e pronuncia |
| "Just chat" / "Don't correct me now" | Smette di correggere (ma tiene nota per il riepilogo) |
| "Let's wrap up" | Riepilogo parlato della sessione |

La velocità passa dal prompt: il tutor apre la risposta con `<speed=slow|normal|fast>`, il proxy toglie il tag e manda l'evento `speed`, l'app la usa per tutte le frasi seguenti.

## Build senza Mac (GitHub Actions)

Il repo è su GitHub (`gcaporossi-wheretech/wt-english-learn`, privato) e compila su runner macOS:

| Workflow | Quando parte | Cosa fa |
|---|---|---|
| `iOS build` | a ogni push che tocca `ios/` | Genera il progetto e compila in Release per iPhone, senza firma. Serve a trovare gli errori di compilazione; il log completo è nell'artifact `build-log` |
| `iOS TestFlight` | a mano (Actions → iOS TestFlight → Run workflow) | Firma con il team WhereTech e carica su TestFlight. Il numero di build è il numero dell'esecuzione |

`iOS TestFlight` vuole, nelle impostazioni del repo (Settings → Secrets and variables → Actions):

- secret `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`: chiave API di App Store Connect (Users and Access → Integrations → App Store Connect API), ruolo **Admin** perché la firma automatica nel cloud non è concessa ai ruoli inferiori;
- variable `PROXY_BASE_URL`: l'URL del proxy su App Runner.

Prima del primo caricamento, su App Store Connect va creata l'app con bundle id `it.wheretech.englishlearn` e sull'App ID va attivata la capability CarPlay (vedi sotto).

I runner sono `macos-26-intel`: il 14/12/2026 quelli arm64 (`macos-26`) non prendevano i job per carenza di capacità.

## Build su un Mac

```bash
brew install xcodegen cocoapods
cd ios
xcodegen generate
pod install
open EnglishTutor.xcworkspace
```

- Imposta `PROXY_BASE_URL` in `project.yml` con l'URL di App Runner.
- Team `9NHXY5FY2B` (WhereTech) già impostato in `project.yml`.
- Al primo avvio apri Impostazioni nell'app e inserisci l'`APP_TOKEN`.
- Distribuzione: archivio da Xcode e upload su TestFlight.

## CarPlay

Da iOS 26.4 Apple ammette la categoria **voice-based conversation** (app che rispondono a domande e svolgono azioni con la voce, pensata per i modelli generativi). Regole principali:

- entitlement `com.apple.developer.carplay-voice-based-conversation`, concesso da Apple dopo richiesta e revisione;
- template ammessi: lista, griglia, tab bar, informazioni, punti di interesse, action sheet, alert e `CPVoiceControlTemplate`;
- l'app deve portare subito alla conversazione vocale, con pochi elementi a schermo e al massimo tre livelli di template;
- la sessione audio resta attiva solo durante la conversazione e non deve interrompere l'audio dell'auto senza motivo.

L'entitlement **non è ancora assegnato** al bundle id `it.wheretech.englishlearn`: il 15/12/2026 l'esportazione è fallita con "CarPlay Voice Based Conversation capability needs to be assigned to your team and bundle identifier by Apple". Va chiesto da <https://developer.apple.com/contact/carplay/>. Fino ad allora il workflow `iOS TestFlight` produce la build senza entitlement e senza scena CarPlay (opzione `carplay` spenta); dopo l'approvazione si rilancia con l'opzione accesa. Passi sul portale Apple Developer, ad approvazione avvenuta:

1. **Identifiers** → App ID `it.wheretech.englishlearn` (crealo se non c'è) → scheda **Capabilities / Capability Requests** (le "managed capabilities") → attiva **CarPlay Voice Based Conversation** e salva.
2. **Profiles** → crea o rigenera i profili *Development* e *App Store* (serve per TestFlight) per quell'App ID: i profili vecchi non contengono l'entitlement.
3. In Xcode lascia la firma automatica sul team `9NHXY5FY2B`, oppure scarica i profili nuovi (Settings → Accounts → Download Manual Profiles).
4. Prova nel simulatore CarPlay di Xcode (I/O → External Displays → CarPlay), poi in auto con TestFlight.

Fonti: [documentazione Apple](https://developer.apple.com/documentation/carplay/voice-based-conversation), [entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-voice-based-conversation).

## Da fare

- Prima prova sul telefono: la build 4 è su TestFlight dal 15/12/2026 (senza CarPlay), ma ascolto, barge-in e voce non sono ancora stati provati su un dispositivo.
- Richiesta ad Apple dell'entitlement CarPlay.
- Schermate di `docs/ux-ui.md` (tab, onboarding, conversazione, riepilogo, esercizi, registro, test, profilo, grafici, impostazioni) sopra le API di `ARCHITETTURA.md`.
- Verifica in CI della nuova logica (mai compilata) e prova sul telefono di: test di livello (Azure scripted, ascolto con voci), esercizi a voce, promemoria, pausa/ripresa, CarPlay.
- Pulsante "Termina" in CarPlay: non aggiunto (non risulta che `CPVoiceControlTemplate` ammetta pulsanti nella barra); la fine è a voce.
- Livello del microfono (`inputLevel`): approssimato dall'attività di riconoscimento; un misuratore vero richiede un flusso audio proprio verso Azure.
- Sync iCloud (CloudKit) per SwiftData.
- Taratura della fine turno (1,2 s) e del barge-in in auto, con il rumore di fondo reale.
