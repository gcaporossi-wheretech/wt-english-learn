import Anthropic from "@anthropic-ai/sdk";
import { config } from "./config.js";
import { topicBlock, type Topic } from "./topics.js";

const client = new Anthropic({ apiKey: config.anthropicApiKey });

export interface PronunciationWord {
  word: string;
  accuracy: number;
  error?: string;
  phonemes?: { p: string; score: number }[];
}

/** Misure di Azure Pronunciation Assessment per un turno parlato (punteggi 0-100). */
export interface Pronunciation {
  overall: number;
  accuracy: number;
  fluency: number;
  prosody?: number;
  words: PronunciationWord[];
  prosodyIssues: string[];
}

export interface ChatTurn {
  role: "user" | "assistant";
  content: string;
  pronunciation?: Pronunciation;
}

export interface ChatRequest {
  messages: ChatTurn[];
  weakPoints?: string[];
  topic?: Topic;
}

const MAX_TURNS = 200;
const MAX_CHARS_PER_TURN = 4000;

export function validateChatRequest(body: unknown): ChatRequest {
  if (!body || typeof body !== "object") throw new Error("Body JSON mancante");
  const { messages, weakPoints, topic } = body as Record<string, unknown>;
  if (!Array.isArray(messages) || messages.length === 0 || messages.length > MAX_TURNS) {
    throw new Error("messages deve essere un array non vuoto");
  }
  const turns: ChatTurn[] = messages.map((m, i) => {
    const { role, content } = (m ?? {}) as Record<string, unknown>;
    if ((role !== "user" && role !== "assistant") || typeof content !== "string") {
      throw new Error(`messages[${i}] non valido`);
    }
    if (content.length === 0 || content.length > MAX_CHARS_PER_TURN) {
      throw new Error(`messages[${i}] vuoto o troppo lungo`);
    }
    const turn: ChatTurn = { role, content };
    if (role === "user") {
      const p = parsePronunciation((m as Record<string, unknown>).pronunciation);
      if (p) turn.pronunciation = p;
    }
    return turn;
  });
  if (turns[0].role !== "user" || turns[turns.length - 1].role !== "user") {
    throw new Error("La conversazione deve iniziare e finire con un turno dell'utente");
  }
  const points = Array.isArray(weakPoints)
    ? weakPoints.filter((p): p is string => typeof p === "string").slice(0, 5)
    : [];
  return { messages: turns, weakPoints: points, topic: parseTopic(topic) };
}

function parseTopic(raw: unknown): Topic | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const o = raw as Record<string, unknown>;
  const str = (v: unknown, max: number) => (typeof v === "string" ? v.slice(0, max) : "");
  const t = {
    area: str(o.area, 30),
    title: str(o.title, 120),
    summary: str(o.summary, 800),
    opener: str(o.opener, 300),
    source: str(o.source, 80) || undefined,
  };
  return t.title && t.summary ? t : undefined;
}

const score = (v: unknown): number | undefined =>
  typeof v === "number" && Number.isFinite(v) ? Math.max(0, Math.min(100, Math.round(v))) : undefined;
const shortText = (v: unknown, max: number): string | undefined =>
  typeof v === "string" && v.length > 0 ? v.slice(0, max) : undefined;

function parsePronunciation(raw: unknown): Pronunciation | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const r = raw as Record<string, unknown>;
  const overall = score(r.overall);
  const accuracy = score(r.accuracy);
  const fluency = score(r.fluency);
  if (overall === undefined || accuracy === undefined || fluency === undefined) return undefined;
  const words: PronunciationWord[] = (Array.isArray(r.words) ? r.words : []).slice(0, 8).flatMap((w) => {
    const o = (w ?? {}) as Record<string, unknown>;
    const word = shortText(o.word, 40);
    const acc = score(o.accuracy);
    if (!word || acc === undefined) return [];
    const phonemes = (Array.isArray(o.phonemes) ? o.phonemes : []).slice(0, 4).flatMap((ph) => {
      const q = (ph ?? {}) as Record<string, unknown>;
      const p = shortText(q.p, 8);
      const sc = score(q.score);
      return p && sc !== undefined ? [{ p, score: sc }] : [];
    });
    return [{ word, accuracy: acc, error: shortText(o.error, 20), phonemes }];
  });
  const prosodyIssues = (Array.isArray(r.prosodyIssues) ? r.prosodyIssues : [])
    .flatMap((x) => (shortText(x, 60) ? [shortText(x, 60)!] : []))
    .slice(0, 5);
  return { overall, accuracy, fluency, prosody: score(r.prosody), words, prosodyIssues };
}

/**
 * Trasforma le misure di pronuncia in una nota testuale per il tutor.
 * Deterministica: lo stesso turno produce sempre lo stesso testo, così la storia resta in cache.
 */
export function formatPronunciationNote(p: Pronunciation): string {
  const parts = [
    `overall ${p.overall}`,
    `accuracy ${p.accuracy}`,
    `fluency ${p.fluency}`,
    ...(p.prosody !== undefined ? [`prosody ${p.prosody}`] : []),
  ];
  const words = p.words.map((w) => {
    const ph = w.phonemes && w.phonemes.length > 0
      ? ` weak sounds ${w.phonemes.map((x) => `/${x.p}/ ${x.score}`).join(", ")}`
      : "";
    return `"${w.word}" ${w.accuracy}${w.error && w.error !== "None" ? ` ${w.error}` : ""}${ph}`;
  });
  let note = `[Pronunciation measurement of this turn, 0-100: ${parts.join(", ")}.`;
  if (words.length > 0) note += ` Weakest words: ${words.join("; ")}.`;
  if (p.prosodyIssues.length > 0) note += ` Prosody: ${p.prosodyIssues.join("; ")}.`;
  return `${note}]`;
}

function toApiMessages(turns: ChatTurn[]): Anthropic.Beta.BetaMessageParam[] {
  return turns.map((t) => ({
    role: t.role,
    content: t.pronunciation ? `${t.content}\n\n${formatPronunciationNote(t.pronunciation)}` : t.content,
  }));
}

/**
 * Avvia lo stream del tutor. Il system prompt è stabile e in cache;
 * i punti deboli (variabili) stanno in un secondo blocco dopo il breakpoint.
 * La storia della conversazione viene messa in cache con il caching automatico.
 */
export function streamTutorReply(req: ChatRequest) {
  const system: Anthropic.Beta.BetaTextBlockParam[] = [
    { type: "text", text: config.tutorPrompt, cache_control: { type: "ephemeral" } },
  ];
  if (req.weakPoints && req.weakPoints.length > 0) {
    system.push({
      type: "text",
      text: `Active weak points for today's opening drills: ${req.weakPoints.join("; ")}.`,
    });
  }
  if (req.topic) system.push({ type: "text", text: topicBlock(req.topic) });

  return client.beta.messages.stream({
    model: config.dialogModel,
    // Turni parlati brevi: 2-4 frasi, riepilogo finale sotto le 250 parole.
    max_tokens: 2048,
    // Niente ragionamento: per il parlato conta la latenza alla prima sillaba.
    thinking: { type: "between_tools" },
    output_config: { effort: "low" },
    cache_control: { type: "ephemeral" },
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    system,
    messages: toApiMessages(req.messages),
  });
}
