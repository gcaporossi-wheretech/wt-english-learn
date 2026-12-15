import type Anthropic from "@anthropic-ai/sdk";
import { config } from "./config.js";
import { categoryIds, exerciseTypeIds, reviewSchema } from "./data.js";
import { HttpError, badRequest } from "./errors.js";
import { STAGES, type Stage } from "./exercise.js";
import { clampReview, normalizeModelOutput } from "./normalize.js";
import { runStructured } from "./opus.js";
import { formatPronunciationNote, parsePronunciation, type Pronunciation } from "./tutor.js";

/** Da incrementare a ogni modifica di prompts/session-review.md o di schema/session-review.json. */
export const PROMPT_VERSION = { review: "session-review@1" };

type Mode = "free" | "news" | "exercise";

export interface AnalyzeRequest {
  mode: Mode;
  topic?: string;
  exercise?: { exerciseType: string; stage: Stage; items: number };
  activePoints: { key: string; label: string }[];
  knownPatterns: string[];
  turns: { index: number; role: "user" | "assistant"; content: string; pronunciation?: Pronunciation }[];
}

const MAX_TURNS = 400;
const MAX_TURN_CHARS = 6000;
const MAX_TOTAL_CHARS = 150_000;

export function validateAnalyzeRequest(body: unknown): AnalyzeRequest {
  if (!body || typeof body !== "object") throw badRequest("Body JSON mancante");
  const b = body as Record<string, unknown>;

  if (b.mode !== "free" && b.mode !== "news" && b.mode !== "exercise") {
    throw badRequest("mode deve essere free, news o exercise");
  }
  let topic: string | undefined;
  if (b.topic !== undefined && b.topic !== null) {
    if (typeof b.topic !== "string" || b.topic.length > 120) throw badRequest("topic deve essere una stringa di al massimo 120 caratteri");
    topic = b.topic.trim() || undefined;
  }

  let exercise: AnalyzeRequest["exercise"];
  if (b.mode === "exercise") {
    const e = (b.exercise ?? {}) as Record<string, unknown>;
    if (
      typeof e.exerciseType !== "string" || !exerciseTypeIds.has(e.exerciseType) ||
      !STAGES.includes(e.stage as Stage) ||
      !Number.isInteger(e.items) || (e.items as number) < 1 || (e.items as number) > 20
    ) {
      throw badRequest("exercise ({ exerciseType, stage, items }) obbligatorio e valido quando mode è exercise");
    }
    exercise = { exerciseType: e.exerciseType, stage: e.stage as Stage, items: e.items as number };
  }

  const rawPoints = b.activePoints ?? [];
  if (!Array.isArray(rawPoints) || rawPoints.length > 5) throw badRequest("activePoints: al massimo 5 elementi");
  const activePoints = rawPoints.map((p, i) => {
    const o = (p ?? {}) as Record<string, unknown>;
    if (typeof o.key !== "string" || !categoryIds.has(o.key.split("/")[0]) || !/^[^/]+\/[^/\s]+$/.test(o.key)) {
      throw badRequest(`activePoints[${i}].key deve essere categoria/pattern con categoria nella tassonomia`);
    }
    if (typeof o.label !== "string" || o.label.length > 80) throw badRequest(`activePoints[${i}].label: stringa fino a 80 caratteri`);
    return { key: o.key, label: o.label };
  });

  const rawKnown = b.knownPatterns ?? [];
  if (!Array.isArray(rawKnown) || rawKnown.length > 80) throw badRequest("knownPatterns: al massimo 80 elementi");
  const knownPatterns = rawKnown.map((k, i) => {
    if (typeof k !== "string" || k.length === 0 || k.length > 90) throw badRequest(`knownPatterns[${i}]: stringa da 1 a 90 caratteri`);
    return k;
  });

  if (!Array.isArray(b.turns) || b.turns.length < 1 || b.turns.length > MAX_TURNS) {
    throw badRequest(`turns deve contenere da 1 a ${MAX_TURNS} elementi`);
  }
  let total = 0;
  const turns = b.turns.map((t, i) => {
    const o = (t ?? {}) as Record<string, unknown>;
    if (!Number.isInteger(o.index) || (o.index as number) < 0) throw badRequest(`turns[${i}].index deve essere un intero >= 0`);
    if (o.role !== "user" && o.role !== "assistant") throw badRequest(`turns[${i}].role non valido`);
    if (typeof o.content !== "string" || o.content.length === 0 || o.content.length > MAX_TURN_CHARS) {
      throw badRequest(`turns[${i}].content vuoto o oltre ${MAX_TURN_CHARS} caratteri`);
    }
    total += o.content.length;
    const turn: AnalyzeRequest["turns"][number] = { index: o.index as number, role: o.role, content: o.content };
    if (o.role === "user") {
      const p = parsePronunciation(o.pronunciation);
      if (p) turn.pronunciation = p;
    }
    return turn;
  });
  if (total > MAX_TOTAL_CHARS) throw badRequest(`Il testo dei turni supera ${MAX_TOTAL_CHARS} caratteri`);

  return { mode: b.mode, topic, exercise, activePoints, knownPatterns, turns };
}

const oneLine = (s: string) => s.replace(/\r\n|\r|\n/g, " ");

/** Trascrizione nel formato di contratti.md §6.2: un solo messaggio, nessuna istruzione (sta nel system). */
export function buildTranscript(req: AnalyzeRequest): string {
  const mode =
    req.mode === "free"
      ? "free conversation"
      : req.mode === "news"
        ? "news topic"
        : `exercise (type ${req.exercise!.exerciseType}, stage ${req.exercise!.stage}, ${req.exercise!.items} items)`;
  const sections = [["Session info:", `Mode: ${mode}`, ...(req.topic ? [`Topic: ${req.topic}`] : [])].join("\n")];
  if (req.activePoints.length > 0) {
    sections.push(["Active weak points:", ...req.activePoints.map((p) => `- ${p.key}: ${p.label}`)].join("\n"));
  }
  if (req.knownPatterns.length > 0) sections.push(`Known patterns:\n${req.knownPatterns.join("; ")}`);
  sections.push(
    [
      "Transcript:",
      ...req.turns.map((t) => {
        const note = t.pronunciation ? ` ${formatPronunciationNote(t.pronunciation)}` : "";
        return `[${t.index}] ${t.role === "user" ? "USER" : "TUTOR"}: ${oneLine(t.content)}${note}`;
      }),
    ].join("\n"),
  );
  return sections.join("\n\n");
}

export async function analyzeSession(req: AnalyzeRequest) {
  if (req.turns.filter((t) => t.role === "user").length < 3) {
    throw new HttpError(422, "too_short", "Sessione troppo breve per l'analisi");
  }
  const system: Anthropic.Beta.BetaTextBlockParam[] = [
    { type: "text", text: config.reviewPrompt, cache_control: { type: "ephemeral" } },
  ];
  const { data, meta } = await runStructured({
    evt: "analyze",
    system,
    userText: buildTranscript(req),
    schema: reviewSchema,
    maxTokens: 8000,
    deadlineMs: 100_000,
  });
  const review = clampReview(normalizeModelOutput(data), {
    userTurns: new Set(req.turns.filter((t) => t.role === "user").map((t) => t.index)),
    activeKeys: req.activePoints.map((p) => p.key),
    mode: req.mode,
  });
  return { review, meta: { ...meta, promptVersion: PROMPT_VERSION.review } };
}
