// Finto servizio Anthropic per provare il proxy senza chiavi: risponde in streaming a /v1/messages.
// Uso: node mock-anthropic.mjs [porta]  e poi il proxy con ANTHROPIC_BASE_URL=http://127.0.0.1:<porta>.
// Con structured outputs genera un'istanza minima dallo schema ricevuto; in esercizio chiude con <end>.
import { createServer } from "node:http";

const port = Number(process.argv[2] ?? 8098);

/** Istanza minima di uno schema JSON: primo valore degli enum, un elemento per array. */
function sample(schema, root = schema) {
  if (schema.$ref) return sample(schema.$ref.split("/").slice(1).reduce((o, k) => o[k], root), root);
  if (schema.enum) return schema.enum[0];
  if (schema.const !== undefined) return schema.const;
  if (schema.anyOf) return sample(schema.anyOf[0], root);
  const type = Array.isArray(schema.type) ? schema.type[0] : schema.type;
  if (type === "object") {
    return Object.fromEntries(Object.entries(schema.properties ?? {}).map(([k, v]) => [k, sample(v, root)]));
  }
  if (type === "array") return [sample(schema.items, root)];
  if (type === "integer") return 0;
  if (type === "number") return 3;
  if (type === "boolean") return true;
  if (type === "null") return null;
  return "sample text";
}

function reply(body) {
  const system = (body.system ?? []).map((b) => b.text ?? "").join("\n");
  const format = body.output_config?.format;
  if (format?.type === "json_schema") return JSON.stringify(sample(format.schema));
  if ((body.tools ?? []).length > 0) {
    return JSON.stringify([1, 2, 3, 4].map((n) => ({ title: `Sample topic ${n}`, summary: "A short summary.", opener: "What do you think about it?" })));
  }
  const userTurns = body.messages.filter((m) => m.role === "user").length;
  if (system.includes("Exercise block")) {
    return userTurns >= 3
      ? "<speed=normal>Well done. That was the last one. <end>"
      : `<speed=slow>Item ${userTurns}. Repeat after me: I've worked here for ten years.`;
  }
  return "<speed=normal>That sounds interesting. Tell me more about your project. What was the hardest part?";
}

createServer((req, res) => {
  let raw = "";
  req.on("data", (c) => (raw += c));
  req.on("end", () => {
    if (req.method !== "POST" || !req.url.startsWith("/v1/messages")) {
      res.writeHead(404, { "content-type": "application/json" }).end('{"type":"error","error":{"type":"not_found_error","message":"mock"}}');
      return;
    }
    const body = JSON.parse(raw);
    const text = reply(body);
    const usage = { input_tokens: 100, output_tokens: 50, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 };
    const message = { id: "msg_mock", type: "message", role: "assistant", model: body.model, content: [], stop_reason: null, stop_sequence: null, usage };
    if (!body.stream) {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ ...message, content: [{ type: "text", text }], stop_reason: "end_turn" }));
      return;
    }
    res.writeHead(200, { "content-type": "text/event-stream" });
    const send = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
    send("message_start", { message });
    send("content_block_start", { index: 0, content_block: { type: "text", text: "" } });
    // Pezzi da 7 caratteri: i tag <speed=...> e <end> arrivano spezzati, come può succedere davvero.
    for (let i = 0; i < text.length; i += 7) send("content_block_delta", { index: 0, delta: { type: "text_delta", text: text.slice(i, i + 7) } });
    send("content_block_stop", { index: 0 });
    send("message_delta", { delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 50 } });
    send("message_stop", {});
    res.end();
  });
}).listen(port, "127.0.0.1", () => console.log(`mock Anthropic su http://127.0.0.1:${port}`));
