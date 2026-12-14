# Backend: proxy del tutor

Proxy stateless in Node 22 + [Hono](https://hono.dev): custodisce le chiavi, aggiunge il system prompt del tutor, inoltra a Claude in streaming (SSE) e serve la PWA di `web/` dalla stessa origine. Non conserva trascrizioni.

## Endpoint

| Metodo | Path | Cosa fa |
|---|---|---|
| GET | `/health` | Stato, modello in uso, TTS e pronuncia attivi o no |
| POST | `/api/chat` | `{ messages: [{role, content, pronunciation?}], weakPoints?: string[], topic? }` → SSE con eventi `text`, `speed`, `done`, `error` |
| GET | `/api/speech-token` | Token Azure Speech a 10 minuti per il browser. 501 se Azure non è configurato: la PWA usa lo STT del browser |
| POST | `/api/tts` | `{ text, speed? }` → audio/mpeg (voce neurale Azure Speech; ElevenLabs o OpenAI come alternative). `speed` = `slow`, `normal`, `fast`. 501 se il TTS non è configurato: il client usa la voce di sistema |
| GET | `/api/topics` | 4 temi di attualità del giorno (Sonnet 5.5 con web search, in cache fino a mezzanotte) |
| GET | `/vendor/speech-sdk.js` | SDK Azure Speech per il browser, servito dal proxy |
| GET | `/*` | File statici della PWA |

Le route `/api/*` richiedono `Authorization: Bearer <APP_TOKEN>` (token statico, solo per la fase personale) e hanno un rate limit in memoria.

## Pronuncia e intonazione

Claude lavora su testo e non sente l'audio. La pronuncia la misura Azure Speech nel browser: riconoscimento continuo in `en-US` con Pronunciation Assessment senza testo di riferimento (parlato libero), granularità fonema in IPA e valutazione della prosodia (solo `en-US`). Per ogni turno la PWA riassume punteggi complessivi, le parole peggiori con i suoni deboli e i problemi di ritmo e intonazione, li mostra sotto la frase e li manda al proxy, che li aggiunge al turno come nota per il tutor. Il prompt dice al tutor come trasformarla in coaching parlato.

## Scelte sul modello

- `claude-sonnet-5-5`, effort `low`, thinking `between_tools` (nessun ragionamento prima di rispondere): conta la latenza alla prima sillaba.
- System prompt letto da `prompts/tutor-system.md` e messo in cache; caching automatico anche sulla storia della conversazione. I log `evt: chat` riportano `cacheRead` per verificarlo.
- Fallback lato server (`fallbacks: "default"`) se il modello rifiuta una risposta.
- Tetto di spesa: impostalo nella Console Anthropic sulla chiave dedicata al tutor.

## Sviluppo locale

```bash
cd backend
cp .env.example .env   # inserisci ANTHROPIC_API_KEY e un APP_TOKEN a piacere
npm install
npm run dev            # http://localhost:8080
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

App Runner chiude le richieste oltre i 120 secondi: una risposta del tutor dura pochi secondi, quindi non è un limite.

## Risorsa Azure Speech

Una risorsa *Speech* (o *AI Services*) nel tenant Azure, regione europea (es. `westeurope`), serve sia per riconoscimento e pronuncia sia per la voce del tutor. Il tier gratuito F0 copre 5 ore al mese di riconoscimento e 0,5 milioni di caratteri di voce neurale, utile per provare; poi Standard S0. La chiave sta in Secrets Manager come le altre e non lascia il proxy: il client riceve solo token da 10 minuti per il riconoscimento, e la voce la sintetizza il proxy.

## Voce del tutor

Predefinita la voce neurale `en-US-AvaMultilingualNeural` (inglese americano, coerente con la valutazione della prosodia), via REST con SSML; la velocità chiesta a voce diventa `<prosody rate>` (-20% lento, +10% veloce). Per provare altre voci cambia `AZURE_TTS_VOICE` (elenco nella galleria voci di Azure Speech Studio). Se la voce risultasse troppo artificiale, `TTS_PROVIDER=elevenlabs` (con `ELEVENLABS_API_KEY` e `ELEVENLABS_VOICE_ID`) o `openai` restano disponibili senza toccare i client.
