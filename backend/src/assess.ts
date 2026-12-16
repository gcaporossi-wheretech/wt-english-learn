import type Anthropic from "@anthropic-ai/sdk";
import { config } from "./config.js";
import { forms, profileSchema, type Form } from "./data.js";
import { HttpError, badRequest } from "./errors.js";
import { clampProfile, normalizeModelOutput } from "./normalize.js";
import { runStructured } from "./opus.js";
import { describeMeasures, parsePronunciation, type Pronunciation } from "./tutor.js";

/** Da incrementare a ogni modifica di assessment-rubric.md, assessment-tables.md o dello schema del profilo. */
export const RUBRIC_VERSION = "2";
export const PROMPT_VERSION = { assessment: "assessment@2" };

const MAX_SPEAKING_CHARS = 4000;
const MAX_LISTENING_OPEN_CHARS = 2000;
const MAX_GRAMMAR_CHARS = 1000;

interface ClosedAnswer { id: string; chosen: "A" | "B" | "C" | null; correct: boolean }
export interface AssessRequest {
  form: Form;
  kind: "baseline" | "periodic";
  reading?: Map<string, Pronunciation | undefined>;
  speaking?: Map<string, { durationSeconds: number; transcript: string; pronunciation?: Pronunciation }>;
  listening?: Map<string, { closed: ClosedAnswer[]; openTranscript: string; replayed: boolean | undefined }>;
  grammar?: Map<string, string>;
  computed?: Record<string, unknown>;
}

const rec = (v: unknown, what: string): Record<string, unknown> => {
  if (!v || typeof v !== "object" || Array.isArray(v)) throw badRequest(`${what} deve essere un oggetto`);
  return v as Record<string, unknown>;
};
const list = (v: unknown, what: string): unknown[] => {
  if (!Array.isArray(v)) throw badRequest(`${what} deve essere un array`);
  return v;
};
const num = (v: unknown, what: string): number => {
  if (typeof v !== "number" || !Number.isFinite(v)) throw badRequest(`${what} deve essere un numero`);
  return v;
};
const text = (v: unknown, what: string, max: number): string => {
  if (typeof v !== "string") throw badRequest(`${what} deve essere una stringa`);
  if (v.length > max) throw badRequest(`${what} supera ${max} caratteri`);
  return v;
};

/** Mappa per id, scartando gli id che non appartengono alla forma (400). */
function byId<T>(items: unknown[], what: string, allowed: ReadonlySet<string>, make: (o: Record<string, unknown>, label: string) => T) {
  const out = new Map<string, T>();
  items.forEach((x, i) => {
    const o = rec(x, `${what}[${i}]`);
    if (typeof o.id !== "string" || !allowed.has(o.id)) throw badRequest(`${what}[${i}].id non appartiene alla forma`);
    out.set(o.id, make(o, `${what}[${i}]`));
  });
  return out;
}

export function validateAssessRequest(body: unknown): AssessRequest {
  const b = rec(body, "Il corpo");
  if (typeof b.formId !== "string") throw badRequest("formId mancante");
  const loaded = forms.get(b.formId);
  if (!loaded) throw new HttpError(404, "not_found", `Forma del test sconosciuta: ${b.formId.slice(0, 40)}`);
  const form = loaded.form;
  if (b.kind !== "baseline" && b.kind !== "periodic") throw badRequest("kind deve essere baseline o periodic");
  const req: AssessRequest = { form, kind: b.kind };

  const ids = (xs: { id: string }[]) => new Set(xs.map((x) => x.id));
  if (b.reading != null) {
    const items = list(rec(b.reading, "reading").items, "reading.items");
    req.reading = byId(items, "reading.items", ids([...form.reading.sentences, form.reading.paragraph]), (o) =>
      o.pronunciation == null ? undefined : parsePronunciation(o.pronunciation),
    );
  }
  if (b.speaking != null) {
    const tasks = list(rec(b.speaking, "speaking").tasks, "speaking.tasks");
    req.speaking = byId(tasks, "speaking.tasks", ids(form.speaking.tasks), (o, l) => ({
      durationSeconds: num(o.durationSeconds, `${l}.durationSeconds`),
      transcript: text(o.transcript ?? "", `${l}.transcript`, MAX_SPEAKING_CHARS),
      pronunciation: o.pronunciation == null ? undefined : parsePronunciation(o.pronunciation),
    }));
  }
  if (b.listening != null) {
    const passages = list(rec(b.listening, "listening").passages, "listening.passages");
    req.listening = byId(passages, "listening.passages", ids(form.listening.passages), (o, l) => {
      const passage = form.listening.passages.find((p) => p.id === o.id)!;
      const qids = ids(passage.questions);
      const closed = [...byId(list(o.closed ?? [], `${l}.closed`), `${l}.closed`, qids, (q, ql) => {
        if (q.chosen !== null && q.chosen !== "A" && q.chosen !== "B" && q.chosen !== "C") {
          throw badRequest(`${ql}.chosen deve essere A, B, C o null`);
        }
        if (typeof q.correct !== "boolean") throw badRequest(`${ql}.correct deve essere booleano`);
        return { id: q.id as string, chosen: q.chosen as ClosedAnswer["chosen"], correct: q.correct };
      }).values()];
      // `replayed` è facoltativo (client precedenti alla v2 non lo mandano): true = ha riascoltato il brano una volta.
      if (o.replayed != null && typeof o.replayed !== "boolean") throw badRequest(`${l}.replayed deve essere booleano`);
      return {
        closed,
        openTranscript: text(o.openTranscript ?? "", `${l}.openTranscript`, MAX_LISTENING_OPEN_CHARS),
        replayed: typeof o.replayed === "boolean" ? o.replayed : undefined,
      };
    });
  }
  if (b.grammar != null) {
    const items = list(rec(b.grammar, "grammar").items, "grammar.items");
    req.grammar = byId(items, "grammar.items", ids(form.grammar.items), (o, l) =>
      text(o.transcript ?? "", `${l}.transcript`, MAX_GRAMMAR_CHARS),
    );
  }
  if (b.computed != null) {
    const c = rec(b.computed, "computed");
    const out: Record<string, unknown> = {};
    if (c.pronunciation != null) {
      const p = rec(c.pronunciation, "computed.pronunciation");
      out.pronunciation = {
        index: num(p.index, "computed.pronunciation.index"),
        level: text(p.level, "computed.pronunciation.level", 4),
        // Una delle due parti può mancare se Azure non ha dato misure per quella sezione.
        reading: p.reading == null ? undefined : num(p.reading, "computed.pronunciation.reading"),
        speaking: p.speaking == null ? undefined : num(p.speaking, "computed.pronunciation.speaking"),
      };
    }
    if (c.azureFluency != null) {
      const f = rec(c.azureFluency, "computed.azureFluency");
      out.azureFluency = { score: num(f.score, "computed.azureFluency.score"), level: text(f.level, "computed.azureFluency.level", 4) };
    }
    if (c.listening != null) {
      const l = rec(c.listening, "computed.listening");
      const closed = list(l.closedCorrect, "computed.listening.closedCorrect");
      if (closed.length > 10) throw badRequest("computed.listening.closedCorrect: troppi elementi");
      out.listening = {
        weightedClosed: num(l.weightedClosed, "computed.listening.weightedClosed"),
        level: text(l.level, "computed.listening.level", 4),
        closedCorrect: closed.map((n, i) => num(n, `computed.listening.closedCorrect[${i}]`)),
      };
    }
    req.computed = out;
  }
  return req;
}

const wordCount = (s: string) => s.split(/\s+/).filter(Boolean).length;
const measures = (p: Pronunciation | undefined) => (p ? describeMeasures(p, true) : "no measurement");

/** Messaggio per Opus (contratti.md §7.2). Formato non critico per la cache: una chiamata per test. */
export function buildAssessMessage(req: AssessRequest): string {
  const { form } = req;
  const out: string[] = [`Test info:\nForm: ${form.formId}, version ${form.version}\nKind: ${req.kind}`];

  if (!req.reading) out.push("Section 1, reading aloud: not available");
  else {
    const lines = ["Section 1, reading aloud:"];
    for (const s of [...form.reading.sentences, form.reading.paragraph]) {
      if (!req.reading.has(s.id)) continue;
      lines.push(`- ${s.id}\n  Reference text: ${s.text}\n  Targets: ${s.targets.join(", ")}\n  Measures: ${measures(req.reading.get(s.id))}`);
    }
    out.push(lines.join("\n"));
  }

  if (!req.speaking) out.push("Section 2, spontaneous speaking: not available");
  else {
    const lines = ["Section 2, spontaneous speaking:"];
    for (const t of form.speaking.tasks) {
      const a = req.speaking.get(t.id);
      if (!a) continue;
      const n = wordCount(a.transcript);
      lines.push(
        `- ${t.id} (${t.type})\n  Prompt: ${t.prompt}\n  Criteria: ${t.criteria.join(", ")}\n  Duration: ${a.durationSeconds.toFixed(1)} s\n` +
          `  Word count: ${n}${n < 25 ? " (below 25: insufficient according to the rubric)" : ""}\n  Transcript: ${a.transcript || "(empty)"}\n  Measures: ${measures(a.pronunciation)}`,
      );
    }
    out.push(lines.join("\n"));
  }

  if (!req.listening) out.push("Section 3, listening: not available");
  else {
    const lines = ["Section 3, listening:"];
    for (const p of form.listening.passages) {
      const a = req.listening.get(p.id);
      if (!a) continue;
      lines.push(`- ${p.id} (${p.kind}, target ${p.targetLevel}, accent ${p.accent}, speed ${p.speed}${a.replayed === undefined ? "" : a.replayed ? ", replayed once before answering" : ", heard once"})`);
      for (const q of p.questions) {
        const c = a.closed.find((x) => x.id === q.id);
        lines.push(`  Closed ${q.id}: ${c ? `chose ${c.chosen ?? "no answer (don't know, or unclear)"}, ${c.correct ? "correct" : "wrong"}` : "not answered"}`);
      }
      lines.push(`  Open question ${p.open.id}: ${p.open.text}\n  Criteria: ${p.open.criteria.join(" | ")}\n  Answer transcript: ${a.openTranscript || "(empty)"}`);
    }
    out.push(lines.join("\n"));
  }

  if (!req.grammar) out.push("Section 4, grammar and vocabulary: not available");
  else {
    const lines = ["Section 4, grammar and vocabulary:"];
    for (const it of form.grammar.items) {
      if (!req.grammar.has(it.id)) continue;
      lines.push(
        `- ${it.id} (${it.type}, ${it.category})\n  Prompt: ${it.prompt}\n  Expected: ${it.expected}\n  Accepted: ${it.accept.join(" | ") || "(none)"}\n  Typical error: ${it.typicalError}\n  Answer transcript: ${req.grammar.get(it.id) || "(empty)"}`,
      );
    }
    out.push(lines.join("\n"));
  }

  if (req.computed && Object.keys(req.computed).length > 0) {
    const c = req.computed as {
      pronunciation?: { index: number; level: string; reading?: number; speaking?: number };
      azureFluency?: { score: number; level: string };
      listening?: { weightedClosed: number; level: string; closedCorrect: number[] };
    };
    const lines = ["Computed by the app:"];
    if (c.pronunciation) {
      const part = (v?: number) => (v == null ? "not available" : String(v));
      lines.push(`Pronunciation index ${c.pronunciation.index} (reading ${part(c.pronunciation.reading)}, speaking ${part(c.pronunciation.speaking)}), level ${c.pronunciation.level}`);
    }
    if (c.azureFluency) lines.push(`Automatic fluency score ${c.azureFluency.score}, level ${c.azureFluency.level}`);
    if (c.listening) {
      lines.push(`Listening, weighted closed percentage W ${c.listening.weightedClosed}, level ${c.listening.level}; closed answers correct per passage: ${c.listening.closedCorrect.join(", ")}`);
    }
    out.push(lines.join("\n"));
  }
  return out.join("\n\n");
}

export async function assessTest(req: AssessRequest) {
  const { form } = req;
  // Rubrica e tabelle sono statiche: entrambe in cache, il messaggio utente è l'unica parte variabile.
  const system: Anthropic.Beta.BetaTextBlockParam[] = [
    { type: "text", text: config.rubricPrompt, cache_control: { type: "ephemeral" } },
    { type: "text", text: config.tablesPrompt, cache_control: { type: "ephemeral" } },
  ];
  const { data, meta } = await runStructured({
    evt: "assess",
    system,
    userText: buildAssessMessage(req),
    schema: profileSchema,
    maxTokens: 12000,
    deadlineMs: 105_000,
    allowFast: true,
  });
  const profile = clampProfile(normalizeModelOutput(data), {
    taskIds: new Set(form.speaking.tasks.map((t) => t.id)),
    itemIds: new Set(form.grammar.items.map((i) => i.id)),
    passageIds: new Set(form.listening.passages.map((p) => p.id)),
  });
  return {
    profile,
    meta: {
      model: meta.model,
      rubricVersion: RUBRIC_VERSION,
      promptVersion: PROMPT_VERSION.assessment,
      formId: form.formId,
      formVersion: form.version,
      inputTokens: meta.inputTokens,
      cacheReadTokens: meta.cacheReadTokens,
      outputTokens: meta.outputTokens,
      ms: meta.ms,
    },
  };
}
