# Test di livello iniziale e test periodici (ENGL-22)

L'app non ha percorsi di apprendimento: il cuore è la conversazione libera con il tutor. Il test iniziale serve a tarare il tutor (livello per area, punti deboli su cui insistere nelle correzioni, velocità e complessità del suo inglese). I test periodici ripetono la stessa misura su contenuti nuovi e mostrano se le conversazioni stanno facendo migliorare.

## Principi

- **Misure confrontabili nel tempo**: stessa struttura, stessa durata, stessa rubrica, stessi modelli e soglie a ogni test. Cambiano solo i contenuti (forme parallele di pari difficoltà), così non si migliora perché si ricorda il test.
- **Misure oggettive dove esistono**: la pronuncia la misura Azure Speech, l'ascolto si corregge con risposte attese. Claude valuta solo quello che richiede giudizio (parlato spontaneo), con rubrica fissa e output strutturato.
- **Durata contenuta**: circa 25 minuti, fattibile in una pausa. Si può interrompere e riprendere per sezione.
- **Accessibile**: il test iniziale non deve scoraggiare. Parte da brani A2 a velocità lenta e sale fino a B2+, usa parole ad alta frequenza, dà una traccia per il parlato, permette un riascolto per brano e un "Non so" ovunque (didattica §5.8). Un test troppo difficile non misura: restituisce solo "sotto il livello minimo".
- **Il test non insegna**: durante il test il tutor non corregge. Il feedback arriva alla fine, nel profilo.

## Struttura del test (circa 25 minuti)

| Sezione | Durata | Cosa fa | Come si misura |
|---|---|---|---|
| 1. Lettura ad alta voce | 4 min | 6 frasi e un breve paragrafo di tema professionale (GIS), con parole semplici, da leggere | Azure Pronunciation Assessment **scripted**: accuratezza, fluenza, completezza, prosodia, fonemi deboli. Più preciso del parlato libero perché il testo atteso è noto |
| 2. Parlato spontaneo | 8 min | 4 compiti da 90-120 secondi al massimo, ognuno con una traccia di 2-3 punti ("You can talk about") sempre a schermo: presentarsi e descrivere il proprio ruolo, spiegare un progetto a un non tecnico, sostenere un'opinione, gestire una domanda difficile in una demo | Trascrizione e pronuncia unscripted (Azure) + valutazione di Claude Opus 5.5 con rubrica CEFR in 5 criteri: range, accuratezza grammaticale, fluenza e coerenza, interazione, lessico professionale |
| 3. Ascolto | 7 min | 5 brani sintetizzati con voci neurali Azure, dal più facile (A2) al più difficile (B2+), a velocità lenta (primi tre) o normale (ultimi due), mai veloce: messaggio vocale, pezzo di riunione, domanda da conferenza, telefonata con un partner, comunicazione interna. Ogni brano si può riascoltare una volta | 2-3 domande a risposta chiusa per brano, corrette in automatico; più una domanda aperta valutata da Claude |
| 4. Grammatica e lessico | 4 min | 12 frasi da completare o correggere a voce, con "Non so" sempre disponibile: tempi verbali, preposizioni, articoli, false friends, ordine delle parole | Risposta attesa con tolleranza, controllata da Claude |

## Risultato: il profilo

Claude Opus 5.5 riceve tutte le misure e restituisce, con structured outputs (schema in `schema/assessment.json`, da scrivere), un profilo:

- livello stimato per area (CEFR A2-C2 con mezzo livello, es. "B2+") e livello complessivo;
- punteggi numerici di baseline per ogni metrica (pronuncia, prosodia, fluenza, ascolto, grammatica, lessico);
- i 3 **punti deboli attivi** da cui partire, con un esempio tratto dal test;
- i suoni e le parole critiche per la pronuncia;
- un consiglio su come il tutor deve parlare (velocità di partenza, complessità del lessico, quanto insistere sulla pronuncia).

I punti deboli attivi diventano i `weakPoints` che il proxy passa al tutor dalla prima sessione: il tutor ci fa più attenzione nelle correzioni e nei primi minuti della chiacchierata. I suoni critici guidano il coaching di pronuncia.

## Test periodici

- **Frequenza**: ogni 4 settimane (configurabile). L'app lo propone quando è il momento, con una notifica.
- **Forme parallele**: per ogni sezione un banco di contenuti di pari difficoltà (almeno 6 forme, cioè 6 mesi), generato una volta con Claude, rivisto a mano e versionato in `assessment/forms/`. Le forme non si ripetono.
- **Confronto con la baseline**: grafico per metrica nel tempo, variazione rispetto al test precedente e alla baseline. Un miglioramento conta solo se supera la variabilità di misura (vedi taratura).
- **Ritaratura del tutor**: dopo ogni test il profilo aggiorna i punti deboli attivi; una categoria che migliora esce dalla lista.

## Affidabilità della misura

- **Taratura iniziale**: fare il test iniziale due volte a pochi giorni di distanza con due forme diverse. La differenza tra le due dice quanto rumore ha la misura; sotto quella soglia una variazione non è un progresso.
- **Valutazione di Claude**: temperatura non configurabile sui modelli attuali, quindi stabilità affidata a rubrica precisa, esempi ancorati per ogni livello e output strutturato. Il set di eval (ENGL-15) si estende con 10 risposte parlate già valutate per controllare che il giudizio non derivi.
- **Modelli fissati**: il test registra modello e versione della rubrica; se cambiano, il grafico lo segna.

## Dati

Ogni test produce un record (data, forma usata, versione rubrica, modello, misure grezze, profilo, e per ogni brano d'ascolto se è stato riascoltato). Nell'app iOS stanno in SwiftData (modello `AssessmentResult`, con sync iCloud più avanti) insieme alle sessioni; la PWA resta solo un banco di prova. Il proxy non conserva nulla.

## Attività (Jira, epic ENGL-22)

1. Banco di contenuti: forma iniziale e 6 forme parallele per le 4 sezioni.
2. Schema JSON del profilo e rubrica CEFR con esempi ancorati.
3. Modalità test nell'app iOS: sezioni guidate a voce, Azure scripted per la lettura, ascolto con domande, salvataggio dei risultati.
4. Endpoint del proxy per la valutazione con Opus 5.5 e structured outputs.
5. Profilo e collegamento ai punti deboli attivi del tutor.
6. Test periodici: promemoria, grafico dei progressi rispetto alla baseline.
7. Taratura: doppio test iniziale e soglia di rumore.
