// Registro degli errori e punti deboli attivi (contratti.md §12), senza DOM né localStorage.
// Tutto è derivato dalle "unità" (una per sessione analizzata): lo stato si ricostruisce rigiocandole
// in ordine, così non si salvano stati che potrebbero andare fuori sincrono. Versione ridotta di quella
// di iOS (WeakPointEngine): niente override dell'utente, niente avvio a freddo dal test.
//
// Forma di un'unità:
//   { id, date, mode, corrections: [{ key, category, pattern, label, count, sev, original, corrected, practice, ipa }],
//     checks: [{ key, status }], exercise: { key, stage, itemsAttempted, firstAttemptCorrect } | null }

const SEV = { high: 3, medium: 2, low: 1 };
const WINDOW = 8;      // unità considerate per il punteggio
const CAND_WINDOW = 6; // unità considerate per la candidatura
const MAX_ACTIVE = 3;
const MAX_PER_GROUP = 2;
const MIN_ACTIVE_UNITS = 3; // isteresi
const STAGES = ["controlled", "guided", "free"];

export function mixGroupOf(category, taxonomy) {
  const c = taxonomy?.categories?.find((x) => x.id === category);
  if (c?.mixGroup) return c.mixGroup;
  const g = category.split("_")[0];
  return g === "pronunciation" || g === "prosody" ? "speech" : g;
}

const sevOf = (p) => Math.max(0, ...p.occ.map((o) => SEV[o.sev] ?? 1));

function pointScore(p, i) {
  let s = 0;
  for (let j = Math.max(0, i - WINDOW + 1); j <= i; j++) {
    const os = p.occ.filter((o) => o.unit === j);
    if (!os.length) continue;
    const w = Math.max(...os.map((o) => SEV[o.sev] ?? 1));
    const n = Math.min(os.reduce((a, o) => a + o.count, 0), 3);
    s += w * n * 0.7 ** (i - j);
  }
  return s;
}

// Parità di punteggio: gravità più alta, poi visto più di recente, poi ordine alfabetico (determinismo).
const byRank = (a, b) => b.score - a.score || sevOf(b) - sevOf(a) || b.lastSeen - a.lastSeen || a.key.localeCompare(b.key);

function isCandidate(p, i) {
  const recent = p.occ.filter((o) => o.unit > i - CAND_WINDOW);
  if (new Set(recent.map((o) => o.unit)).size >= 2) return true;
  if (recent.some((o) => o.sev === "high" && o.count >= 2)) return true;
  return p.category === "false_friend_word" && recent.some((o) => o.sev === "high");
}

function trailingRun(checks, pred) {
  let n = 0;
  for (let k = checks.length - 1; k >= 0; k--) {
    if (checks[k].status === "no_opportunity" && pred !== "no_opportunity") continue; // si ignorano
    if (!(pred === checks[k].status)) break;
    n++;
  }
  return n;
}

function findPoint(points, key) {
  if (points.has(key)) return points.get(key);
  const pattern = key.split("/")[1];
  return pattern ? [...points.values()].find((p) => p.pattern === pattern) : undefined;
}

export function computeRegistry(units, taxonomy) {
  const points = new Map();

  units.forEach((u, i) => {
    for (const c of u.corrections) {
      // Stesso pattern con categoria diversa: è la stessa voce (la categoria resta la sua).
      let p = findPoint(points, c.key);
      if (!p) {
        p = { key: c.key, category: c.category, pattern: c.pattern, label: c.label, status: "candidate", stage: "controlled",
          activeSince: null, monitoringSince: null, lastExercise: null, freeDone: false, lastSeen: i, occ: [], checks: [], score: 0 };
        points.set(c.key, p);
      }
      if (["monitoring", "resolved", "dormant"].includes(p.status)) { p.status = "candidate"; p.activeSince = null; p.monitoringSince = null; }
      p.label = c.label || p.label;
      p.lastSeen = i;
      p.occ.push({ unit: i, count: Math.max(1, c.count || 1), sev: c.sev, original: c.original, corrected: c.corrected, practice: c.practice, ipa: c.ipa });
    }
    for (const ck of u.checks) {
      const p = findPoint(points, ck.key);
      if (p) p.checks.push({ unit: i, status: ck.status });
    }
    if (u.exercise) {
      const p = findPoint(points, u.exercise.key);
      if (p) {
        p.lastExercise = u.date;
        const { itemsAttempted: n, firstAttemptCorrect: ok, stage } = u.exercise;
        if (n > 0) {
          const ratio = ok / n;
          const idx = STAGES.indexOf(p.stage);
          if (ratio >= 0.8) { p.stage = STAGES[Math.min(2, idx + 1)]; if (stage === "free") p.freeDone = true; }
          else if (ratio < 0.4) p.stage = STAGES[Math.max(0, idx - 1)];
        }
      }
    }

    // Punteggi, poi uscite dei punti attivi o in osservazione.
    for (const p of points.values()) p.score = pointScore(p, i);
    for (const p of points.values()) {
      if (p.status === "active") {
        const since = p.checks.filter((c) => c.unit > p.activeSince);
        const used = trailingRun(since, "used_correctly");
        // Oltre alla regola di didattica (3 corretti + stage free), 6 corretti bastano anche senza esercizi (contratti §12.3).
        if ((used >= 3 && p.freeDone) || used >= 6) { p.status = "monitoring"; p.monitoringSince = i; p.activeSince = null; }
        else if (trailingRun(since, "no_opportunity") >= 8) { p.status = "dormant"; p.activeSince = null; }
      } else if (p.status === "monitoring" && i - p.monitoringSince >= 6) {
        p.status = "resolved";
      }
    }

    // Selezione: max 3 attivi, max 2 per gruppo, isteresi (3 unità) e al massimo un cambio per analisi.
    const pool = [...points.values()].filter((p) => (p.status === "candidate" || p.status === "active") && isCandidate(p, i)).sort(byRank);
    const group = (p) => mixGroupOf(p.category, taxonomy);
    const countGroup = (list, g) => list.filter((x) => group(x) === g).length;
    // Un attivo resta tale fino all'uscita, anche se le sue occorrenze sono ormai fuori dalla finestra di candidatura.
    let chosen = [...points.values()].filter((p) => p.status === "active").sort(byRank);
    for (const p of pool) {
      if (chosen.length >= MAX_ACTIVE) break;
      if (chosen.includes(p) || countGroup(chosen, group(p)) >= MAX_PER_GROUP) continue;
      chosen.push(p);
    }
    const challenger = pool.find((p) => !chosen.includes(p));
    // Al massimo un cambio per analisi: se un posto si è appena riempito non si sostituisce nessuno.
    const filled = chosen.some((p) => p.status !== "active");
    if (challenger && !filled && chosen.length >= MAX_ACTIVE) {
      const replaceable = chosen.filter((p) => p.status !== "active" || i - p.activeSince >= MIN_ACTIVE_UNITS)
        .sort((a, b) => a.score - b.score)[0];
      if (replaceable && challenger.score >= replaceable.score * 1.25) {
        const rest = chosen.filter((p) => p !== replaceable);
        if (countGroup(rest, group(challenger)) < MAX_PER_GROUP) chosen = [...rest, challenger];
      }
    }
    for (const p of points.values()) {
      if (chosen.includes(p)) { if (p.status !== "active") { p.status = "active"; p.activeSince = i; } }
      else if (p.status === "active") { p.status = "candidate"; p.activeSince = null; }
    }
  });

  const all = [...points.values()];
  return { points: all, active: all.filter((p) => p.status === "active").sort(byRank) };
}

// ---------- Stringhe per il proxy (§12.4) ----------
const norm = (s) => String(s ?? "").replace(/"/g, "'").replace(/;/g, ",").replace(/\s+/g, " ").trim();
const clipWords = (s, n) => { const w = norm(s).split(" "); return w.length > n ? w.slice(0, n).join(" ") : w.join(" "); };

function closeQuotes(s) { return (s.match(/"/g) ?? []).length % 2 ? `${s}"` : s; }

function bestOccurrence(p) {
  return [...p.occ].sort((a, b) => (SEV[b.sev] ?? 1) - (SEV[a.sev] ?? 1) || b.unit - a.unit)[0];
}

export function weakPointString(p) {
  const isPron = p.category.startsWith("pronunciation_") || p.category.startsWith("prosody_");
  const label = norm(p.label);
  if (isPron) {
    const words = [];
    for (const o of [...p.occ].sort((a, b) => b.unit - a.unit)) {
      const w = norm(o.original);
      if (w && !words.includes(w)) words.push(w);
      if (words.length === 3) break;
    }
    if (!words.length) return label.slice(0, 200);
    const ipa = [...p.occ].reverse().find((o) => o.ipa)?.ipa;
    const s = `${label}: words ${words.map((w) => `"${w}"`).join(", ")}${ipa ? `, target ${norm(ipa)}` : ""}`;
    return s.length <= 200 ? s : closeQuotes(s.slice(0, 199));
  }
  const best = bestOccurrence(p);
  if (!best || !norm(best.original)) return label.slice(0, 200);
  for (const n of [12, 8, 5]) {
    const s = `${label}: he says "${clipWords(best.original, n)}", target "${clipWords(best.corrected, n)}"`;
    if (s.length <= 200) return s;
  }
  return closeQuotes(`${label}: he says "${clipWords(best.original, 5)}", target "${clipWords(best.corrected, 5)}"`.slice(0, 199));
}

export function activeContext(registry) {
  return {
    weakPoints: registry.active.map(weakPointString),
    activePoints: registry.active.map((p) => ({ key: p.key, label: p.label.slice(0, 80) })),
  };
}

/** Voci non risolte per `knownPatterns` di /api/analyze (max 80, 90 caratteri). */
export function knownPatterns(registry) {
  return registry.points.filter((p) => p.status !== "resolved").sort(byRank).map((p) => p.key).filter((k) => k.length <= 90).slice(0, 80);
}

// ---------- Esercizio proposto (§12.5) ----------
export function exerciseForPoint(p, taxonomy) {
  const cat = taxonomy?.categories?.find((c) => c.id === p.category);
  const type = taxonomy?.drillTable?.[cat?.drillFamily]?.[p.stage] ?? "produce_in_context";
  const occ = [...p.occ].sort((a, b) => (SEV[b.sev] ?? 1) - (SEV[a.sev] ?? 1) || b.unit - a.unit);
  return {
    key: p.key,
    weakPoint: weakPointString(p),
    category: p.category,
    exerciseType: type,
    stage: p.stage,
    items: taxonomy?.exerciseTypes?.[type]?.items ?? 7,
    examples: occ.filter((o) => norm(o.original) && norm(o.corrected)).slice(0, 4)
      .map((o) => ({ said: norm(o.original).slice(0, 120), target: norm(o.corrected).slice(0, 120) })),
    modelSentences: [...new Set(occ.map((o) => norm(o.practice)).filter(Boolean))].slice(0, 4).map((s) => s.slice(0, 160)),
  };
}

/** Il punto attivo con punteggio più alto non esercitato nelle ultime 24 ore (se tutti recenti: il più alto). */
export function proposeExercise(registry, taxonomy, now = Date.now()) {
  const stale = registry.active.filter((p) => !p.lastExercise || now - Date.parse(p.lastExercise) > 24 * 3600_000);
  const p = (stale.length ? stale : registry.active)[0];
  return p ? exerciseForPoint(p, taxonomy) : null;
}

// ---------- Costruzione di un'unità da una risposta di /api/analyze ----------
export function buildUnit(session, review) {
  const ex = session.exercise;
  const result = review.exerciseResult;
  return {
    id: session.id,
    date: new Date().toISOString(),
    mode: session.mode ?? "free",
    corrections: review.corrections.map((c) => ({
      key: `${c.category}/${c.pattern}`, category: c.category, pattern: c.pattern, label: c.patternLabel,
      count: c.occurrencesInSession, sev: c.severity, original: c.original, corrected: c.corrected,
      practice: c.practiceSentence, ipa: c.ipa ?? "",
    })),
    checks: (review.summary?.activePointsCheck ?? []).map((c) => ({ key: c.key, status: c.status })),
    exercise: session.mode === "exercise" && ex && result?.itemsAttempted > 0
      ? { key: ex.key, stage: ex.stage, itemsAttempted: result.itemsAttempted, firstAttemptCorrect: result.firstAttemptCorrect }
      : (session.mode === "exercise" && ex ? { key: ex.key, stage: ex.stage, itemsAttempted: 0, firstAttemptCorrect: 0 } : null),
  };
}

/** Sostituisce l'unità con lo stesso id (rianalisi) o la aggiunge in coda. */
export function upsertUnit(units, unit) {
  const i = units.findIndex((u) => u.id === unit.id);
  if (i >= 0) { const copy = [...units]; copy[i] = unit; return copy; }
  return [...units, unit];
}

export function slug(text) {
  return String(text).toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "").slice(0, 40) || "manual";
}
