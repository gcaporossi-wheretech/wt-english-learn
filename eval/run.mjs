// Fa passare eval/corrections.jsonl dall'analisi di fine sessione e riporta quante categorie coincidono.
// Richiede un proxy avviato con chiavi reali. Uso (da qualsiasi cartella, Node 22):
//   APP_TOKEN=... node eval/run.mjs [--url http://localhost:8080] [--per-session 8] [--out risultati.json]
// Le chiamate a Opus costano: 61 frasi in 8 sessioni sintetiche sono 8 chiamate.
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

const arg = (name, fallback) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : fallback;
};
const url = arg("url", "http://localhost:8080");
const perSession = Number(arg("per-session", 8));
const out = arg("out", "");
const token = process.env.APP_TOKEN;
if (!token) {
  console.error("Manca APP_TOKEN nell'ambiente.");
  process.exit(1);
}

const rows = readFileSync(resolve(import.meta.dirname, "corrections.jsonl"), "utf8")
  .split("\n")
  .filter(Boolean)
  .map((l) => JSON.parse(l));

// /api/analyze vuole almeno 3 turni utente: le frasi si raggruppano in sessioni sintetiche. Distribuzione a
// turno, così frasi della stessa categoria (nel file sono vicine) finiscono in sessioni diverse e
// l'analisi non le fonde in un solo pattern.
const groups = Array.from({ length: Math.ceil(rows.length / perSession) }, () => []);
rows.forEach((row, i) => groups[i % groups.length].push(row));

const norm = (s) => s.toLowerCase().replace(/[^a-z0-9' ]+/g, " ").replace(/\s+/g, " ").trim();
const results = [];
let first = true;

for (const [g, group] of groups.entries()) {
  // L'analisi pesante ha un tetto di 6 richieste al minuto sul proxy: si resta sotto.
  if (!first) await new Promise((r) => setTimeout(r, 12_000));
  first = false;

  const turns = [];
  const indexOf = new Map();
  group.forEach((row, j) => {
    const index = j * 2;
    indexOf.set(row.id, index);
    turns.push({ index, role: "user", content: row.input });
    turns.push({ index: index + 1, role: "assistant", content: "I see. Tell me more." });
  });
  turns.pop();

  const res = await fetch(`${url}/api/analyze`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify({ mode: "free", topic: null, exercise: null, activePoints: [], knownPatterns: [], turns }),
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) {
    console.error(`Sessione ${g + 1}: ${res.status} ${body.code ?? ""} ${body.error ?? ""}`);
    for (const row of group) results.push({ ...row, error: true });
    continue;
  }
  const found = body.review.corrections;
  console.log(`Sessione ${g + 1}/${groups.length}: ${group.length} frasi, ${found.length} correzioni, ${body.meta.ms} ms`);
  for (const row of group) {
    const hits = found.filter((c) => c.turnIndex === indexOf.get(row.id));
    results.push({
      ...row,
      returned: hits.map((c) => ({ category: c.category, pattern: c.pattern, severity: c.severity, corrected: c.corrected })),
    });
  }
}

const ok = results.filter((r) => !r.error);
const errors = ok.filter((r) => r.should_correct);
const controls = ok.filter((r) => !r.should_correct);
const categoryHit = errors.filter((r) => r.returned.some((c) => c.category === r.category));
const exactHit = errors.filter((r) => r.returned.some((c) => norm(c.corrected) === norm(r.expected)));
const falsePositives = controls.filter((r) => r.returned.length > 0);
const pct = (n, d) => (d ? `${((100 * n) / d).toFixed(1)}%` : "n/d");

console.log("\n== Risultato ==");
console.log(`Frasi con errore analizzate: ${errors.length}/${rows.filter((r) => r.should_correct).length}`);
console.log(`Categorie coincidenti: ${categoryHit.length}/${errors.length} (${pct(categoryHit.length, errors.length)}), soglia 85%`);
console.log(`Correzioni identiche all'attesa (confronto normalizzato): ${exactHit.length}/${errors.length} (${pct(exactHit.length, errors.length)}); le varianti accettabili vanno giudicate a mano`);
console.log(`Falsi positivi sui controlli: ${falsePositives.length}/${controls.length}, soglia 0`);
const failed = results.length - ok.length;
if (failed > 0) console.log(`Frasi non analizzate per errori del proxy: ${failed}`);

for (const r of errors.filter((r) => !categoryHit.includes(r))) {
  const got = r.returned.map((c) => c.category).join(", ") || "nessuna correzione";
  console.log(`  categoria diversa ${r.id}: attesa ${r.category}, ottenuta ${got}`);
}
for (const r of falsePositives) console.log(`  falso positivo ${r.id}: "${r.input}" -> ${r.returned.map((c) => c.corrected).join(" | ")}`);

if (out) writeFileSync(out, JSON.stringify(results, null, 2));
