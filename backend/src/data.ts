import { createHash } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { resolve } from "node:path";
import { config } from "./config.js";

// Dati di sola lettura caricati all'avvio: se mancano o non sono JSON validi il processo non parte.

export interface Taxonomy {
  categories: { id: string }[];
  exerciseTypes: Record<string, unknown>;
}

const readSchema = (name: string) => readFileSync(resolve(config.schemaDir, name), "utf8");

export const taxonomyText = readSchema("taxonomy.json");
export const taxonomy = JSON.parse(taxonomyText) as Taxonomy;
export const categoryIds: ReadonlySet<string> = new Set(taxonomy.categories.map((c) => c.id));
export const exerciseTypeIds: ReadonlySet<string> = new Set(Object.keys(taxonomy.exerciseTypes));

export const reviewSchema = JSON.parse(readSchema("session-review.json")) as Record<string, unknown>;
export const profileSchema = JSON.parse(readSchema("assessment-profile.json")) as Record<string, unknown>;

interface ReadingItem { id: string; focus: string; targets: string[]; text: string }
export interface Form {
  formId: string;
  version: number;
  purpose: string;
  reading: { sentences: ReadingItem[]; paragraph: ReadingItem };
  speaking: { tasks: { id: string; type: string; prompt: string; criteria: string[] }[] };
  listening: {
    passages: {
      id: string;
      kind: string;
      targetLevel: string;
      accent: string;
      speed: string;
      voice: string;
      questions: { id: string; text: string; answer: string }[];
      open: { id: string; text: string; criteria: string[] };
    }[];
  };
  grammar: {
    items: {
      id: string;
      type: string;
      category: string;
      prompt: string;
      expected: string;
      accept: string[];
      typicalError: string;
    }[];
  };
}

export interface LoadedForm {
  form: Form;
  /** Il file tal quale: è ciò che si serve su GET /api/assessment/forms/:formId. */
  text: string;
  etag: string;
}

export const forms = new Map<string, LoadedForm>();
const formsDir = resolve(config.assessmentDir, "forms");
for (const file of readdirSync(formsDir).filter((f) => /^form-\d{2}\.json$/.test(f)).sort()) {
  const text = readFileSync(resolve(formsDir, file), "utf8");
  const form = JSON.parse(text) as Form;
  if (`${form.formId}.json` !== file) throw new Error(`Forma ${file}: formId diverso dal nome del file`);
  forms.set(form.formId, { form, text, etag: `"${createHash("sha1").update(text).digest("hex")}"` });
}
if (forms.size === 0) throw new Error(`Nessuna forma del test in ${formsDir}`);

/** Voci ammesse da /api/tts: unione ordinata delle voci dei brani di ascolto di tutte le forme. */
export const voices: readonly string[] = [
  ...new Set([...forms.values()].flatMap(({ form }) => form.listening.passages.map((p) => p.voice))),
].sort();
