# Forme del test di livello

Sette forme parallele del test descritto in `docs/test-di-livello.md`: `form-00.json` (test iniziale, baseline) e `form-01.json` ... `form-06.json` (test periodici). Contenuti in inglese, originali, per un CTO italiano di un'azienda GIS. Rubrica e conversione dei punteggi: `docs/didattica.md` §5 e `prompts/assessment-rubric.md`.

## Regole di costruzione

- **Stessa struttura, stessi campi, stessi slot.** Ogni forma ha gli stessi elementi nello stesso ordine; ogni slot ha lo stesso obiettivo e la stessa difficoltà in tutte le forme. Cambiano solo i contenuti.
- **Id univoci.** Ogni elemento ha un `id` del tipo `form-03-l2q1`; sono unici su tutte le forme (336 id in totale), quindi si possono salvare nel record del test senza ambiguità.
- **Categorie della tassonomia** (`docs/didattica.md` §1) negli item di grammatica e lessico e nei `targets` della lettura.
- **Versione.** `version` è la versione del contenuto della forma: se si corregge una forma già usata, si incrementa e l'app registra `formId` + `version` nel risultato. Tutte le forme sono alla versione 2 (ENGL-22: scala dei brani A2-B2+, lessico semplificato, tracce del parlato): un cambio di struttura o di livello si applica sempre a tutte le sette forme insieme e incrementa `RUBRIC_VERSION` e `AssessmentScoring.version`.
- **Uso.** Ordine 00 (baseline) e 01 (seconda misura di taratura), poi 02, 03, 04, 05, 06, una al mese. Dopo `form-06` si ricomincia da `form-00` solo dopo 12 mesi, e non si usa mai la stessa forma due volte di seguito.

## Formato

```json
{
  "formId": "form-00",
  "version": 1,
  "purpose": "baseline | periodic",
  "reading":   { "sentences": [ /* 6 */ ], "paragraph": { } },
  "speaking":  { "tasks": [ /* 4 */ ] },
  "listening": { "passages": [ /* 5 */ ] },
  "grammar":   { "items": [ /* 12 */ ] }
}
```

### `reading` (sezione 1)

`sentences[]` e `paragraph` hanno:

| Campo | Significato |
|---|---|
| `id` | `form-NN-r1` ... `r6`, `form-NN-rp` |
| `focus` | tema della frase: `th`, `vowel_length`, `word_stress`, `h_and_endings`, `final_consonants_clusters`, `intonation`, `technical_paragraph` |
| `targets` | id della tassonomia (pronuncia e prosodia) che la frase mette alla prova |
| `text` | testo da leggere ad alta voce, il testo di riferimento per Azure Pronunciation Assessment scripted |

Lo slot r6 è una domanda con alternativa: serve per la curva intonativa (salita sulla prima parte, discesa sulla seconda).

### `speaking` (sezione 2)

`tasks[]`: `id` (`form-NN-s1` ... `s4`), `type`, `prompt` (la consegna, letta dal tutor), `outline` (traccia di 2-3 punti in inglese: l'app li mostra sotto "You can talk about:" durante la preparazione e la risposta), `prepSeconds` (pausa prima della risposta, 20), `maxSeconds` (tempo massimo di risposta), `criteria` (criteri valutati su quel compito).

| Slot | `type` | `maxSeconds` | Criteri |
|---|---|---|---|
| s1 | `self_introduction` | 90 | range, accuratezza, fluenza, lessico |
| s2 | `explain_to_non_technical` | 120 | range, accuratezza, fluenza, lessico |
| s3 | `defend_opinion` | 120 | tutti e 5, compresa `interaction` |
| s4 | `difficult_question_in_demo` | 90 | tutti e 5, compresa `interaction` |

### `listening` (sezione 3)

`passages[]`: 5 brani, sempre in questi slot:

| Slot | `kind` | `targetLevel` | `speed` | Voce |
|---|---|---|---|---|
| l1 | `voicemail` | A2 | slow | en-US |
| l2 | `meeting_excerpt` | B1 | slow | en-GB |
| l3 | `conference_question` | B1+ | slow | accento non US/GB (AU, IN, IE, CA) |
| l4 | `partner_call` | B2 | normal | en-GB |
| l5 | `briefing` | B2+ | normal | en-US |

Scala introdotta dalla v2 delle forme (ENGL-22): il test iniziale deve poter essere seguito da chi è B1, quindi parte da A2 e arriva a B2+, e non usa mai `fast`. Lessico ad alta frequenza, frasi corte, termini tecnici solo se trasparenti per un italiano. `check:data` verifica livelli e velocità di ogni slot in tutte le forme.

Campi di un brano:

| Campo | Significato |
|---|---|
| `id` | `form-NN-l1` ... `l5` |
| `voice` | nome della voce neurale Azure (es. `en-GB-RyanNeural`). I nomi vanno verificati sulla risorsa Speech in uso prima del primo uso |
| `accent` | prime cinque lettere della voce (`en-GB`), per i grafici per accento |
| `speed` | `slow` o `normal` (`fast` non si usa nel test). Il proxy la converte nel `rate` dell'SSML in `tts.ts` (slow -20%, normal +0%) |
| `text` | testo da sintetizzare; 60-80 parole per l'A2, fino a 115-130 per il B2+, più lungo con il livello |
| `questions[]` | 3 domande a risposta chiusa: `id` (`form-NN-l1q1`), `text`, `options[]` con `key` A/B/C e `text`, `answer` (`A`, `B` o `C`). Le prime due sono di dettaglio, la terza di scopo o inferenza |
| `open` | `{id, text, criteria[]}`: la domanda aperta con i punti attesi nella risposta. Si valuta 0-2 con la rubrica |

Le opzioni si leggono a voce dal tutor ("A, B or C?"); l'utente risponde con la lettera o ripetendo l'opzione, oppure tocca "Non so" (risposta `null`). L'utente può riascoltare ogni brano una volta prima delle domande: l'app riusa l'audio già scaricato e registra `replayed` nella richiesta a `/api/assess`. Il riconoscimento della risposta è compito dell'app (lettera, parole dell'opzione). La chiave corretta è distribuita in modo irregolare tra A, B, C.

### `grammar` (sezione 4)

`items[]`: 12 item negli stessi slot, sempre con la stessa categoria e lo stesso tipo:

| Slot | `type` | `category` |
|---|---|---|
| g01 | `complete_the_sentence` | `grammar_present_perfect_vs_past` |
| g02 | `complete_the_sentence` | `grammar_prepositions` |
| g03 | `complete_the_sentence` | `grammar_articles` |
| g04 | `correct_the_sentence` | `false_friend_word` |
| g05 | `correct_the_sentence` | `grammar_word_order` |
| g06 | `choose_the_best` | `lexis_collocation` |
| g07 | `complete_the_sentence` | `grammar_conditionals` |
| g08 | `complete_the_sentence` | `lexis_phrasal_verbs` |
| g09 | `correct_the_sentence` | `grammar_countable_uncountable` |
| g10 | `complete_the_sentence` | `grammar_verb_patterns` |
| g11 | `rephrase` | `register_politeness_softening` |
| g12 | `correct_the_sentence` | `grammar_passive_voice` |

Gli item grammaticali sono g01-g03, g05, g07, g09, g10, g12 (8); quelli lessicali g04, g06, g08, g11 (4). La divisione serve all'aggregazione in aree (`docs/didattica.md` §5.3).

Campi di un item:

| Campo | Significato |
|---|---|
| `id` | `form-NN-g01` ... `g12` |
| `type`, `category` | come sopra |
| `instruction` | consegna parlata, uguale per tipo |
| `prompt` | testo dell'item. Nei `complete_the_sentence` il vuoto è `___`: la sintesi vocale lo legge "blank", a schermo si mostra |
| `expected` | risposta attesa. `complete_the_sentence`: solo il contenuto del vuoto (se due vuoti, separati da ` / `); `correct_the_sentence`, `choose_the_best`, `rephrase`: la frase completa corretta |
| `accept` | varianti accettate, stesso formato di `expected`; elenco vuoto se non ce ne sono |
| `typicalError` | l'errore tipico da cui l'item parte, per Opus: se l'utente lo produce, l'item è sbagliato |

Il giudizio finale su un item lo dà Opus (`prompts/assessment-rubric.md`), con tolleranza per varianti naturali non elencate. Il confronto automatico con `expected` e `accept` può servire a una prima verifica, ma non è sufficiente.

## Verifica

Le sette forme hanno la stessa forma JSON (stesse chiavi, stessa lunghezza di ogni array) e id univoci: verificato con uno script locale al momento della scrittura. Per ricontrollarle dopo una modifica:

```bash
node -e "const fs=require('fs');const shape=o=>Array.isArray(o)?'['+(o.length?shape(o[0]):'')+']':o&&typeof o==='object'?'{'+Object.keys(o).map(k=>k+':'+shape(o[k])).join(',')+'}':typeof o;const f=fs.readdirSync('.').filter(x=>/^form-\d+\.json$/.test(x)).map(x=>JSON.parse(fs.readFileSync(x)));const s=shape(f[0]);const ids=new Set();let bad=0;const walk=o=>{if(Array.isArray(o))o.forEach(walk);else if(o&&typeof o==='object'){if(typeof o.id==='string'){if(ids.has(o.id)){console.log('dup',o.id);bad++}ids.add(o.id)}Object.values(o).forEach(walk)}};f.forEach(x=>{if(shape(x)!==s){console.log('struttura',x.formId);bad++}walk(x)});console.log(bad?'errori':'ok',ids.size)"
```

## Come si aggiunge una forma

Copiare una forma esistente, mantenere gli slot e i livelli sopra, cambiare tutti i contenuti, evitare parole e argomenti già usati nelle altre forme, numerare l'id `form-07`. Controllare che la lunghezza dei brani resti nell'intervallo dello slot e che la chiave corretta non segua uno schema prevedibile.
