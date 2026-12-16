# English Learn

Tutor vocale personale di inglese: un'app iOS (anche in auto con CarPlay) per conversare liberamente a voce con Claude, su un argomento proprio o di attualità. Il tutor corregge al volo, segnala le parole pronunciate male, lavora su intonazione e ritmo, rallenta e spiega le parole su richiesta. Un test di livello iniziale e test periodici misurano i progressi.

Progetto personale (repository pubblico dal 16/12/2026 per usare i runner macOS di GitHub Actions; nessuna chiave nel codice), usato anche come caso pilota interno per i pattern AI (streaming, structured outputs, prompt caching, eval).

## Struttura

| Cartella | Contenuto | Tappa |
|---|---|---|
| `prompts/` | System prompt del tutor, dell'esercizio, dell'analisi di fine sessione, rubrica e tabelle del test | 1 |
| `backend/` | Proxy stateless su AWS App Runner che custodisce le chiavi (Secrets Manager), serve la PWA e chiama Claude (dialogo, esercizi, analisi, test) | 2 |
| `web/` | PWA, solo banco di prova | 2 |
| `schema/` | Tassonomia delle 42 categorie di errore e schemi JSON dell'analisi di fine sessione e del profilo del test | 3 |
| `assessment/` | Le 7 forme del test di livello (testi, risposte attese), lette dal proxy | ENGL-22 |
| `eval/` | Set di frasi con errori noti e correzione attesa, con lo script `run.mjs` che li passa dall'analisi | 3 |
| `ios/` | App nativa SwiftUI con CarPlay: il prodotto | 5 |
| `docs/` | Contratti tra proxy e client (`contratti.md`), didattica, UX/UI, design del test di livello | ENGL-22 |

## Architettura in breve

Azure Speech (nell'app, o nel browser per la PWA) trascrive e valuta la pronuncia (accuratezza, fluenza, prosodia, suoni deboli); Claude Sonnet 5.5 in streaming, tramite il proxy, conduce il dialogo e gli esercizi a voce e trasforma le misure in coaching parlato; la voce del tutor è la voce neurale di Azure Speech (stessa risorsa), frase per frase, con velocità regolabile a voce. A fine sessione la trascrizione va a Claude Opus 5.5 (`/api/analyze`, structured outputs) e gli errori finiscono nel registro; lo stesso modello valuta il test di livello (`/api/assess`). Nessuna chiave API nel client: app e browser ricevono solo token Azure da 10 minuti.

Dettagli e deploy: [backend/README.md](backend/README.md).

## Documentazione e attività

- Documentazione: spazio personale Confluence, albero "[WT] English Learn"
- Attività: progetto Jira ENGL

## Regole

- Mai committare chiavi API o file `.env`.
- Branch `feature/ENGL-<n>-descrizione`, merge su `main` tramite PR.
