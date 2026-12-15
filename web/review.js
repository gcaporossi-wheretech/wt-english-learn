// Vista dell'analisi di fine sessione (`review` di contratti.md §6.3). Solo textContent: il testo viene dal modello.

function el(tag, className, text) {
  const n = document.createElement(tag);
  if (className) n.className = className;
  if (text !== undefined && text !== null && text !== "") n.textContent = text;
  return n;
}

function section(parent, title) {
  const s = el("section", "rv-section");
  s.appendChild(el("h3", "", title));
  parent.appendChild(s);
  return s;
}

function list(parent, items) {
  const ul = el("ul");
  for (const text of items) ul.appendChild(el("li", "", text));
  parent.appendChild(ul);
}

const STATUS_IT = { error_seen: "errore ancora presente", used_correctly: "usato correttamente", no_opportunity: "nessuna occasione" };
const SEVERITY_IT = { high: "grave", medium: "media", low: "lieve" };

/** `catTitle(id)` dà il nome italiano della categoria (da /api/taxonomy). */
export function renderReview(container, review, catTitle) {
  container.replaceChildren();
  const { corrections = [], summary = {}, exerciseResult } = review;

  if (summary.overallComment) container.appendChild(el("p", "rv-lead", summary.overallComment));

  if (exerciseResult?.itemsAttempted > 0) {
    const { itemsAttempted: n, firstAttemptCorrect: a, correctAfterHelp: b, notCorrected: c } = exerciseResult;
    const s = section(container, "Esercizio");
    s.appendChild(el("p", "", `${a} su ${n} giri corretti al primo tentativo, ${b} dopo un aiuto, ${c} non corretti.`));
  }

  const cs = section(container, `Correzioni (${corrections.length})`);
  if (!corrections.length) cs.appendChild(el("p", "muted", "Nessuna correzione in questa sessione."));
  for (const c of corrections) {
    const card = el("div", "rv-card");
    const head = el("div", "rv-fix");
    head.appendChild(el("span", "rv-old", c.original));
    head.appendChild(document.createTextNode(" → "));
    head.appendChild(el("span", "rv-new", c.corrected));
    card.appendChild(head);
    card.appendChild(el("div", "muted", `${catTitle(c.category)} · ${c.patternLabel} · gravità ${SEVERITY_IT[c.severity] ?? c.severity}` +
      (c.occurrencesInSession > 1 ? ` · ${c.occurrencesInSession} volte` : "")));
    if (c.explanation) card.appendChild(el("div", "", c.explanation));
    if (c.explanationIt) card.appendChild(el("div", "rv-it", c.explanationIt));
    if (c.ipa) card.appendChild(el("div", "muted", `Pronuncia: ${c.ipa}`));
    if (c.practiceSentence) card.appendChild(el("div", "muted", `Da ripetere: ${c.practiceSentence}`));
    cs.appendChild(card);
  }

  if (summary.strengths?.length) list(section(container, "Punti di forza"), summary.strengths);
  if (summary.deliveryComment) section(container, "Esposizione").appendChild(el("p", "", summary.deliveryComment));

  if (summary.reviewPriorities?.length) {
    const s = section(container, "Da ripassare");
    list(s, summary.reviewPriorities.map((r) => `${catTitle(r.category)} (${r.pattern}): ${r.advice}`));
  }
  if (summary.pronunciationFocus?.length) {
    const s = section(container, "Pronuncia");
    list(s, summary.pronunciationFocus.map((p) => `${p.target} ${p.ipa ?? ""} · ${catTitle(p.category)} · ${p.evidence ?? ""}`.replace(/\s+·\s*$/, "")));
  }
  if (summary.vocabularyUsedWell?.length) {
    list(section(container, "Lessico ben usato"), summary.vocabularyUsedWell.map((v) => `${v.expression}: "${v.quote}"`));
  }
  if (summary.expressionsToLearn?.length) {
    list(section(container, "Espressioni da imparare"),
      summary.expressionsToLearn.map((x) => `${x.expression} (${x.meaning})${x.insteadOf ? `, al posto di "${x.insteadOf}"` : ""}`));
  }
  if (summary.activePointsCheck?.length) {
    list(section(container, "Punti deboli attivi"),
      summary.activePointsCheck.map((a) => `${a.key}: ${STATUS_IT[a.status] ?? a.status}${a.evidence ? ` ("${a.evidence}")` : ""}`));
  }
  if (summary.nextSessionSuggestion) section(container, "Prossima sessione").appendChild(el("p", "", summary.nextSessionSuggestion));
}
