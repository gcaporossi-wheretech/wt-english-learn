// Prova a fumo degli endpoint che chiamano Claude, contro un proxy già avviato (vero o con mock-anthropic.mjs).
// Uso: node api.mjs [baseUrl] [token]
const base = process.argv[2] ?? "http://127.0.0.1:8099";
const token = process.argv[3] ?? "test";
const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };
let failed = 0;
const check = (name, ok, detail = "") => { console.log(`${ok ? "ok  " : "FAIL"} ${name}${detail ? ": " + detail : ""}`); if (!ok) failed++; };
const post = (path, body) => fetch(base + path, { method: "POST", headers, body: JSON.stringify(body) });
const sse = async (res) => (await res.text()).split("\n\n").filter((l) => l.startsWith("data: ")).map((l) => JSON.parse(l.slice(6)));

// Esercizio: tre giri, il terzo deve chiudere con l'evento "end" e senza tag nel testo.
const exercise = { weakPoint: "present perfect with for and since", category: "grammar_present_perfect_vs_past", exerciseType: null, stage: "controlled", items: 3, examples: [], modelSentences: [] };
const taxonomy = await (await fetch(base + "/api/taxonomy", { headers })).json();
exercise.exerciseType = Object.keys(taxonomy.exerciseTypes)[0];
const messages = [{ role: "user", content: "I'm ready, let's start." }];
let sawEnd = false, text = "";
// Fino a 10 giri: un tutor vero apre con la consegna e chiude dopo gli item, non al terzo turno.
for (let i = 0; i < 10 && !sawEnd; i++) {
  const res = await post("/api/exercise", { messages, exercise });
  if (!res.ok) { check("exercise", false, `${res.status} ${await res.text()}`); break; }
  const events = await sse(res);
  const said = events.filter((e) => e.type === "text").map((e) => e.text).join("");
  text += said;
  sawEnd = events.some((e) => e.type === "end");
  messages.push({ role: "assistant", content: said }, { role: "user", content: "I've worked here for ten years." });
}
check("exercise: evento end", sawEnd);
check("exercise: nessun tag nel testo", !/<\s*(speed|end)/i.test(text), text.slice(0, 80));

// Valutazione del test: richiesta completa costruita dalla forma iniziale.
const form = await (await fetch(base + "/api/assessment/forms/form-00", { headers })).json();
const pron = { overall: 74, accuracy: 77, fluency: 70, prosody: 66, words: [], prosodyIssues: [] };
const body = {
  formId: form.formId, kind: "baseline",
  reading: { items: [...form.reading.sentences, form.reading.paragraph].map((s) => ({ id: s.id, pronunciation: { ...pron, completeness: 100 } })) },
  speaking: { tasks: form.speaking.tasks.map((t) => ({ id: t.id, durationSeconds: 60, transcript: "I am the CTO of a GIS company and I lead the development team.", pronunciation: pron })) },
  listening: { passages: form.listening.passages.map((p) => ({ id: p.id, closed: p.questions.map((q) => ({ id: q.id, chosen: q.answer, correct: true })), openTranscript: "They moved the meeting." })) },
  grammar: { items: form.grammar.items.map((g) => ({ id: g.id, transcript: String(g.expected) })) },
  // "speaking" assente apposta: è il caso senza misure Azure che bloccava il test.
  computed: { pronunciation: { index: 72.4, level: "B1+", reading: 71 }, azureFluency: { score: 71.3, level: "B1+" }, listening: { weightedClosed: 1, level: "C1", closedCorrect: form.listening.passages.map((p) => p.questions.length) } },
};
const res = await post("/api/assess", body);
const out = await res.json();
check("assess: 200", res.ok, res.ok ? "" : JSON.stringify(out));
if (res.ok) {
  check("assess: profilo con aree e punti deboli", out.profile?.areas && Array.isArray(out.profile.activeWeakPoints), Object.keys(out.profile ?? {}).join(","));
  check("assess: chiavi in camelCase", !JSON.stringify(out.profile).match(/"[a-z]+_[a-z_]+":/), "");
}
process.exitCode = failed ? 1 : 0;
