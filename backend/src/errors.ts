import Anthropic from "@anthropic-ai/sdk";

/** Errore con stato HTTP e codice stabile (contratti.md §1.1): i client decidono in base a `code`. */
export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export const badRequest = (message: string) => new HttpError(400, "invalid_request", message);

/** Traduce un errore dell'SDK Anthropic (o di rete) nei codici del contratto. */
export function toHttpError(err: unknown): HttpError {
  if (err instanceof HttpError) return err;
  if (err instanceof Anthropic.APIConnectionTimeoutError || err instanceof Anthropic.APIUserAbortError) {
    return new HttpError(504, "timeout", "Tempo scaduto: riprova");
  }
  if (err instanceof Anthropic.APIError) {
    if (err.status === 529) return new HttpError(503, "overloaded", "Servizio Anthropic sovraccarico: riprova");
    if (err.status === 429) return new HttpError(502, "upstream_error", "Limite di richieste Anthropic raggiunto");
    return new HttpError(502, "upstream_error", `Errore API Anthropic (${err.status ?? "rete"})`);
  }
  return new HttpError(500, "internal_error", "Errore interno");
}
