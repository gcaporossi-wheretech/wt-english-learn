# Backend: proxy del tutor

Proxy stateless in Node 22 + [Hono](https://hono.dev): custodisce le chiavi, aggiunge il system prompt del tutor, inoltra a Claude in streaming (SSE) e serve la PWA di `web/` dalla stessa origine. Non conserva trascrizioni.

## Endpoint

Specifica completa (campi, limiti, formati): [docs/contratti.md](../docs/contratti.md).

| Metodo | Path | Cosa fa |
|---|---|---|
| GET | `/health` | Stato, modello in uso, TTS e pronuncia attivi o no. Pubblico |
| GET | `/api/ping` | Verifica del token e capacità del server: `{ ok, dialogModel, analysisModel, tts, pronunciation, ttsVoices }`. Non chiama servizi esterni |
| POST | `/api/chat` | `{ messages: [{role, content, pronunciation?}], weakPoints?: string[], topic?, levelProfile? }` → SSE con eventi `text`, `speed`, `done`, `error`. `weakPoints`, `topic` e `levelProfile` si mandano identici a ogni turno (cache). `topic` può essere libero (`area: "Own topic"`, solo `title`) |
| POST | `/api/exercise` | Esercizio a voce su un punto debole: `{ messages, exercise: { weakPoint, category, exerciseType, stage, items, examples, modelSentences }, levelProfile? }` → SSE come la chat, più l'evento `end` quando il tutor chiude (tag `<end>`) |
| POST | `/api/analyze` | Analisi di fine sessione con Opus 5.5 e structured outputs: `{ mode, topic?, exercise?, activePoints, knownPatterns, turns }` → `{ review, meta }` in JSON. 422 `too_short` con meno di 3 turni utente. Limite 6 al minuto |
| POST | `/api/assess` | Valutazione del test di livello con Opus 5.5: `{ formId, kind, reading, speaking, listening, grammar, computed }` → `{ profile, meta }`. Le forme le legge il proxy. Limite 6 al minuto |
| GET | `/api/assessment/forms` | Elenco delle forme del test e voci ammesse per il TTS |
| GET | `/api/assessment/forms/:formId` | Una forma completa (`assessment/forms/<formId>.json` tal quale), con `ETag` e `Cache-Control: no-cache` |
| GET | `/api/taxonomy` | `schema/taxonomy.json`: le 42 categorie di errore, per la PWA |
| GET | `/api/speech-token` | Token Azure Speech a 10 minuti per il browser. 501 se Azure non è configurato: la PWA usa lo STT del browser |
| POST | `/api/tts` | `{ text, speed?, voice? }` → audio/mpeg (voce neurale Azure Speech; ElevenLabs o OpenAI come alternative). `speed` = `slow`, `normal`, `fast`. `voice` solo con Azure e dalla lista di `/api/assessment/forms` (o `AZURE_TTS_VOICE`). 501 se il TTS non è configurato: il client usa la voce di sistema |
| GET | `/api/topics` | 4 temi di attualità del giorno (Sonnet 5.5 con web search, in cache fino a mezzanotte) |
| GET | `/vendor/speech-sdk.js` | SDK Azure Speech per il browser, servito dal proxy |
| GET | `/*` | File statici della PWA |

Le route `/api/*` richiedono `Authorization: Bearer <APP_TOKEN>` (token statico, solo per la fase personale), hanno un rate limit in memoria (`RATE_LIMIT_PER_MINUTE`, 60; `HEAVY_LIMIT_PER_MINUTE`, 6, su `/api/analyze` e `/api/assess`) e le POST un tetto di 512 KB sul corpo.

Gli errori hanno la forma `{ "error": "<messaggio>", "code": "<codice>" }` (codici in contratti.md §1.1); dopo l'avvio di uno stream arrivano come evento SSE `error` con lo stesso `code`. Oltre a quelli del contratto, un errore imprevisto risponde 500 `internal_error`.

## Dati letti all'avvio

Se mancano o non sono JSON validi il processo non parte: `schema/` (`taxonomy.json` e i due schemi di output, `SCHEMA_DIR`), `assessment/forms/` (`ASSESSMENT_DIR`), `prompts/` (`PROMPTS_DIR`). Il proxy non scrive nulla su disco. `npm run check:data` verifica la coerenza di questi file (enum degli schemi uguali alla tassonomia, forme del test parallele, schemi compatibili con gli structured outputs) e gira in `Backend check`.

## Pronuncia e intonazione

Claude lavora su testo e non sente l'audio. La pronuncia la misura Azure Speech nel browser: riconoscimento continuo in `en-US` con Pronunciation Assessment senza testo di riferimento (parlato libero), granularità fonema in IPA e valutazione della prosodia (solo `en-US`). Per ogni turno la PWA riassume punteggi complessivi, le parole peggiori con i suoni deboli e i problemi di ritmo e intonazione, li mostra sotto la frase e li manda al proxy, che li aggiunge al turno come nota per il tutor. Il prompt dice al tutor come trasformarla in coaching parlato.

## Scelte sul modello

- Dialogo (`/api/chat`) ed esercizio (`/api/exercise`): `claude-sonnet-5-5` (`DIALOG_MODEL`), effort `low`, thinking `between_tools` (nessun ragionamento prima di rispondere): conta la latenza alla prima sillaba. `max_tokens` 2048 per la chat, 1024 per l'esercizio.
- Analisi (`/api/analyze`) e test di livello (`/api/assess`): `claude-opus-5-5` (`ANALYSIS_MODEL`), thinking `adaptive`, effort `medium` (default di Opus 5.5, esplicito), structured outputs con `schema/session-review.json` e `schema/assessment-profile.json`, `max_tokens` 8000 e 12000. Niente `temperature`, prefill né `tool_choice` forzato (rifiutati dal modello).
- **Risposta JSON singola, senza SSE né job**: App Runner taglia a 120 s la richiesta intera e il proxy è stateless con più istanze possibili, quindi un job con polling non avrebbe dove vivere. La chiamata usa lo stream + `finalMessage()` (nessun timeout HTTP dell'SDK) con scadenza interna di 100 s (analyze) e 105 s (assess), `maxRetries: 1`; scaduta risponde 504 `timeout` e il client può riprovare (nessuno stato). Se i p95 nei log superano i 90 s: `ANALYSIS_FAST=1` (speed `fast` su `/api/assess`, prezzo doppio) oppure effort `low`.
- Il proxy confronta i valori degli enum in minuscolo, converte le chiavi snake_case dell'output in camelCase una volta sola (`normalizeModelOutput`) e fa rispettare tetti e sentinelle che lo schema non può esprimere (`clampReview`, `clampProfile` in `normalize.ts`). `stop_reason`: `refusal` → 502 `refused`, `max_tokens` → 502 `output_truncated`, JSON non valido → 502 `bad_output`.
- `PROMPT_VERSION` (`analyze.ts`, `assess.ts`) e `RUBRIC_VERSION` (`assess.ts`) vanno incrementate a ogni modifica dei prompt o degli schemi: finiscono in `meta` e l'app le segna nei grafici.
- System prompt letto da `prompts/tutor-system.md` e messo in cache; caching automatico anche sulla storia della conversazione. Ordine dei blocchi di system della chat: prompt (breakpoint) → punti deboli → profilo di livello → argomento; esercizio: `exercise.md` (breakpoint) → profilo → blocco `Exercise block`; analisi: `session-review.md`; test: rubrica e tabelle (entrambe con breakpoint). I log `evt: chat`, `exercise`, `analyze` e `assess` riportano `cacheRead` per verificarlo; riportano solo metadati, mai trascrizioni o contenuti.
- Fallback lato server (`fallbacks: "default"`) se il modello rifiuta una risposta.
- Tetto di spesa: impostalo nella Console Anthropic sulla chiave dedicata al tutor.

## Sviluppo locale

```bash
cd backend
cp .env.example .env   # inserisci ANTHROPIC_API_KEY e un APP_TOKEN a piacere
npm install
npm run dev            # http://localhost:8080
npm run typecheck && npm run build && npm run check:data
```

Senza chiave Azure funziona lo stesso, con STT e voce del browser.

Dal telefono serve HTTPS per il microfono: usa il deploy su App Runner, oppure un tunnel.

## Deploy su AWS App Runner

Schema uguale alle altre app: chiavi in AWS Secrets Manager, lette da App Runner come variabili d'ambiente.

1. **Segreti** (regione `eu-west-1`, o quella che usi per le altre app):
   ```bash
   aws secretsmanager create-secret --name wt-english-learn/anthropic-api-key --secret-string '<chiave>'
   aws secretsmanager create-secret --name wt-english-learn/app-token --secret-string "$(openssl rand -hex 32)"
   aws secretsmanager create-secret --name wt-english-learn/azure-speech-key --secret-string '<chiave risorsa Azure Speech>'
   ```
2. **Immagine** su ECR:
   ```bash
   aws ecr create-repository --repository-name wt-english-learn
   docker build -f backend/Dockerfile -t wt-english-learn .
   docker tag wt-english-learn <account>.dkr.ecr.<regione>.amazonaws.com/wt-english-learn:latest
   docker push <account>.dkr.ecr.<regione>.amazonaws.com/wt-english-learn:latest
   ```
3. **Servizio App Runner**: sorgente l'immagine ECR, porta 8080, health check HTTP su `/health`, 0,25 vCPU / 0,5 GB bastano. Nelle variabili d'ambiente aggiungi come *secret* (riferimento all'ARN di Secrets Manager) `ANTHROPIC_API_KEY`, `APP_TOKEN`, `AZURE_SPEECH_KEY`; come variabili normali `AZURE_SPEECH_REGION` e, se vuoi un'altra voce, `AZURE_TTS_VOICE`.
4. **Ruolo d'istanza** con `secretsmanager:GetSecretValue` sugli ARN dei segreti, più il ruolo di accesso ECR.
5. Apri l'URL `https://…awsapprunner.com` su iPhone, inserisci l'`APP_TOKEN` nelle impostazioni e aggiungi la PWA alla schermata Home.

App Runner chiude le richieste oltre i 120 secondi: una risposta del tutor dura pochi secondi, mentre analisi e test (Opus) restano sotto con effort `medium`, `max_tokens` limitato e le scadenze interne descritte sopra. I client usano un timeout di 125 s.

### Stato del deploy (15/12/2026)

Il servizio App Runner `wt-english-learn` esiste in `eu-west-1`: <https://ppsfkmzjxd.eu-west-1.awsapprunner.com>. L'immagine la costruisce il workflow `Backend deploy` a ogni push su `main` (ruolo OIDC `wt-english-learn-github-deploy`) e App Runner la ridistribuisce da sola. Ruoli: `wt-english-learn-apprunner-ecr` e `wt-english-learn-apprunner-instance`.

Segreti in Secrets Manager:

| Segreto | Stato |
|---|---|
| `wt-english-learn/app-token` | generato a caso; si legge con `aws secretsmanager get-secret-value --secret-id wt-english-learn/app-token --query SecretString --output text` |
| `wt-english-learn/anthropic-api-key` | creato con un **segnaposto**: finché non lo sostituisci le chiamate a Claude falliscono |
| `wt-english-learn/azure-speech-key` | da creare |

Per mettere le chiavi vere:

```bash
aws secretsmanager put-secret-value --region eu-west-1 --secret-id wt-english-learn/anthropic-api-key --secret-string '<chiave Anthropic>'
aws secretsmanager create-secret --region eu-west-1 --name wt-english-learn/azure-speech-key --secret-string '<chiave Azure Speech>'
bash backend/scripts/apprunner-deploy.sh   # aggiorna il servizio: rilegge i segreti e aggiunge Azure
```

Se la risorsa Azure non è in `westeurope`: `AZURE_SPEECH_REGION=<regione> bash backend/scripts/apprunner-deploy.sh`.

## Risorsa Azure Speech

Una risorsa *Speech* (o *AI Services*) nel tenant Azure, regione europea (es. `westeurope`), serve sia per riconoscimento e pronuncia sia per la voce del tutor. Il tier gratuito F0 copre 5 ore al mese di riconoscimento e 0,5 milioni di caratteri di voce neurale, utile per provare; poi Standard S0. La chiave sta in Secrets Manager come le altre e non lascia il proxy: il client riceve solo token da 10 minuti per il riconoscimento, e la voce la sintetizza il proxy.

## Voce del tutor

Predefinita la voce neurale `en-US-AvaMultilingualNeural` (inglese americano, coerente con la valutazione della prosodia), via REST con SSML; la velocità chiesta a voce diventa `<prosody rate>` (-20% lento, +10% veloce). Il parametro `voice` di `/api/tts` permette di scegliere una delle voci dei brani di ascolto del test (inglese britannico, irlandese, australiano, indiano, canadese). Per provare altre voci come predefinita cambia `AZURE_TTS_VOICE` (elenco nella galleria voci di Azure Speech Studio). Se la voce risultasse troppo artificiale, `TTS_PROVIDER=elevenlabs` (con `ELEVENLABS_API_KEY` e `ELEVENLABS_VOICE_ID`) o `openai` restano disponibili senza toccare i client.

## Prova a fumo senza chiavi

`scripts/smoke/` contiene un finto servizio Anthropic e due prove che passano dal proxy vero: servono a controllare filtro dei tag, structured outputs, normalizzazione e la PWA, non la qualità delle risposte.

```bash
npm run build
node scripts/smoke/mock-anthropic.mjs 8098 &
ANTHROPIC_BASE_URL=http://127.0.0.1:8098 ANTHROPIC_API_KEY=test APP_TOKEN=test PORT=8099 node dist/server.js &
node scripts/smoke/api.mjs                      # esercizio (evento end) e valutazione del test
NODE_PATH=<cartella con playwright-core>/node_modules node scripts/smoke/browser.mjs   # PWA in Chrome: conversazione, analisi, esercizio
```

Con chiavi reali `api.mjs` si può puntare a un proxy vero: `node scripts/smoke/api.mjs https://<url> <APP_TOKEN>`.
