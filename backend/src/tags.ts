import type { Speed } from "./speed.js";

const TAGS = ["<speed=slow>", "<speed=normal>", "<speed=fast>", "<end>"] as const;

/**
 * Toglie dal testo in streaming i tag che il prompt chiede al tutor: `<speed=slow|normal|fast>`
 * (quando l'utente vuole cambiare velocità) e `<end>` (chiusura dell'esercizio). I tag non
 * devono mai arrivare al TTS né al trascritto, anche se spezzati tra due chunk: vengono
 * restituiti a parte (`speed`, `ended`).
 */
export class TagFilter {
  speed: Speed | null = null;
  ended = false;
  private pending = "";
  // Finché non è uscito testo visibile si scartano gli spazi iniziali (come dopo un tag di apertura).
  private started = false;

  /** Riceve un frammento e restituisce il testo da inoltrare (anche vuoto). */
  push(chunk: string): string {
    this.pending += chunk;
    return this.drain(false);
  }

  /** A fine stream restituisce quello che è rimasto in attesa. */
  flush(): string {
    return this.drain(true);
  }

  private drain(final: boolean): string {
    const s = this.pending;
    let out = "";
    let i = 0;
    this.pending = "";
    while (i < s.length) {
      const lt = s.indexOf("<", i);
      if (lt < 0) {
        out += s.slice(i);
        break;
      }
      out += s.slice(i, lt);
      const rest = s.slice(lt);
      const tag = TAGS.find((t) => rest.startsWith(t));
      if (tag) {
        if (tag === "<end>") this.ended = true;
        else this.speed ??= tag.slice(7, -1) as Speed;
        i = lt + tag.length;
        continue;
      }
      // Il resto potrebbe ancora diventare un tag valido: aspetta il prossimo chunk.
      if (!final && TAGS.some((t) => t.startsWith(rest))) {
        this.pending = rest;
        break;
      }
      out += "<";
      i = lt + 1;
    }
    if (!this.started) {
      out = out.trimStart();
      if (out) this.started = true;
    }
    return out;
  }
}
