import { timingSafeEqual } from "node:crypto";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { serve } from "@hono/node-server";
import { serveStatic } from "@hono/node-server/serve-static";
import Anthropic from "@anthropic-ai/sdk";
import { Hono, type MiddlewareHandler } from "hono";
import { streamSSE } from "hono/streaming";
import { config } from "./config.js";
import { streamTutorReply, validateChatRequest } from "./tutor.js";
import { SPEEDS, SpeedTagFilter, type Speed } from "./speed.js";
import { synthesize, ttsEnabled } from "./tts.js";
import { issueSpeechToken, speechEnabled } from "./speech.js";
import { getTodayTopics } from "./topics.js";

const app = new Hono();

function sameSecret(a: string, b: string): boolean {
  const ab = Buffer.from(a);
  const bb = Buffer.from(b);
  return ab.length === bb.length && timingSafeEqual(ab, bb);
}

const auth: MiddlewareHandler = async (c, next) => {
  const header = c.req.header("Authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  if (!token || !sameSecret(token, config.appToken)) {
    return c.json({ error: "Non autorizzato" }, 401);
  }
  await next();
};

// Rate limit in memoria: basta per un'istanza singola e un solo utente.
const hits: number[] = [];
const rateLimit: MiddlewareHandler = async (c, next) => {
  const now = Date.now();
  while (hits.length > 0 && now - hits[0] > 60_000) hits.shift();
  if (hits.length >= config.rateLimitPerMinute) {
    return c.json({ error: "Troppe richieste, riprova tra un minuto" }, 429);
  }
  hits.push(now);
  await next();
};

app.get("/health", (c) =>
  c.json({ ok: true, model: config.dialogModel, tts: ttsEnabled() ? config.ttsProvider : null, pronunciation: speechEnabled() }),
);

app.use("/api/*", auth, rateLimit);

app.post("/api/chat", async (c) => {
  let req;
  try {
    req = validateChatRequest(await c.req.json());
  } catch (err) {
    return c.json({ error: (err as Error).message }, 400);
  }

  return streamSSE(c, async (sse) => {
    const started = Date.now();
    const stream = streamTutorReply(req);
    sse.onAbort(() => stream.abort());
    let firstTokenMs: number | null = null;
    const speedFilter = new SpeedTagFilter();
    let speedSent = false;
    const emitText = async (text: string) => {
      if (speedFilter.speed && !speedSent) {
        speedSent = true;
        await sse.writeSSE({ data: JSON.stringify({ type: "speed", value: speedFilter.speed }) });
      }
      if (text) await sse.writeSSE({ data: JSON.stringify({ type: "text", text }) });
    };
    try {
      for await (const event of stream) {
        if (event.type === "content_block_delta" && event.delta.type === "text_delta") {
          firstTokenMs ??= Date.now() - started;
          await emitText(speedFilter.push(event.delta.text));
        }
      }
      await emitText(speedFilter.flush());
      const final = await stream.finalMessage();
      if (final.stop_reason === "refusal") {
        await sse.writeSSE({ data: JSON.stringify({ type: "error", error: "Il modello ha rifiutato la risposta" }) });
        return;
      }
      const u = final.usage;
      console.log(
        JSON.stringify({
          evt: "chat",
          model: final.model,
          firstTokenMs,
          totalMs: Date.now() - started,
          input: u.input_tokens,
          cacheRead: u.cache_read_input_tokens,
          cacheWrite: u.cache_creation_input_tokens,
          output: u.output_tokens,
        }),
      );
      await sse.writeSSE({
        data: JSON.stringify({ type: "done", stopReason: final.stop_reason, firstTokenMs }),
      });
    } catch (err) {
      const message =
        err instanceof Anthropic.RateLimitError
          ? "Limite di richieste Anthropic raggiunto"
          : err instanceof Anthropic.APIError
            ? `Errore API Anthropic (${err.status ?? "rete"})`
            : "Errore interno";
      console.error("chat error", err);
      await sse.writeSSE({ data: JSON.stringify({ type: "error", error: message }) });
    }
  });
});

app.get("/api/topics", async (c) => {
  try {
    return c.json({ topics: await getTodayTopics() });
  } catch (err) {
    console.error("topics error", err);
    return c.json({ error: "Argomenti di attualità non disponibili" }, 502);
  }
});

app.get("/api/speech-token", async (c) => {
  if (!speechEnabled()) return c.json({ error: "Azure Speech non configurato" }, 501);
  try {
    return c.json(await issueSpeechToken());
  } catch (err) {
    console.error("speech token error", err);
    return c.json({ error: "Token Azure Speech non disponibile" }, 502);
  }
});

app.post("/api/tts", async (c) => {
  if (!ttsEnabled()) return c.json({ error: "TTS non configurato" }, 501);
  const body = (await c.req.json().catch(() => ({}))) as { text?: unknown; speed?: unknown };
  if (typeof body.text !== "string") return c.json({ error: "text mancante" }, 400);
  const speed: Speed = SPEEDS.includes(body.speed as Speed) ? (body.speed as Speed) : "normal";
  try {
    const upstream = await synthesize(body.text, speed);
    if (!upstream.ok || !upstream.body) {
      console.error("tts error", upstream.status, await upstream.text().catch(() => ""));
      return c.json({ error: "Errore TTS" }, 502);
    }
    return new Response(upstream.body, {
      headers: { "Content-Type": "audio/mpeg", "Cache-Control": "no-store" },
    });
  } catch (err) {
    return c.json({ error: (err as Error).message }, 400);
  }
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
