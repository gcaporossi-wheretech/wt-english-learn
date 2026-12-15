# Eval

Due set di prova per controllare i prompt che usano Claude Opus: l'analisi di fine sessione (`prompts/session-review.md`) e la valutazione del parlato spontaneo (`prompts/assessment-rubric.md`). Servono a vedere se una modifica al prompt, al modello o allo schema peggiora il risultato, e a controllare che il giudizio non derivi nel tempo (`docs/test-di-livello.md`, "Affidabilità della misura").

Tassonomia e scala: `docs/didattica.md` §1 e §5.1.

## `corrections.jsonl`

61 righe: 54 frasi con un errore tipico di un parlante italiano e 7 frasi corrette che non vanno toccate. Una riga JSON per frase.

| Campo | Significato |
|---|---|
| `id` | `c001`...`c054` per gli errori, `n001`...`n007` per i controlli |
| `input` | la frase come la direbbe l'utente |
| `expected` | la correzione minima e naturale; nei controlli è uguale a `input` |
| `category` | id della tassonomia (26 categorie diverse); `null` nei controlli |
| `pattern` | chiave stabile del pattern, per verificare che il modello riusi gli stessi nomi; `null` nei controlli |
| `severity` | `high` / `medium` / `low` attesa; `null` nei controlli |
| `should_correct` | `true` per gli errori, `false` per i controlli |
| `context` | solo in alcune righe di registro: a chi è rivolta la frase |
| `note` | solo nei controlli: perché non è un errore (terminologia GIS, variante britannica, forma parlata) |

Non ci sono frasi di pronuncia e prosodia: dipendono dalle misure Azure, non dal testo. Per quelle servono trascrizioni con misure, da aggiungere quando ci sono dati reali.

### Come si usa

1. Per ogni riga, costruire una trascrizione minima (un turno `[1] USER: <input>`) e chiamare l'analisi con il prompt e lo schema reali. In alternativa raggruppare 8-10 frasi in una sessione sintetica: l'analisi seleziona poche correzioni, quindi un test frase per frase è più pulito ma più costoso.
2. Controlli automatici: la categoria restituita è uguale a `category`; la correzione coincide con `expected` o ne è una variante accettabile (confronto normalizzato, o un secondo giudizio affidato a un modello); la gravità non si discosta di più di un gradino; il `pattern` coincide o ricade nello stesso gruppo.
3. Sui controlli (`should_correct: false`): nessuna correzione deve essere restituita. Un falso positivo conta come errore grave.
4. Metriche da riportare: percentuale di categoria corretta, percentuale di correzioni accettabili, falsi positivi sui controlli, percentuale di `pattern` riusati. Soglie di partenza: categoria >= 85%, correzione accettabile >= 90%, falsi positivi 0 su 7.

### Esecuzione automatica

`eval/run.mjs` fa i passi 1 e 2 per le categorie: raggruppa le frasi in sessioni sintetiche (8 per sessione, distribuite a turno, con un tutor neutro tra una frase e l'altra), chiama `POST /api/analyze` di un proxy avviato con chiavi reali, e confronta per ogni frase la categoria della correzione restituita su quel turno con `category`. Riporta categorie coincidenti, correzioni identiche all'attesa (le varianti accettabili restano da giudicare a mano) e falsi positivi sui controlli.

```bash
APP_TOKEN=... node eval/run.mjs --url http://localhost:8080 --out eval/ultimo-risultato.json
```

Costa 8 chiamate a Opus e dura circa due minuti (pausa di 12 s tra le chiamate, per il tetto di 6 al minuto). Non controlla gravità e riuso dei `pattern`, che restano nel file di uscita.

La categoria in questo set è quella della causa principale. Quando una frase ammette due letture (per esempio `calque_from_italian` e `grammar_*`), si accetta la seconda solo se spiegata nel campo `explanation`.

## `spoken-answers.jsonl`

10 risposte parlate trascritte (61-113 parole), con i livelli CEFR attesi per ciascun criterio della rubrica, dal A2+ al C1+.

| Campo | Significato |
|---|---|
| `id` | `a01`...`a10` |
| `task_type` | `self_introduction`, `explain_to_non_technical`, `defend_opinion`, `difficult_question_in_demo` |
| `prompt` | la consegna data all'utente |
| `transcript` | la risposta, come arriva dal riconoscimento vocale |
| `expected` | livello atteso per `range`, `grammatical_accuracy`, `fluency_coherence`, `interaction` (`null` nei compiti 1 e 2), `professional_lexis` |
| `tolerance` | scarto massimo ammesso per criterio, in unità di scala (0,5 = un mezzo livello) |
| `note` | cosa rende il caso significativo |

Le etichette sono state scritte da chi ha progettato la rubrica, non da un esaminatore esterno: vanno riviste a mano la prima volta che divergono dal modello, e corrette se è il modello ad avere ragione.

### Come si usa

1. Per ogni risposta, valutare il compito con `assessment-rubric.md` (un compito alla volta, senza aggregazione).
2. Confrontare ogni criterio con `expected`, convertendo i livelli nei valori della scala (A2 = 1,0 ... C2 = 5,0).
3. Metriche: percentuale di criteri entro la tolleranza (obiettivo >= 90%), errore medio con segno (non deve essere sistematicamente positivo o negativo), nessuno scarto superiore a 1,0, e l'ordine delle 10 risposte rispettato per ogni criterio (se `a07` è atteso sopra `a04`, il modello non deve invertirli).
4. Stabilità: ripetere 3 volte e verificare che lo stesso criterio non vari di più di mezzo livello tra le ripetizioni. La temperatura non si imposta sui modelli attuali: la stabilità dipende da rubrica e ancore.

## Quando si rilanciano

- Ogni modifica a `session-review.md`, `assessment-rubric.md`, allo schema JSON o al modello.
- Prima di ogni cambio della versione della rubrica (`rubricVersion` nel risultato del test).
- Dopo il test iniziale doppio, per verificare che la soglia di rumore non sia dominata dalla variabilità del giudice.

## Come si estende

- Aggiungere casi quando un errore reale dell'utente non è coperto: copiare la riga dal registro, dare la correzione attesa, assegnare la categoria.
- Aggiungere almeno un controllo negativo per ogni nuova regola del prompt che riguarda i "non errori".
- Se compare una categoria con `other_error` più di tre volte in un mese, valutare una nuova categoria (cambia la tassonomia, quindi prompt, schema e doc in un'unica modifica).
