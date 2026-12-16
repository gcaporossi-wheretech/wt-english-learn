# Didattica: errori, registro, esercizi, livelli

Specifica didattica delle funzioni di English Learn: analisi di fine sessione, registro degli errori e punti deboli attivi, esercizi a voce, test di livello. È il contratto tra didattica, backend (schemi JSON, prompt) e app iOS (registro, scelta dei punti deboli, esercizi).

Utente: un CTO italiano di un'azienda GIS, livello circa B2, obiettivo inglese professionale parlato (riunioni, demo, conferenze). Uso a voce e a mani libere, anche in auto.

File collegati: `prompts/session-review.md`, `prompts/exercise.md`, `prompts/assessment-rubric.md`, `assessment/forms/`, `eval/`, `docs/test-di-livello.md`.

## 1. Tassonomia degli errori

Gli id sono un contratto: stessi valori in prompt, schemi JSON, registro, forme del test ed eval. Il campo `category` di una correzione contiene sempre un id foglia di questa tabella (42 id). Il gruppo si ricava dalla colonna "Gruppo", non dal prefisso. `other_error` si usa solo se nessun altro id calza.

Gli esempi sono errori tipici di un parlante italiano, nella forma `errore -> forma corretta`.

### Grammatica (gruppo `grammar`)

| id | Descrizione | Esempio |
|---|---|---|
| `grammar_tense_aspect` | Presente semplice/continuo, passato semplice/continuo, past perfect, forme irregolari | "Currently I work on the migration" -> "I'm working on" |
| `grammar_present_perfect_vs_past` | Present perfect contro past simple, `for`/`since`/`ago` | "I work here since ten years" -> "I've worked here for ten years" |
| `grammar_future_forms` | will / going to / presente per il futuro, futuro dopo when, if, as soon as | "When I will arrive, I call you" -> "When I arrive, I'll call you" |
| `grammar_conditionals` | Periodo ipotetico, `would` nella if-clause | "If I would have time, I would join" -> "If I had time, I would join" |
| `grammar_subject_verb_agreement` | -s alla terza persona, there is/are, accordo con soggetti lunghi | "The customer want a demo" -> "wants" |
| `grammar_modal_verbs` | Modali con `to`, negazione di must, can/could/may/should | "You don't must share the key" -> "You must not share the key" |
| `grammar_passive_voice` | Forma o uso del passivo | "The layer has been crashed" -> "The service has crashed" |
| `grammar_articles` | Articoli mancanti, superflui o sbagliati | "We need approval from client" -> "from the client" |
| `grammar_prepositions` | Preposizioni dopo verbi, aggettivi, nomi; tempo e luogo | "It depends of the license" -> "on" |
| `grammar_word_order` | Ordine delle parole, avverbi, domande indirette | "I don't know where is the file" -> "where the file is" |
| `grammar_countable_uncountable` | Nomi non numerabili e plurali irregolari | "We received many informations" -> "a lot of information" |
| `grammar_verb_patterns` | Gerundio o infinito dopo un verbo, verbo + oggetto + infinito | "I suggest to use a CDN" -> "I suggest using" |
| `grammar_question_formation` | Ausiliare mancante, intonazione al posto dell'inversione | "What means this error?" -> "What does this error mean?" |
| `grammar_relative_clauses_pronouns` | Relative, pronome ripetuto, which/what/that | "The layer that it contains errors" -> "that contains errors" |
| `grammar_comparatives_quantifiers` | Comparativi, much/many/few/little, enough, too | "It is more fast than before" -> "faster" |

### Lessico (gruppo `lexis`)

| id | Descrizione | Esempio |
|---|---|---|
| `lexis_wrong_word` | Parola sbagliata che non è un falso amico | "I lost the meeting" -> "I missed the meeting" |
| `lexis_collocation` | Abbinamento innaturale di verbo e nome | "We did a decision" -> "We made a decision" |
| `lexis_phrasal_verbs` | Phrasal verb sbagliato, particella sbagliata, posizione dell'oggetto | "We carry on a security audit" -> "carry out" |
| `lexis_word_formation` | Parte del discorso o derivazione sbagliata | "The analyse is clear" -> "The analysis" |
| `lexis_limited_range` | Parole generiche ripetute (thing, very good, make) dove serve precisione; non è un errore ma un limite | "a very good product with many things" -> "a robust product with many features" |

### Trasferimento dall'italiano (gruppo `transfer`)

| id | Descrizione | Esempio |
|---|---|---|
| `false_friend_word` | Falso amico lessicale (eventually, actually, sensible, library, argument, assist, attend, control, pretend, realize, topic, preservative, sympathetic, parent) | "I will assist to the meeting" -> "attend" |
| `calque_from_italian` | Calco di struttura o modo di dire, soggetto omesso | "I am agree" -> "I agree"; "Is important to test" -> "It is important to test" |

### Pronuncia (gruppo `pronunciation`)

Si assegnano solo con evidenza dalle misure Azure (parola sotto 60 o suono debole ripetuto), non dalla sola trascrizione.

| id | Descrizione | Esempio |
|---|---|---|
| `pronunciation_th` | /θ/ e /ð/ resi /t/, /d/, /f/, /s/ | "think" /θɪŋk/ detto /tɪŋk/ |
| `pronunciation_vowel_length` | Coppie lunga/breve: /ɪ/-/iː/, /ʊ/-/uː/ | "ship"-"sheep", "full"-"fool" |
| `pronunciation_vowel_quality` | /æ/, /ʌ/, /ɜː/, /ɒ/ confusi o sostituiti da vocali italiane | "work" /wɜːk/ detto /wɔrk/, "data" con /a/ aperta |
| `pronunciation_schwa_reduction` | Vocali non accentate pronunciate piene invece di schwa | "problem" /ˈprɒbləm/ con /e/ piena |
| `pronunciation_word_stress` | Accento di parola spostato | "analysis" /əˈnæləsɪs/ accentata sulla prima sillaba |
| `pronunciation_h_sound` | /h/ iniziale omessa o aspirata di troppo | "hosted" detto "osted" |
| `pronunciation_final_consonants` | Vocale epentetica finale, desonorizzazione | "web" detto "webbe", "feed" detto "feet" |
| `pronunciation_inflection_endings` | Desinenze -ed (/t/ /d/ /ɪd/) e -s (/s/ /z/ /ɪz/) | "published" detto /ˈpʌblɪʃɪd/ |
| `pronunciation_consonant_clusters` | Gruppi consonantici, s impura iniziale | "strategy" detto "estrategy" |
| `pronunciation_silent_letters_spelling` | Lettere mute pronunciate, lettura "come si scrive" | "walk" con /l/, "comfortable" a quattro sillabe piene |

### Prosodia (gruppo `prosody`)

Anche questi dipendono dalle misure (prosodia Azure, `prosodyIssues`).

| id | Descrizione | Esempio |
|---|---|---|
| `prosody_sentence_stress` | Accento di frase: parole funzionali accentate, parola chiave non evidenziata | tutte le sillabe con lo stesso peso in "We need to MIGRATE the data" |
| `prosody_intonation_contour` | Intonazione piatta, curve sbagliate in domande, elenchi, frasi che chiudono in salita | domanda wh- detta in salita; elenco senza discesa finale |
| `prosody_rhythm_connected_speech` | Ritmo sillabico, forme deboli assenti, nessun collegamento tra parole | "want to" sempre pieno, mai "wanna", "kind of" |
| `prosody_pausing_chunking` | Pause dentro il sintagma, frase non divisa in unità di senso | pausa tra aggettivo e nome, nessuna pausa tra frasi |

### Registro (gruppo `register`)

| id | Descrizione | Esempio |
|---|---|---|
| `register_politeness_softening` | Troppo diretto: imperativi, I want, must, disaccordo senza attenuazione | "Send me the file" -> "Could you send me the file?" |
| `register_formality_mismatch` | Troppo informale o troppo rigido per la situazione | "Guys, the demo sucked" (call con cliente) -> "the demo didn't go as planned" |

### Discorso e fluenza (gruppi `discourse` e `fluency`)

| id | Descrizione | Esempio |
|---|---|---|
| `discourse_connectors_cohesion` | Connettivi sbagliati, mancanti o calcati | "In the other hand" -> "On the other hand" |
| `discourse_structure_signposting` | Risposta senza struttura: manca la tesi iniziale, l'elenco annunciato, la chiusura | risposta di due minuti che arriva al punto alla fine |
| `fluency_hesitation_and_repairs` | Pause piene (ehm, "allora", "cioè"), ripartenze, frasi abbandonate | "Ehm... allora... the, the, the system..." |

### Altro

| id | Descrizione |
|---|---|
| `other_error` | Errore reale non classificabile. Usarlo raramente: tre occorrenze in un mese segnalano una categoria mancante |

### Non sono errori

- Terminologia GIS/Esri (feature layer, geoprocessing, spatial join, hosted feature service, ArcGIS Pro, ...).
- Varianti britanniche o americane (colour/color, `have got`, `gotten`).
- Contrazioni e forme parlate (`gonna`, `wanna`) in contesto informale.
- Errori probabilmente del riconoscimento vocale: omofoni, parole tagliate, articoli scomparsi di cui la pronuncia non dà prova.

## 2. Correzioni di fine sessione

L'analisi (`prompts/session-review.md`) restituisce un oggetto con `corrections` e `summary`. Una correzione per ogni coppia (categoria, pattern): se lo stesso errore ricorre, si riporta l'esempio migliore e `occurrences_in_session` conta le ricorrenze. In una sessione di 15-25 minuti: da 3 a 8 correzioni, mai più di 10.

### Campi di ogni correzione

| Campo | Tipo | Note |
|---|---|---|
| `turn_index` | intero | indice del turno dell'utente (come nella trascrizione in input) |
| `original` | stringa | citazione esatta dalla trascrizione. Per pronuncia/prosodia: la parola o frase misurata |
| `corrected` | stringa | forma corretta e naturale, la minima modifica. Per pronuncia/prosodia: parola con IPA target, es. `think /θɪŋk/` |
| `category` | enum | uno dei 42 id della tassonomia |
| `pattern` | stringa snake_case | chiave stabile del pattern, es. `for_since_duration`. Max 40 caratteri. Riusa i pattern noti passati in input |
| `pattern_label` | stringa | nome leggibile in inglese, max 8 parole, es. "present perfect with for and since" |
| `explanation` | stringa | inglese semplice, max 30 parole: regola o motivo, non il rimprovero |
| `explanation_it` | stringa o null | una frase in italiano, solo se il confronto con l'italiano spiega l'errore (falsi amici, calchi, preposizioni, articoli) |
| `severity` | enum `high` / `medium` / `low` | `high`: cambia il senso o un ascoltatore può fraintendere; `medium`: suona non professionale o non nativo, si nota; `low`: svista veniale o miglioria di stile |
| `confidence` | enum `high` / `medium` | `low` non si emette: si scarta |
| `occurrences_in_session` | intero >= 1 | |
| `ipa` | stringa o null | solo pronuncia e prosodia: trascrizione del suono target |
| `practice_sentence` | stringa | una frase modello nel contesto GIS/professionale con la forma corretta, usabile in esercizi |

Pesi di gravità per il registro: `high` = 3, `medium` = 2, `low` = 1.

### Campi del riepilogo di sessione (`summary`)

| Campo | Tipo | Note |
|---|---|---|
| `topics` | array di stringhe, max 3 | di cosa si è parlato |
| `overall_comment` | stringa | 2-3 frasi in inglese, concrete, con una cosa che ha funzionato |
| `strengths` | array 1-3 stringhe | cose specifiche, con citazione |
| `review_priorities` | array max 3 di `{category, pattern, advice}` | cosa ripassare, in ordine di importanza; `advice` una frase operativa |
| `vocabulary_used_well` | array max 5 di `{expression, quote}` | parole o espressioni nuove o difficili usate bene |
| `expressions_to_learn` | array max 4 di `{expression, meaning, instead_of}` | formule naturali per dire ciò che ha detto in modo goffo o generico |
| `pronunciation_focus` | array max 3 di `{target, category, ipa, evidence}` | suoni o parole ricorrenti, con il dato misurato |
| `delivery_comment` | stringa o null | ritmo, pause, riempitivi, ricavati dalle misure di fluenza e prosodia |
| `active_points_check` | array di `{key, status, evidence}` | un elemento per ogni punto debole attivo passato in input; `key` = `categoria/pattern`; `status` = `error_seen` / `used_correctly` / `no_opportunity`; `evidence` citazione o null |
| `next_session_suggestion` | stringa | una frase, uno scenario o un tema |

Non c'è un livello CEFR per sessione: la conversazione libera non è abbastanza controllata per misurarlo, il livello viene dal test.

## 3. Registro degli errori

Il registro vive sul dispositivo (SwiftData). Una voce per ogni `key = category/pattern`.

### Struttura della voce

- `key`, `category`, `pattern`, `label` (l'ultimo `pattern_label`).
- `status`: `candidate` | `active` | `monitoring` | `dormant` | `resolved`.
- `occurrences`: elenco per sessione `{sessionId, date, count, maxSeverity, original, corrected, practiceSentence}`. Si aggiorna a ogni analisi di sessione, esercizio o test (il test conta come una sessione).
- `checks`: elenco per sessione di `error_seen` / `used_correctly` / `no_opportunity` (da `active_points_check`).
- `activeSince`, `lastExerciseAt`, `stage` (`controlled` / `guided` / `free`, vedi §4).

### Punteggio di una voce

Sul registro si contano le sessioni, non i giorni (l'uso è irregolare). Per ogni voce, sulle ultime 8 sessioni con analisi:

```
score = somma su sessioni s con occorrenze di:  peso_gravità(s) * min(count(s), 3) * 0.7^k(s)
```

`k(s)` = numero di sessioni trascorse da s (0 per l'ultima). `peso_gravità` = massimo tra le occorrenze della sessione (3/2/1). Il tetto a 3 impedisce che una sola sessione "storta" domini.

### Quando una voce diventa candidata e attiva

1. **Candidata**: compare in almeno 2 sessioni distinte tra le ultime 6, oppure una volta con gravità `high` e `count` >= 2. Una singola occorrenza `low`/`medium` non basta: è rumore.
2. **Attiva**: tra le candidate si ordinano per `score` decrescente. Le prime 3 diventano attive. Il numero massimo di punti attivi è 3: il tutor ne usa fino a 5 per contratto del proxy, ma 3 stanno in 5 minuti di drill.
3. **Mix**: al massimo 2 punti attivi dello stesso gruppo (`grammar`, `lexis`, `transfer`, `pronunciation`/`prosody`...). Se il registro è dominato dalla grammatica, il terzo posto va al migliore dei gruppi non rappresentati, purché candidato.
4. **Isteresi**: una voce attiva rimane tale almeno 3 sessioni. Una voce nuova sostituisce l'ultima attiva solo se il suo `score` supera quello dell'attiva più bassa di almeno il 25%. Al massimo un cambio per sessione.
5. **Priorità ai falsi amici**: i `false_friend_word` con gravità `high` entrano come candidati anche alla prima occorrenza (il prompt del tutor li segnala sempre).
6. **Avvio a freddo**: dopo il test iniziale il registro è popolato dai pattern del profilo (la sezione grammatica/lessico e il parlato); i 3 `active_weak_points` del profilo sono i primi punti attivi. Finché non ci sono 2 sessioni analizzate, i punti attivi restano quelli del test.

### Quando una voce esce

- **Risolta (monitoring)**: 3 `used_correctly` consecutivi nei `checks` (ignorando i `no_opportunity`) senza alcun `error_seen`, e stage `free` raggiunto in almeno un esercizio. La voce passa a `monitoring` per 6 sessioni: non è nei punti attivi ma l'analisi continua a cercarla. Dopo 6 sessioni senza `error_seen` diventa `resolved`.
- **Recidiva**: se in `monitoring` o `resolved` torna un `error_seen`, la voce torna `candidate` col suo storico (il decadimento tiene conto del tempo).
- **Dormiente**: 8 sessioni di fila con `no_opportunity` dalla attivazione: la voce esce senza essere risolta e può rientrare quando riappare.
- Una voce con `pronunciation_*` o `prosody_*` esce con la stessa regola, usando come `used_correctly` una parola target con accuratezza >= 80 in 2 turni diversi della sessione.

### Stringa per il tutor (`weakPoints`)

Il proxy unisce le stringhe con `"; "` in un blocco di system: "Active weak points for today's opening drills: a; b; c." Quindi:

- una stringa per punto, **senza punto e virgola** al suo interno, in inglese, **max 200 caratteri**, senza date né numeri di sessione (cache);
- formula deterministica generata dall'app dal registro:

Grammatica, lessico, trasferimento, registro, discorso:

```
<label>: he says "<original>", target "<corrected>"
```
Esempio: `present perfect with for and since: he says "I work here since ten years", target "I've worked here for ten years"`

Falsi amici e calchi: aggiungere la parola e il significato:

```
false friend "actually": he uses it for "currently", it means "in fact": "Actually we have 40 customers" should be "Currently we have 40 customers"
```
(in una sola riga, senza punto e virgola).

Pronuncia e prosodia: la label descrive il suono e l'esempio dà le parole, con IPA di destinazione:

```
<label>: words "<w1>", "<w2>", target <ipa>
```
Esempio: `th sound /θ/ often said as /t/: words "think", "method", "through", target /θ/`

- `original` e `corrected` sono quelli dell'ultima occorrenza, accorciati a 12 parole; per i pattern con più esempi si usa quello a gravità maggiore.
- L'ordine è quello del punteggio decrescente.
- `explanation_it` e `practice_sentence` non entrano nella stringa: il tutor parla solo inglese e la frase modello serve agli esercizi.

## 4. Esercizi a voce

Modalità "esercizio" (`mode = exercise`): sessione breve su un solo punto debole, con `prompts/exercise.md`. Si apre dal registro (punto attivo con più `score` e non esercitato di recente) o su richiesta ("let's drill X"). Regole comuni:

- **Durata**: 5-8 minuti, 6-8 giri. In auto 5 minuti.
- **Solo voce**: niente testo da leggere, niente elenchi numerati, niente codici. Ogni intervento del tutor sotto 20 secondi di parlato (circa 45 parole).
- **Un solo obiettivo** per sessione, uno o due tipi di esercizio.
- **Correzione del giro**: se sbaglia, il tutor dà la forma giusta una volta e ripete l'item; dopo due errori dà la risposta e passa oltre. Niente spiegazioni di grammatica oltre una frase.
- **Valutazione del giro**: corretto al primo tentativo (1), corretto dopo aiuto (0,5), sbagliato (0). L'app non riceve il punteggio dal tutor: il risultato lo ricava l'analisi di fine sessione (`active_points_check`) sulla trascrizione dell'esercizio.
- **Livelli di scaffolding (`stage`)**: `controlled` (il tutor dà la frase, lui la ripete o trasforma), `guided` (domande che costringono a usare la forma, con un suggerimento), `free` (domande aperte senza suggerimento, role play). Si sale di stage se negli ultimi 5 giri il primo tentativo corretto è >= 80%; si scende se < 40%.

### Tipi di esercizio

**1. `repeat_and_correct` (ripeti e correggi)**
- Quando: errori di grammatica, lessico, falsi amici, calchi, registro, con stage `controlled`.
- Giro: il tutor dice una frase che contiene l'errore tipico, in contesto GIS. Lui la ripete corretta. Il tutor conferma e passa alla frase successiva. Ogni 3 frasi ne inserisce una già corretta per verificare che non corregga a caso.
- Valutazione: forma corretta senza altri errori sul punto = 1. Se ripete l'errore, tutor dice la forma giusta e riprova (0,5 se corretta).
- Durata: 6-8 frasi, 4-5 minuti.

**2. `transform_sentence` (trasforma la frase)**
- Quando: tempi verbali, condizionali, passivo, modali, domande, relative, registro, comparativi, con stage `controlled` o `guided`.
- Giro: il tutor dà una frase e una consegna breve ("make it past", "make it polite", "turn it into a question", "use the passive", "use the present perfect with for"). Lui risponde con la frase trasformata.
- Valutazione: trasformazione corretta e completa = 1; corretta con un altro errore non legato al punto = 1; corretta dopo suggerimento = 0,5.
- Durata: 6-8 trasformazioni, 4-5 minuti.

**3. `minimal_pairs` (coppie minime)**
- Quando: `pronunciation_th`, `pronunciation_vowel_length`, `pronunciation_vowel_quality`, `pronunciation_h_sound`.
- Giro: il tutor dice una coppia ("ship, sheep"), poi una parola della coppia, e lui dice quale è. Poi la dice lui in una frase breve. Per il suono target, il tutor descrive il gesto articolatorio in una frase.
- Valutazione: percezione (sceglie la parola giusta) e produzione (misura Azure della parola: accuratezza >= 80 = 1, 60-79 = 0,5, < 60 = 0). L'esito è il punteggio di produzione.
- Durata: 5-6 coppie, 4-5 minuti.

**4. `listen_and_repeat_words` (parole e frasi bersaglio)**
- Quando: `pronunciation_word_stress`, `pronunciation_schwa_reduction`, `pronunciation_final_consonants`, `pronunciation_inflection_endings`, `pronunciation_consonant_clusters`, `pronunciation_silent_letters_spelling`.
- Giro: il tutor dice una parola GIS (es. "analysis", "geodatabase"), la spezza in sillabe battendo l'accento a parole ("a-NA-ly-sis"), lui la ripete, poi la usa in una frase corta.
- Valutazione: accuratezza Azure della parola (come sopra) e, per l'accento, il giudizio del tutor sulla sillaba.
- Durata: 6-8 parole, 4-5 minuti.

**5. `prosody_shadowing` (shadowing di prosodia)**
- Quando: `prosody_*`. Stage `controlled`.
- Giro: il tutor dice una frase professionale di 8-14 parole con enfasi e ritmo marcati (nel parlato, parole chiave allungate), la descrive in una riga ("stress on 'migrate' and 'Friday', voice falls at the end"). Lui la ripete imitando. Segue una variante con parole diverse sulla stessa curva.
- Valutazione: misura di prosodia Azure del turno (>= 75 = 1, 60-74 = 0,5, < 60 = 0) più il giudizio del tutor sul punto richiesto (parola enfatizzata, curva finale).
- Durata: 5-6 frasi, 4 minuti.

**6. `produce_in_context` (domande che richiedono la forma)**
- Quando: stage `guided` o `free`, per tutte le categorie grammaticali e lessicali. Serve a verificare l'automatismo.
- Giro: il tutor pone una domanda su un caso GIS reale che richiede la struttura ("How long have you worked with ArcGIS Enterprise?" per il present perfect con `for`), senza suggerimento (stage `free`) o con una parola chiave (stage `guided`). Lui risponde in 1-3 frasi.
- Valutazione: la forma bersaglio compare ed è corretta = 1; compare ma sbagliata o evitata = 0.
- Durata: 6-8 domande, 5 minuti.

**7. `targeted_role_play` (role-play mirato)**
- Quando: stage `free`, dopo almeno un esercizio controllato sullo stesso punto; sempre per `register_*`, `discourse_*`, `fluency_*`.
- Giro: il tutor recita una persona (product manager Esri, CTO di un partner, partecipante a una conferenza) in uno scenario che costringe a usare il punto debole (es. disaccordo educato per `register_politeness_softening`). 4-6 battute. Il tutor non interrompe; alla fine dà due righe: cosa è andato bene, un'occorrenza del punto da rifare, e la rifà fare una volta.
- Valutazione: numero di occasioni in cui la forma bersaglio serviva e quante volte è corretta (primo tentativo).
- Durata: 3-4 minuti più il commento.

### Scelta del tipo per categoria

| Categoria | Stage `controlled` | `guided` | `free` |
|---|---|---|---|
| grammatica (tempi, condizionali, passivo, modali, domande, relative, comparativi) | `transform_sentence` | `produce_in_context` | `produce_in_context` o `targeted_role_play` |
| articoli, preposizioni, nomi numerabili, verb patterns, accordo | `repeat_and_correct` | `produce_in_context` | `produce_in_context` |
| lessico, falsi amici, calchi | `repeat_and_correct` | `produce_in_context` | `targeted_role_play` |
| pronuncia: suoni | `minimal_pairs` | `listen_and_repeat_words` in frase | `produce_in_context` con parole bersaglio |
| pronuncia: accento, schwa, desinenze, nessi | `listen_and_repeat_words` | `listen_and_repeat_words` in frase | `produce_in_context` |
| prosodia | `prosody_shadowing` | `prosody_shadowing` con variazione | `targeted_role_play` |
| registro, discorso, fluenza | `transform_sentence` (registro) | `targeted_role_play` | `targeted_role_play` |

### Blocco variabile per `exercise.md`

Il proxy aggiunge dopo il system prompt (non in cache) un blocco come questo:

```
Exercise block
Weak point: <stringa weakPoints del punto>
Category: <id>
Exercise type: <id del tipo>
Stage: controlled|guided|free
Items: <numero di giri>
Examples from his log:
- said: "<original>" / target: "<corrected>"
- said: "<original>" / target: "<corrected>"
Model sentences:
- <practice_sentence>
```

Gli esempi sono 2-4, presi dal registro. Se mancano `Model sentences`, il tutor ne inventa di nuove.

## 5. Test di livello: scala, rubrica, aggregazione

### 5.1 Scala

Livelli CEFR con mezzo livello e valore numerico:

| Livello | A2 | A2+ | B1 | B1+ | B2 | B2+ | C1 | C1+ | C2 |
|---|---|---|---|---|---|---|---|---|---|
| Valore | 1,0 | 1,5 | 2,0 | 2,5 | 3,0 | 3,5 | 4,0 | 4,5 | 5,0 |

Il "+" significa livello consolidato con una parte dei criteri del successivo. Il test non scende sotto A2 (per un professionista che usa l'inglese al lavoro, sotto A2 il test non è lo strumento adatto: si segna `floor`). I valori si arrotondano al mezzo livello più vicino.

### 5.2 Rubrica del parlato spontaneo (5 criteri)

Applicata da Opus a ognuno dei 4 compiti (sezione 2) con la rubrica completa in `prompts/assessment-rubric.md`.

| Criterio | Cosa misura |
|---|---|
| `range` | varietà di strutture e di espressioni; ricorso a perifrasi o alla stessa frase |
| `grammatical_accuracy` | correttezza e controllo delle strutture usate; errori che ostacolano o no |
| `fluency_coherence` | flusso, pause, ripartenze, struttura del discorso, uso dei connettivi |
| `interaction` | capacità di gestire la domanda difficile e l'opinione: rispondere al punto, chiarire, prendere tempo, difendere; solo compiti 3 e 4 |
| `professional_lexis` | precisione e naturalezza del lessico professionale e tecnico, collocazioni, registro |

La pronuncia non è un criterio della rubrica: la misura Azure (sezione 1 e 2). Ogni compito riceve un punteggio per criterio sulla scala di 5.1. Il punteggio del criterio è la media dei compiti valutati (interazione: compiti 3 e 4), arrotondata al mezzo livello. Compiti con meno di 25 parole trascritte sono `insufficient` e non entrano nella media; se due compiti o più sono insufficienti, il parlato non è valido e la sezione va rifatta.

### 5.3 Aree e conversione delle misure

Cinque aree. Ciascuna è un valore su scala 5.1 con le formule sotto; le conversioni da punteggi grezzi a livello sono **provvisorie** e si ritarano con il doppio test iniziale (§5.5).

**Pronuncia** (`pronunciation`): indice `P = 0,5 * accuratezza + 0,3 * prosodia + 0,2 * completezza` della lettura (sezione 1, scripted) per metà e `P = 0,6 * accuratezza + 0,4 * prosodia` del parlato spontaneo (sezione 2) per l'altra metà. Mappa:

| P | < 60 | 60-64 | 65-69 | 70-74 | 75-79 | 80-84 | 85-89 | 90-93 | >= 94 |
|---|---|---|---|---|---|---|---|---|---|
| Livello | A2 | A2+ | B1 | B1+ | B2 | B2+ | C1 | C1+ | C2 |

**Fluenza** (`fluency`): `0,4 * fluency_coherence + 0,2 * interaction + 0,4 * livello(fluenza Azure)`, dove il livello della fluenza Azure (media su sezione 1 e 2) si ricava con la stessa tabella di P.

**Grammatica** (`grammar`): `0,6 * grammatical_accuracy + 0,4 * livello(item grammaticali)`. Gli item grammaticali sono g01-g03, g05, g07, g09, g10, g12 (8 item), punteggio 1 / 0,5 / 0 per item, percentuale sul totale:

| % item | < 30 | 30-41 | 42-54 | 55-66 | 67-77 | 78-86 | 87-93 | >= 94 |
|---|---|---|---|---|---|---|---|---|
| Valore | 1,0 | 1,5 | 2,0 | 2,5 | 3,0 | 3,5 | 4,0 | 4,5 |

Massimo 4,5: gli item non discriminano il C2.

**Lessico** (`lexis`): `0,35 * range + 0,35 * professional_lexis + 0,30 * livello(item lessicali)`. Gli item lessicali sono g04, g06, g08, g11 (4 item), stessa tabella degli item grammaticali.

**Ascolto** (`listening`): sui 15 quesiti chiusi, percentuale pesata `W = somma(peso_i * corrette_i / 3) / somma(peso_i)` con pesi per brano 1, 1, 1,25, 1,5, 1,75 (brani dal più facile al più difficile: A2, B1, B1+, B2, B2+, vedi §5.8). Mappa (rubrica 2, ENGL-22):

| W | < 0,43 | 0,43-0,49 | 0,50-0,59 | 0,60-0,70 | 0,71-0,81 | 0,82-0,89 | >= 0,90 |
|---|---|---|---|---|---|---|---|
| Valore | 1,0 | 1,5 | 2,0 | 2,5 | 3,0 | 3,5 | 4,0 |

Le soglie vengono da un modello semplice: chi ha livello `v` risponde bene (70%) ai brani del suo livello, di più (fino al 95%) a quelli più facili e meno (fino al caso, 34%) a quelli più difficili; il valore della tabella è il `W` atteso per quel `v`, con le soglie a metà tra due valori successivi. L'ascolto non va oltre C1 (4,0): i brani si fermano a B2+, e il caso da solo dà circa 0,33, quindi A2 è sotto 0,43. Con la tabella della rubrica 1 (brani B1-C1) un B1+ risultava B2: per questo si è dovuta cambiare.

Le 5 domande aperte danno un punteggio 0-2 ciascuna (rubrica in `assessment-rubric.md`), somma 0-10, `O = somma / 10`, convertita con la stessa tabella di W. Valore dell'area: `0,75 * livello(W) + 0,25 * livello(O)`. La stessa tabella vale per `O`; poiché `O` non ha il pavimento del caso tende a essere un po' più basso di `W` a parità di capacità, ed è solo il 25% dell'area. Il riascolto di un brano non cambia `W` né `O`: lo legge Opus come informazione (§5.8).

### 5.4 Livello complessivo

`overall = 0,25 * grammar + 0,20 * lexis + 0,20 * fluency + 0,20 * listening + 0,15 * pronunciation`, arrotondato al mezzo livello. Vincolo: `overall <= min(aree) + 1,0`. La pronuncia pesa meno perché la conversione è la meno tarata.

Il profilo riporta anche i punteggi grezzi (accuratezza, fluenza, prosodia, completezza, % ascolto, % item) come baseline numerica per il confronto nel tempo: i grafici usano i grezzi, i livelli sono per leggere.

### 5.5 Soglia di rumore

Il test iniziale si fa due volte, con `form-00` e una forma periodica (es. `form-01`), a 2-5 giorni di distanza. Per ogni area e per il complessivo: `rumore = max(0,25; |valore_A - valore_B|)` in unità di scala. Per i grezzi: `rumore = max(2 punti; |diff|)`.

- Senza taratura (primo test): rumore provvisorio 0,5 per area, 0,25 per il complessivo, 3 punti sui grezzi.
- Una variazione tra due test è un progresso (o un calo) solo se `|delta| > rumore`. Se `|delta| <= rumore` l'app scrive "stabile".
- Un progresso entro 2 volte il rumore è "probabile" e diventa "confermato" quando il test successivo non lo annulla.
- Il profilo di baseline è la media dei due test iniziali **fatti con la rubrica attuale**: un test con `rubricVersion` precedente (per esempio il primo test fatto con i brani B1-C1, prima di ENGL-22) resta salvato e compare nei grafici con il segno "Rubrica aggiornata", ma non conta come baseline né per la taratura, e l'app ripropone il test iniziale.
- La taratura si può ripetere con una nuova coppia di test ravvicinati dopo un cambio di rubrica, di modello o di voce di sintesi: il grafico segna il cambio (`rubricVersion`, `model`).

### 5.6 Profilo restituito da Opus

Ricavato da `prompts/assessment-rubric.md`. Campi:

- `areas`: oggetto con `pronunciation`, `fluency`, `grammar`, `lexis`, `listening`, ciascuno `{level, value, evidence}`.
- `overall`: `{level, value}`.
- `speaking`: i 5 criteri, ciascuno `{level, value, evidence}`, e per compito `{task_id, scores, insufficient}`.
- `raw_metrics`: numeri grezzi delle sezioni (Azure, % ascolto, % item).
- `active_weak_points`: 3 elementi `{category, pattern, pattern_label, example_original, example_corrected, severity}`.
- `critical_sounds`: fino a 5 `{ipa, words, category}`.
- `tutor_advice`: `{start_speed, vocabulary_complexity, pronunciation_emphasis, notes}` con `start_speed` slow|normal|fast, `vocabulary_complexity` b1|b2|c1, `pronunciation_emphasis` low|medium|high.
- `reliability`: `{flags, insufficient_sections}` con flag es. `short_response`, `noisy_audio`, `listening_closed_only`.
- `rubric_version`, `form_id` e il modello li aggiunge l'app.

### 5.7 Forme del test

7 forme (`form-00` iniziale, `form-01` ... `form-06` periodiche, ordine di uso 01, 02, ..., 06, poi ricomincia da `form-00` dopo 12 mesi con la regola che nessuna forma si usa due volte di seguito). Parallele per costruzione: stessa struttura, stessi slot di difficoltà (vedi `assessment/forms/README.md`).

### 5.8 Accessibilità del test (rubrica 2)

Un test iniziale troppo difficile scoraggia e non misura: chi non capisce i brani risponde a caso e il risultato dice solo "sotto il livello più basso". Dalla rubrica 2 le sette forme sono costruite per partire dal basso e salire.

- **Brani d'ascolto**: livelli A2, B1, B1+, B2, B2+ (prima B1, B2, B2, B2+, C1). Velocità `slow` (-20%) per i primi tre, `normal` per gli ultimi due, mai `fast`. Chi è B1 capisce i primi tre e il test discrimina ancora verso l'alto fino a B2+. Frasi corte, lessico ad alta frequenza, 60-80 parole per l'A2 fino a 115-130 per il B2+.
- **Riascolto**: una volta per brano, a pulsante, prima delle domande, con l'audio già scaricato. L'app registra `replayed` per brano e lo manda a Opus: non è una penalità. Riascoltare tutti i brani, o solo i più facili senza riuscire a rispondere, sposta la stima verso il basso quando il risultato è al limite; riascoltare solo i brani B2 e B2+ si legge come comportamento normale da test.
- **Lessico e consegne**: nessuna parola rara non necessaria in lettura, parlato e grammatica. Il dominio resta quello professionale (GIS, software) ma con parole trasparenti per un italiano (map, data, server, project). Le consegne del parlato sono frasi corte e hanno una traccia di 2-3 punti ("You can talk about:") sempre visibile a schermo, così la fluenza misura l'inglese e non la fatica di trovare le idee.
- **Via d'uscita**: "Non so" è sempre visibile in ogni item di grammatica, in ogni domanda chiusa e in ogni domanda aperta dell'ascolto. Una risposta "Non so" vale 0 per l'item e non è un segnale di test non valido.
- **Tempi**: 20 s di preparazione e 90-120 s di risposta massima nel parlato (prima 10 s e 75-90 s), silenzio di fine risposta più lungo, 40 s per item di grammatica, 75 s per la domanda aperta. Il test dura circa 25 minuti, non più 20.
- **Confrontabilità**: le modifiche valgono per tutte le sette forme, stessi slot e stessa scala di difficoltà (`check:data` lo controlla). I risultati con la rubrica 1 non sono confrontabili con i nuovi e non entrano nella baseline.

## 6. Proposta di modifica a `prompts/tutor-system.md` (non applicata)

Il prompt resta com'è; queste modifiche sono proposte per il responsabile del prompt.

1. **Formato dei punti deboli.** Aggiungere in "Session structure": "Each active weak point comes as a short label with an example of what he says and the target form. Use the example for the drills, and from then on in the conversation always recast that pattern when he gets it wrong, even if it would not confuse a listener." Oggi il prompt dice solo di fare drill; le stringhe ora portano un esempio.
2. **Drill iniziali.** Sostituire "about five minutes of quick oral drills" con un rinvio più preciso: "three to four short drills per point, mixing: repeat a corrected sentence, transform a sentence, answer a question that forces the structure. Stop after five minutes." Evita che il tutor improvvisi drill lunghi: per il lavoro approfondito c'è la modalità esercizio.
3. **Correzione e tassonomia.** Nel paragrafo "silent mental list" usare le stesse categorie della tassonomia (tempi e present perfect, preposizioni, articoli, falsi amici, ordine delle parole, collocazioni, registro/cortesia, pronuncia, prosodia), così il riepilogo parlato finale e l'analisi scritta non si contraddicono.
4. **Registro e cortesia.** Aggiungere ai punti di attenzione la richiesta diretta ("I want", "Give me", "You must") e il disaccordo senza attenuazione, tipici di un italiano e rilevanti in riunioni con Esri Inc.
5. **Calibrazione dal profilo.** Aggiungere: "If a 'Level profile' block is present, match your vocabulary and speed to it: start at the speed it suggests, use the complexity level it gives, and insist on pronunciation as indicated." Il proxy genererebbe il blocco dal campo `tutor_advice` del profilo, tipo: `Level profile: overall B2, speak at normal speed, B2 vocabulary, pronunciation emphasis medium.` (variabile, in un blocco dopo il breakpoint della cache).
6. **Sessioni di valutazione.** Aggiungere una riga: "In an assessment session you are not the examiner: the app runs the test, you do not correct." Solo se `mode = assessment` passerà mai dal proxy.
7. **Soglie.** Il prompt dice "below about 60" per le parole deboli: è coerente con `session-review.md` (60 per la parola, 70 per il fonema nel riassunto dell'app). Non cambiare una soglia senza cambiare l'altra.
