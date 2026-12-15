import { config } from "./config.js";
import type { Speed } from "./speed.js";

/** Azure: attributo rate di <prosody> in SSML, relativo alla velocità normale della voce. */
const AZURE_RATE: Record<Speed, string> = { slow: "-20%", normal: "+0%", fast: "+10%" };
/** ElevenLabs accetta voice_settings.speed tra 0.7 e 1.2. */
const ELEVEN_SPEED: Record<Speed, number> = { slow: 0.8, normal: 1.0, fast: 1.1 };
const OPENAI_PACE: Record<Speed, string> = {
  slow: "Speak slowly and very clearly, with short pauses between phrases, for a learner who asked you to slow down.",
  normal: "Speak at a natural conversational pace.",
  fast: "Speak at a brisk, natural native pace.",
};

const MAX_TTS_CHARS = 1000;

export const MAX_TTS_CHARS_LIMIT = MAX_TTS_CHARS;

export function ttsEnabled(): boolean {
  if (config.ttsProvider === "azure") return config.azureSpeechKey.length > 0;
  if (config.ttsProvider === "elevenlabs") {
    return config.elevenlabsApiKey.length > 0 && config.elevenlabsVoiceId.length > 0;
  }
  return config.openaiApiKey.length > 0;
}

/** Sintetizza una frase e restituisce la risposta del fornitore (audio mp3). */
export async function synthesize(text: string, speed: Speed = "normal", voice?: string): Promise<Response> {
  if (config.ttsProvider === "azure") {
    // `voice` arriva già validato da server.ts (lista chiusa o AZURE_TTS_VOICE); xml:lang segue la voce.
    const name = voice ?? config.azureTtsVoice;
    const lang = /^[a-z]{2}-[A-Z]{2}/.exec(name)?.[0] ?? "en-US";
    const ssml =
      `<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="${lang}">` +
      `<voice name="${escapeXml(name)}">` +
      `<prosody rate="${AZURE_RATE[speed]}">${escapeXml(text)}</prosody>` +
      `</voice></speak>`;
    return fetch(`https://${config.azureSpeechRegion}.tts.speech.microsoft.com/cognitiveservices/v1`, {
      method: "POST",
      headers: {
        "Ocp-Apim-Subscription-Key": config.azureSpeechKey,
        "Content-Type": "application/ssml+xml",
        "X-Microsoft-OutputFormat": "audio-24khz-48kbitrate-mono-mp3",
        "User-Agent": "wt-english-learn",
      },
      body: ssml,
    });
  }
  if (config.ttsProvider === "elevenlabs") {
    const url =
      `https://api.elevenlabs.io/v1/text-to-speech/${encodeURIComponent(config.elevenlabsVoiceId)}/stream` +
      `?output_format=mp3_44100_128`;
    return fetch(url, {
      method: "POST",
      headers: { "xi-api-key": config.elevenlabsApiKey, "Content-Type": "application/json" },
      body: JSON.stringify({
        text,
        model_id: config.elevenlabsModel,
        voice_settings: { speed: ELEVEN_SPEED[speed] },
      }),
    });
  }
  return fetch("https://api.openai.com/v1/audio/speech", {
    method: "POST",
    headers: { Authorization: `Bearer ${config.openaiApiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      model: config.openaiTtsModel,
      voice: config.openaiTtsVoice,
      input: text,
      instructions: `Speak like a warm, clear English tutor. ${OPENAI_PACE[speed]}`,
      response_format: "mp3",
    }),
  });
}

function escapeXml(s: string): string {
  return s.replace(/[<>&"']/g, (c) => ({ "<": "&lt;", ">": "&gt;", "&": "&amp;", '"': "&quot;", "'": "&apos;" })[c]!);
}
