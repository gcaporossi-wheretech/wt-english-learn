# UX/UI dell'app iOS e di CarPlay

Specifica per l'implementazione SwiftUI (iOS 26.4, solo iPhone, Swift 6). Testi dell'interfaccia in italiano, contenuti didattici in inglese. Dove la specifica richiede dati o stati che oggi non esistono (`ConversationEngine`, `Models.swift`, proxy) è marcato **[NUOVO]**.

## 1. Stato attuale (verificato nel codice)

- Una sola schermata (`ContentView`): trascritto, badge di pronuncia, stato testuale, tre pulsanti (chiacchierata libera, attualità, test in arrivo). Impostazioni e Attualità sono sheet.
- Impostazioni: l'`APP_TOKEN` è nel Keychain (chiave `appToken`) e si modifica; l'**URL del proxy non è modificabile**: arriva da `Info.plist` (`ProxyBaseURL`, impostato da `PROXY_BASE_URL` in `project.yml`) e si mostra solo in sola lettura. I punti deboli sono oggi un campo libero salvato in `UserDefaults` (`weakPoints`).
- Stati del motore: `idle, starting, listening, thinking, speaking, error(String)`. Manca "in pausa". Il microfono negato produce un errore generico.
- CarPlay: lista a due voci (libera, attualità) poi `CPVoiceControlTemplate` con 4 stati (Ti ascolto, Ci penso, Parla il tutor, Pronto).

## 2. Architettura dell'informazione

**Navigazione: `TabView` a 4 schede** (Parla, Esercizi, Sessioni, Progressi), perché le quattro aree sono pari livello, si usano a intervalli diversi e il bersaglio principale (Parla) resta sempre a un tocco. Impostazioni: icona ingranaggio nella barra del titolo di Parla e di Progressi, aperta come sheet. Conversazione, esercizio e test sono `fullScreenCover` senza tab bar: durante l'uso vocale nessuna distrazione.

```
RootTabView
├─ Parla            ParlaView ── TopicPickerView (sheet) ── ConversationView (cover) ── SessionSummaryView
├─ Esercizi         ExercisesView ── ExerciseRunView (cover) ── ExerciseResultView
├─ Sessioni         SessionsListView ── SessionDetailView
└─ Progressi        ProgressTabView
                     ├─ AssessmentProfileView (ultimo profilo)
                     ├─ ProgressChartView (grafico, dentro ProgressTabView)
                     ├─ WeakPointsView ── WeakPointDetailView
                     └─ AssessmentIntroView ── AssessmentRunnerView (cover) ── AssessmentProfileView
OnboardingView (cover al primo avvio) ── AssessmentIntroView
SettingsView (sheet)
```

Avvio: `EnglishTutorApp` mostra `OnboardingView` come `fullScreenCover` finché `@AppStorage("onboardingDone")` è falso. Il flag diventa vero quando l'accesso è configurato e l'utente ha scelto "Più tardi" o ha completato il test iniziale.

### Mappa schermate

| Vista SwiftUI | Scopo |
|---|---|
| `OnboardingView` | Accesso (token), permesso microfono, invito al test iniziale |
| `ParlaView` | Avviare una conversazione; promemoria test e esercizio proposto |
| `TopicPickerView` | Scegliere argomento: proprio o tema di attualità |
| `ConversationView` | Conversazione vocale, trascritto, pronuncia per turno |
| `SessionSummaryView` | Riepilogo di fine sessione |
| `ExercisesView` / `ExerciseRunView` / `ExerciseResultView` | Esercizi a voce sui punti deboli |
| `SessionsListView` / `SessionDetailView` | Storico e dettaglio con correzioni |
| `ProgressTabView` | Livello attuale, grafico, punti deboli, test |
| `WeakPointsView` / `WeakPointDetailView` | Registro errori ricorrenti, punti deboli attivi |
| `AssessmentIntroView` / `AssessmentRunnerView` / `AssessmentSectionView` | Test di livello per sezione |
| `AssessmentProfileView` | Profilo risultante di un test |
| `SettingsView` | Accesso, argomento, promemoria, dati |

## 3. Design system minimo

### Colori (asset catalog, con varianti Chiaro/Scuro)

| Token | Chiaro | Scuro | Uso | Contrasto |
|---|---|---|---|---|
| `bg` | #F6F7F9 | #111418 | Sfondo | - |
| `surface` | #FFFFFF | #1A1D22 | Card | - |
| `accent` | #1F3A5F | #7FA7D9 | Pulsanti primari, titoli, selezione | 11,5:1 su bg chiaro; 7,6:1 su bg scuro |
| `onAccent` | #FFFFFF | #0B1422 | Testo su pulsante primario | 11,5:1 / 8:1 |
| `tutorBubble` | #E6EEF7 | #1C2633 | Fumetto del tutor | testo `fg` > 12:1 |
| `fg` / `fgMuted` | #1B1F24 / #5B6470 | #E7E9EC / #9AA3AD | Testo / secondario | muted 5,5:1 / 6,9:1 |
| `good` | #1E7B4A | #5CC98C | Punteggio >= 80, "corretto" | 5,4:1 / 8:1 |
| `warn` | #A8480A | #F2A65A | Punteggio 60-79, parola da curare | 5,6:1 / 8,5:1 |
| `bad` | #B3261E | #FF8A80 | Punteggio < 60, errore, registrazione | 6,5:1 / 7:1 |

Il colore non è mai l'unico segnale: ogni punteggio ha numero, e ogni stato ha icona e testo. Le correzioni didattiche usano `warn`; `bad` solo per errori di sistema e registrazione.

### Tipografia e densità (scala compatta, ENGL-22)

Usata sul solo iPhone, in verticale. La scala è definita in un posto solo, `UI/Theme/Theme.swift` (`AppText`, `AppMetric`), e si applica con `.appFont(.stile)`. I nomi ricalcano gli stili di sistema, le dimensioni sono più piccole e scalano con Dynamic Type (`@ScaledMetric` relativo allo stile omonimo).

| Stile | Prima (pt) | Ora (pt) | Uso |
|---|---|---|---|
| `largeTitle` | 34 | 24 | titolo dentro una schermata (Riepilogo, onboarding) |
| `title` / `title2` / `title3` | 28 / 22 / 20 | 21 / 18 / 17 | numeri grandi, consegna dell'esercizio (`title3`) |
| `headline` | 17 semibold | 15 semibold | titoli di card e righe |
| `body` | 17 | 15 | testo corrente |
| `transcript` | 17 | 14 | fumetti del trascritto |
| `callout` | 16 | 14 | stato, testo di card |
| `subheadline` / `footnote` | 15 / 13 | 13 / 13 | secondario, metriche |
| `caption` / `caption2` | 12 / 11 | 12 / 11 | date, fonti, riga dei punteggi |

Misure (`AppMetric`): margine schermo 16, padding card 12 (era 16), spazio tra sezioni 16 (era 24), pulsanti 48 (era 60) e 44 nella versione `compact` usata in conversazione, esercizio e test, indicatore vocale 56 (era 120 e 100), `ScoreRing` 60 (era 72), raggio dei pulsanti 12.

I titoli delle schede (Parla, Esercizi, Sessioni, Progressi) sono in linea (`.inline`), non "large title": recuperano circa 50 pt.

**Tetto a Dynamic Type.** `capDynamicType()` (`.dynamicTypeSize(...DynamicTypeSize.xLarge)`) è applicato alle radici: `RootTabView`, `CoverHost`, `TopicPickerView` e `WeakWordsSheet`; gli altri sheet lo ereditano. Motivo: con impostazioni di sistema molto grandi il trascritto, i punteggi e i pulsanti occupavano l'intero schermo (verificato su una schermata reale) e il messaggio del tutor scorreva fuori vista. Fino a `xLarge` il testo cresce di circa il 12%; oltre non cresce più. Con il tetto `AdaptiveStack` (passa in verticale da `accessibility1`) non scatta mai: i pulsanti della conversazione sono comunque sempre affiancati.

Altre scelte: le frasi inglesi usano `.englishText()` come prima; niente testo d'intestazione con `lineLimit(1)` (a capo o `minimumScaleFactor`); le schermate a tutto schermo con contenuto variabile (errori, introduzione di sezione del test) sono scorrevoli e non più `Spacer` centrati, che a testo lungo spingevano il titolo sotto la barra di stato. Scelta dell'argomento: campo di testo e pulsante su una riga, quattro temi in righe compatte (titolo completo, area, una riga di riassunto); il tasto a destra apre riassunto completo e frase d'apertura.

### Spaziature e forme

Griglia da 4 pt: 8 tra elementi correlati, 16 margine schermo, 12 padding card, 16 tra sezioni (vedi la scala compatta sopra). Raggio 12 per card e fumetti, 16 per le card grandi, capsule per chip e badge. Bersaglio minimo 44x44 pt (anche per i controlli della conversazione). Card: `surface`, nessuna ombra, bordo `Color.primary.opacity(0.08)`.

### Icone SF Symbols

| Funzione | Simbolo |
|---|---|
| Tab Parla / Esercizi / Sessioni / Progressi | `bubble.left.and.bubble.right.fill` / `dumbbell.fill` / `clock.arrow.circlepath` / `chart.line.uptrend.xyaxis` |
| Ascolto / elaborazione / tutor parla / pausa | `mic.fill` / `ellipsis` (animato) / `waveform` / `pause.fill` |
| Microfono negato | `mic.slash.fill` |
| Offline | `wifi.exclamationmark` |
| Correzione / corretto | `pencil.and.outline` / `checkmark.circle.fill` |
| Punto forte / da ripassare | `star.fill` / `arrow.triangle.2.circlepath` |
| Attualità / argomento libero | `newspaper.fill` / `text.bubble.fill` |
| Test / promemoria | `checklist` / `bell.badge.fill` |
| Impostazioni | `gearshape` |
| Pronuncia / suono | `speaker.wave.2.fill` / `ear.fill` |
| Fine sessione | `flag.checkered` |

### Livelli CEFR e punteggi

- **CEFR**: componente `CEFRBadge(level:)`, capsula con testo `title2.bold` ("B2+"), sfondo `accent` al 12%, testo `accent`. Scala A2, A2+, B1, B1+, B2, B2+, C1, C1+, C2 (9 gradini). Per i grafici si mappa su numero: A2=2,0; B1=3,0; B2=4,0; C1=5,0; C2=6,0; "+" = +0,5. L'asse Y mostra le etichette CEFR, non i numeri.
- **Punteggi 0-100**: componente `ScoreRing(value:label:)`, anello 6 pt con numero al centro (`title2.bold`, `monospacedDigit`) e etichetta sotto. Colore dell'anello: `good` >= 80, `warn` 60-79, `bad` < 60 (soglie da tenere uguali in tutta l'app; la soglia 80 coincide con quella delle parole deboli di `PronunciationSummary`). Dove manca spazio, `ScoreChip`: numero in capsula con la stessa regola.
- Delta rispetto al test precedente: "+4" con `arrow.up.right` (`good`), "-3" con `arrow.down.right` (`warn`), "=" se la variazione è sotto la soglia di rumore (vedi 7.6). Nessun rosso per i cali.

### Componenti riusabili

| Componente | Parametri | Note |
|---|---|---|
| `VoiceStateIndicator` | `state: ConversationEngine.State`, `size` | Cerchio con simbolo e animazione per stato; vedi 5 |
| `BigActionButton` | `title`, `systemImage`, `kind`, `compact`, `action` | Altezza 48 (44 con `compact`), larghezza piena, `accent`; stile primario/secondario/distruttivo |
| `TurnBubble` | `turn: Turn`, `showPronunciation: Bool`, `corrections: [Correction]` | Fumetto con parole deboli sottolineate |
| `PronunciationStrip` | `summary: PronunciationSummary`, `compact: Bool` | 3-4 `ScoreChip` + parole da curare |
| `PhonemeChip` | `ipa: String`, `score: Int?` | Capsula "/θ/ 52" |
| `ScoreRing`, `ScoreChip`, `CEFRBadge` | vedi sopra | |
| `CorrectionCard` | `correction: Correction`, `onPractice: (() -> Void)?` | Originale barrata, corretta, categoria, spiegazione |
| `CategoryTag` | `category: ErrorCategory` | Capsula con nome categoria |
| `WeakPointRow` | `point: WeakPoint` | Titolo, occorrenze recenti, trend, stato attivo |
| `MetricChart` | `results: [AssessmentResult]`, `metric: Metric` | Swift Charts, vedi 7.5 |
| `SectionHeader` | `title`, `trailing` | `headline`, 24 pt sopra |
| `StepIndicator` | `current`, `total`, `labels` | Sezioni del test |
| `StateBanner` | `kind: .offline/.error/.mic/.token`, `message`, `action` | Banner in cima con pulsante; usato in tutte le schermate |
| `EmptyStateView` | `ContentUnavailableView` con titolo, simbolo, descrizione, azione | |

## 4. Schermate principali

Convenzione per gli stati: **Vuoto** quando non ci sono dati, **Caricamento** con `ProgressView` + testo, **Errore** con `StateBanner` o `ContentUnavailableView` e pulsante "Riprova". Gli stati trasversali valgono per tutte le schermate che usano proxy o microfono:

| Stato | Rilevamento | Testo | Azione |
|---|---|---|---|
| Proxy non raggiungibile | `URLError.notConnectedToInternet/timedOut/cannotConnectToHost` | "Non riesco a raggiungere il tutor. Controlla la connessione e riprova." | "Riprova" |
| Token non valido | `ProxyError.unauthorized` | "Il token di accesso non è valido." | "Apri impostazioni" |
| Token mancante | `Keychain.get("appToken")` vuoto | "Manca il token di accesso." | "Apri impostazioni" |
| Microfono negato | `AVAudioApplication.shared.recordPermission == .denied` **[NUOVO: errore dedicato nel motore, es. `ProxyError.microphoneDenied`]** | "Il microfono è disattivato. Senza non posso ascoltarti." | "Apri Impostazioni di iOS" (`UIApplication.openSettingsURLString`) |
| Offline con dati locali | Sessioni, profilo e registro sono su SwiftData | Si leggono sempre; banner "Sei offline: vedi solo i dati salvati." | nessuna |

### 4.1 `OnboardingView` (primo avvio)

Scopo: arrivare al test iniziale. Pagina singola a passi (`TabView` con `.page` disattivato lo swipe, `StepIndicator` 3 passi).

1. **Benvenuto**: titolo "Il tuo tutor di inglese", testo "Parli, il tutor ti risponde e ti corregge. Alla fine di ogni sessione vedi cosa migliorare.", pulsante "Inizia".
2. **Accesso**: campo sicuro "Token di accesso" (stesso `Keychain` di Impostazioni), riga sola lettura "Server: <host di `AppConfig.proxyBaseURL`>". Pulsante "Verifica e continua": chiama un endpoint leggero (es. `speechToken`) **[NUOVO: `ProxyClient.verify()`]**; errore: "Token non valido o server non raggiungibile.".
3. **Microfono**: "Per conversare serve il microfono. L'audio viene riconosciuto da Azure Speech e non viene conservato dal server.", pulsante "Consenti il microfono" (richiesta di sistema). Negato: testo del microfono negato con "Apri Impostazioni di iOS"; "Continua" resta attivo (il microfono serve solo dopo).
4. **Test iniziale**: "Facciamo il test di livello" , "Dura circa 25 minuti e puoi interromperlo e riprenderlo per sezione. Serve a tarare il tutor sul tuo livello.", pulsanti "Inizia il test" (primario, apre `AssessmentIntroView`) e "Più tardi" (testuale; porta a `ParlaView` con il promemoria 4.2 attivo).

Fine: `onboardingDone = true`. Dopo il test, `AssessmentProfileView` ha il pulsante "Prima conversazione" che chiude e va a Parla con l'argomento libero già avviato.

### 4.2 `ParlaView`

Scopo: partire a parlare con un tocco. Contenuti in ordine:
1. `StateBanner` se manca token o offline.
2. Card promemoria (solo se serve): "È ora del test di livello" / "Sono passate 4 settimane dall'ultimo test." con "Inizia" e "Più tardi" (rimanda di 3 giorni). Se non c'è mai stato un test: "Non hai ancora fatto il test di livello" con "Inizia il test".
3. `BigActionButton` "Chiacchierata libera" (`text.bubble.fill`): parte subito, argomento proposto a voce.
4. `BigActionButton` secondario "Scegli un argomento" (`newspaper.fill`): apre `TopicPickerView`.
5. Card "Esercizio consigliato" (se esistono punti deboli attivi): "<titolo punto debole>, 3 minuti" con pulsante "Prova".
6. Ultima sessione: riga "Ultima sessione: <data>, <durata>" che apre `SessionDetailView`.

Stati: vuoto (nessuna sessione) omette 5-6; il resto come da tabella trasversale. Titolo "Parla", ingranaggio a destra.

### 4.3 `TopicPickerView` (sheet, detent `.large`)

Due sezioni.
- **Il tuo argomento**: riga "Scelgo io a voce" (`mic.fill`), sottotitolo "Avvia e di' al tutor di cosa vuoi parlare." = chiacchierata libera. Campo facoltativo "Oppure scrivi un argomento" con pulsante "Parla di questo" **[NUOVO: l'engine accetta un titolo libero come `Topic` senza `opener`; il testo iniziale è "Let's talk about <testo>"]**.
- **Attualità di oggi**: elenco di `ProxyClient.Topic` (titolo `headline`, sintesi 3 righe, `area · source` in `caption`). Tocco = avvia sessione su quel tema.

Stati: caricamento "Cerco le notizie di oggi…"; errore `ContentUnavailableView("Notizie non disponibili", wifi.exclamationmark, descrizione errore)` con "Riprova" (la sezione "Il tuo argomento" resta usabile); vuoto "Oggi non ho trovato temi. Riprova più tardi.". Un tema è un candidato solo per la data: la lista si ricarica a ogni apertura.

### 4.4 `SessionSummaryView` (fine sessione)

Mostrata automaticamente (cover che sostituisce `ConversationView`) quando la sessione termina; si riapre da `SessionDetailView`. Il riepilogo parlato del tutor (`wrapUp`) si ascolta in `ConversationView`; qui c'è la versione scritta strutturata, prodotta dall'analisi di Opus 5.5 **[NUOVO: `POST /api/analyze` con trascrizione + misure di pronuncia, risposta con structured outputs; modello `SessionAnalysis`]**.

Contenuti in ordine:
1. Titolo "Riepilogo", sottotitolo "<data> · <durata> · <argomento>".
2. **Pronuncia**: `ScoreRing` (complessivo) e tre `ScoreChip` (accuratezza, fluenza, prosodia); riga "Rispetto alle ultime 5 sessioni: +3" con delta; piccolo `Chart` sparkline dei punteggi per turno.
3. **Da correggere** (`CorrectionCard`, max 5 in ordine di gravità, "Mostra tutte (n)" per il resto).
4. **Punti di forza**: elenco da 2-3 voci con `star.fill`.
5. **Da ripassare**: elenco da 2-3 voci con `arrow.triangle.2.circlepath`; ciascuna può avere "Esercitati" che apre `ExerciseRunView` su quel punto debole.
6. Pulsante primario "Fai l'esercizio consigliato (3 min)" (se c'è un punto debole attivo), secondario "Chiudi".

Stati: **analisi in corso** (cover con `ProgressView` e "Sto analizzando la sessione… di solito 10-20 secondi", pulsante "Chiudi, lo guarderò dopo": l'analisi continua e il riepilogo compare nello storico); **errore analisi** "Non sono riuscito ad analizzare la sessione." con "Riprova" (il trascritto resta salvato); **sessione troppo breve** (meno di 3 turni utente): "Sessione troppo breve per un riepilogo." con "Chiudi", nessuna analisi, nessun costo.

Correzione (`Correction`): `original: String`, `corrected: String`, `category: ErrorCategory`, `explanation: String` (italiano, 1-2 righe), `turnIndex: Int`. Layout della `CorrectionCard`: categoria in `CategoryTag`; `original` in `body` barrato in `warn`; `corrected` in `body` `good` con `checkmark.circle.fill`; spiegazione in `callout` `fgMuted`; azione "Ascolta" (`speaker.wave.2.fill`) che riproduce la frase corretta con TTS **[NUOVO: `SpeechPlayer.speakOnce(_:)`]**.

### 4.5 `SessionsListView` e `SessionDetailView`

Lista: raggruppata per mese; riga = data e ora (`headline`), argomento o "Chiacchierata libera", durata, `ScoreChip` pronuncia, numero correzioni ("5 correzioni"); `swipeActions` "Elimina" (conferma: "Eliminare la sessione? Il trascritto e il riepilogo non si recuperano."). Vuoto: "Nessuna sessione ancora." / "Qui trovi il trascritto e le correzioni di ogni conversazione." / azione "Parla ora". Un `searchable` non serve.

Dettaglio, in ordine: intestazione (data, durata, argomento); `PronunciationStrip` complessivo; pulsante "Vedi riepilogo" (se esiste l'analisi) che apre `SessionSummaryView`; **Trascritto**: `TurnBubble` per turno, con le correzioni inline: sotto il turno dell'utente, le `CorrectionCard` collegate (`turnIndex`) compatte e comprimibili, e le parole deboli sottolineate (tocco sulla parola = foglio con `PhonemeChip` e punteggio). Stati: sessione senza analisi "Riepilogo non ancora generato" con "Genera adesso"; sessione di test o esercizio mostra il tipo in testa (`mode`: `free`, `news`, `exercise` **[NUOVO]**; i test restano in `AssessmentResult`, non nell'elenco sessioni).

### 4.6 `ExercisesView` e `ExerciseRunView`

Gli esercizi sono brevi (2-4 minuti, 5-8 prompt), a voce, senza leggere: il tutor pronuncia la consegna e l'utente risponde parlando. Tipi (generati dal proxy a partire dal punto debole) **[NUOVO: `POST /api/exercise` con `weakPoint`, risposta `Exercise { id, weakPointID, kind, title, prompts: [ExercisePrompt] }`]**:
- `repeat`: il tutor dice una frase, l'utente la ripete (pronuncia con Azure scripted sul testo noto).
- `transform`: il tutor dice una frase con l'errore tipico, l'utente la corregge a voce.
- `translate`: il tutor dice una frase in italiano, l'utente la dice in inglese.

`ExercisesView`: titolo "Esercizi". Sezione "Consigliati": una card per punto debole attivo (max 3): titolo del punto debole, "3 minuti · <tipo>", pulsante "Inizia". Sezione "Tutti i punti deboli" con le altre voci del registro. Vuoto: "Nessun esercizio per ora" / "Dopo il test di livello o qualche sessione troviamo i punti su cui lavorare." / azione "Fai il test" o "Parla ora".

`ExerciseRunView` (cover, stessa struttura di `ConversationView`, vedi 5): in alto `StepIndicator` "Frase 3 di 6"; al centro la consegna (inglese, `title2`, grande, solo per chi vuole leggerla; il tutor la dice comunque); `VoiceStateIndicator`; sotto, dopo la risposta, esito per 1,5 secondi: "Bene" (`good`, haptic `.success`) oppure la forma corretta (`warn`) e il tutor la ripete. Controlli: "Salta" e "Esci". Fine: `ExerciseResultView` con "n su N corrette", `ScoreRing` pronuncia (per `repeat`), pulsanti "Ripeti gli errori" e "Fine". L'esito aggiorna il `WeakPoint` (vedi 6).

## 5. `ConversationView` (rivista)

Scopo: parlare senza guardare lo schermo; lo schermo conferma ciò che accade. Struttura verticale, `fullScreenCover`, nessuna tab bar.

1. **Barra alta**: argomento a sinistra (`footnote`, fino a 3 righe: va a capo, non si taglia), timer "03:42" a destra (`monospacedDigit`).
2. **Trascritto** (`ScrollView` con `TurnBubble`, `transcript` 14 pt), che prende tutto lo spazio residuo (priorità di layout maggiore). Scorrimento automatico: se l'ultimo messaggio è del tutor si scorre all'**inizio** di quel messaggio (così si legge per intero mentre parla; se è più lungo dello spazio si scorre a mano), se parla l'utente si segue il testo parziale (riga "live", corsivo, `fgMuted`). Si può sempre rileggere fino al primo messaggio.
3. **`PronunciationLine`** sotto il trascritto: una riga sola, "Pronuncia 83 · Acc. 93 · Flu. 98 · Pros. 75" in `caption`, colore solo sul numero, e una riga "Da curare: parola, parola" (al massimo due). Il tocco apre `WeakWordsSheet` con il dettaglio. Resta fino al turno utente successivo. Nel fumetto dell'utente le parole con `accuracy < 80` restano evidenziate.
4. **Stato**: `VoiceStateIndicator` da 56 pt a sinistra; a destra l'etichetta (`callout` semibold, es. "Il tutor parla") e, nei primi 3 turni, una riga `caption` "Puoi interromperlo parlando". Nessun troncamento.
5. **Controlli**: una riga di due pulsanti da 44 pt affiancati ("Pausa" / "Riprendi" e "Termina"), a qualsiasi dimensione di testo.

Esercizio e test usano gli stessi componenti: indicatore 56 pt accanto all'etichetta, pulsanti `compact` in una riga (Pausa, Salta, Esci), consegna in `title3`.

### Stati

| Stato motore | Indicatore | Etichetta | Aptico | Animazione |
|---|---|---|---|---|
| `starting` | `ProgressView` | "Preparo il microfono…" | nessuno | - |
| `listening` | cerchio `accent` con `mic.fill`; anello esterno che segue il livello del microfono **[NUOVO: `engine.inputLevel` 0-1]** | "Ti ascolto" (con testo parziale sotto, se c'è) | `.impact(.soft)` all'ingresso nello stato | anello pulsante |
| `thinking` | cerchio con `ellipsis` | "Il tutor sta pensando…" | nessuno | tre puntini in sequenza |
| `speaking` | cerchio `tutorBubble` con `waveform` | "Il tutor parla. Puoi interromperlo parlando." (solo i primi 3 turni, poi "Parla il tutor") | `.impact(.light)` al barge-in | onde sincronizzate alla riproduzione |
| `paused` **[NUOVO]** | cerchio grigio con `pause.fill` | "In pausa" | `.impact(.medium)` | fermo |
| `error` | `exclamationmark.triangle.fill` `bad` | messaggio dell'errore + "Riprova" / "Termina" | `.notification(.error)` | - |

Con "Riduci movimento" attivo le animazioni diventano un cambio di simbolo senza movimento.

**Pausa [NUOVO: `engine.pause()` / `resume()`]**: ferma riproduzione e riconoscimento, mantiene la sessione e il token Azure (rinnovo comunque attivo). Pulsante "Pausa" diventa "Riprendi" (`play.fill`). Pausa automatica su interruzione audio di iOS (telefonata, Siri) e alla disconnessione CarPlay se l'app resta in primo piano; non si fa partire da sola dopo.

**Barge-in**: parlare sopra il tutor lo ferma; lo stato passa a `listening` senza altro intervento.

### Come si termina

- Pulsante "Termina": foglio di conferma (`confirmationDialog`) con tre azioni: "Termina con riepilogo parlato" (chiama `wrapUp()` e poi apre `SessionSummaryView` quando il tutor ha finito), "Termina e vai al riepilogo" (`stop()` senza riepilogo parlato, apre `SessionSummaryView`), "Continua". Per sessioni con meno di 3 turni utente: "Esci senza salvare" elimina la sessione.
- A voce: "Let's wrap up" (già gestito dal prompt) porta allo stesso esito della prima azione.
- Chiusura dell'app o `stop()` dall'esterno: la sessione resta salvata e il riepilogo si genera alla riapertura (stato "analisi in attesa" nello storico).

### Vincoli di leggibilità

Il trascritto e le metriche sono per chi guarda a sessione ferma; nessuna azione richiede lettura mentre il tutor parla. Tutto ciò che è essenziale è già espresso dalla voce. `Termina` e `Pausa` hanno 60 pt di altezza e distanza di almeno 16 pt.

## 6. Registro errori e punti deboli

### `WeakPointsView` (dentro Progressi, push)

Scopo: vedere gli errori ricorrenti e controllare su cosa insiste il tutor. Contenuti:
1. Intestazione "Su cosa insiste il tutor" con spiegazione di una riga: "Il tutor presta più attenzione a questi punti nelle correzioni e nei primi minuti di conversazione." e elenco dei **punti deboli attivi** (max 3; `WeakPointRow`, con "Non più attivo" nel menu di riga).
2. **Registro**: tutte le categorie con almeno una occorrenza, ordinate per occorrenze negli ultimi 30 giorni. Riga: titolo (es. "Present perfect vs past simple"), `CategoryTag`, "7 volte in 30 giorni", trend (`arrow.up.right`/`arrow.down.right`/`minus`), badge "Attivo" se in lista attiva.
3. Filtro `Picker` segmentato: "Attivi", "Tutti", "Risolti".

Stati: vuoto "Nessun errore ricorrente registrato" / "Dopo qualche sessione con riepilogo vedrai qui i punti su cui lavorare."; caricamento non serve (dati locali).

`WeakPointDetailView`: titolo, `CategoryTag`, descrizione breve (1-2 righe, italiano), `MetricChart` minimo con le occorrenze per settimana (`BarMark`, ultime 8), elenco degli ultimi 5 esempi (`CorrectionCard` con data e link alla sessione), pulsante "Esercitati (3 min)" che apre `ExerciseRunView`, menu "Segna come attivo / non più attivo".

Regole di aggiornamento **[NUOVO: `WeakPoint` e `ErrorOccurrence` in SwiftData, calcolati dall'analisi di fine sessione]**:
- Entra tra gli attivi: dal profilo del test (i 3 iniziali) oppure se compare in 3 sessioni diverse negli ultimi 30 giorni; max 3 attivi (si sostituisce quello con meno occorrenze recenti).
- Esce: non compare in 4 sessioni consecutive con almeno 3 turni utente ciascuna, o esercizio superato (>= 80% corrette) due volte di seguito; l'utente può forzarlo.
- `engine.weakPoints` (oggi `[String]` in `UserDefaults`) si ricalcola da qui; il campo libero in Impostazioni diventa la lista in sola lettura più "Gestisci" che porta a `WeakPointsView`.

## 7. Test di livello e progressi

### 7.1 `ProgressTabView`

Contenuti in ordine:
1. **Livello attuale**: `CEFRBadge` grande (livello complessivo dell'ultimo test) e sotto "Test del <data>" e delta rispetto alla baseline ("Partenza: B1+"). Tocco = `AssessmentProfileView`. Senza test: card "Non hai ancora un livello misurato" / "Fai il test di livello (25 minuti)" con "Inizia".
2. **Prossimo test**: "Prossimo test consigliato tra 12 giorni" (`bell.badge.fill`); se scaduto "È ora di rifare il test" con pulsante "Inizia". Un test interrotto: "Test in corso: sezione 3 di 4" con "Riprendi" (7.4).
3. **Grafico dei progressi** (`ProgressChartView`, vedi 7.5).
4. **Punti deboli attivi**: massimo 3 `WeakPointRow` e "Vedi il registro" (push `WeakPointsView`).
5. Elenco "Test precedenti": data, livello, tipo (Iniziale/Periodico); tocco = profilo di quel test.

Stati: vuoto (nessun test) mostra solo la card 1 e i punti 4 se esistono; con un solo test il grafico mostra un punto e il testo "Il grafico si riempie dal secondo test.".

### 7.2 `AssessmentIntroView`

Titolo "Test di livello". Testo: "Quattro sezioni, circa 25 minuti in tutto. Puoi fermarti e riprendere da dove sei rimasto. Durante il test il tutor non corregge: il feedback arriva alla fine.". Elenco delle sezioni con durata e simbolo: "1 Lettura ad alta voce, 4 min", "2 Parlato spontaneo, 8 min", "3 Ascolto, 7 min", "4 Grammatica e lessico, 4 min". Sotto il testo, un secondo paragrafo (ENGL-22): "Non è un esame: parti dalle cose facili e il test sale piano piano. Se una domanda è troppo difficile tocca «Non so» e vai avanti. Nell'ascolto puoi riascoltare ogni brano una volta." Nel parlato la traccia "You can talk about:" (2-3 punti) resta a schermo; nell'ascolto, dopo il primo ascolto di un brano, i pulsanti "Vai alle domande" e "Riascolta (una volta)"; "Non so" è sempre visibile nelle domande chiuse, aperte e in grammatica. Se l'ultimo test completato è di una versione precedente, la card del promemoria dice "Rifai il test di livello". Avviso "Cerca un posto silenzioso e usa le cuffie se puoi." Pulsante "Inizia" (o "Riprendi dalla sezione N"); per il primo test, nota "Il test iniziale va fatto due volte a pochi giorni di distanza per tarare la misura." sotto, `footnote`. Il test non si avvia in auto: `AssessmentIntroView` non è raggiungibile da CarPlay.

### 7.3 `AssessmentRunnerView` e `AssessmentSectionView`

Cover a schermo intero, con `StepIndicator` (4 passi), pulsante "Esci" (`confirmationDialog`: "Esci dal test", "Salva e riprendi dopo" / "Annulla il test" / "Continua"). Ogni sezione ha schermata di **istruzione** ("Sezione 2 di 4 · Parlato spontaneo", testo breve, "Inizio") e schermata di **esecuzione**:

| Sezione | Esecuzione | Controlli | Fine sezione |
|---|---|---|---|
| 1 Lettura | Frase da leggere in `title2`, progresso "Frase 3 di 7", `VoiceStateIndicator` | "Rileggi" (una volta) | Dopo l'ultima frase, punteggio non mostrato |
| 2 Parlato | Consegna parlata dal tutor e scritta; timer del compito (60-90 s) con anello; `VoiceStateIndicator` | "Ho finito" per anticipare; fine automatica a 90 s o silenzio 4 s | Dopo il compito 4 |
| 3 Ascolto | Brano riprodotto una volta (icona `speaker.wave.2.fill`, nessun trascritto), poi domanda a risposta chiusa: 3 pulsanti grandi a scelta o risposta a voce; domanda aperta a voce | "Riascolta" non presente (misura fedele) | Dopo l'ultimo brano |
| 4 Grammatica | Frase da completare o correggere in `title2`, risposta a voce | "Non so" | Dopo la dodicesima |

Durante il test: nessun punteggio, nessuna correzione, nessun aptico di esito; solo `.impact(.soft)` all'avvio ascolto. Salvataggio dopo ogni sezione **[NUOVO: `AssessmentResult` con `sectionsJSON` e `status: inProgress | completed`, `nextSection: Int`]**: all'uscita si sa dove riprendere.

**Ripresa**: se c'è un test `inProgress`, `ProgressTabView` e `ParlaView` mostrano "Test in corso: sezione N di 4 · Riprendi". Si riprende dall'inizio della sezione interrotta (le risposte parziali della sezione si scartano). Un test `inProgress` da più di 7 giorni si propone come "Ricomincia" (le forme restano, ma la baseline sarebbe falsata). Al termine della sezione 4: schermata "Sto preparando il tuo profilo…" con `ProgressView` (analisi di Opus 5.5 **[NUOVO: `POST /api/assess`]**); errore: "Non sono riuscito a calcolare il profilo. Le tue risposte sono salvate." con "Riprova".

Errori nel test: perdita di rete a metà sezione, la sezione si mette in pausa con `StateBanner` "Connessione persa. La sezione riparte da capo quando torni online." e pulsanti "Riprova" / "Esci e riprendi dopo". Microfono negato: blocco in istruzione con il testo trasversale.

### 7.4 `AssessmentProfileView`

Contenuti in ordine: `CEFRBadge` grande con "Livello complessivo"; **Livelli per area** (griglia 2 colonne: Parlato, Ascolto, Pronuncia, Grammatica, Lessico, Fluenza; ciascuno con `CEFRBadge` piccolo e delta rispetto al test precedente); **Punteggi** (`ScoreRing` per pronuncia, prosodia, fluenza, ascolto, grammatica, lessico); **Punti deboli attivi** (3 con un esempio tratto dal test, `CorrectionCard`); **Suoni critici** (`PhonemeChip` ordinati per punteggio, con esempio di parola e "Ascolta" per la parola modello); **Come ti parlerà il tutor** (una riga dal consiglio: "Parlerà a velocità <normale|rallentata> con lessico <di base|medio|avanzato>"); pulsante "Prima conversazione" (solo dal test iniziale) o "Fatto". Se modello o versione rubrica sono cambiati rispetto al test precedente, nota `footnote` "La valutazione usa una versione diversa: il confronto è indicativo.".

### 7.5 `ProgressChartView` (Swift Charts)

- `Picker` segmentato metrica: "Livello", "Pronuncia", "Fluenza", "Ascolto", "Grammatica" (più Lessico e Prosodia in un menu "Altro"). Intervallo: "Tutto" fisso (i test sono pochi).
- Un `Chart` con `LineMark` + `PointMark` per i punteggi 0-100 (asse Y 0-100, linee `accent`, punti pieni) e un `RuleMark(y: baseline)` tratteggiato `fgMuted` con annotazione "Partenza". Per "Livello" l'asse Y ha etichette CEFR (valori numerici nel design system, `AxisMarks(values:)` con testo "B1", "B2", …) e area `AreaMark` sfumata sotto la linea.
- Marcatori: `RuleMark(x:)` verticale sottile con testo "Rubrica aggiornata" quando cambia modello o versione rubrica.
- Selezione: `chartXSelection` mostra un popover con data, valore, delta rispetto alla baseline e al test precedente; il delta è "=" se inferiore alla soglia di rumore della misura **[NUOVO: `noiseThreshold` per metrica, calcolata dal doppio test iniziale; fino ad allora non si mostra "progresso" ma solo "variazione"]**.
- Altezza 220 pt (si espande con Dynamic Type); `chartYScale(domain:)` fisso; `accessibilityLabel` e `accessibilityChartDescriptor` (`AXChartDescriptorRepresentable`) che elenca "<data>: <valore>" per ogni punto, per VoiceOver.
- Una sola serie per volta: nessuna legenda.
- Vuoto con un test: un punto e la baseline; zero test: la card di 7.1.

### 7.6 Promemoria ogni 4 settimane

Notifica locale (`UNUserNotificationCenter`), richiesta del permesso la prima volta che si apre il test iniziale concluso, con testo prima della richiesta: "Vuoi un promemoria ogni 4 settimane per rifare il test?" e pulsanti "Sì, ricordamelo" / "No, grazie". Notifica: titolo "Test di livello", testo "Sono passate 4 settimane: 25 minuti per vedere i tuoi progressi." Si ripianifica a ogni test completato. Tocco sulla notifica apre `AssessmentIntroView`. Intervallo e on/off in Impostazioni.

## 8. `SettingsView` (sheet, `Form`)

| Sezione | Contenuto |
|---|---|
| Accesso | `SecureField` "Token di accesso" (Keychain, `appToken`); riga "Server" con `AppConfig.proxyBaseURL.host` in sola lettura (`LabeledContent`); pulsante "Verifica connessione" con esito "Connessione riuscita" o l'errore trasversale |
| Argomento | `Picker` "Quando avvio una chiacchierata": "Scelgo io a voce" / "Attualità del giorno" **[NUOVO: `@AppStorage("defaultTopicMode")`; con "Attualità" il pulsante principale di Parla avvia il primo tema e `TopicPickerView` resta per scegliere]** |
| Tutor | Lista dei punti deboli attivi in sola lettura e "Gestisci" verso `WeakPointsView`; Picker "Velocità iniziale della voce": "Normale" / "Lenta" **[NUOVO: opzionale, altrimenti omettere]** |
| Promemoria | `Toggle` "Promemoria del test" e `Stepper` "Ogni 4 settimane" (2-8) |
| Dati | "Esporta sessioni" (`ShareLink` a un JSON) **[NUOVO]**, "Elimina tutti i dati" (`role: .destructive`, conferma: "Eliminare sessioni, errori e risultati dei test? L'operazione non si annulla.") |
| Informazioni | Versione, build |

L'URL del proxy resta una configurazione di build (`PROXY_BASE_URL`). Se serve cambiarlo senza ricompilare va aggiunto come campo modificabile **[decisione per il tech lead]**: la specifica assume che resti in sola lettura. Pulsante "Salva" in barra come oggi; "Chiudi" se non ci sono modifiche.

## 9. Accessibilità

- **VoiceOver**: ogni `ScoreRing` ha `accessibilityLabel("Pronuncia")` e `accessibilityValue("72 su 100, da migliorare")`; ogni `CEFRBadge` "Livello B2 più". La `CorrectionCard` è un unico elemento: "Hai detto: <originale>. Meglio: <corretta>. <Categoria>. <spiegazione>." I contenuti inglesi hanno `.accessibilityLanguage("en-US")`. In `ConversationView` il cambio di stato è annunciato con `AccessibilityNotification.Announcement` ("Ti ascolto", "Il tutor sta pensando", "Il tutor parla"); il trascritto non rilegge i nuovi turni da solo (il tutor parla già: due voci insieme sono inutili). Ordine di lettura: stato, trascritto, controlli. Le parole sottolineate sono incluse in `accessibilityLabel` del turno ("parole da curare: ...").
- **Dynamic Type**: scala compatta con `@ScaledMetric` e tetto a `xLarge` (vedi 3, Tipografia); `AdaptiveStack` resta per un eventuale tetto più alto; griglia livelli (7.4) da 2 a 1 colonna; `ScoreChip` in `HStack` -> `VStack`. Niente testo troncato nei pulsanti: `lineLimit(nil)`.
- **Riduci movimento** (`accessibilityReduceMotion`): niente pulsazione né onde, solo cambio di simbolo; il grafico non anima l'ingresso. **Differenzia senza colore**: ogni stato ha simbolo e testo (già previsto). **Aumenta contrasto**: bordi card a `fg` al 30%.
- **Controllo vocale / Voice Control**: etichette dei pulsanti identiche al testo visibile ("Termina", "Pausa", "Riprendi").
- **Aptico** (`sensoryFeedback`): `.impact(.soft)` ingresso in ascolto, `.impact(.light)` barge-in, `.impact(.medium)` pausa/ripresa, `.success` esito corretto in esercizio e riepilogo pronto, `.warning` correzione in esercizio, `.error` errore di sistema. Mai durante il test, tranne l'avvio ascolto. Disattivabile da Impostazioni **[NUOVO: `Toggle` "Feedback tattile"]**.
- **Uso in auto** (solo per lo schermo dell'iPhone): bersagli 60 pt, un'azione primaria per schermata, nessuna lettura necessaria perché ogni stato è anche parlato; schermo che resta acceso in sessione (`UIApplication.shared.isIdleTimerDisabled = true` durante `ConversationView`, ripristinato all'uscita); nessuna schermata di test o riepilogo da guidare.

## 10. CarPlay

Categoria "voice based conversation": si resta sulla conversazione vocale. Apple ammette lista, griglia, tab bar, informazioni, POI, action sheet, alert e `CPVoiceControlTemplate`, con al massimo tre livelli. Principio: tutto ciò che richiede lettura o decisione ponderata resta sull'iPhone.

### Cosa mostrare

**Radice** (`CPListTemplate`, titolo "English Tutor"), 3 voci:
1. "Chiacchierata libera" / "Proponi tu l'argomento a voce" (come oggi).
2. "Attualità" / "Un tema dalle notizie di oggi" (come oggi; con errore, `CPAlertTemplate` "Notizie non disponibili" con azione "OK" e ritorno alla lista).
3. **[NUOVO]** "Esercizio a voce" / "<titolo punto debole>, 3 minuti" (solo se esiste un punto debole attivo; il titolo è breve, 3-4 parole). Avvia `ExerciseRunView` in versione solo voce.

**Conversazione ed esercizio**: `CPVoiceControlTemplate` con gli stati esistenti, più:
- `paused` **[NUOVO]**: "In pausa" (se si mette in pausa a voce: "Pause" / "Resume", gestito dal prompt oppure dal pulsante del volante).
- Titoli brevi (max 2 parole in uso: "Ti ascolto", "Ci penso", "Parla il tutor", "Pronto"). Nessun trascritto, nessun punteggio, nessuna correzione scritta, nessun grafico.
- Barra pulsanti del template: un solo pulsante "Termina" (`CPBarButton`, testo, nessuna icona) che chiama `stop()`; la fine con riepilogo si ottiene a voce ("Let's wrap up").

### Esercizio a voce da CarPlay: sì, con vincoli

- Parte da un tocco sulla lista (sosta o guida con voce: la voce della lista è gestita da Siri/CarPlay), poi è interamente vocale: consegna parlata, risposta parlata, esito parlato ("Good" / "Better: <frase>"). Nessuna consegna da leggere: per questo in auto i soli tipi ammessi sono `repeat` e `transform` (frasi corte, sempre dette dal tutor); `translate` richiede attenzione e resta solo sull'iPhone.
- Lunghezza ridotta a 5 prompt (circa 2 minuti). Alla fine il tutor dice il risultato ("Four out of five") e il motore torna a `idle`; il dettaglio resta in `ExerciseResultView` sul telefono.
- Gli esercizi di pronuncia con punteggio numerico non si leggono né mostrano: l'esito è parlato.

### Cosa non mostrare né fare in auto

- Test di livello (richiede 25 minuti, silenzio e attenzione): non presente nella lista di CarPlay.
- Riepilogo, storico, registro errori, grafico, impostazioni: non presenti.
- Testo scorrevole, immagini, trascritto in tempo reale, punteggi: nessuno.
- Dopo la sessione: nessuna `CPInformationTemplate`. L'analisi parte comunque e il riepilogo è disponibile sull'iPhone; la sessione è salvata. Al ritorno su CarPlay: la lista radice.
- Avvisi: per errori usare `CPAlertTemplate` con titolo di 2-4 parole, mai testo lungo: "Token non valido" (azione "OK"), "Microfono disattivato", "Connessione assente". Il dettaglio è sull'iPhone.
- Sessione audio attiva solo durante la conversazione (già in `AudioSessionManager`): alla `stop()` si disattiva e la musica dell'auto riprende.

## 11. Dati che le schermate si aspettano

| Schermata | Dati | Esistono oggi |
|---|---|---|
| `ParlaView` | `engine.weakPoints`/`WeakPoint` attivi, ultimo `AssessmentResult` e `status`, ultima `TutorSession`, `defaultTopicMode` | parziale |
| `TopicPickerView` | `ProxyClient.Topic` (`area, title, summary, opener, source`); titolo libero | sì / libero NUOVO |
| `ConversationView` | `engine.state` (+`paused`), `partialText`, `lastPronunciation`, `session.orderedTurns`, `inputLevel`, `startedAt` | parziale |
| `SessionSummaryView` | `SessionAnalysis { sessionID, corrections: [Correction], strengths: [String], toReview: [String], pronunciationTrend, createdAt }`; `Correction { original, corrected, category, explanation, turnIndex, weakPointID? }`; `ErrorCategory` (enum: tempi verbali, preposizioni, articoli, false friends, ordine delle parole, lessico, pronuncia, altro) | NUOVO (`POST /api/analyze`) |
| `SessionsListView` / `SessionDetailView` | `TutorSession` (`startedAt, mode, topicTitle, turns`), `endedAt`, `analysisJSON`, `Turn.pronunciation` | quasi: manca `endedAt`, `analysisJSON`, `mode = exercise` |
| `ExercisesView` / `ExerciseRunView` | `WeakPoint { id, title, category, active, occurrences }`, `Exercise { id, weakPointID, kind, title, prompts: [ExercisePrompt { spoken, expected, hint? }] }`, `ExerciseAttempt { exerciseID, date, correct, total }` | NUOVO (`POST /api/exercise`) |
| `WeakPointsView` / `WeakPointDetailView` | `WeakPoint`, `ErrorOccurrence { weakPointID, sessionID, date, original, corrected }` | NUOVO |
| `ProgressTabView` / `ProgressChartView` | `AssessmentResult` con `profile` decodificato: `overallLevel, areaLevels[area], scores[metric], weakPoints[3], criticalSounds[{ipa, word, score}], tutorAdvice{speed, vocabulary, pronunciationFocus}`, più `kind, takenAt, rubricVersion, model, status, nextSection`; `noiseThreshold[metric]` | `AssessmentResult` esiste con `profileJSON` opaco: serve lo schema (`schema/assessment.json`) |
| `AssessmentRunnerView` | contenuti della forma (frasi, compiti, brani con domande e risposte attese, esercizi di grammatica), `formId`, audio TTS dei brani, Azure scripted per la lettura | NUOVO (`assessment/forms/`, `POST /api/assess`) |
| `AssessmentProfileView` | come sopra, più il precedente per i delta | come sopra |
| `SettingsView` | Keychain `appToken`, `AppConfig.proxyBaseURL`, `reminderEnabled`, `reminderWeeks`, `hapticsEnabled`, `defaultTopicMode` | token e URL sì, il resto NUOVO |
| CarPlay | `engine.state`, `WeakPoint` attivo con titolo breve, esercizio ridotto a 5 prompt `repeat`/`transform` | parziale |

Requisiti sul motore: stato `paused` con `pause()`/`resume()`, `inputLevel`, errore dedicato per microfono negato, `endedAt` alla `stop()`, modalità `exercise` (stessa macchina a stati con prompt guidati, senza chiamate a `/api/chat`), `SpeechPlayer.speakOnce(_:)`, `wrapUp()` che avvisi quando il riepilogo parlato è finito (per aprire `SessionSummaryView`).
