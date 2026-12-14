import { config } from "./config.js";

export function speechEnabled(): boolean {
  return config.azureSpeechKey.length > 0;
}

/**
 * Token Azure Speech di breve durata (10 minuti) per il browser:
 * la chiave della risorsa resta nel proxy.
 */
export async function issueSpeechToken(): Promise<{ token: string; region: string }> {
  const res = await fetch(
    `https://${config.azureSpeechRegion}.api.cognitive.microsoft.com/sts/v1.0/issueToken`,
    { method: "POST", headers: { "Ocp-Apim-Subscription-Key": config.azureSpeechKey, "Content-Length": "0" } },
  );
  if (!res.ok) throw new Error(`Azure Speech issueToken ${res.status}`);
  return { token: await res.text(), region: config.azureSpeechRegion };
}
