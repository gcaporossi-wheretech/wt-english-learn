import type Anthropic from "@anthropic-ai/sdk";
import { client } from "./claude.js";
import { config } from "./config.js";
import { HttpError, toHttpError } from "./errors.js";

export interface StructuredResult {
  data: unknown;
  meta: { model: string; inputTokens: number; cacheReadTokens: number; outputTokens: number; ms: number };
}

/**
 * Una chiamata a Opus con structured outputs, risposta JSON singola (contratti.md §0.1): niente SSE
 * né job, perché App Runner taglia a 120 s. Stream + finalMessage() evita il timeout HTTP dell'SDK;
 * la scadenza vera è quella interna (`deadlineMs`). Le chiamate sono idempotenti: il client può riprovare.
 */
export async function runStructured(opts: {
  evt: "analyze" | "assess";
  system: Anthropic.Beta.BetaTextBlockParam[];
  userText: string;
  schema: Record<string, unknown>;
  maxTokens: number;
  deadlineMs: number;
  allowFast?: boolean;
}): Promise<StructuredResult> {
  const started = Date.now();
  const signal = AbortSignal.timeout(opts.deadlineMs);
  let final: Anthropic.Beta.BetaMessage;
  try {
    const stream = client.beta.messages.stream(
      {
        model: config.analysisModel,
        max_tokens: opts.maxTokens,
        thinking: { type: "adaptive" },
        output_config: { effort: "medium", format: { type: "json_schema", schema: opts.schema } },
        betas: ["server-side-fallback-2026-07-01"],
        fallbacks: "default",
        ...(opts.allowFast && config.analysisFast ? { speed: "fast" as const } : {}),
        system: opts.system,
        messages: [{ role: "user", content: opts.userText }],
      },
      { signal, maxRetries: 1 },
    );
    final = await stream.finalMessage();
  } catch (err) {
    // La scadenza interna arriva come abort: è un 504, non un errore dell'utente.
    const e = signal.aborted ? new HttpError(504, "timeout", "Tempo scaduto: riprova") : toHttpError(err);
    log(opts.evt, started, null, e.code);
    throw e;
  }

  const outcome =
    final.stop_reason === "refusal" ? "refused" : final.stop_reason === "max_tokens" ? "output_truncated" : "ok";
  log(opts.evt, started, final, outcome);
  if (outcome === "refused") throw new HttpError(502, "refused", "Il modello ha rifiutato la richiesta: riprova");
  if (outcome === "output_truncated") {
    throw new HttpError(502, "output_truncated", "Risposta del modello troncata: riprova");
  }

  const text = final.content
    .filter((b): b is Anthropic.Beta.BetaTextBlock => b.type === "text")
    .map((b) => b.text)
    .join("");
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch {
    throw new HttpError(502, "bad_output", "Output del modello non leggibile: riprova");
  }
  const u = final.usage;
  return {
    data,
    meta: {
      model: final.model,
      inputTokens: u.input_tokens,
      cacheReadTokens: u.cache_read_input_tokens ?? 0,
      outputTokens: u.output_tokens,
      ms: Date.now() - started,
    },
  };
}

/** Solo metadati: mai trascrizioni né contenuti dell'utente. */
function log(evt: string, started: number, m: Anthropic.Beta.BetaMessage | null, outcome: string) {
  const u = m?.usage;
  console.log(
    JSON.stringify({
      evt,
      model: m?.model ?? config.analysisModel,
      ms: Date.now() - started,
      input: u?.input_tokens,
      cacheRead: u?.cache_read_input_tokens,
      cacheWrite: u?.cache_creation_input_tokens,
      output: u?.output_tokens,
      outcome,
    }),
  );
}
