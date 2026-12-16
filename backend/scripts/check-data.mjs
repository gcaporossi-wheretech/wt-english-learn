// Controlli sui dati condivisi (contratti.md §10). Da eseguire da backend/: npm run check:data
import { readFileSync, readdirSync } from "node:fs";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "..", "..");
const errors = [];
const fail = (msg) => errors.push(msg);
const readJson = (path) => {
  try {
    return JSON.parse(readFileSync(path, "utf8"));
  } catch (err) {
    fail(`${path}: JSON non valido (${err.message})`);
    return null;
  }
};

// 1. JSON validi
const taxonomy = readJson(resolve(root, "schema/taxonomy.json"));
const review = readJson(resolve(root, "schema/session-review.json"));
const profile = readJson(resolve(root, "schema/assessment-profile.json"));
const formsDir = resolve(root, "assessment/forms");
const formFiles = readdirSync(formsDir).filter((f) => /^form-\d{2}\.json$/.test(f)).sort();
const forms = formFiles.map((f) => readJson(resolve(formsDir, f)));
const corrections = readFileSync(resolve(root, "eval/corrections.jsonl"), "utf8").split("\n").filter(Boolean).map((l, i) => {
  try {
    return JSON.parse(l);
  } catch {
    fail(`eval/corrections.jsonl riga ${i + 1}: JSON non valido`);
    return null;
  }
});

if (taxonomy) {
  // 3. 42 id unici
  const ids = taxonomy.categories.map((c) => c.id);
  if (ids.length !== 42) fail(`taxonomy: ${ids.length} categorie invece di 42`);
  if (new Set(ids).size !== ids.length) fail("taxonomy: id duplicati");

  // 2. gli enum category dei due schemi coincidono con la tassonomia
  for (const [name, schema] of [["session-review", review], ["assessment-profile", profile]]) {
    const e = schema?.$defs?.category?.enum;
    if (!Array.isArray(e)) fail(`${name}: manca $defs.category.enum`);
    else if (e.length !== ids.length || e.some((x, i) => x !== ids[i])) fail(`${name}: enum category diverso da taxonomy.json (stessi id, stesso ordine)`);
  }

  // 6. ogni categoria usa una drillFamily presente in drillTable, e i tipi di esercizio esistono
  for (const c of taxonomy.categories) {
    if (!taxonomy.drillTable[c.drillFamily]) fail(`taxonomy: ${c.id} usa drillFamily sconosciuta (${c.drillFamily})`);
  }
  for (const [family, stages] of Object.entries(taxonomy.drillTable)) {
    for (const [stage, type] of Object.entries(stages)) {
      if (!taxonomy.exerciseTypes[type]) fail(`taxonomy: drillTable.${family}.${stage} usa un tipo sconosciuto (${type})`);
    }
  }

  // eval: le categorie del set di prova stanno nella tassonomia
  for (const c of corrections) {
    if (c && c.category !== null && !ids.includes(c.category)) fail(`eval/corrections.jsonl ${c.id}: categoria fuori tassonomia (${c.category})`);
  }
}

// 7. schemi: nessun opzionale, nessun costrutto non supportato, additionalProperties false
const UNSUPPORTED = ["minimum", "maximum", "multipleOf", "minLength", "maxLength", "maxItems", "pattern", "oneOf", "not"];
function checkSchema(name, schema) {
  let unions = 0;
  // `node` è uno schema; `properties` e `$defs` sono mappe nome -> schema, i cui nomi non sono parole chiave.
  const walk = (node, path) => {
    if (!node || typeof node !== "object") return;
    for (const k of UNSUPPORTED) if (k in node) fail(`${name} ${path || "."}: costrutto non supportato "${k}"`);
    if ("minItems" in node && node.minItems !== 0 && node.minItems !== 1) fail(`${name} ${path || "."}: minItems diverso da 0 e 1`);
    if (typeof node.$ref === "string" && !node.$ref.startsWith("#/")) fail(`${name} ${path || "."}: $ref esterno`);
    if (Array.isArray(node.type) || node.anyOf) unions++;
    if (node.properties) {
      if (node.additionalProperties !== false) fail(`${name} ${path || "."}: additionalProperties deve essere false`);
      const required = new Set(node.required ?? []);
      for (const key of Object.keys(node.properties)) {
        if (!required.has(key)) fail(`${name} ${path}.${key}: campo opzionale (tutti i campi vanno in required)`);
      }
    }
    for (const [key, sub] of Object.entries(node.properties ?? {})) walk(sub, `${path}.${key}`);
    for (const [key, sub] of Object.entries(node.$defs ?? {})) walk(sub, `${path}.$defs.${key}`);
    if (node.items) walk(node.items, `${path}[]`);
    for (const alt of node.anyOf ?? []) walk(alt, path);
  };
  walk(schema, "");
  if (unions > 16) fail(`${name}: ${unions} unioni (massimo 16)`);
  return { unions };
}
const stats = [];
for (const [name, schema] of [["session-review", review], ["assessment-profile", profile]]) {
  if (schema) stats.push(`${name}: ${checkSchema(name, schema).unions} unioni`);
}

// 4. forma uguale e id unici delle forme; 5. voci
// Firma della struttura: chiavi e tipi (il primo elemento rappresenta l'array). Le lunghezze degli slot si controllano a parte.
const shape = (o) =>
  Array.isArray(o) ? "[" + (o.length ? shape(o[0]) : "") + "]" : o && typeof o === "object" ? "{" + Object.keys(o).map((k) => k + ":" + shape(o[k])).join(",") + "}" : typeof o;
const slots = (f) =>
  [f.reading.sentences.length, f.speaking.tasks.length, f.listening.passages.length, f.grammar.items.length, ...f.listening.passages.map((p) => p.questions.length)].join(",");
const seen = new Set();
const first = forms.find(Boolean);
for (const f of forms) {
  if (!f) continue;
  if (shape(f) !== shape(first)) fail(`${f.formId}: struttura diversa da ${first.formId}`);
  if (slots(f) !== slots(first)) fail(`${f.formId}: numero di slot diverso da ${first.formId}`);
  const walk = (o) => {
    if (Array.isArray(o)) o.forEach(walk);
    else if (o && typeof o === "object") {
      if (typeof o.id === "string") {
        if (seen.has(o.id)) fail(`id duplicato: ${o.id}`);
        seen.add(o.id);
      }
      Object.values(o).forEach(walk);
    }
  };
  walk(f);
  for (const p of f.listening?.passages ?? []) {
    if (!/^[a-z]{2}-[A-Z]{2}-[A-Za-z0-9]+Neural$/.test(p.voice ?? "")) fail(`${p.id}: voce non valida (${p.voice})`);
  }
  // Accessibilità (ENGL-22): stessa scala di livelli e di velocità in ogni forma, mai "fast", tracce del parlato, opzioni A/B/C.
  const LISTENING_LEVELS = ["A2", "B1", "B1+", "B2", "B2+"];
  const LISTENING_SPEEDS = ["slow", "slow", "slow", "normal", "normal"];
  (f.listening?.passages ?? []).forEach((p, i) => {
    if (p.targetLevel !== LISTENING_LEVELS[i]) fail(`${p.id}: targetLevel ${p.targetLevel} invece di ${LISTENING_LEVELS[i]}`);
    if (p.speed !== LISTENING_SPEEDS[i]) fail(`${p.id}: speed ${p.speed} invece di ${LISTENING_SPEEDS[i]}`);
    for (const q of p.questions) {
      if (q.options.map((o) => o.key).join("") !== "ABC") fail(`${q.id}: le opzioni devono essere A, B, C`);
      if (!["A", "B", "C"].includes(q.answer)) fail(`${q.id}: answer non valida`);
    }
  });
  for (const t of f.speaking?.tasks ?? []) {
    if (!Array.isArray(t.outline) || t.outline.length < 2 || t.outline.length > 3 || t.outline.some((x) => typeof x !== "string" || !x)) {
      fail(`${t.id}: outline deve avere 2-3 punti`);
    }
  }
}

if (errors.length > 0) {
  console.error(`check:data FALLITO (${errors.length}):\n- ${errors.join("\n- ")}`);
  process.exit(1);
}
console.log(`check:data ok: ${taxonomy.categories.length} categorie, ${forms.length} forme, ${seen.size} id, ${stats.join(", ")}`);
