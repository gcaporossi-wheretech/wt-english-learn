import { timingSafeEqual } from "node:crypto";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { serve } from "@hono/node-server";
import { serveStatic } from "@hono/node-server/serve-static";
import { Hono, type Context, type MiddlewareHandler } from "hono";
import { bodyLimit } from "hono/body-limit";
import { streamSSE } from "hono/streaming";
import type { ContentfulStatusCode } from "hono/utils/http-status";
import { analyzeSession, validateAnalyzeRequest } from "./analyze.js";
import { assessTest, validateAssessRequest } from "./assess.js";
import { config } from "./config.js";
import { forms, taxonomyText, voices } from "./data.js";
import { HttpError, badRequest, toHttpError } from "./errors.js";
import { streamExercise, validateExerciseRequest } from "./exercise.js";
import { issueSpeechToken, speechEnabled } from "./speech.js";
import { SPEEDS, type Speed } from "./speed.js";
import { TagFilter } from "./tags.js";
import { getTodayTopics } from "./topics.js";
import { MAX_TTS_CHARS_LIMIT, synthesize, ttsEnabled } from "./tts.js";
import { streamTutorReply, validateChatRequest } from "./tutor.js";

const app = new Hono();

const jsonError = (c: Context, e: HttpError) => c.json({ error: e.message, code: e.code }, e.status as ContentfulStatusCode);

app.onError((err, c) => {
  const e = toHttpError(err);
  if (e.status >= 500) console.error("error", err);
  return jsonError(c, e);
});

function sameSecret(a: string, b: string): boolean {
  const ab = Buffer.from(a);
  const bb = Buffer.from(b);
  return ab.length === bb.length && timingSafeEqual(ab, bb);
}

const auth: MiddlewareHandler = async (c, next) => {
  const header = c.req.header("Authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  if (!token || !sameSecret(token, config.appToken)) throw new HttpError(401, "unauthorized", "Non autorizzato");
  await next();
};

// Rate limit in memoria: basta per un'istanza singola e un solo utente.
function limiter(limit: number): MiddlewareHandler {
  const hits: number[] = [];
  return async (c, next) => {
    const now = Date.now();
    while (hits.length > 0 && now - hits[0] > 60_000) hits.shift();
    if (hits.length >= limit) {
      c.header("Retry-After", "60");
      throw new HttpError(429, "rate_limited", "Troppe richieste, riprova tra un minuto");
    }
    hits.push(now);
    await next();
  };
}

const postBodyLimit = bodyLimit({
  maxSize: 512 * 1024,
  onError: (c) => jsonError(c, new HttpError(413, "payload_too_large", "Corpo della richiesta oltre 512 KB")),
});

async function readJson(c: Context): Promise<unknown> {
  try {
    return await c.req.json();
  } catch {
    throw badRequest("Body JSON mancante o non valido");
  }
}

app.get("/health", (c) =>
  c.json({ ok: true, model: config.dialogModel, tts: ttsEnabled() ? config.ttsProvider : null, pronunciation: speechEnabled() }),
);

app.use("/api/*", auth, limiter(config.rateLimitPerMinute));
// Analisi e test chiamano Opus: tetto più basso, a parte.
app.use("/api/analyze", limiter(config.heavyLimitPerMinute));
app.use("/api/assess", limiter(config.heavyLimitPerMinute));
app.use("/api/*", (c, next) => (c.req.method === "POST" ? postBodyLimit(c, next) : next()));

app.get("/api/ping", (c) =>
  c.json({
    ok: true,
    dialogModel: config.dialogModel,
    analysisModel: config.analysisModel,
    tts: ttsEnabled() ? config.ttsProvider : null,
    pronunciation: speechEnabled(),
    // `voice` di /api/tts è utilizzabile solo con Azure configurato.
    ttsVoices: ttsEnabled() && config.ttsProvider === "azure",
  }),
);

/**
 * Stream SSE di dialogo ed esercizio: `speed` prima del testo, `text*`, poi `end` (solo esercizio),
 * infine `done`. I tag <speed=...> e <end> non arrivano mai al testo inoltrato.
 */
function replyStream(c: Context, start: () => ReturnType<typeof streamTutorReply>, evt: "chat" | "exercise") {
  return streamSSE(c, async (sse) => {
    const started = Date.now();
    const stream = start();
    sse.onAbort(() => stream.abort());
    let firstTokenMs: number | null = null;
    const tags = new TagFilter();
    let speedSent = false;
    const send = (payload: object) => sse.writeSSE({ data: JSON.stringify(payload) });
    const emitText = async (text: string) => {
      if (tags.speed && !speedSent) {
        speedSent = true;
        await send({ type: "speed", value: tags.speed });
      }
      if (text) await send({ type: "text", text });
    };
    try {
      for await (const event of stream) {
        if (event.type === "content_block_delta" && event.delta.type === "text_delta") {
          firstTokenMs ??= Date.now() - started;
          await emitText(tags.push(event.delta.text));
        }
      }
      await emitText(tags.flush());
      const final = await stream.finalMessage();
      if (final.stop_reason === "refusal") {
        await send({ type: "error", error: "Il modello ha rifiutato la risposta", code: "refused" });
        return;
      }
      const u = final.usage;
      console.log(
        JSON.stringify({
          evt,
          model: final.model,
          firstTokenMs,
          totalMs: Date.now() - started,
          input: u.input_tokens,
          cacheRead: u.cache_read_input_tokens,
          cacheWrite: u.cache_creation_input_tokens,
          output: u.output_tokens,
        }),
      );
      // Sulla chat il tag <end> si toglie comunque, ma l'evento non si emette.
      if (evt === "exercise" && tags.ended) await send({ type: "end" });
      await send({ type: "done", stopReason: final.stop_reason, firstTokenMs });
    } catch (err) {
      console.error(`${evt} error`, err);
      const e = toHttpError(err);
      await send({ type: "error", error: e.message, code: e.code });
    }
  });
}

app.post("/api/chat", async (c) => {
  const req = validateChatRequest(await readJson(c));
  return replyStream(c, () => streamTutorReply(req), "chat");
});

app.post("/api/exercise", async (c) => {
  const req = validateExerciseRequest(await readJson(c));
  return replyStream(c, () => streamExercise(req), "exercise");
});

app.post("/api/analyze", async (c) => c.json(await analyzeSession(validateAnalyzeRequest(await readJson(c)))));

app.post("/api/assess", async (c) => c.json(await assessTest(validateAssessRequest(await readJson(c)))));

app.get("/api/assessment/forms", (c) =>
  c.json({
    forms: [...forms.values()].map(({ form }) => ({ formId: form.formId, version: form.version, purpose: form.purpose })),
    voices,
  }),
);

app.get("/api/assessment/forms/:formId", (c) => {
  const formId = c.req.param("formId");
  const loaded = /^form-\d{2}$/.test(formId) ? forms.get(formId) : undefined;
  if (!loaded) throw new HttpError(404, "not_found", "Forma del test non trovata");
  const headers = { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-cache", ETag: loaded.etag };
  if (c.req.header("If-None-Match") === loaded.etag) return c.body(null, 304, headers);
  return c.body(loaded.text, 200, headers);
});

app.get("/api/taxonomy", (c) =>
  c.body(taxonomyText, 200, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-cache" }),
);

app.get("/api/topics", async (c) => {
  try {
    return c.json({ topics: await getTodayTopics() });
  } catch (err) {
    console.error("topics error", err);
    throw new HttpError(502, "upstream_error", "Argomenti di attualità non disponibili");
  }
});

app.get("/api/speech-token", async (c) => {
  if (!speechEnabled()) throw new HttpError(501, "not_configured", "Azure Speech non configurato");
  try {
    return c.json(await issueSpeechToken());
  } catch (err) {
    console.error("speech token error", err);
    throw new HttpError(502, "upstream_error", "Token Azure Speech non disponibile");
  }
});

app.post("/api/tts", async (c) => {
  const body = (await readJson(c)) as { text?: unknown; speed?: unknown; voice?: unknown } | null;
  if (!body || typeof body !== "object") throw badRequest("Body JSON mancante");
  if (typeof body.text !== "string" || body.text.length === 0 || body.text.length > MAX_TTS_CHARS_LIMIT) {
    throw badRequest(`text deve essere una stringa da 1 a ${MAX_TTS_CHARS_LIMIT} caratteri`);
  }
  if (body.speed !== undefined && !SPEEDS.includes(body.speed as Speed)) throw badRequest("speed deve essere slow, normal o fast");
  let voice: string | undefined;
  if (body.voice !== undefined && body.voice !== null) {
    if (typeof body.voice !== "string") throw badRequest("voice deve essere una stringa");
    if (config.ttsProvider !== "azure") {
      throw new HttpError(501, "voice_not_supported", "La scelta della voce richiede TTS_PROVIDER=azure");
    }
    if (!voices.includes(body.voice) && body.voice !== config.azureTtsVoice) {
      throw new HttpError(400, "invalid_voice", "Voce non ammessa");
    }
    voice = body.voice;
  }
  if (!ttsEnabled()) throw new HttpError(501, "not_configured", "TTS non configurato");
  const speed: Speed = (body.speed as Speed | undefined) ?? "normal";
  const upstream = await synthesize(body.text, speed, voice).catch((err) => {
    console.error("tts error", err);
    return null;
  });
  if (!upstream || !upstream.ok || !upstream.body) {
    if (upstream) console.error("tts error", upstream.status);
    throw new HttpError(502, "upstream_error", "Errore TTS");
  }
  return new Response(upstream.body, { headers: { "Content-Type": "audio/mpeg", "Cache-Control": "no-store" } });
});

// SDK Azure Speech per il browser servito dal proxy (niente CDN esterni).
const require = createRequire(import.meta.url);
const speechSdkBundle = readFileSync(
  require.resolve("microsoft-cognitiveservices-speech-sdk/distrib/browser/microsoft.cognitiveservices.speech.sdk.bundle-min.js"),
);
app.get("/vendor/speech-sdk.js", (c) =>
  c.body(speechSdkBundle, 200, {
    "Content-Type": "text/javascript; charset=utf-8",
    "Cache-Control": "public, max-age=604800",
  }),
);

// La PWA è servita dallo stesso processo: stessa origine, niente CORS.
app.use("/*", serveStatic({ root: config.webDir }));

serve({ fetch: app.fetch, port: config.port }, (info) => {
  console.log(`Tutor proxy in ascolto su http://localhost:${info.port}`);
});
