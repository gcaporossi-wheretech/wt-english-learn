export type Speed = "slow" | "normal" | "fast";
export const SPEEDS: readonly Speed[] = ["slow", "normal", "fast"];

/**
 * Toglie dal testo in streaming il tag iniziale <speed=slow|normal|fast> che il
 * prompt chiede al tutor quando l'utente vuole cambiare velocità. Il tag non
 * deve mai arrivare al TTS né al trascritto: viene restituito a parte.
 */
export class SpeedTagFilter {
  private buffer = "";
  private decided = false;
  private stripLeading = false;
  speed: Speed | null = null;

  /** Riceve un frammento e restituisce il testo da inoltrare (anche vuoto). */
  push(chunk: string): string {
    if (this.decided) {
      if (!this.stripLeading) return chunk;
      const rest = chunk.trimStart();
      if (rest) this.stripLeading = false;
      return rest;
    }
    this.buffer += chunk;
    const trimmed = this.buffer.trimStart();
    const match = /^<speed=(slow|normal|fast)>\s*/.exec(trimmed);
    if (match) {
      this.speed = match[1] as Speed;
      const rest = trimmed.slice(match[0].length);
      this.stripLeading = rest.length === 0;
      return this.release(rest);
    }
    // Finché il buffer potrebbe ancora diventare un tag valido, aspetta.
    const couldBeTag = SPEEDS.some((s) => `<speed=${s}>`.startsWith(trimmed));
    if (couldBeTag && trimmed.length > 0) return "";
    if (trimmed.length === 0) return "";
    return this.release(this.buffer);
  }

  /** A fine stream restituisce quello che è rimasto nel buffer. */
  flush(): string {
    return this.decided ? "" : this.release(this.buffer);
  }

  private release(text: string): string {
    this.decided = true;
    this.buffer = "";
    return text;
  }
}
