import type Anthropic from "@anthropic-ai/sdk";
import { client } from "./claude.js";
import { config } from "./config.js";
import { categoryIds, exerciseTypeIds } from "./data.js";
import { badRequest } from "./errors.js";
import {
  levelProfileBlock,
  parseLevelProfile,
  parseMessages,
  sanitizeWeakPoint,
  toApiMessages,
  type ChatTurn,
  type LevelProfile,
} from "./tutor.js";

export const STAGES = ["controlled", "guided", "free"] as const;
export type Stage = (typeof STAGES)[number];

export interface ExerciseSpec {
  weakPoint: string;
  category: string;
  exerciseType: string;
  stage: Stage;
  items: number;
  examples: { said: string; target: string }[];
  modelSentences: string[];
}

export interface ExerciseRequest {
  messages: ChatTurn[];
  exercise: ExerciseSpec;
  levelProfile?: LevelProfile;
}

const MAX_EXAMPLE_CHARS = 120;
const MAX_MODEL_SENTENCE_CHARS = 160;

function text(v: unknown, field: string, max: number): string {
  if (typeof v !== "string" || v.trim().length === 0) throw badRequest(`${field} deve essere una stringa non vuota`);
  if (v.length > max) throw badRequest(`${field} supera ${max} caratteri`);
  return v;
}

export function validateExerciseRequest(body: unknown): ExerciseRequest {
  if (!body || typeof body !== "object") throw badRequest("Body JSON mancante");
  const { messages, exercise, levelProfile } = body as Record<string, unknown>;
  const turns = parseMessages(messages);
  if (!exercise || typeof exercise !== "object") throw badRequest("exercise mancante");
  const e = exercise as Record<string, unknown>;

  // Come per le stringhe di /api/chat: niente `;`, tetto a 200 caratteri (si tronca, non si rifiuta).
  if (typeof e.weakPoint !== "string" || !sanitizeWeakPoint(e.weakPoint)) {
    throw badRequest("exercise.weakPoint deve essere una stringa non vuota");
  }
  const weakPoint = sanitizeWeakPoint(e.weakPoint);
  if (typeof e.category !== "string" || !categoryIds.has(e.category)) {
    throw badRequest("exercise.category non è nella tassonomia");
  }
  if (typeof e.exerciseType !== "string" || !exerciseTypeIds.has(e.exerciseType)) {
    throw badRequest("exercise.exerciseType non è un tipo di esercizio noto");
  }
  if (!STAGES.includes(e.stage as Stage)) throw badRequest("exercise.stage deve essere controlled, guided o free");
  if (!Number.isInteger(e.items) || (e.items as number) < 3 || (e.items as number) > 10) {
    throw badRequest("exercise.items deve essere un intero tra 3 e 10");
  }

  const rawExamples = e.examples ?? [];
  if (!Array.isArray(rawExamples) || rawExamples.length > 4) throw badRequest("exercise.examples: al massimo 4 elementi");
  const examples = rawExamples.map((x, i) => {
    const o = (x ?? {}) as Record<string, unknown>;
    return {
      said: text(o.said, `exercise.examples[${i}].said`, MAX_EXAMPLE_CHARS),
      target: text(o.target, `exercise.examples[${i}].target`, MAX_EXAMPLE_CHARS),
    };
  });
  const rawModels = e.modelSentences ?? [];
  if (!Array.isArray(rawModels) || rawModels.length > 4) throw badRequest("exercise.modelSentences: al massimo 4 elementi");
  const modelSentences = rawModels.map((x, i) => text(x, `exercise.modelSentences[${i}]`, MAX_MODEL_SENTENCE_CHARS));

  return {
    messages: turns,
    exercise: {
      weakPoint,
      category: e.category,
      exerciseType: e.exerciseType,
      stage: e.stage as Stage,
      items: e.items as number,
      examples,
      modelSentences,
    },
    levelProfile: parseLevelProfile(levelProfile),
  };
}

/** Una riga di testo: a capo e tab diventano spazi, spazi compressi, `"` diventa `'`. */
const oneLine = (s: string) => s.replace(/[\r\n\t]+/g, " ").replace(/ {2,}/g, " ").trim().replace(/"/g, "'");

/** Blocco "Exercise block" nel formato di contratti.md §5.1: deterministico, senza riga finale vuota. */
export function exerciseBlock(x: ExerciseSpec): string {
  const lines = [
    "Exercise block",
    `Weak point: ${oneLine(x.weakPoint)}`,
    `Category: ${x.category}`,
    `Exercise type: ${x.exerciseType}`,
    `Stage: ${x.stage}`,
    `Items: ${x.items}`,
  ];
  if (x.examples.length > 0) {
    lines.push("Examples from his log:");
    for (const ex of x.examples) lines.push(`- said: "${oneLine(ex.said)}" / target: "${oneLine(ex.target)}"`);
  }
  if (x.modelSentences.length > 0) {
    lines.push("Model sentences:");
    for (const m of x.modelSentences) lines.push(`- ${oneLine(m)}`);
  }
  return lines.join("\n");
}

/** Stream dell'esercizio a voce: prompt stabile in cache, poi profilo di livello e blocco dell'esercizio. */
export function streamExercise(req: ExerciseRequest) {
  const system: Anthropic.Beta.BetaTextBlockParam[] = [
    { type: "text", text: config.exercisePrompt, cache_control: { type: "ephemeral" } },
  ];
  if (req.levelProfile) system.push({ type: "text", text: levelProfileBlock(req.levelProfile) });
  system.push({ type: "text", text: exerciseBlock(req.exercise) });

  return client.beta.messages.stream({
    model: config.dialogModel,
    max_tokens: 1024,
    thinking: { type: "between_tools" },
    output_config: { effort: "low" },
    cache_control: { type: "ephemeral" },
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    system,
    messages: toApiMessages(req.messages),
  });
}
