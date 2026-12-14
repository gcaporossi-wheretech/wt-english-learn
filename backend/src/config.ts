import { readFileSync } from "node:fs";
import { resolve } from "node:path";

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Variabile d'ambiente mancante: ${name}`);
  return value;
}

const repoRoot = resolve(import.meta.dirname, "..", "..");

export const config = {
  port: Number(process.env.PORT ?? 8080),
  // Le chiavi arrivano da Secrets Manager (o da .env in locale), mai dal client.
  anthropicApiKey: required("ANTHROPIC_API_KEY"),
  // TTS: "azure" (predefinito: stessa risorsa Azure Speech di riconoscimento e pronuncia),
  // "elevenlabs" o "openai" come alternative se la voce Azure risulta troppo artificiale.
  ttsProvider: (process.env.TTS_PROVIDER ?? "azure") as "azure" | "elevenlabs" | "openai",
  // Voce neurale Azure; inglese americano, come il riconoscimento (la prosodia si valuta solo in en-US).
  azureTtsVoice: process.env.AZURE_TTS_VOICE ?? "en-US-AvaMultilingualNeural",
  openaiApiKey: process.env.OPENAI_API_KEY ?? "",
  elevenlabsApiKey: process.env.ELEVENLABS_API_KEY ?? "",
  elevenlabsVoiceId: process.env.ELEVENLABS_VOICE_ID ?? "",
  elevenlabsModel: process.env.ELEVENLABS_MODEL ?? "eleven_flash_v2_5",
  // Azure Speech: riconoscimento e valutazione della pronuncia (token a 10 minuti al client) e voce del tutor.
  azureSpeechKey: process.env.AZURE_SPEECH_KEY ?? "",
  azureSpeechRegion: process.env.AZURE_SPEECH_REGION ?? "westeurope",
  // Token statico condiviso con la PWA: va bene solo per la fase personale.
  appToken: required("APP_TOKEN"),
  dialogModel: process.env.DIALOG_MODEL ?? "claude-sonnet-5-5",
  openaiTtsModel: process.env.OPENAI_TTS_MODEL ?? "gpt-4o-mini-tts",
  openaiTtsVoice: process.env.OPENAI_TTS_VOICE ?? "coral",
  rateLimitPerMinute: Number(process.env.RATE_LIMIT_PER_MINUTE ?? 30),
  webDir: process.env.WEB_DIR ?? resolve(repoRoot, "web"),
  tutorPrompt: readFileSync(
    process.env.TUTOR_PROMPT_PATH ?? resolve(repoRoot, "prompts", "tutor-system.md"),
    "utf8",
  ),
};
