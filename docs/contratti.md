# Contratti tra proxy, app iOS e PWA

Documento vincolante per backend, iOS e PWA. Se `didattica.md`, `ux-ui.md` o `test-di-livello.md` dicono altro, vale questo (elenco delle deroghe in §16). Chi trova un buco non decide da solo: lo segnala al tech lead.

Data: 15/12/2026. File di dati: `schema/taxonomy.json`, `schema/session-review.json`, `schema/assessment-profile.json`.

## 0. Regole generali

- **Nomi JSON: camelCase su tutto il filo** (richieste, risposte, eventi SSE, forme del test, JSON grezzi salvati in SwiftData). È la convenzione già in uso (`weakPoints`, `stopReason`, `firstTokenMs`, `prosodyIssues`, `formId`, `prepSeconds`).
- **Eccezione solo apparente**: gli schemi `schema/session-review.json` e `schema/assessment-profile.json` e i prompt usano snake_case (`turn_index`, `pattern_label`, `active_weak_points`). È il formato che Opus produce. **La mappatura avviene una volta sola, nel proxy**, in `normalizeModelOutput()` (backend): converte ricorsivamente le chiavi snake_case in camelCase. I valori non si toccano: id di categoria, `error_seen`, `short_response`, `repeat_and_correct`, `high`... restano snake_case/minuscoli. Client e PWA non vedono mai snake_case.
- Autenticazione: tutte le `/api/*` con `Authorization: Bearer <APP_TOKEN>`. `/health` e i file statici restano pubblici.
- Errori: corpo `{ "error": "<messaggio in italiano>", "code": "<codice>" }`. Prima dell'avvio di uno stream sono risposte HTTP; dopo, evento SSE `{ "type": "error", "error": "...", "code": "..." }`. I client oggi leggono solo `error`: `code` è nuovo e i client lo usano per decidere (§1.1).
- Rate limit in memoria: `RATE_LIMIT_PER_MINUTE` passa da 30 a **60** (il test di ascolto fa molte chiamate TTS); in più `HEAVY_LIMIT_PER_MINUTE` = **6** su `/api/analyze` e `/api/assess`.
- Dimensione dei corpi: **512 KB** su tutte le POST (middleware `bodyLimit` di Hono), altrimenti 413 `payload_too_large`.
- Modelli: dialogo ed esercizio `claude-sonnet-5-5` (`DIALOG_MODEL`), analisi e test `claude-opus-5-5` (nuova variabile `ANALYSIS_MODEL`). Mai date nell'id.
- Non si conserva nulla sul proxy: niente log di trascrizioni, risposte o profili. I log `evt: analyze` / `evt: assess` riportano solo modello, durata, token (`input`, `cacheRead`, `cacheWrite`, `output`) ed esito.

### 0.1 Timeout di App Runner (120 s) e chiamate a Opus

Scelta: **risposta JSON singola, senza SSE né job asincroni**. Motivo in una riga: App Runner taglia a 120 s la richiesta intera (un keep-alive non lo evita) e il proxy è stateless con più istanze possibili, quindi un job con polling non ha dove vivere; si tiene la chiamata sotto i 120 s con effort `medium`, `max_tokens` limitato e una scadenza interna.

- Il proxy usa `client.beta.messages.stream(...)` + `finalMessage()` (nessun timeout HTTP dell'SDK) con `signal: AbortSignal.timeout(deadline)`, `maxRetries: 1`.
- Scadenza interna: **100 s** per `/api/analyze`, **105 s** per `/api/assess`. Scaduta: 504 `timeout`. Il client può riprovare: le chiamate sono idempotenti (nessuno stato).
- Parametri comuni a entrambe: `model: ANALYSIS_MODEL`, `thinking: { type: "adaptive" }`, `output_config: { effort: "medium", format: { type: "json_schema", schema } }`, `betas: ["server-side-fallback-2026-07-01"]`, `fallbacks: "default"`, nessun `temperature`/`top_p`, nessun prefill, nessun `tool_choice` forzato. `cache_control: { type: "ephemeral" }` sul blocco di system stabile.
- `max_tokens`: 8000 per analyze, 12000 per assess.
- Leva se i p95 superano i 90 s (da misurare nei log): `speed: "fast"` su Opus 5.5 (variabile `ANALYSIS_FAST=1`, 2x di prezzo, solo `/api/assess`), oppure effort `low`. Non cambiare altro senza avvisare.
- Client: `URLRequest.timeoutInterval = 125` (iOS: il default di 60 s è un timeout di inattività e scatterebbe prima), nessun timeout breve in `fetch` della PWA.
- `stop_reason`: `refusal` -> 502 `refused`; `max_tokens` -> 502 `output_truncated` (nessun ritentativo automatico); altrimenti `JSON.parse` del blocco `text`, errore di parsing -> 502 `bad_output`.

### 0.2 Limiti degli structured outputs che hanno condizionato gli schemi

Verificati sulla documentazione (platform.claude.com, "Structured outputs"):

- Non supportati: `minimum`/`maximum`/`multipleOf`, `minLength`/`maxLength`, `maxItems`, `minItems` diverso da 0 e 1, `oneOf`, `not`, ricorsione, `$ref` esterni. `additionalProperties` deve essere `false` su ogni oggetto.
- Limiti di complessità sull'insieme dello schema: **24 parametri opzionali**, **16 parametri con unioni** (`anyOf` o `type: [..]`), più un limite interno di compilazione ("Schema is too complex").
- Primo uso dello schema: latenza di compilazione; poi grammatica in cache 24 h. Cambiare `output_config.format` invalida la cache del prompt di quel thread: gli schemi sono fissi.
- Il valore di un `enum` può uscire con maiuscole diverse: il proxy confronta in minuscolo.
- `refusal` e `max_tokens` possono produrre un output non conforme: si controlla `stop_reason` prima del parse.

Conseguenze nello schema:

- **Nessun campo opzionale**: tutti i campi sono in `required` (0 opzionali su 24). "Assente" = array vuoto, stringa vuota o valore sentinella.
- **Tetti di lunghezza e numero** (max 10 correzioni, 3 punti deboli, 30 parole...) solo nelle `description` e nei prompt; il proxy li fa rispettare in `clampReview()` / `clampProfile()` (tronca gli array, ricorta le stringhe, scarta quello che non quadra). Nessun `pattern` regex nello schema: lo `snake_case` di `pattern` lo impone il proxy (minuscolo, `[^a-z0-9]+` -> `_`, max 40 caratteri, niente `_` iniziali o finali).
- **Unioni**: review 4 (`explanation_it`, `ipa`, `delivery_comment`, `evidence` di `active_points_check`), profilo 1 (`item_scores.pattern`). Totale ben sotto 16.
- **"null" del rubric** nel profilo: oggetti nullable avrebbero superato il limite delle unioni. Nello schema si scrive `level: "n/a"`, `value: 0`, `evidence: ""`; **il proxy li trasforma in `null`** (`level: null, value: null, evidence: null`) prima di rispondere. Stessa cosa per i punteggi di compito non applicabili (`interaction` in s1/s2, compito insufficiente): `value: 0` nello schema, `null` sul filo.
- `value` è un `enum` numerico (0, 1, 1.5, ... 5) invece di `minimum`/`maximum`.
- La categoria è un `$ref` a `$defs/category` (enum di 42 id). Lo schema non può cambiare senza cambiare `schema/taxonomy.json`: `npm run check:data` (§10) fallisce se gli enum non coincidono.

## 1. Elenco endpoint

| Metodo | Path | Stato | Cosa |
|---|---|---|---|
| GET | `/health` | invariato | Stato, pubblico |
| GET | `/api/ping` | **nuovo** | Verifica del token e capacità del server |
| POST | `/api/chat` | **modificato** | Dialogo, SSE; aggiunge `levelProfile`, `topic` libero; `weakPoints` e `topic` a ogni turno |
| POST | `/api/exercise` | **nuovo** | Esercizio a voce, SSE (stessi eventi + `end`) |
| POST | `/api/analyze` | **nuovo** | Analisi di fine sessione con Opus 5.5, JSON |
| POST | `/api/assess` | **nuovo** | Valutazione del test di livello con Opus 5.5, JSON |
| GET | `/api/assessment/forms` | **nuovo** | Elenco forme e voci ammesse |
| GET | `/api/assessment/forms/:formId` | **nuovo** | Una forma completa, file `assessment/forms/<formId>.json` |
| GET | `/api/taxonomy` | **nuovo** | `schema/taxonomy.json` (per la PWA) |
| POST | `/api/tts` | **modificato** | Aggiunge `voice` |
| GET | `/api/topics` | invariato | 4 temi di attualità |
| GET | `/api/speech-token` | invariato | Token Azure 10 minuti |

### 1.1 Codici d'errore comuni

| HTTP | `code` | Quando | Comportamento del client |
|---|---|---|---|
| 400 | `invalid_request` | Corpo non valido (il messaggio dice quale campo) | Errore tecnico, non si ritenta |
| 400 | `invalid_voice` | `voice` fuori dalla lista | idem |
| 401 | `unauthorized` | Token assente o errato | "Token non valido", apre Impostazioni |
| 404 | `not_found` | `formId` sconosciuto | idem |
| 413 | `payload_too_large` | Corpo > 512 KB | idem |
| 422 | `too_short` | `/api/analyze` con meno di 3 turni utente | "Sessione troppo breve", nessun ritentativo |
| 429 | `rate_limited` | Rate limit | Riprova dopo 60 s |
| 501 | `not_configured` | TTS o Azure non configurati (`/api/tts`, `/api/speech-token`) | Voce/STT di sistema |
| 501 | `voice_not_supported` | `voice` richiesta con `TTS_PROVIDER` diverso da `azure` | Salta la sezione ascolto con avviso |
| 502 | `upstream_error` | Errore Anthropic/Azure (non rifiuto) | "Riprova" |
| 502 | `refused` | `stop_reason: refusal` | "Riprova"; se persiste, segnala |
| 502 | `output_truncated` | `stop_reason: max_tokens` | "Riprova" |
| 502 | `bad_output` | JSON del modello non parsabile o non conforme dopo la normalizzazione | "Riprova" |
| 503 | `overloaded` | Anthropic 529 | "Riprova" |
| 504 | `timeout` | Scadenza interna | "Riprova" |

Tutti i 5xx e 429 sono ritentabili dall'utente con un tocco ("Riprova"); i client non ritentano da soli, tranne il TTS (già gestito).

## 2. Tipi condivisi

### 2.1 `Pronunciation` (esistente, esteso)

Invariato rispetto a `parsePronunciation` in `tutor.ts`, più un campo opzionale **`completeness`** (solo per la lettura scripted del test; la nota del tutor e `formatPronunciationNote` lo ignorano).

```json
{
  "overall": 72, "accuracy": 78, "fluency": 81, "prosody": 64, "completeness": 100,
  "words": [
    { "word": "method", "accuracy": 48, "error": "Mispronunciation",
      "phonemes": [ { "p": "θ", "score": 31 } ] }
  ],
  "prosodyIssues": ["monotone delivery, little pitch variation"]
}
```

Interi 0-100; `words` max 8, `phonemes` max 4 per parola, `prosodyIssues` max 5 da 60 caratteri; `error` sempre presente (`"None"` se nessuno); `prosody` e `completeness` possono mancare. Il backend aggiunge `completeness` a `Pronunciation` e a `parsePronunciation`; iOS a `PronunciationSummary` (`Int?`, Codable, assente se nil).

### 2.2 `Topic` (esteso)

```json
{ "area": "GIS", "title": "Esri launches ...", "summary": "...", "opener": "...", "source": "Esri blog" }
```

Per un argomento libero scritto dall'utente: `{ "area": "Own topic", "title": "<testo, max 120>", "summary": "", "opener": "" }`. Il proxy accetta `summary` e `opener` vuoti (oggi scarta il tema se `summary` è vuoto: da correggere in `parseTopic`; basta il `title`). `topicBlock` con `area` = `Own topic` scrive: `Today's conversation topic, chosen by Gianluca: <title>.` e `Introduce the topic in one short sentence, then ask an open question about it. Stay on the topic unless he wants to change it.`; omette `Background`, `Source`, `Suggested opening question` se vuoti. iOS non cambia la struct `ProxyClient.Topic`.

### 2.3 `LevelProfile` (nuovo, per tarare il tutor)

```json
{ "overall": "B2+", "startSpeed": "normal", "vocabularyComplexity": "b2", "pronunciationEmphasis": "medium" }
```

`overall` uno dei 9 livelli; `startSpeed` `slow|normal|fast`; `vocabularyComplexity` `b1|b2|c1`; `pronunciationEmphasis` `low|medium|high`. Valori diversi: il proxy ignora l'intero oggetto. Vengono da `profile.tutorAdvice` + `profile.overall.level` dell'ultimo test completato. L'app imposta anche la velocità iniziale della voce (`SpeechPlayer.speed = startSpeed`).

Blocco di system generato (deterministico, una sola riga, dopo il breakpoint):

```
Level profile: overall B2+, speak at normal speed, B2 vocabulary, pronunciation emphasis medium.
```

(`speak at <startSpeed> speed`, `<VOCABULARYCOMPLEXITY maiuscolo> vocabulary`.) `notes` di `tutorAdvice` non viene inoltrato.

## 3. `GET /api/ping`

Verifica del token (iOS `ProxyClient.verify()`, onboarding e Impostazioni). Sostituisce l'uso di `speechToken` (che risponde 501 senza Azure).

Risposta 200:

```json
{ "ok": true, "dialogModel": "claude-sonnet-5-5", "analysisModel": "claude-opus-5-5",
  "tts": "azure", "pronunciation": true, "ttsVoices": true }
```

`tts` = provider o `null`; `pronunciation` = Azure Speech configurato; `ttsVoices` = `true` se `voice` è utilizzabile (provider `azure`). 401 con token errato. Non chiama servizi esterni.

## 4. `POST /api/chat` (modificato)

Corpo:

```json
{
  "messages": [
    { "role": "user", "content": "Let's talk about this: Esri launches ...", "pronunciation": null },
    { "role": "assistant", "content": "Sure! ..." },
    { "role": "user", "content": "I work here since ten years", "pronunciation": { "overall": 72, "accuracy": 78, "fluency": 81, "prosody": 64, "words": [], "prosodyIssues": [] } }
  ],
  "weakPoints": ["present perfect with for and since: he says \"I work here since ten years\", target \"I've worked here for ten years\""],
  "topic": { "area": "GIS", "title": "...", "summary": "...", "opener": "...", "source": "..." },
  "levelProfile": { "overall": "B2+", "startSpeed": "normal", "vocabularyComplexity": "b2", "pronunciationEmphasis": "medium" }
}
```

- Regole di `messages` invariate (non vuoto, max 200, 4000 caratteri per turno, inizia e finisce con `user`, `pronunciation` solo su `user`).
- **Cambia: `weakPoints`, `topic` e `levelProfile` si mandano identici a OGNI richiesta della sessione**, non solo alla prima (oggi iOS e PWA mandano `weakPoints` solo al primo turno: lo si toglie). Così il system resta stabile e la cache della storia regge dal secondo turno (regole di prompt caching di CLAUDE.md). Il tutor sa dal prompt (§7) che il drill iniziale è già fatto se la storia lo mostra.
- `weakPoints`: max 5 stringhe; il proxy sostituisce `;` con `,` e tronca a **200 caratteri** (le stringhe le genera l'app: §12.4). Il blocco resta `Active weak points for today's opening drills: a; b; c.`
- Ordine dei blocchi di system: `[tutor-system.md (cache_control)] -> weakPoints -> levelProfile -> topic`.
- Parametri del modello invariati (Sonnet 5.5, effort `low`, thinking `between_tools`, `max_tokens` 2048, fallback `default`).
- Risposta: SSE, eventi come oggi: `text`, `speed`, `done`, `error`. `done` = `{ "type":"done", "stopReason":"end_turn", "firstTokenMs": 840 }`.

## 5. `POST /api/exercise` (nuovo, SSE)

Riusa lo stream della chat. Stessa validazione di `messages` (inizia e finisce con `user`; **il primo turno utente è sintetico**: `"I'm ready, let's start."`, senza `pronunciation`, e si salva come turno normale della sessione). Nessun `weakPoints` né `topic`.

```json
{
  "messages": [ { "role": "user", "content": "I'm ready, let's start." } ],
  "exercise": {
    "weakPoint": "present perfect with for and since: he says \"I work here since ten years\", target \"I've worked here for ten years\"",
    "category": "grammar_present_perfect_vs_past",
    "exerciseType": "transform_sentence",
    "stage": "controlled",
    "items": 7,
    "examples": [ { "said": "I work here since ten years", "target": "I've worked here for ten years" } ],
    "modelSentences": ["We've been running the portal on ArcGIS Enterprise for two years."]
  },
  "levelProfile": { "overall": "B2+", "startSpeed": "normal", "vocabularyComplexity": "b2", "pronunciationEmphasis": "medium" }
}
```

Validazione: `weakPoint` stringa 1-200 (come sopra); `category` in `schema/taxonomy.json`; `exerciseType` in `exerciseTypes`; `stage` `controlled|guided|free`; `items` intero 3-10; `examples` 0-4 oggetti `{said, target}` (≤ 120 caratteri); `modelSentences` 0-4 stringhe (≤ 160). Errori: 400 `invalid_request`.

Modello: `claude-sonnet-5-5`, effort `low`, thinking `between_tools`, `max_tokens` 1024, fallback `default`. System: `[prompts/exercise.md (cache_control)] -> levelProfile -> Exercise block`. Cache separata da quella del tutor (prompt diverso).

### 5.1 Blocco "Exercise block" (formato esatto)

Un solo blocco di system `text`, righe separate da `\n`, senza riga finale vuota:

```
Exercise block
Weak point: present perfect with for and since: he says "I work here since ten years", target "I've worked here for ten years"
Category: grammar_present_perfect_vs_past
Exercise type: transform_sentence
Stage: controlled
Items: 7
Examples from his log:
- said: "I work here since ten years" / target: "I've worked here for ten years"
Model sentences:
- We've been running the portal on ArcGIS Enterprise for two years.
```

- Le sezioni `Examples from his log:` e `Model sentences:` (intestazione e righe) si omettono se l'array è vuoto.
- Ogni stringa inserita: `\r`/`\n`/tab -> spazio, spazi multipli compressi, `"` -> `'`.
- Deterministico: stessi input, stesso testo.

### 5.2 Evento `end`

Nuovo evento SSE, solo su `/api/exercise`: `{ "type": "end" }`. Il tutor chiude l'ultimo turno (chiusura del drill, o "stop" dell'utente) con il tag esatto `<end>` in fondo; il proxy lo toglie dal testo come fa con `<speed=...>` (anche se spezzato tra chunk) ed emette `end` **dopo l'ultimo `text` e prima di `done`**. Il tag non arriva mai al TTS né al trascritto. Il client, quando riceve `end`, lascia finire la riproduzione del turno e poi chiude l'esercizio (stato `idle`, lancia l'analisi). Se `end` non arriva (l'utente esce), l'esercizio si chiude con "Esci". Sequenza: `speed?` -> `text*` -> `end?` -> `done`.

Generalizzazione backend: `SpeedTagFilter` diventa un filtro per i tag `<speed=...>` e `<end>` (in `speed.ts` o `tags.ts`); sul `/api/chat` il tag `<end>` viene comunque tolto ma l'evento non è emesso.

## 6. `POST /api/analyze` (nuovo)

Analisi di fine sessione. Opus 5.5 + structured outputs con `schema/session-review.json`. System: `prompts/session-review.md` (cache_control). Messaggio utente: la trascrizione nel formato di §6.2.

### 6.1 Richiesta

```json
{
  "mode": "free",
  "topic": "Esri launches new ArcGIS release",
  "exercise": null,
  "activePoints": [
    { "key": "grammar_present_perfect_vs_past/for_since_duration", "label": "present perfect with for and since" }
  ],
  "knownPatterns": ["grammar_prepositions/depends_on_preposition", "false_friend_word/actually_for_currently"],
  "turns": [
    { "index": 0, "role": "user", "content": "Let's talk about this: Esri launches new ArcGIS release" },
    { "index": 1, "role": "assistant", "content": "Sure. What caught your eye?" },
    { "index": 2, "role": "user", "content": "I work here since ten years and actually we have forty customers",
      "pronunciation": { "overall": 72, "accuracy": 78, "fluency": 81, "prosody": 64, "words": [], "prosodyIssues": [] } }
  ]
}
```

| Campo | Regola |
|---|---|
| `mode` | `free` \| `news` \| `exercise` |
| `topic` | stringa ≤ 120, opzionale/`null` |
| `exercise` | solo se `mode = exercise`: `{ "exerciseType": id, "stage": ..., "items": int }`, altrimenti `null` |
| `activePoints` | 0-5; `key` = `categoria/pattern` (la categoria in taxonomy), `label` ≤ 80 caratteri. In esercizio: il solo punto allenato |
| `knownPatterns` | 0-80 stringhe `categoria/pattern` ≤ 90 caratteri: tutte le voci del registro non `resolved`, per punteggio decrescente |
| `turns` | 1-400; `index` = **`Turn.index` di SwiftData** (0-based, conta utente e tutor insieme); `content` 1-6000 caratteri; `pronunciation` solo su `user` (formato §2.1). Totale `content` ≤ 150000 caratteri |

Meno di **3 turni `user`** -> 422 `too_short`, nessuna chiamata a Opus. Il tutor ha `index` crescenti; i buchi sono ammessi.

### 6.2 Trascrizione mandata a Opus (formato esatto)

Un solo messaggio `user`, sezioni nell'ordine, separate da una riga vuota; le sezioni vuote si omettono (tranne `Transcript`). Il tutor non è mai misurato.

```
Session info:
Mode: free conversation
Topic: Esri launches new ArcGIS release

Active weak points:
- grammar_present_perfect_vs_past/for_since_duration: present perfect with for and since

Known patterns:
grammar_prepositions/depends_on_preposition; false_friend_word/actually_for_currently

Transcript:
[0] USER: Let's talk about this: Esri launches new ArcGIS release
[1] TUTOR: Sure. What caught your eye?
[2] USER: I work here since ten years and actually we have forty customers [Pronunciation measurement of this turn, 0-100: overall 72, accuracy 78, fluency 81, prosody 64. Weakest words: "customers" 55 weak sounds /ʌ/ 40. Prosody: monotone delivery, little pitch variation.]
```

- `Mode:` `free conversation` | `news topic` | `exercise (type <exerciseType>, stage <stage>, <n> items)`.
- Riga `Topic:` solo se presente. `Known patterns:` voci unite con `; `.
- Un turno per riga: `[<index>] USER:` o `[<index>] TUTOR:`, uno spazio, `content` con `\r\n` -> spazio. Per i turni utente con `pronunciation`: uno spazio e la nota prodotta da `formatPronunciationNote` (la stessa funzione della chat, quindi lo stesso testo "[Pronunciation measurement of this turn, 0-100: ...]").
- Niente altro (nessuna istruzione nel messaggio utente: sta tutta nel system).

### 6.3 Risposta 200

```json
{
  "review": {
    "corrections": [
      { "turnIndex": 2, "original": "I work here since ten years", "corrected": "I've worked here for ten years",
        "category": "grammar_present_perfect_vs_past", "pattern": "for_since_duration",
        "patternLabel": "present perfect with for and since",
        "explanation": "A situation that started in the past and continues now takes the present perfect, with for + a period.",
        "explanationIt": "In italiano si usa il presente (lavoro qui da dieci anni), in inglese no.",
        "severity": "medium", "confidence": "high", "occurrencesInSession": 2, "ipa": null,
        "practiceSentence": "We've been running the portal on ArcGIS Enterprise for two years." }
    ],
    "summary": {
      "topics": ["ArcGIS release", "customers"],
      "overallComment": "You explained the release clearly and kept a steady pace. Duration expressions held you back.",
      "strengths": ["Clear structure when describing the roadmap: \"first we migrate, then we test\""],
      "reviewPriorities": [ { "category": "grammar_present_perfect_vs_past", "pattern": "for_since_duration", "advice": "Before a duration, ask whether the situation is still true now: if yes, use the present perfect." } ],
      "vocabularyUsedWell": [ { "expression": "roll out", "quote": "we will roll out the update in stages" } ],
      "expressionsToLearn": [ { "expression": "currently", "meaning": "at this moment", "insteadOf": "actually" } ],
      "pronunciationFocus": [ { "target": "think", "category": "pronunciation_th", "ipa": "/θɪŋk/", "evidence": "accuracy 48 in 2 turns" } ],
      "deliveryComment": "Steady pace with a few long pauses before technical terms.",
      "activePointsCheck": [ { "key": "grammar_present_perfect_vs_past/for_since_duration", "status": "error_seen", "evidence": "I work here since ten years" } ],
      "nextSessionSuggestion": "Describe your career at WhereTech using for and since."
    },
    "exerciseResult": { "itemsAttempted": 0, "firstAttemptCorrect": 0, "correctAfterHelp": 0, "notCorrected": 0 }
  },
  "meta": { "model": "claude-opus-5-5", "promptVersion": "session-review@1", "inputTokens": 5210, "cacheReadTokens": 0, "outputTokens": 1480, "ms": 38211 }
}
```

Post-elaborazione del proxy (`normalizeModelOutput` + `clampReview`), in quest'ordine:
1. chiavi in camelCase; 2. `category` in minuscolo e, se fuori da taxonomy, `other_error`; 3. `pattern` sanificato (§0.2); 4. scarta le correzioni il cui `turnIndex` non è un turno `user` presente nella richiesta; 5. tetti: `corrections` 10, `topics` 3, `strengths` 3, `reviewPriorities` 3, `vocabularyUsedWell` 5, `expressionsToLearn` 4, `pronunciationFocus` 3; `occurrencesInSession` ≥ 1; 6. `activePointsCheck`: tiene solo le `key` che erano in `activePoints`, una per punto (aggiunge `no_opportunity` con `evidence: null` per quelle mancanti); 7. `exerciseResult` azzerato se `mode ≠ exercise`, e con `firstAttemptCorrect + correctAfterHelp + notCorrected` limitato a `itemsAttempted`.

`meta.promptVersion` è la costante `PROMPT_VERSION.review` in `backend/src/analyze.ts` (stringa `session-review@<n>`, da incrementare a ogni modifica di `prompts/session-review.md` o dello schema).

L'app salva `review` così com'è in `TutorSession.analysisJSON`. Errori: §1.1.

## 7. `POST /api/assess` (nuovo)

Valutazione di un test completo. System: `prompts/assessment-rubric.md` (cache_control) + secondo blocco `prompts/assessment-tables.md` (nuovo, §13). Schema: `schema/assessment-profile.json`. Le **forme le legge il proxy** da `assessment/forms/` (testi dei compiti, risposte attese, varianti, errori tipici, criteri delle domande aperte): l'app manda solo `formId` e le risposte, così c'è una sola fonte.

### 7.1 Richiesta

```json
{
  "formId": "form-00",
  "kind": "baseline",
  "reading": {
    "items": [
      { "id": "form-00-r1", "pronunciation": { "overall": 80, "accuracy": 84, "fluency": 79, "prosody": 70, "completeness": 100, "words": [], "prosodyIssues": [] } }
    ]
  },
  "speaking": {
    "tasks": [
      { "id": "form-00-s1", "durationSeconds": 62.4,
        "transcript": "I am the CTO of WhereTech ...",
        "pronunciation": { "overall": 74, "accuracy": 77, "fluency": 70, "prosody": 66, "words": [], "prosodyIssues": [] } }
    ]
  },
  "listening": {
    "passages": [
      { "id": "form-00-l1",
        "closed": [ { "id": "form-00-l1q1", "chosen": "B", "correct": true } ],
        "openTranscript": "They moved the training because the room is needed for an audit.",
        "replayed": false }
    ]
  },
  "grammar": {
    "items": [ { "id": "form-00-g01", "transcript": "I have worked here for ten years" } ]
  },
  "computed": {
    "pronunciation": { "index": 72.4, "level": "B1+", "reading": 71.0, "speaking": 73.8 },
    "azureFluency": { "score": 71.3, "level": "B1+" },
    "listening": { "weightedClosed": 0.64, "level": "B2", "closedCorrect": [3, 2, 2, 1, 0] }
  }
}
```

| Campo | Regola |
|---|---|
| `formId` | uno di `GET /api/assessment/forms`, altrimenti 404 `not_found` |
| `kind` | `baseline` \| `periodic` |
| `reading.items` | `id` della forma (`r1`..`r6`, `rp`); `pronunciation` = misura scripted per frase (§2.1, con `completeness`) |
| `speaking.tasks` | `id` `s1`..`s4`; `transcript` ≤ 4000 caratteri (può essere `""`); `durationSeconds` numero; `pronunciation` Azure senza testo di riferimento o `null` |
| `listening.passages` | `id` `l1`..`l5`; `closed[]`: `id` della domanda, `chosen` `A\|B\|C\|null`, `correct` (la corregge l'app con `answer` della forma; `chosen: null` = "Non so" o risposta a voce non chiara); `openTranscript` ≤ 2000 (`""` se "Non so"); `replayed` **facoltativo** (booleano, ENGL-22 / rubrica v2): `true` se ha riascoltato il brano (una volta, a pulsante), `false` se l'ha sentito una volta sola; assente nei client precedenti, e il proxy lo accetta lo stesso. Non cambia `correct` né `computed`: arriva a Opus come informazione, mai come penalità automatica (§7.2) |
| `grammar.items` | `id` `g01`..`g12`; `transcript` ≤ 1000 (`""` se "Non so") |
| `computed` | **solo ciò che l'app può calcolare con le misure Azure e le risposte chiuse** (§7.3). Ogni sotto-oggetto può mancare |

Tutti gli `id` devono appartenere alla forma (400 altrimenti). Una sezione intera può mancare: il proxy lo scrive nel messaggio (`Section 3: not available`) e Opus mette il flag `section_missing`.

### 7.2 Messaggio mandato a Opus

Il proxy lo compone (formato non cache-critico, una chiamata per test) con queste sezioni, nell'ordine: `Test info` (formId, versione, `kind`); `Section 1, reading aloud` (per frase: testo di riferimento, `targets`, misure); `Section 2, spontaneous speaking` (per compito: `type`, `prompt`, `criteria`, durata, conteggio parole, trascrizione, misure); `Section 3, listening` (per brano: `kind`, `targetLevel`, `accent`, `speed`, e se c'è `replayed` la dicitura `replayed once before answering` o `heard once`; per domanda chiusa: scelta e esito, con `no answer (don't know, or unclear)` quando `chosen` è `null`; domanda aperta con testo, `criteria` e trascrizione); `Section 4, grammar and vocabulary` (per item: `type`, `category`, `prompt`, `expected`, `accept`, `typicalError`, trascrizione); `Computed by the app` (il blocco `computed`). Le misure si scrivono come nella nota di `formatPronunciationNote`, ma senza parentesi quadre e con `completeness`. Conteggio parole del compito calcolato dal proxy (`< 25` = `insufficient` secondo la rubrica, ma la decisione resta a Opus).

### 7.3 Chi calcola cosa (corregge un'incoerenza di didattica §5.3 e della rubrica)

La rubrica dice che "l'app dà le percentuali e i livelli" degli item e delle domande aperte, ma il punteggio degli item (1/0,5/0) e delle aperte (0-2) lo dà Opus: l'app non può calcolarli prima. Ripartizione definitiva:

- **App (`computed`)**: indice di pronuncia `P` e livello (lettura 50% + parlato 50%, didattica §5.3), livello della fluenza Azure (media sezioni 1 e 2), `W` ponderato dell'ascolto chiuso (pesi 1, 1, 1,25, 1,5, 1,75 per i brani A2, B1, B1+, B2, B2+) e relativo livello, risposte chiuse corrette per brano. Tabelle di conversione: didattica §5.3, in `AssessmentScoring` (iOS), con costante `AssessmentScoring.version` (dalla v2 la tabella di W e O parte da 0,43 e si ferma a C1: i brani arrivano a B2+). Il riascolto non entra in W: lo giudica Opus leggendo `replayed` (rubrica, Task 3).
- **Opus**: punteggi item, punteggi aperte, criteri del parlato, livello degli item e di `O`, aree e complessivo. Per farlo gli servono le tabelle "percentuale item -> valore" e "O/W -> valore": le mette **il proxy** nel secondo blocco di system `prompts/assessment-tables.md` (testo statico ricavato da didattica §5.3; backend lo scrive). La regola `overall <= min(aree) + 1,0` resta in rubrica.
- **App, dopo la risposta**: baseline, delta, soglie di rumore, grafici (didattica §5.4-5.5). Non ricalcola aree né complessivo: si fida di Opus. `raw_metrics` NON è chiesto a Opus (non serve ripetere numeri che l'app ha già): l'app salva i suoi grezzi in `rawMetricsJSON`.

### 7.4 Risposta 200

```json
{
  "profile": {
    "areas": {
      "pronunciation": { "level": "B1+", "value": 2.5, "evidence": "Reading accuracy 84 but \"method\" 48." },
      "fluency":       { "level": "B2",  "value": 3.0, "evidence": "..." },
      "grammar":       { "level": "B1+", "value": 2.5, "evidence": "..." },
      "lexis":         { "level": "B2",  "value": 3.0, "evidence": "..." },
      "listening":     { "level": "B2",  "value": 3.0, "evidence": "..." }
    },
    "overall": { "level": "B2", "value": 3.0 },
    "speaking": {
      "criteria": {
        "range": { "level": "B2", "value": 3.0, "evidence": "..." },
        "grammaticalAccuracy": { "level": "B1+", "value": 2.5, "evidence": "..." },
        "fluencyCoherence": { "level": "B2", "value": 3.0, "evidence": "..." },
        "interaction": { "level": "B2", "value": 3.0, "evidence": "..." },
        "professionalLexis": { "level": "B2", "value": 3.0, "evidence": "..." }
      },
      "tasks": [
        { "taskId": "form-00-s1", "insufficient": false,
          "scores": { "range": 3.0, "grammaticalAccuracy": 2.5, "fluencyCoherence": 3.0, "interaction": null, "professionalLexis": 3.0 } }
      ]
    },
    "itemScores": [ { "id": "form-00-g01", "score": 1, "note": "", "pattern": null },
                    { "id": "form-00-g04", "score": 0, "note": "Used actually for currently.", "pattern": "actually_for_currently" } ],
    "listeningOpenScores": [ { "id": "form-00-l1", "score": 2 } ],
    "activeWeakPoints": [
      { "category": "false_friend_word", "pattern": "actually_for_currently", "patternLabel": "actually used for currently",
        "exampleOriginal": "Actually we have forty customers", "exampleCorrected": "Currently we have forty customers",
        "severity": "high", "practiceSentence": "Currently we have two hundred active users on the portal." }
    ],
    "criticalSounds": [ { "ipa": "θ", "words": ["think", "method", "through"], "category": "pronunciation_th" } ],
    "tutorAdvice": { "startSpeed": "normal", "vocabularyComplexity": "b2", "pronunciationEmphasis": "medium", "notes": "Recast articles and prepositions gently." },
    "reliability": { "flags": [], "insufficientSections": [] }
  },
  "meta": { "model": "claude-opus-5-5", "rubricVersion": "1", "promptVersion": "assessment@1",
            "formId": "form-00", "formVersion": 1, "inputTokens": 14200, "cacheReadTokens": 0, "outputTokens": 3900, "ms": 71200 }
}
```

- Post-elaborazione (`normalizeModelOutput` + `clampProfile`): camelCase; `level: "n/a"` e `value: 0` -> `null` (anche `evidence: ""` -> `null`); idem `scores.*: 0` -> `null`; `activeWeakPoints` max 3 (categoria in taxonomy, `pattern` sanificato, `practiceSentence` incluso); `criticalSounds` max 5 con `words` max 4; `itemScores` e `listeningOpenScores` con soli `id` della forma; `pattern: ""` -> `null`.
- **Rispetto a didattica §5.6** il profilo ha in più `practiceSentence` nei punti deboli e `itemScores`/`listeningOpenScores`, e non ha `raw_metrics`; `rubric_version`, `form_id` e `model` stanno in `meta`, non nel profilo.
- `meta.rubricVersion` = costante `RUBRIC_VERSION` in `backend/src/assess.ts` (stringa, oggi `"1"`; si incrementa a ogni modifica di `assessment-rubric.md`, `assessment-tables.md` o dello schema). `meta.formVersion` = `version` della forma. `meta.promptVersion` = `PROMPT_VERSION.assessment`.
- L'app salva `profile` in `AssessmentResult.profileJSON`, e `model`, `rubricVersion`, `formId`, `formVersion` nei rispettivi campi.

## 8. Forme del test e voci

### 8.1 `GET /api/assessment/forms`

```json
{
  "forms": [ { "formId": "form-00", "version": 2, "purpose": "baseline" }, { "formId": "form-01", "version": 2, "purpose": "periodic" } ],
  "voices": ["en-AU-NatashaNeural", "en-AU-WilliamNeural", "en-CA-ClaraNeural", "en-GB-LibbyNeural", "en-GB-RyanNeural", "en-GB-SoniaNeural", "en-IE-ConnorNeural", "en-IE-EmilyNeural", "en-IN-NeerjaNeural", "en-IN-PrabhatNeural", "en-US-AriaNeural", "en-US-DavisNeural", "en-US-GuyNeural", "en-US-JennyNeural"]
}
```

`forms` ordinate per `formId`; `voices` = unione ordinata dei `voice` dei brani di tutte le forme (calcolata all'avvio). La rotazione delle forme (didattica §5.7) la decide l'app.

### 8.2 `GET /api/assessment/forms/:formId`

Risponde con il file `assessment/forms/<formId>.json` **tal quale** (camelCase già, comprese `answer`, `expected`, `accept`, `typicalError`: servono all'app per correggere le chiuse e al proxy; uso personale, nessun segreto). `Cache-Control: no-cache` e `ETag`. L'app mette in cache su disco per `formId` + `version`. `:formId` deve combaciare con `^form-\d{2}$` e con un file esistente, altrimenti 404. Il proxy legge i file all'avvio.

### 8.3 `POST /api/tts` (modificato)

Corpo: `{ "text": "...", "speed": "slow|normal|fast", "voice": "en-GB-RyanNeural" }`. `voice` facoltativo; se presente deve essere in `voices` (§8.1) **o** uguale a `AZURE_TTS_VOICE`, altrimenti 400 `invalid_voice`; con `TTS_PROVIDER` ≠ `azure` -> 501 `voice_not_supported`. Senza `voice`: voce di `AZURE_TTS_VOICE` come oggi. Limite `text` invariato (1000 caratteri: i testi più lunghi delle forme sono ora circa 720). Dalla v2 dei brani il test usa solo `slow` (`-20%`, brani A2, B1, B1+) e `normal` (`+0%`, brani B2 e B2+): `fast` non compare mai nel test iniziale né nei periodici, così il test è confrontabile e accessibile. `fast` resta `+10%` per la conversazione.

## 9. Tassonomia: `GET /api/taxonomy` e `schema/taxonomy.json`

Fonte unica dei 42 id. Il file contiene: `categories[]` (`id`, `group`, `mixGroup`, `drillFamily`, `titleIt`, `description` inglese), `groups` (nomi italiani dei gruppi), `exerciseTypes` (`titleIt`, `items` predefiniti, `minutes`), `drillTable` (famiglia -> tipo di esercizio per `stage`).

- **Proxy**: legge il file all'avvio per validare `category` (analyze, assess, exercise) e lo serve così com'è su `GET /api/taxonomy` (per la PWA). Gli enum di `session-review.json` e `assessment-profile.json` devono coincidere con gli id (check §10).
- **iOS**: lo include nel bundle (`ios/project.yml`: risorsa `../schema/taxonomy.json`, nessuna copia) per leggerlo offline; non chiama l'endpoint. Sostituisce l'enum `ErrorCategory` a 8 voci di `ux-ui.md` §11: `ErrorCategory` è una `struct` con `id`, `group`, `titleIt`, decodificata dal file.
- **PWA**: usa `GET /api/taxonomy` per i nomi leggibili.
- `mixGroup` (per la regola "max 2 punti attivi dello stesso gruppo", §12.3): `grammar`, `lexis`, `transfer`, `speech` (pronuncia e prosodia insieme), `style` (registro, discorso, fluenza), `other`.
- `drillFamily` e `drillTable` implementano la tabella "Scelta del tipo per categoria" di didattica §4. Scelte mie: `grammar_word_order` sta con la famiglia delle trasformazioni; `other_error` con le ripetizioni; per le grammaticali a stage `free` si usa `produce_in_context` (non `targeted_role_play`); `lexis_*`, falsi amici e calchi sono la stessa famiglia.

## 10. Dati e verifiche del backend

- `config.ts`: nuove variabili `SCHEMA_DIR` (default `<repo>/schema`), `ASSESSMENT_DIR` (default `<repo>/assessment`), `ANALYSIS_MODEL` (default `claude-opus-5-5`), `ANALYSIS_FAST` (default assente), `HEAVY_LIMIT_PER_MINUTE`. Letti all'avvio: se mancano taxonomy o schemi il processo non parte.
- `Dockerfile`: aggiungere `COPY schema ./schema` e `COPY assessment ./assessment`.
- `npm run check:data` (nuovo script, `backend/scripts/check-data.mjs`): (1) JSON validi; (2) gli enum `category` dei due schemi == id di `taxonomy.json`; (3) 42 id unici; (4) forma uguale e id unici delle 7 forme (lo script del README delle forme); (5) ogni `voice` delle forme è una stringa `xx-XX-NameNeural`; (6) ogni categoria usa una `drillFamily` presente in `drillTable`; (7) nessun campo opzionale e nessun costrutto non supportato negli schemi (`minimum`, `maxLength`, `maxItems`, `pattern`, `oneOf`, `$ref` esterni) e `additionalProperties: false` su ogni oggetto. Lo esegue `Backend check` (`backend-check.yml`, che deve scattare anche su modifiche a `schema/`, `prompts/`, `assessment/`).
- Con `ANTHROPIC_API_KEY` reale, uno smoke test manuale per schema (una chiamata) prima del merge: se l'API risponde 400 "Schema is too complex" o su un costrutto, si segnala al tech lead, non si allenta lo schema da soli.

## 11. Modelli SwiftData (iOS)

Tutti i JSON grezzi sono quelli del filo, camelCase, codificati con `JSONEncoder` standard (date ISO8601 dove presenti). Nessuna migrazione manuale: solo proprietà con valore predefinito o opzionali (migrazione leggera). `DataStore.container` registra tutti i tipi.

**`TutorSession`** (esteso)

| Campo | Tipo | Note |
|---|---|---|
| `id`, `startedAt`, `mode`, `topicTitle`, `turns` | esistenti | `mode`: `free` \| `news` \| `exercise` (il valore `assessment` non si usa: il test ha il suo modello) |
| `endedAt` | `Date?` | impostato da `stop()` |
| `analysisStatus` | `String = "none"` | `none` \| `pending` \| `done` \| `failed` \| `tooShort` |
| `analysisJSON` | `Data?` | `review` di §6.3 grezzo |
| `analysisModel` | `String?` | `meta.model` |
| `exerciseJSON` | `Data?` | solo `mode = exercise`: `{ "weakPointKey", "exerciseType", "stage", "items" }` |

`Turn`: invariato (`index`, `role`, `content`, `pronunciationJSON`, `createdAt`). `Turn.index` è l'`index` inviato a `/api/analyze` e il `turnIndex` delle correzioni. Durata = `endedAt - startedAt`. Una sessione con `analysisStatus` `pending`/`failed` si rilancia all'apertura dell'app e da "Genera adesso"/"Riprova".

**`WeakPoint`** (nuovo, una voce del registro)

| Campo | Tipo | Note |
|---|---|---|
| `key` | `String` | `categoria/pattern`, unico |
| `category`, `pattern`, `label` | `String` | `label` = ultimo `patternLabel` |
| `status` | `String` | `candidate` \| `active` \| `monitoring` \| `dormant` \| `resolved` |
| `stage` | `String = "controlled"` | `controlled` \| `guided` \| `free` |
| `activeSince`, `lastExerciseAt`, `lastSeenAt` | `Date?` | |
| `userOverride` | `String?` | `active` \| `inactive` \| `nil` |
| `occurrences` | `[ErrorOccurrence]` | `@Relationship(deleteRule: .cascade)` |
| `checks` | `[PointCheck]` | idem |

**`ErrorOccurrence`** (nuovo): `id: UUID`, `sessionId: UUID` (sessione o test), `date: Date`, `source: String` (`session` \| `exercise` \| `assessment`), `count: Int`, `maxSeverity: String` (`high`\|`medium`\|`low`), `original`, `corrected`, `practiceSentence: String`, `explanation: String`, `ipa: String?`, `turnIndex: Int?`, `weakPoint: WeakPoint?`.

**`PointCheck`** (nuovo): `id`, `sessionId`, `date`, `status` (`error_seen`\|`used_correctly`\|`no_opportunity`), `evidence: String?`, `weakPoint: WeakPoint?`.

**`ExerciseAttempt`** (nuovo, sostituisce quello di ux-ui §11): `id`, `date`, `sessionId: UUID`, `weakPointKey`, `exerciseType`, `stage`, `itemsAttempted`, `firstAttemptCorrect`, `correctAfterHelp`, `notCorrected` (da `review.exerciseResult`; `itemsAttempted = 0` = analisi fallita o esercizio abbandonato: non conta per stage né risoluzione).

**`AssessmentResult`** (esteso)

| Campo | Tipo | Note |
|---|---|---|
| `id`, `takenAt`, `kind`, `formId`, `rubricVersion`, `model`, `profileJSON` | esistenti | `kind`: `baseline` (i primi due test completati) \| `periodic`; `profileJSON` = `profile` di §7.4 |
| `formVersion` | `Int = 1` | |
| `scoringVersion` | `String = ""` | `AssessmentScoring.version` al momento del calcolo di `computed` |
| `status` | `String = "inProgress"` | `inProgress` \| `completed` |
| `nextSection` | `Int = 1` | 1-4: sezione da fare; 5 = tutte fatte |
| `startedAt` | `Date` | per l'avviso dei 7 giorni (ux-ui §7.3) |
| `requestJSON` | `Data?` | corpo di `/api/assess` accumulato per sezione (§7.1), senza `computed` |
| `computedJSON` | `Data?` | `computed` di §7.1 |
| `rawMetricsJSON` | `Data?` | grezzi dell'app: `{ reading:{accuracy,fluency,completeness,prosody}, speaking:{accuracy,fluency,prosody}, listeningClosedPercent, gramItemsPercent, lexisItemsPercent, listeningOpenPercent }` (percentuali 0-100, gli ultimi tre dagli `itemScores`/`listeningOpenScores` del profilo) |

`takenAt` = data di completamento. Una forma `inProgress` non entra nei grafici.

**`NoiseCalibration`** (nuovo, al massimo una riga attiva): `computedAt: Date`, `metricsJSON: Data` (`{ "<metrica>": rumore }` per area, complessivo e grezzi, didattica §5.5), `rubricVersion`, `scoringVersion`, `model`. Si ricalcola dalla coppia di baseline; finché non c'è: rumori provvisori di §5.5.

Metriche dei grafici e `noiseThreshold`: chiavi `overall`, `pronunciation`, `fluency`, `grammar`, `lexis`, `listening`, `prosody` (grezzo), `accuracy` (grezzo). Il livello nel grafico usa il valore numerico di Opus (1,0-5,0, A2=1,0 ... C2=5,0): **vale la scala di didattica §5.1, non quella di ux-ui §3** (A2=2,0 ... C2=6,0); nell'asse restano le etichette CEFR.

**Impostazioni** (`@AppStorage`/UserDefaults, non SwiftData): `onboardingDone`, `defaultTopicMode`, `reminderEnabled`, `reminderWeeks`, `hapticsEnabled`, **`proxyBaseURLOverride`** (stringa; `AppConfig.proxyBaseURL` la usa se è un URL valido `https://...` o `http://localhost...`, altrimenti il valore di build; svuotarla ripristina il default), `weakPoints` legacy (si migra e si rimuove). Il token resta nel Keychain (`appToken`).

## 12. Algoritmo dei punti deboli attivi e stringhe `weakPoints`

Riferimento: didattica §3 (punteggio, soglie, ingresso/uscita) e §4 (stage). Questo paragrafo fissa i punti che lì sono ambigui; per tutto il resto vale didattica. Implementazione iOS in un tipo puro `WeakPointEngine` (senza UI né SwiftData nelle funzioni di calcolo, per poterlo provare con casi a mano).

### 12.1 Aggiornamento dopo un'analisi

1. **Unità di conteggio** ("sessione analizzata"): una `TutorSession` con `analysisStatus = done` (di qualsiasi `mode`) o un `AssessmentResult` `completed`. Ordine per data. `k(s)` = quante unità analizzate seguono `s`. Le sessioni `tooShort`/`failed` non contano.
2. Per ogni `review.corrections[i]`: cerca la voce per `category/pattern`; se non c'è ma esiste una voce con lo stesso `pattern` e categoria diversa, si usa quella (la categoria resta la sua); altrimenti la crea `candidate`. Aggiunge un `ErrorOccurrence` (`count = occurrencesInSession`, `maxSeverity = severity`, `confidence = medium` si ignora). Aggiorna `label`, `lastSeenAt`.
3. Per ogni `review.summary.activePointsCheck[i]`: un `PointCheck`. Un `error_seen` senza correzione corrispondente non crea occorrenze.
4. Da un test: ogni `profile.activeWeakPoints[i]` -> occorrenza (`source = assessment`, `count = 1`, `maxSeverity` dal campo, `original`/`corrected` = `exampleOriginal`/`exampleCorrected`, `practiceSentence`), e **avvio a freddo**: sono attive (`active`, `activeSince = takenAt`) finché non esistono 2 unità analizzate **di tipo sessione** dopo l'ultimo test (didattica §3.6). I pattern degli `itemScores` con `score = 0` e `pattern ≠ null` entrano come occorrenze `candidate` (`count = 1`, `maxSeverity = medium`, `original`/`corrected` vuoti).
5. Da un esercizio (`exerciseResult`): un `ExerciseAttempt`; `lastExerciseAt = now` sul punto. Aggiornamento di `stage`: `firstAttemptCorrect / itemsAttempted ≥ 0,8` -> sale (`controlled -> guided -> free`); `< 0,4` -> scende; altrimenti invariato. (Approssima "ultimi 5 giri" con l'esercizio intero: un esercizio ha 5-7 giri.)
6. Ricalcolo di `score`, stati, attivi (12.2-12.3). Il ricalcolo si fa dopo ogni analisi e dopo l'eliminazione di una sessione (si rimuovono occorrenze e check con quel `sessionId`; gli stati si ricostruiscono rigiocando le unità rimaste in ordine cronologico).

### 12.2 Punteggio e candidati

`score` e candidatura: didattica §3 alla lettera (ultime 8 unità analizzate; peso 3/2/1; `min(count, 3)`; `0,7^k`; candidata se in ≥ 2 unità distinte tra le ultime 6, oppure una volta `high` con `count ≥ 2`; falsi amici `high` candidati alla prima occorrenza). Casi limite:

- Parità di `score`: vince la `maxSeverity` più alta, poi `lastSeenAt` più recente, poi `key` in ordine alfabetico (determinismo).
- Meno di 3 candidate: meno di 3 punti attivi, mai riempire con non candidate. Nessuna candidata: nessun punto attivo; il tutor parte senza drill, l'app senza esercizio consigliato.
- Il test conta come una unità (con le sue occorrenze).
- `userOverride = inactive`: la voce è esclusa dalla selezione degli attivi; l'override cade se compare un `error_seen`/occorrenza `high` in un'unità successiva. `userOverride = active`: occupa uno dei 3 posti, esente da isteresi e da uscita automatica; se gli override `active` sono più di 3, restano i 3 più recenti.

### 12.3 Selezione degli attivi

Candidate ordinate per `score` decrescente (parità come sopra) con: **max 3 attivi**; **max 2 per `mixGroup`** (se la regola lascia un posto libero, va al migliore di un gruppo non rappresentato che sia candidato; se non c'è, il posto resta libero); **isteresi** (un attivo resta tale ≥ 3 unità analizzate dall'`activeSince`; un nuovo ingresso sostituisce l'attivo con `score` più basso solo se lo supera di almeno 25%; **al massimo un cambio per analisi**); **uscita** (`monitoring` dopo 3 `used_correctly` consecutivi, ignorando i `no_opportunity`, senza `error_seen`, con `stage = free` raggiunto in un `ExerciseAttempt` con rapporto ≥ 0,8; **in più, mia aggiunta**: anche senza esercizi, 6 `used_correctly` consecutivi bastano, altrimenti un punto mai esercitato non esce mai; `resolved` dopo 6 unità in `monitoring` senza correzioni su quella chiave; `dormant` dopo 8 `no_opportunity` consecutivi dall'attivazione; recidiva: ogni occorrenza in `monitoring`/`resolved`/`dormant` riporta la voce a `candidate`). Per `pronunciation_*` e `prosody_*` `used_correctly` è quello che dichiara `activePointsCheck` (il modello applica la regola dell'accuratezza ≥ 80 in 2 turni, `session-review.md`): l'app non rimisura.
- Il test non ha `PointCheck`: per i punti attivi non si registra niente dalla sezione test.
- `status` della voce: `active` se è tra i selezionati; i candidati non selezionati restano `candidate`.

### 12.4 Stringa `weakPoints` (da inviare a `/api/chat` e `/api/exercise`)

Una per punto attivo, in ordine di `score` decrescente; in inglese; **senza `;`**, senza date né numeri di sessione, **≤ 200 caratteri**. Si costruiscono dall'occorrenza con la `maxSeverity` più alta (a parità la più recente), con `original` e `corrected` accorciati a 12 parole:

| Categoria | Formula |
|---|---|
| tutte, tranne pronuncia e prosodia | `<label>: he says "<original>", target "<corrected>"` |
| `pronunciation_*`, `prosody_*` | `<label>: words "<w1>", "<w2>", target <ipa>` (fino a 3 parole distinte dalle ultime occorrenze, tratte da `original`; `ipa` = l'`ipa` dell'ultima occorrenza; se manca: `<label>: words "<w1>", "<w2>"`) |
| voce senza `original` (da `itemScores`) | `<label>` |

Normalizzazione: `"` dentro `original`/`corrected` -> `'`, `;` -> `,`, spazi compressi. Se supera i 200 caratteri: si riducono `original` e `corrected` a 8, poi a 5 parole, poi si tronca a 200 e si chiude (senza lasciare un `"` aperto). `explanationIt` e `practiceSentence` non entrano. Deroga a didattica §3: **per falsi amici e calchi si usa la formula generale** (la riga con "he uses it for ..., it means ..." richiederebbe dati che l'analisi non restituisce); per rendere comunque utile l'etichetta il prompt di analisi chiede che `pattern_label` dei falsi amici nomini la parola (§13).

### 12.5 Esercizio proposto

Il punto attivo con `score` più alto e `lastExerciseAt` più vecchio di 24 ore (se tutti più recenti: il più alto). Tipo = `drillTable[drillFamily(category)][stage]` di `taxonomy.json`; `items` = `exerciseTypes[tipo].items`. **CarPlay**: `stage` forzato a `controlled` per il calcolo del tipo e `items = 5` (ux-ui §10, vedi §16 n. 14). `examples` = le 2-4 occorrenze con `original` e `corrected` non vuoti (più gravi, poi più recenti); `modelSentences` = i `practiceSentence` non vuoti (max 4, distinti).

## 13. Modifiche ai prompt (le applica il backend)

`prompts/` è del backend. Sono richieste queste modifiche, da fare insieme ai test di schema.

1. **`tutor-system.md`**: applicare le proposte 1 (formato dei punti deboli), 2 (drill 3-4 per punto), 3 (categorie della tassonomia nell'elenco mentale), 4 (richieste dirette e disaccordo non attenuato) e 5 (riga sul blocco `Level profile`, con il testo di §2.3). Non applicare la 6 (il test non passa dal proxy: nessuna `mode = assessment`) né modificare la 7. In più, una riga: "The weak points block stays the same for the whole session: do the opening drills once, then keep recasting those patterns whenever he gets one wrong." (`weakPoints` ora arriva a ogni turno.) Il prompt resta senza date né dati variabili.
2. **`exercise.md`**: in "Closing" aggiungere: "End your closing turn with the exact tag <end>, and use it only there; also use it at the end of your reply when he says stop, enough or end. Never say the tag aloud." Il nome della sezione "Speed" resta com'è.
3. **`session-review.md`**: (a) nell'input, "Known patterns" sono voci `category/pattern`: "reuse the part after the slash as pattern when the error is the same"; (b) per `false_friend_word`: `pattern_label` deve nominare la parola, es. `false friend "actually" used for "currently"`; (c) nuova sezione "Exercise mode": se Mode è exercise, riportare solo correzioni del punto allenato (le altre solo se bloccano la comprensione), e compilare `exercise_result` secondo le regole di didattica §4 (corretto al primo tentativo / dopo aiuto / non corretto, contando solo i giri del punto), altrimenti `exercise_result` a zero; (d) in Output: aggiungere `exercise_result` all'elenco dei campi; (e) il caso "meno di tre turni" resta (difesa in profondità: il proxy già risponde 422).
4. **`assessment-rubric.md`**: (a) dove dice "set to null", precisare che nell'output strutturato si scrive `level "n/a"`, `value 0`, `evidence ""` (e `0` per i punteggi di compito non applicabili); (b) togliere `raw_metrics` dall'elenco dei campi di output; (c) aggiungere `practice_sentence` ai punti deboli attivi (8-18 parole, contesto GIS, forma corretta); (d) correggere "The app gives you the percentages and their levels" per il parlato aperto e gli item: "the conversion tables are in the second system block; you compute the level of the items and of the open questions"; (e) `item_scores.pattern` null se nessun errore.
5. **`assessment-tables.md`** (nuovo): tabelle "percentuale item -> valore" e "W/O -> valore" di didattica §5.3 e la scala di §5.1, testo statico senza dati variabili.

## 14. Contratti da tenere allineati (sostituisce l'elenco di CLAUDE.md)

1. **Riassunto di pronuncia**: `summarizeAssessment` (`web/speech.js`), `PronunciationSummary.from` (Swift), `parsePronunciation` (`backend/src/tutor.ts`): stesse soglie, stesso formato, ora con `completeness?` (§2.1).
2. **Nota di pronuncia**: `formatPronunciationNote` produce "[Pronunciation measurement of this turn, 0-100: ...]". Usata da `/api/chat`, `/api/exercise` e dalla trascrizione di `/api/analyze`; il testo non cambia.
3. **Velocità e fine esercizio**: tag `<speed=...>` e `<end>` tolti dallo stream dal filtro del proxy; eventi SSE `speed` e `end`; mai al TTS né al trascritto. Client: `ProxyClient.swift`, `web/app.js`.
4. **Eventi SSE e corpi di `/api/chat` e `/api/exercise`**: `text`, `speed`, `end` (solo exercise), `done`, `error` (con `code`); `server.ts`, `web/app.js`, `ProxyClient.swift`. Un client ignora i tipi di evento sconosciuti.
5. **Costanti ripetute a mano**: stringhe `weakPoints` (200 caratteri, niente `;`) tra `WeakPointEngine` (iOS), proxy (`tutor.ts`) e campo di testo della PWA; `Level profile` (§2.3); blocco Exercise (§5.1).
6. **Tassonomia**: `schema/taxonomy.json` è la fonte; enum dei due schemi, prompt (`session-review.md`, `assessment-rubric.md`, elenco in `tutor-system.md`), `eval/`, forme del test e `didattica.md` §1 usano gli stessi 42 id. Chi aggiunge un id aggiorna tutto e esegue `npm run check:data`; iOS lo legge dal file, la PWA da `/api/taxonomy`.
7. **Schemi di output e camelCase**: `schema/*.json` (snake_case) <-> `normalizeModelOutput` (backend) <-> `Codable` iOS e codice PWA (camelCase). I tipi Swift `SessionReview`, `AssessmentProfile` e le viste della PWA seguono §6.3 e §7.4 alla lettera.
8. **Soglie 60/70/80 della pronuncia**: `PronunciationSummary`, `speech.js`, prompt del tutor, `session-review.md`, `ScoreRing` (ux-ui §3): non si cambia una senza le altre.
9. **Scala dei livelli**: A2=1,0 ... C2=5,0 (didattica §5.1) in `assessment-rubric.md`, schema del profilo, `AssessmentScoring` iOS e grafici.
10. **Versioni**: `RUBRIC_VERSION` e `PROMPT_VERSION` (backend) <-> `AssessmentScoring.version` (iOS): un cambio di soglie/tabelle di §5.3 richiede di incrementare quella di entrambi i lati (dalla rubrica 2 di ENGL-22, entrambe a "2"); i grafici segnano il cambio di `rubricVersion`, `scoringVersion` o `model`. Un test con `scoringVersion` diversa da quella attuale resta salvato e visibile nei grafici, ma `AssessmentAnalytics.isCurrent` lo esclude da baseline, taratura del rumore, promemoria e scelta della forma (si riparte da `form-00`).
11. **Forme del test**: `assessment/forms/*.json` serve a proxy (lo legge) e app (via `/api/assessment/forms/:id`); i campi usati dall'app (`reading`, `speaking`, `listening`, `grammar`, `answer`, `voice`, `speed`, `maxSeconds`, `prepSeconds`, `outline`) non si rinominano senza avvisare. `outline` (2-3 punti, traccia del parlato) è facoltativo per l'app: le forme v1 non lo hanno. `voices` di `/api/assessment/forms` == voci ammesse da `/api/tts`.
12. **Divisione in frasi**: `makeSentenceSplitter` (`web/app.js`) e `SentenceSplitter.swift` (invariato).
13. **Service worker**: ogni file nuovo in `web/` va in `SHELL` di `sw.js`, con `CACHE` incrementato (invariato).
14. **URL del proxy**: `ProxyBaseURL` (Info.plist, da `PROXY_BASE_URL`) è il default; `proxyBaseURLOverride` (UserDefaults) lo sostituisce.
15. **Codici d'errore** `code` (§1.1): `server.ts`, `ProxyClient.swift` (`ProxyError`), `web/app.js`.

## 15. Ripartizione dei file (nessun file condiviso)

| Proprietario | File |
|---|---|
| **Backend** | `backend/**` (compresi `Dockerfile`, `README.md`, script), `schema/**`, `prompts/**` (compreso il nuovo `assessment-tables.md` e la sua applicazione della proposta di didattica §6, §13), `assessment/**` (solo lettura dei contenuti: se una forma va corretta si chiede a didattica e si incrementa `version`), `eval/**`, `.dockerignore`, `.github/workflows/backend-check.yml`, `README.md` della radice del repo |
| **iOS** | `ios/**` (compresi `project.yml`, `README.md`), `.github/workflows/ios-build.yml`, `.github/workflows/ios-testflight.yml` (i `paths` devono includere `schema/taxonomy.json`) |
| **PWA** | `web/**` (compreso `sw.js`) |
| **Tech lead** | `docs/contratti.md`, `schema/taxonomy.json` e i due schemi **nella versione iniziale** (poi passano al backend) |
| **Congelati** | `docs/didattica.md`, `docs/ux-ui.md`, `docs/test-di-livello.md`: nessun implementatore li modifica; dove divergono vale `contratti.md`. Aggiornare `CLAUDE.md` della cartella di lavoro (§14 di questo documento al posto dell'elenco "Contratti da tenere allineati") spetta al manager, non a questi tre |

Chi serve un cambio in un file altrui lo scrive al proprietario tramite il tech lead.

Compiti per sviluppatore, in sintesi:

- **Backend**: `ping`, `exercise`, `analyze`, `assess`, forme, `taxonomy`, `tts` con `voice`, filtro tag `<end>`, `topic` libero, `levelProfile`, `completeness`, codici d'errore, `bodyLimit`, rate limit, `check:data`, prompt (§13), `Dockerfile`, README; schemi e `normalizeModelOutput`/`clamp*`.
- **iOS**: `ProxyClient` (nuovi metodi, `code`, timeout 125 s, `weakPoints`/`topic` a ogni turno, `ChatEvent.end`), URL modificabile e `verify()`, modelli §11, `WeakPointEngine`, `AssessmentScoring`, analisi a fine sessione e in coda, esercizi (stage, tipo, CarPlay controlled 5 giri), test e profilo, grafici, impostazioni, onboarding.
- **PWA**: `levelProfile` assente (la PWA non ha profilo); `weakPoints`/`topic` a ogni turno; temi di attualità (`/api/topics` con scelta e `topic` in `/api/chat`); pulsante "Analizza sessione" su `/api/analyze` con vista delle correzioni (`activePoints` e `knownPatterns` vuoti, `turns` dagli indici 0-based della sessione) e dei riassunti; un esercizio (form per `weakPoint`, `category`, `exerciseType`, `stage`, `items`, esempi) su `/api/exercise` con gestione di `end`; nomi categoria da `/api/taxonomy`. Niente test di livello.

## 16. Incongruenze trovate e come le ho risolte

| # | Incongruenza | Risoluzione |
|---|---|---|
| 1 | `ux-ui.md` descrive `POST /api/exercise` che restituisce un oggetto `Exercise { prompts[] }` con tipi `repeat/transform/translate`; `didattica.md` descrive un drill a voce guidato da `exercise.md` con 7 tipi | Vale la decisione del manager: `/api/exercise` è uno stream SSE come la chat; i tipi sono i 7 di didattica. Niente `translate`, niente `prompts[]`, niente `ExercisePrompt` |
| 2 | `ux-ui.md` §4.4 e §11: `Correction.explanation` in italiano e `ErrorCategory` di 8 voci; `didattica.md`: `explanation` in inglese, `explanation_it` opzionale, 42 categorie | Vale didattica: l'app mostra `explanation` (inglese) e, se presente, `explanationIt`; categorie dalla tassonomia (`titleIt` da `taxonomy.json`) |
| 3 | `ux-ui.md` §11: `SessionAnalysis { strengths: [String], toReview: [String], pronunciationTrend }`; didattica: `summary` con molti più campi | Il JSON salvato è `review` di §6.3 (`reviewPriorities`, `strengths`...). `pronunciationTrend` non esiste nel filo: l'app lo calcola dalle `Turn.pronunciation` |
| 4 | Scala numerica CEFR: ux-ui §3 (A2=2,0 ... C2=6,0), didattica §5.1 (A2=1,0 ... C2=5,0) | Vale didattica (§11) |
| 5 | Regole di ingresso/uscita dei punti deboli: ux-ui §6 (3 sessioni in 30 giorni, uscita dopo 4 sessioni senza, sostituisce chi ha meno occorrenze recenti) contro didattica §3 (punteggio ponderato, isteresi, `monitoring`) | Vale didattica, integrata in §12 |
| 6 | `schema/assessment.json` (ux-ui §11, `test-di-livello.md`) contro i file reali | Il nome è `schema/assessment-profile.json` |
| 7 | Campi del profilo in ux-ui §11 (`overallLevel, areaLevels, scores, weakPoints, criticalSounds{ipa,word,score}, tutorAdvice{speed,vocabulary,pronunciationFocus}`) contro didattica §5.6 (`areas`, `overall`, `critical_sounds{ipa,words,category}`, `tutor_advice{start_speed,...}`) | Vale didattica, in camelCase (§7.4). I "punteggi 0-100" dei grafici sono i grezzi che l'app calcola e salva in `rawMetricsJSON`, non campi del profilo |
| 8 | Chi calcola le percentuali degli item e delle domande aperte: didattica §5.3 e rubrica dicono "l'app", ma dipendono dai punteggi di Opus | Vedi §7.3: l'app calcola solo ciò che dipende da Azure e dalle risposte chiuse; Opus il resto, con le tabelle nel prompt |
| 9 | `didattica.md` §5.6 mette `raw_metrics` nell'output di Opus | Tolto (§7.3): l'app ha già i numeri |
| 10 | Verifica del token: ux-ui propone `speechToken` ("es.") | Nuovo `GET /api/ping`, perché `speech-token` risponde 501 senza Azure |
| 11 | `ux-ui.md` §4.1 conta "3 passi" ma elenca 4 | Non è un contratto: la UI usa 4 passi. Segnalato a ux-ui |
| 12 | `weakPoints` solo al primo turno (iOS e PWA oggi) contro necessità di system stabile per la cache | A ogni turno (§4) |
| 13 | Falsi amici: didattica §3 vuole la parola e il significato nella stringa, ma l'analisi non restituisce il significato | Formula generale + `pattern_label` che nomina la parola (§12.4, §13) |
| 14 | ux-ui §10: in CarPlay solo `repeat`/`transform`, 5 prompt; didattica: nessun vincolo | CarPlay: stage `controlled`, 5 giri, tipo dalla tabella (tutti i tipi a `controlled` sono a voce; il role play non compare a `controlled` tranne che per `style`, dove il tipo è `transform_sentence`) |
| 15 | Il risultato di un esercizio: didattica dice che lo ricava l'analisi con `active_points_check`, che però dà solo uno stato per punto | Aggiunto `exercise_result` allo schema di review (§6.3); serve per lo stage e per `ExerciseResultView` ("n su N corrette") |
| 16 | Fine dell'esercizio: nessuno dei documenti dice come l'app sa che il tutor ha chiuso | Tag `<end>` + evento SSE `end` (§5.2) |
| 17 | Argomento libero in `TopicPickerView`: `parseTopic` scarta i temi senza `summary` | `summary` e `opener` possono essere vuoti (§2.2) |
| 18 | didattica §6 proposta 6 (sessioni di valutazione nel prompt del tutor) | Non applicata: il test non usa `/api/chat` |
| 19 | README delle forme: `fast` = rate 1,15; il proxy ha +10% | Resta +10% (§8.3), identico a ogni test |
| 20 | Rubrica: "se mancano input, area a null" e schemi senza opzionali/nullable oggetti | Sentinelle nello schema, `null` sul filo (§0.2) |
