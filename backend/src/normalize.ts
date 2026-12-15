import { categoryIds } from "./data.js";
import { HttpError } from "./errors.js";

// Post-elaborazione degli output di Opus (contratti.md §0, §6.3, §7.4): snake_case -> camelCase,
// poi tetti e sentinelle. Gli schemi strutturati non possono imporre lunghezze né opzionalità.

const camel = (k: string) => k.replace(/_([a-z0-9])/g, (_, c: string) => c.toUpperCase());

/** Converte ricorsivamente le CHIAVI in camelCase; i valori (id di categoria, enum...) non si toccano. */
export function normalizeModelOutput(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(normalizeModelOutput);
  if (v && typeof v === "object") {
    return Object.fromEntries(Object.entries(v).map(([k, x]) => [camel(k), normalizeModelOutput(x)]));
  }
  return v;
}

type Rec = Record<string, unknown>;
const rec = (v: unknown): Rec => (v && typeof v === "object" && !Array.isArray(v) ? (v as Rec) : {});
const arr = (v: unknown): unknown[] => (Array.isArray(v) ? v : []);
const clip = (v: unknown, max: number): string => (typeof v === "string" ? v.trim().slice(0, max) : "");
const orNull = (v: unknown, max: number): string | null => clip(v, max) || null;
const lower = (v: unknown): string => (typeof v === "string" ? v.trim().toLowerCase() : "");
const oneOf = <T extends string>(v: unknown, allowed: readonly T[], fallback: T): T =>
  allowed.includes(lower(v) as T) ? (lower(v) as T) : fallback;
const nonNegInt = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) ? Math.max(0, Math.round(v)) : 0);

export function normalizeCategory(v: unknown): string {
  const c = lower(v);
  return categoryIds.has(c) ? c : "other_error";
}

/** Minuscolo, `[^a-z0-9]+` -> `_`, al massimo 40 caratteri, niente `_` iniziali o finali. */
export function sanitizePattern(v: unknown): string {
  const p = lower(v)
    .replace(/[^a-z0-9]+/g, "_")
    .slice(0, 40)
    .replace(/^_+|_+$/g, "");
  return p || "unspecified";
}

const SEVERITIES = ["high", "medium", "low"] as const;
const bad = (what: string) => new HttpError(502, "bad_output", `Output del modello non conforme (${what}): riprova`);

export interface ReviewContext {
  /** `index` dei turni utente presenti nella richiesta. */
  userTurns: ReadonlySet<number>;
  /** `key` dei punti attivi della richiesta. */
  activeKeys: readonly string[];
  mode: "free" | "news" | "exercise";
}

export function clampReview(raw: unknown, ctx: ReviewContext) {
  const r = rec(raw);
  if (!Array.isArray(r.corrections) || !r.summary || typeof r.summary !== "object") throw bad("review");
  const s = rec(r.summary);

  const corrections = r.corrections
    .flatMap((c) => {
      const o = rec(c);
      const turnIndex = o.turnIndex;
      if (typeof turnIndex !== "number" || !ctx.userTurns.has(turnIndex)) return [];
      const original = clip(o.original, 300);
      const corrected = clip(o.corrected, 300);
      if (!original || !corrected) return [];
      return [
        {
          turnIndex,
          original,
          corrected,
          category: normalizeCategory(o.category),
          pattern: sanitizePattern(o.pattern),
          patternLabel: clip(o.patternLabel, 80),
          explanation: clip(o.explanation, 300),
          explanationIt: orNull(o.explanationIt, 300),
          severity: oneOf(o.severity, SEVERITIES, "medium"),
          confidence: oneOf(o.confidence, ["high", "medium"] as const, "medium"),
          occurrencesInSession: Math.max(1, nonNegInt(o.occurrencesInSession)),
          ipa: orNull(o.ipa, 40),
          practiceSentence: clip(o.practiceSentence, 200),
        },
      ];
    })
    .slice(0, 10);

  const strings = (v: unknown, n: number, max: number) =>
    arr(v)
      .map((x) => clip(x, max))
      .filter(Boolean)
      .slice(0, n);

  // Un solo controllo per punto attivo della richiesta; quelli senza risposta sono "no_opportunity".
  const checks = rec(s).activePointsCheck;
  const activePointsCheck = ctx.activeKeys.map((key) => {
    const found = arr(checks).map(rec).find((c) => lower(c.key) === key.toLowerCase());
    return {
      key,
      status: oneOf(found?.status, ["error_seen", "used_correctly", "no_opportunity"] as const, "no_opportunity"),
      evidence: found ? orNull(found.evidence, 200) : null,
    };
  });

  const ex = rec(r.exerciseResult);
  let exerciseResult = { itemsAttempted: 0, firstAttemptCorrect: 0, correctAfterHelp: 0, notCorrected: 0 };
  if (ctx.mode === "exercise") {
    const itemsAttempted = nonNegInt(ex.itemsAttempted);
    const firstAttemptCorrect = Math.min(nonNegInt(ex.firstAttemptCorrect), itemsAttempted);
    const correctAfterHelp = Math.min(nonNegInt(ex.correctAfterHelp), itemsAttempted - firstAttemptCorrect);
    const notCorrected = Math.min(nonNegInt(ex.notCorrected), itemsAttempted - firstAttemptCorrect - correctAfterHelp);
    exerciseResult = { itemsAttempted, firstAttemptCorrect, correctAfterHelp, notCorrected };
  }

  return {
    corrections,
    summary: {
      topics: strings(s.topics, 3, 80),
      overallComment: clip(s.overallComment, 600),
      strengths: strings(s.strengths, 3, 300),
      reviewPriorities: arr(s.reviewPriorities)
        .map(rec)
        .map((p) => ({ category: normalizeCategory(p.category), pattern: sanitizePattern(p.pattern), advice: clip(p.advice, 300) }))
        .slice(0, 3),
      vocabularyUsedWell: arr(s.vocabularyUsedWell)
        .map(rec)
        .map((v) => ({ expression: clip(v.expression, 80), quote: clip(v.quote, 200) }))
        .filter((v) => v.expression)
        .slice(0, 5),
      expressionsToLearn: arr(s.expressionsToLearn)
        .map(rec)
        .map((v) => ({ expression: clip(v.expression, 80), meaning: clip(v.meaning, 160), insteadOf: clip(v.insteadOf, 120) }))
        .filter((v) => v.expression)
        .slice(0, 4),
      pronunciationFocus: arr(s.pronunciationFocus)
        .map(rec)
        .map((v) => ({
          target: clip(v.target, 60),
          category: normalizeCategory(v.category),
          ipa: clip(v.ipa, 40),
          evidence: clip(v.evidence, 160),
        }))
        .filter((v) => v.target)
        .slice(0, 3),
      deliveryComment: orNull(s.deliveryComment, 300),
      activePointsCheck,
      nextSessionSuggestion: clip(s.nextSessionSuggestion, 300),
    },
    exerciseResult,
  };
}

const LEVELS = ["A2", "A2+", "B1", "B1+", "B2", "B2+", "C1", "C1+", "C2"] as const;

/** `level: "n/a"` / `value: 0` / `evidence: ""` (sentinelle dello schema) diventano `null` sul filo. */
function criterion(v: unknown) {
  const o = rec(v);
  const level = clip(o.level, 4).toUpperCase();
  const value = typeof o.value === "number" && Number.isFinite(o.value) ? o.value : 0;
  if (!(LEVELS as readonly string[]).includes(level) || value === 0) return { level: null, value: null, evidence: null };
  return { level, value, evidence: orNull(o.evidence, 400) };
}

const taskScore = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) && v !== 0 ? v : null);

export interface ProfileContext {
  taskIds: ReadonlySet<string>;
  itemIds: ReadonlySet<string>;
  passageIds: ReadonlySet<string>;
}

export function clampProfile(raw: unknown, ctx: ProfileContext) {
  const r = rec(raw);
  if (!r.areas || typeof r.areas !== "object" || !r.overall || !r.speaking) throw bad("profile");
  const areas = rec(r.areas);
  const overall = criterion(r.overall);
  const crit = rec(rec(r.speaking).criteria);
  const adv = rec(r.tutorAdvice);
  const rel = rec(r.reliability);

  return {
    areas: {
      pronunciation: criterion(areas.pronunciation),
      fluency: criterion(areas.fluency),
      grammar: criterion(areas.grammar),
      lexis: criterion(areas.lexis),
      listening: criterion(areas.listening),
    },
    overall: { level: overall.level, value: overall.value },
    speaking: {
      criteria: {
        range: criterion(crit.range),
        grammaticalAccuracy: criterion(crit.grammaticalAccuracy),
        fluencyCoherence: criterion(crit.fluencyCoherence),
        interaction: criterion(crit.interaction),
        professionalLexis: criterion(crit.professionalLexis),
      },
      tasks: arr(rec(r.speaking).tasks)
        .map(rec)
        .filter((t) => typeof t.taskId === "string" && ctx.taskIds.has(t.taskId))
        .map((t) => {
          const sc = rec(t.scores);
          return {
            taskId: t.taskId as string,
            insufficient: t.insufficient === true,
            scores: {
              range: taskScore(sc.range),
              grammaticalAccuracy: taskScore(sc.grammaticalAccuracy),
              fluencyCoherence: taskScore(sc.fluencyCoherence),
              interaction: taskScore(sc.interaction),
              professionalLexis: taskScore(sc.professionalLexis),
            },
          };
        }),
    },
    itemScores: arr(r.itemScores)
      .map(rec)
      .filter((i) => typeof i.id === "string" && ctx.itemIds.has(i.id))
      .map((i) => ({
        id: i.id as string,
        score: typeof i.score === "number" ? i.score : 0,
        note: clip(i.note, 200),
        pattern: clip(i.pattern, 90) ? sanitizePattern(i.pattern) : null,
      })),
    listeningOpenScores: arr(r.listeningOpenScores)
      .map(rec)
      .filter((i) => typeof i.id === "string" && ctx.passageIds.has(i.id))
      .map((i) => ({ id: i.id as string, score: typeof i.score === "number" ? i.score : 0 })),
    activeWeakPoints: arr(r.activeWeakPoints)
      .map(rec)
      .map((w) => ({
        category: normalizeCategory(w.category),
        pattern: sanitizePattern(w.pattern),
        patternLabel: clip(w.patternLabel, 80),
        exampleOriginal: clip(w.exampleOriginal, 200),
        exampleCorrected: clip(w.exampleCorrected, 200),
        severity: oneOf(w.severity, SEVERITIES, "medium"),
        practiceSentence: clip(w.practiceSentence, 200),
      }))
      .slice(0, 3),
    criticalSounds: arr(r.criticalSounds)
      .map(rec)
      .map((c) => ({
        ipa: clip(c.ipa, 20),
        words: arr(c.words).map((w) => clip(w, 40)).filter(Boolean).slice(0, 4),
        category: normalizeCategory(c.category),
      }))
      .filter((c) => c.ipa)
      .slice(0, 5),
    tutorAdvice: {
      startSpeed: oneOf(adv.startSpeed, ["slow", "normal", "fast"] as const, "normal"),
      vocabularyComplexity: oneOf(adv.vocabularyComplexity, ["b1", "b2", "c1"] as const, "b2"),
      pronunciationEmphasis: oneOf(adv.pronunciationEmphasis, ["low", "medium", "high"] as const, "medium"),
      notes: clip(adv.notes, 400),
    },
    reliability: {
      flags: arr(rel.flags)
        .map(lower)
        .filter((f) => ["floor", "short_response", "speaking_invalid", "noisy_audio", "listening_closed_only", "section_missing"].includes(f)),
      insufficientSections: arr(rel.insufficientSections)
        .map(lower)
        .filter((f) => ["reading", "speaking", "listening", "grammar"].includes(f)),
    },
  };
}
