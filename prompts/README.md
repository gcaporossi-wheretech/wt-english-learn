# Prompt

System prompt del tutor e prompt degli scenari professionali (riunioni con Esri Inc., demo di prodotto, call con partner, conferenze GIS). Tappa 1: si scrivono qui e si provano nella modalità vocale di Claude prima di scrivere codice.

| File | Uso |
|---|---|
| `tutor-system.md` | System prompt del tutor. Stesso testo per il progetto Claude (tappa 1) e per il proxy (tappa 2), che lo legge da qui. |
| `exercise.md` | System prompt dell'esercizio a voce (`/api/exercise`); chiude con il tag `<end>`. |
| `session-review.md` | Analisi di fine sessione (`/api/analyze`, Opus 5.5), con `schema/session-review.json`. |
| `assessment-rubric.md` | Rubrica del test di livello (`/api/assess`), con `schema/assessment-profile.json`. |
| `assessment-tables.md` | Tabelle di conversione percentuale/valore del test, secondo blocco di system di `/api/assess`. |

Il prompt è in inglese perché il tutor parla solo inglese; le note in questa cartella sono in italiano.

## Tappa 1: creare il progetto Claude dedicato (ENGL-6)

1. Su claude.ai (o nell'app Claude per iPhone) crea un nuovo progetto, ad esempio "English Tutor".
2. Incolla il contenuto di `tutor-system.md` nelle istruzioni del progetto.
3. Avvia una conversazione nel progetto e passa alla modalità vocale.
4. Per chiudere la sessione di' "let's wrap up": il tutor fa il riepilogo dei tre errori principali.
5. Dopo ogni sessione annota in ENGL-7 cosa è mancato (memoria degli errori, drill, scenari).

## Scelte del prompt

- **Correzione leggera durante il dialogo**: al massimo un errore per turno, con recast (la forma corretta ripresa nella risposta), nota esplicita solo per errori gravi o ripetuti. La correzione completa avviene a fine sessione.
- **Output pensato per la voce**: niente markdown, turni di 2-4 frasi, quasi sempre una domanda aperta in chiusura.
- **Lessico GIS/Esri come vocabolario di dominio**, non come errore; i false friends italiani sono priorità alta.
- **Punti deboli attivi**: se il messaggio di apertura li elenca, il tutor parte con 5 minuti di drill. In tappa 1 li puoi scrivere tu a mano; dalla tappa 4 li inserisce il proxy.
- **Pronuncia e intonazione**: quando la PWA misura il parlato con Azure Speech, ogni turno arriva con una nota di punteggi; il tutor non la legge mai ad alta voce, la trasforma in un solo consiglio parlato per turno sui suoni critici per gli italiani (th, vocali brevi e lunghe, schwa, accento di parola) e sul ritmo della frase. Nella modalità vocale di Claude (tappa 1) la nota non c'è e la sezione resta inattiva.
- **Testo stabile**: il prompt non contiene date o dati variabili, così il proxy lo può mettere in cache (prompt caching) dal primo turno.
