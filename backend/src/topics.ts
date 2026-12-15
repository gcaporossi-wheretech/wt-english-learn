import Anthropic from "@anthropic-ai/sdk";
import { config } from "./config.js";

const client = new Anthropic({ apiKey: config.anthropicApiKey });

export interface Topic {
  title: string;
  summary: string;
  opener: string;
  area: string;
  source?: string;
}

const TOPICS_PROMPT = `Find four current news topics from the last few days that would make a good 15-minute English conversation for an Italian CTO of a GIS software company (Esri partner). Use web search.

Pick exactly one topic for each area:
1. "GIS": geospatial, mapping, Earth observation, Esri or the wider location-technology industry.
2. "AI & tech": artificial intelligence or the software industry.
3. "Italy & Europe": a notable story from Italy or the EU (economy, society, policy, culture); avoid divisive party politics.
4. "Light": sport, science, travel, food or culture, something easy to chat about.

Answer with only a JSON array of four objects, no other text, with these keys:
- "area": one of the four area names above
- "title": a short headline in English, at most 10 words
- "summary": two or three plain English sentences (B2 level) with the key facts, so the tutor can discuss it without searching again
- "opener": one open question the tutor can ask to start the conversation
- "source": the name of the main source`;

let cache: { day: string; topics: Topic[] } | null = null;

function today(): string {
  return new Date().toLocaleDateString("en-CA", { timeZone: "Europe/Rome" });
}

function parseTopics(text: string): Topic[] {
  const start = text.indexOf("[");
  const end = text.lastIndexOf("]");
  if (start < 0 || end <= start) throw new Error("Nessun JSON nella risposta");
  const raw = JSON.parse(text.slice(start, end + 1)) as unknown[];
  const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");
  return raw
    .map((t) => {
      const o = (t ?? {}) as Record<string, unknown>;
      return {
        area: str(o.area, 30),
        title: str(o.title, 120),
        summary: str(o.summary, 800),
        opener: str(o.opener, 300),
        source: str(o.source, 80) || undefined,
      };
    })
    .filter((t) => t.title && t.summary)
    .slice(0, 4);
}

/** Argomenti di attualità del giorno, cercati sul web una volta al giorno e tenuti in memoria. */
export async function getTodayTopics(): Promise<Topic[]> {
  const day = today();
  if (cache && cache.day === day && cache.topics.length > 0) return cache.topics;

  const messages: Anthropic.MessageParam[] = [{ role: "user", content: `Today is ${day}.\n\n${TOPICS_PROMPT}` }];
  // Il server di ricerca può mettere in pausa un turno lungo: si riprende fino a tre volte.
  for (let attempt = 0; attempt < 3; attempt++) {
    const stream = client.messages.stream({
      model: config.dialogModel,
      max_tokens: 4000,
      output_config: { effort: "low" },
      tools: [{ type: "web_search_20260318", name: "web_search", max_uses: 5 }],
      messages,
    });
    const msg = await stream.finalMessage();
    if (msg.stop_reason === "pause_turn") {
      messages.push({ role: "assistant", content: msg.content });
      continue;
    }
    if (msg.stop_reason === "refusal") throw new Error("Il modello ha rifiutato la richiesta");
    const text = msg.content
      .filter((b): b is Anthropic.TextBlock => b.type === "text")
      .map((b) => b.text)
      .join("");
    const topics = parseTopics(text);
    cache = { day, topics };
    return topics;
  }
  throw new Error("Ricerca degli argomenti non completata");
}

/** Blocco di system prompt con l'argomento scelto (sta dopo il breakpoint di cache). */
export function topicBlock(t: Topic): string {
  if (t.area === "Own topic") {
    return [
      `Today's conversation topic, chosen by Gianluca: ${t.title}.`,
      t.summary ? `Background: ${t.summary}` : "",
      "Introduce the topic in one short sentence, then ask an open question about it. Stay on the topic unless he wants to change it.",
    ]
      .filter(Boolean)
      .join("\n");
  }
  return [
    `Today's conversation topic, chosen by Gianluca from current news (${t.area}): ${t.title}.`,
    t.summary ? `Background: ${t.summary}` : "",
    t.source ? `Source: ${t.source}.` : "",
    t.opener ? `Suggested opening question: ${t.opener}` : "",
    "Introduce the topic in two short sentences, then ask the opening question. Stay on the topic unless he wants to change it.",
  ]
    .filter(Boolean)
    .join("\n");
}
