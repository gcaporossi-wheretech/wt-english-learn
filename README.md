# English Learn

Tutor vocale personale di inglese: un'app iOS (anche in auto con CarPlay) per conversare liberamente a voce con Claude, su un argomento proprio o di attualità. Il tutor corregge al volo, segnala le parole pronunciate male, lavora su intonazione e ritmo, rallenta e spiega le parole su richiesta. Un test di livello iniziale e test periodici misurano i progressi.

Progetto personale e riservato, usato anche come caso pilota interno per i pattern AI (streaming, structured outputs, prompt caching, eval).

## Struttura

| Cartella | Contenuto | Tappa |
|---|---|---|
| `prompts/` | System prompt del tutor, scenari professionali, prompt di analisi | 1 |
| `backend/` | Proxy stateless su AWS App Runner che custodisce le chiavi (Secrets Manager) e serve la PWA | 2 |
| `web/` | PWA, solo banco di prova | 2 |
| `schema/` | Schema JSON degli errori per l'analisi di fine sessione | 3 |
| `eval/` | Set di frasi con errori noti e correzione attesa | 3 |
| `ios/` | App nativa SwiftUI con CarPlay: il prodotto | 5 |
| `docs/` | Design del test di livello e dei test periodici | ENGL-22 |

## Architettura in breve

Azure Speech (nell'app, o nel browser per la PWA) trascrive e valuta la pronuncia (accuratezza, fluenza, prosodia, suoni deboli); Claude Sonnet 5.5 in streaming, tramite il proxy, conduce il dialogo e trasforma le misure in coaching parlato; la voce del tutor è la voce neurale di Azure Speech (stessa risorsa), frase per frase, con velocità regolabile a voce. A fine sessione la trascrizione va a Claude Opus 5.5 con structured outputs e gli errori finiscono nel registro. Nessuna chiave API nel client: app e browser ricevono solo token Azure da 10 minuti.

Dettagli e deploy: [backend/README.md](backend/README.md).

## Documentazione e attività

- Documentazione: spazio personale Confluence, albero "[WT] English Learn"
- Attività: progetto Jira ENGL

## Regole

- Mai committare chiavi API o file `.env`.
- Branch `feature/ENGL-<n>-descrizione`, merge su `main` tramite PR.
