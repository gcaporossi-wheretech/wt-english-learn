// PWA minima del tutor: voce (Azure Speech con valutazione di pronuncia, o STT del browser)
// -> proxy /api/chat (SSE) -> TTS frase per frase. In più: temi di attualità, analisi di fine sessione
// (/api/analyze), registro errori locale con punti deboli attivi ed esercizi a voce (/api/exercise).
import { createSpeechEngine } from "./speech.js";
import {
  computeRegistry, activeContext, knownPatterns, proposeExercise, exerciseForPoint, buildUnit, upsertUnit, slug,
} from "./registry.js";
import { renderReview } from "./review.js";

const $ = (id) => document.getElementById(id);
const els = {
  transcript: $("transcript"), status: $("status"), mic: $("micBtn"), engine: $("engine"), wrap: $("wrapBtn"),
  newBtn: $("newBtn"), exportBtn: $("exportBtn"), typeForm: $("typeForm"), typeInput: $("typeInput"),
  latency: $("latency"), settingsBtn: $("settingsBtn"), settings: $("settings"),
  tokenInput: $("tokenInput"), weakInput: $("weakInput"), browserTtsInput: $("browserTtsInput"),
  analyze: $("analyzeBtn"), exercise: $("exerciseBtn"), exitEx: $("exitExBtn"),
  topicBar: $("topicBar"), topicSelect: $("topicSelect"), topicOwn: $("topicOwn"), topicStart: $("topicStart"), topicInfo: $("topicInfo"),
  registryInfo: $("registryInfo"), resetRegistry: $("resetRegistryBtn"),
  reviewDialog: $("reviewDialog"), reviewBody: $("reviewBody"),
  exDialog: $("exerciseDialog"), exPoint: $("exPoint"), exWeak: $("exWeak"), exCategory: $("exCategory"), exType: $("exType"),
  exStage: $("exStage"), exItems: $("exItems"), exExamples: $("exExamples"), exModels: $("exModels"), exInfo: $("exInfo"),
};

const store = {
  get: (k, d) => { try { return JSON.parse(localStorage.getItem(k)) ?? d; } catch { return d; } },
  set: (k, v) => localStorage.setItem(k, JSON.stringify(v)),
};

let settings = store.get("tutor.settings", { token: "", weakPoints: [], browserTts: false });
let session = store.get("tutor.session", null) ?? newSession();
// Unità analizzate (una per sessione): da qui si ricava il registro errori (registry.js).
let units = store.get("tutor.units", []);
let taxonomy = store.get("tutor.taxonomy", null);
let analyzing = false;
let latencies = store.get("tutor.latencies", []);
let inflight = null;
// Velocità chiesta a voce ("slower, please"): il proxy la manda come evento "speed".
let ttsSpeed = "normal";
const BROWSER_RATE = { slow: 0.8, normal: 1, fast: 1.1 };

function newSession() {
  return { id: crypto.randomUUID(), startedAt: new Date().toISOString(), mode: "free", messages: [] };
}
function saveSession() { store.set("tutor.session", session); }
function setStatus(text) { els.status.textContent = text; }

// ---------- Trascrizione ----------
function addBubble(role, text, pronunciation) {
  const div = document.createElement("div");
  div.className = `msg ${role}`;
  if (pronunciation) renderPronunciation(div, text, pronunciation); else div.textContent = text;
  els.transcript.appendChild(div);
  els.transcript.scrollTop = els.transcript.scrollHeight;
  return div;
}

// Evidenzia le parole pronunciate peggio e mostra i punteggi del turno.
function renderPronunciation(div, text, p) {
  const weak = new Map(p.words.map((w) => [w.word.toLowerCase(), w]));
  for (const token of text.split(/(\s+)/)) {
    const key = token.toLowerCase().replace(/[^\p{L}\p{N}']/gu, "");
    const w = weak.get(key);
    if (w) {
      const span = document.createElement("span");
      span.className = "weak";
      span.textContent = token;
      const sounds = w.phonemes?.length ? ` · suoni deboli ${w.phonemes.map((x) => `/${x.p}/ ${x.score}`).join(", ")}` : "";
      span.title = `${w.accuracy}/100${sounds}`;
      div.appendChild(span);
    } else {
      div.appendChild(document.createTextNode(token));
    }
  }
  const scores = document.createElement("div");
  scores.className = "scores";
  scores.textContent = `Pronuncia ${p.overall} · Accuratezza ${p.accuracy} · Fluenza ${p.fluency}` +
    (p.prosody !== undefined ? ` · Prosodia ${p.prosody}` : "") +
    (p.prosodyIssues.length ? ` · ${p.prosodyIssues.join("; ")}` : "");
  div.appendChild(scores);
}

function renderAll() {
  els.transcript.innerHTML = "";
  for (const m of session.messages) addBubble(m.role, m.content, m.pronunciation);
  updateControls();
}

// ---------- Voce in uscita ----------
const SILENT_WAV = "data:audio/wav;base64,UklGRiQAAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQAAAAA=";
const player = new Audio();
player.preload = "auto";
let audioUnlocked = false;
function unlockAudio() {
  // iOS Safari: l'audio va "sbloccato" dentro un gesto dell'utente.
  if (audioUnlocked) return;
  player.src = SILENT_WAV;
  player.play().catch(() => {});
  audioUnlocked = true;
}

class Speaker {
  constructor() { this.queue = []; this.playing = false; this.onFirstAudio = null; this.serverTts = !settings.browserTts; this.gen = 0; this.idleWaiters = []; }
  // Si risolve quando la coda è vuota e nulla suona (serve a chiudere l'esercizio dopo l'ultima frase).
  whenIdle() {
    if (!this.playing && this.queue.length === 0) return Promise.resolve();
    return new Promise((resolve) => this.idleWaiters.push(resolve));
  }
  flushIdle() { const w = this.idleWaiters; this.idleWaiters = []; w.forEach((r) => r()); }
  reset() {
    this.gen++; // invalida la catena di riproduzione in corso
    this.queue = []; this.playing = false; this.onFirstAudio = null;
    this.flushIdle();
    player.pause(); player.removeAttribute("src");
    speechSynthesis.cancel();
  }
  enqueue(sentence) {
    const text = sentence.trim();
    if (!text) return;
    // Il TTS server parte subito, così la frase successiva è pronta mentre suona la precedente.
    const audio = this.serverTts && !settings.browserTts ? this.fetchAudio(text) : Promise.resolve(null);
    this.queue.push({ text, audio });
    if (!this.playing) this.next(this.gen);
  }
  async fetchAudio(text) {
    try {
      const res = await api("/api/tts", { text, speed: ttsSpeed });
      if (res.status === 501) { this.serverTts = false; return null; }
      if (!res.ok) return null;
      return URL.createObjectURL(await res.blob());
    } catch { return null; }
  }
  async next(gen) {
    if (gen !== this.gen) return;
    const item = this.queue.shift();
    if (!item) { this.playing = false; this.flushIdle(); if (!inflight && !analyzing) setStatus("Tocca il microfono e rispondi."); return; }
    this.playing = true;
    const url = await item.audio;
    if (gen !== this.gen) { if (url) URL.revokeObjectURL(url); return; } // interrotto nel frattempo
    if (url) await this.playUrl(url); else await this.speakBrowser(item.text);
    this.next(gen);
  }
  firstAudio() { if (this.onFirstAudio) { this.onFirstAudio(); this.onFirstAudio = null; } }
  playUrl(url) {
    return new Promise((resolve) => {
      const done = () => { URL.revokeObjectURL(url); resolve(); };
      player.onplaying = () => this.firstAudio();
      player.onended = done; player.onerror = done; player.onpause = () => { if (!this.playing) done(); };
      player.src = url;
      player.play().catch(done);
    });
  }
  speakBrowser(text) {
    return new Promise((resolve) => {
      const u = new SpeechSynthesisUtterance(text);
      u.lang = "en-GB";
      u.rate = BROWSER_RATE[ttsSpeed] ?? 1;
      const voice = speechSynthesis.getVoices().find((v) => v.lang.startsWith("en-GB")) ??
        speechSynthesis.getVoices().find((v) => v.lang.startsWith("en"));
      if (voice) u.voice = voice;
      u.onstart = () => this.firstAudio();
      u.onend = resolve; u.onerror = resolve;
      speechSynthesis.speak(u);
    });
  }
}
const speaker = new Speaker();

// Divide il testo in arrivo in frasi complete da mandare al TTS.
function makeSentenceSplitter(onSentence) {
  let buf = "";
  return {
    push(text) {
      buf += text;
      let m;
      while ((m = buf.match(/^([\s\S]*?[.!?…]+["')\]]?)(\s+)/))) {
        onSentence(m[1]);
        buf = buf.slice(m[0].length);
      }
    },
    flush() { if (buf.trim()) onSentence(buf); buf = ""; },
  };
}

// ---------- Latenza ----------
function recordLatency(ms) {
  latencies = [...latencies, Math.round(ms)].slice(-100);
  store.set("tutor.latencies", latencies);
  showLatency();
}
function showLatency() {
  if (latencies.length === 0) { els.latency.textContent = ""; return; }
  const sorted = [...latencies].sort((a, b) => a - b);
  const p90 = sorted[Math.min(sorted.length - 1, Math.ceil(sorted.length * 0.9) - 1)];
  const under = latencies.filter((l) => l <= 1500).length;
  els.latency.textContent =
    `Prima sillaba: ultima ${(latencies.at(-1) / 1000).toFixed(2)} s · p90 ${(p90 / 1000).toFixed(2)} s · ` +
    `${Math.round((under / latencies.length) * 100)}% entro 1,5 s (${latencies.length} turni)`;
}

// ---------- Chiamate al proxy ----------
class ApiError extends Error {
  constructor(message, { status, code } = {}) { super(message); this.status = status; this.code = code; }
}

// Messaggi per codice (contratti.md §1.1); se il codice manca si ripiega sullo stato HTTP.
const CODE_MESSAGES = {
  unauthorized: "Token non valido: controlla le impostazioni.",
  rate_limited: "Troppe richieste: riprova tra circa un minuto.",
  too_short: "Sessione troppo breve per l'analisi: servono almeno 3 tuoi interventi.",
  payload_too_large: "La sessione è troppo lunga da inviare: esportala e inizia una nuova sessione.",
  upstream_error: "Il servizio a monte ha dato errore: riprova.",
  refused: "Il modello ha rifiutato la richiesta: riprova, e se persiste segnalalo.",
  output_truncated: "La risposta del modello è stata troncata: riprova.",
  bad_output: "La risposta del modello non era valida: riprova.",
  overloaded: "Il servizio è sovraccarico: riprova tra poco.",
  timeout: "Il tempo massimo è scaduto: riprova.",
};
function friendly(status, code, fallback) {
  if (CODE_MESSAGES[code]) return CODE_MESSAGES[code];
  if (status === 401) return CODE_MESSAGES.unauthorized;
  if (status === 429) return CODE_MESSAGES.rate_limited;
  if (status === 504) return CODE_MESSAGES.timeout;
  if (status === 503) return CODE_MESSAGES.overloaded;
  if (status >= 500) return `Errore del server (${status}): riprova.`;
  return fallback ?? `Errore ${status ?? ""}`.trim();
}
async function apiError(res) {
  const body = await res.json().catch(() => ({}));
  return new ApiError(friendly(res.status, body.code, body.error), { status: res.status, code: body.code });
}

async function api(path, body, signal) {
  const headers = { Authorization: `Bearer ${settings.token}` };
  try {
    if (body === undefined) return await fetch(path, { headers, signal });
    // Nessun timeout lato client: l'analisi con Opus può durare fino a ~100 s e il proxy ha la sua scadenza.
    return await fetch(path, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal,
    });
  } catch (err) {
    if (err.name === "AbortError") throw err;
    throw new ApiError("Proxy non raggiungibile: controlla la connessione.", { code: "network" });
  }
}

// Lettore SSE condiviso da chat ed esercizio. Il callback riceve gli eventi già decodificati;
// i tipi sconosciuti vanno ignorati da chi lo usa (contratti.md §14.4).
async function readSSE(res, onEvent) {
  if (!res.ok || !res.body) throw await apiError(res);
  const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
  let pending = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    pending += value;
    let idx;
    while ((idx = pending.indexOf("\n\n")) >= 0) {
      const raw = pending.slice(0, idx);
      pending = pending.slice(idx + 2);
      const data = raw.split("\n").filter((l) => l.startsWith("data:")).map((l) => l.slice(5).trimStart()).join("\n");
      if (!data) continue;
      onEvent(JSON.parse(data));
    }
  }
}

// ---------- Tassonomia, registro, contesto della sessione ----------
async function loadTaxonomy() {
  if (!settings.token) return taxonomy;
  try {
    const res = await api("/api/taxonomy");
    if (res.ok) { taxonomy = await res.json(); store.set("tutor.taxonomy", taxonomy); }
  } catch { /* si usa quella in cache, se c'è */ }
  return taxonomy;
}
function catTitle(id) { return taxonomy?.categories?.find((c) => c.id === id)?.titleIt ?? id; }
const registry = () => computeRegistry(units, taxonomy);

function cleanPoint(s) { return s.replace(/;/g, ",").replace(/\s+/g, " ").trim().slice(0, 200); }

// weakPoints e punti attivi si fissano al primo turno e restano uguali per tutta la sessione:
// il system del proxy resta stabile e la cache della storia regge (contratti.md §4).
function freezeContext() {
  const ctx = activeContext(registry());
  session.weakPoints = [...ctx.weakPoints, ...settings.weakPoints.map(cleanPoint)].slice(0, 5);
  session.activePoints = ctx.activePoints;
  session.frozen = true;
}

function exerciseBody(ex) {
  return {
    weakPoint: ex.weakPoint, category: ex.category, exerciseType: ex.exerciseType, stage: ex.stage, items: ex.items,
    examples: ex.examples, modelSentences: ex.modelSentences,
  };
}

function chatRequest() {
  if (session.mode === "exercise") return ["/api/exercise", { messages: session.messages, exercise: exerciseBody(session.exercise) }];
  const body = { messages: session.messages, weakPoints: session.weakPoints ?? [] };
  if (session.topic) body.topic = session.topic;
  return ["/api/chat", body];
}

async function send(text, pronunciation = null) {
  text = text.trim();
  if (!text) return;
  if (!settings.token) { openSettings(); return; }
  if (session.ended) { setStatus("Esercizio concluso: premi Nuova per ricominciare."); return; }
  interrupt();
  const tSend = performance.now();
  if (session.messages.length === 0 && !session.frozen && session.mode !== "exercise") freezeContext();
  const turn = { role: "user", content: text };
  if (pronunciation) turn.pronunciation = pronunciation;
  session.messages.push(turn);
  saveSession();
  addBubble("user", text, pronunciation);
  updateControls();
  setStatus("Il tutor sta rispondendo…");

  const controller = new AbortController();
  inflight = controller;
  const bubble = addBubble("assistant", "…");
  let reply = "";
  let ended = false;
  speaker.onFirstAudio = () => recordLatency(performance.now() - tSend);
  const splitter = makeSentenceSplitter((s) => speaker.enqueue(s));
  const target = session;

  try {
    const [path, body] = chatRequest();
    const res = await api(path, body, controller.signal);
    await readSSE(res, (evt) => {
      if (evt.type === "text") {
        reply += evt.text;
        bubble.textContent = reply;
        els.transcript.scrollTop = els.transcript.scrollHeight;
        splitter.push(evt.text);
      } else if (evt.type === "speed") {
        ttsSpeed = evt.value;
      } else if (evt.type === "end") {
        ended = true; // solo /api/exercise: si chiude dopo l'ultima frase
      } else if (evt.type === "error") {
        throw new ApiError(friendly(undefined, evt.code, evt.error), { code: evt.code });
      }
    });
    splitter.flush();
    if (reply) {
      session.messages.push({ role: "assistant", content: reply });
      saveSession();
    } else {
      bubble.remove();
    }
    if (ended && target.mode === "exercise") finishExercise(target);
  } catch (err) {
    if (err.name === "AbortError") {
      // Interrotto dall'utente: teniamo la parte già detta, così la storia resta coerente.
      if (reply) { session.messages.push({ role: "assistant", content: reply }); saveSession(); }
      else bubble.remove();
    } else {
      bubble.remove();
      // Il turno dell'utente non ha avuto risposta: lo togliamo per poterlo ripetere.
      session.messages.pop();
      if (session.messages.length === 0) session.frozen = false;
      saveSession();
      updateControls();
      setStatus(err instanceof ApiError ? err.message : "Connessione interrotta: riprova.");
    }
  } finally {
    if (inflight === controller) inflight = null;
    if (!speaker.playing && els.status.textContent === "Il tutor sta rispondendo…") setStatus("Tocca il microfono e rispondi.");
  }
}

function interrupt() {
  if (inflight) { inflight.abort(); inflight = null; }
  speaker.reset();
}

// ---------- Voce in ingresso ----------
// Push-to-talk: un tocco avvia l'ascolto (e zittisce il tutor), un secondo tocco invia.
let engine = null;
let listening = false;

async function getEngine() {
  engine ??= await createSpeechEngine(api);
  els.engine.textContent = engine.name === "azure"
    ? "Voce: Azure Speech con valutazione della pronuncia"
    : "Voce: riconoscimento del browser (pronuncia non valutata)";
  return engine;
}

async function startListening() {
  interrupt(); // barge-in
  try {
    const eng = await getEngine();
    listening = true;
    els.mic.classList.add("listening");
    setStatus("Ti ascolto… tocca di nuovo per inviare.");
    await eng.start({ onInterim: (t) => setStatus(`🎙 ${t}`) });
  } catch (err) {
    listening = false;
    els.mic.classList.remove("listening");
    setStatus(err.message);
  }
}

async function stopListening() {
  listening = false;
  els.mic.classList.remove("listening");
  setStatus("Elaboro…");
  const { text, pronunciation } = await engine.stop();
  if (text) send(text, pronunciation); else setStatus("Non ho sentito nulla, riprova.");
}

els.mic.addEventListener("click", () => {
  unlockAudio();
  if (listening) stopListening(); else startListening();
});

// ---------- Altri comandi ----------
els.typeForm.addEventListener("submit", (e) => {
  e.preventDefault();
  unlockAudio();
  const text = els.typeInput.value;
  els.typeInput.value = "";
  send(text);
});

// In esercizio "stop" fa chiudere il drill al tutor, che emette <end>.
els.wrap.addEventListener("click", () => { unlockAudio(); send(session.mode === "exercise" ? "Stop, that's enough." : "Let's wrap up for today."); });

els.newBtn.addEventListener("click", () => {
  if (session.messages.length && !confirm("Iniziare una nuova sessione? Esporta prima quella attuale se ti serve.")) return;
  interrupt();
  session = newSession();
  saveSession();
  renderAll();
  setStatus("Nuova sessione. Tocca il microfono e parla in inglese.");
  loadTopics();
});

els.exportBtn.addEventListener("click", () => {
  const data = { ...session, exportedAt: new Date().toISOString(), latenciesMs: latencies };
  const blob = new Blob([JSON.stringify(data, null, 2)], { type: "application/json" });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = `sessione-${session.startedAt.slice(0, 10)}-${session.id.slice(0, 8)}.json`;
  a.click();
  URL.revokeObjectURL(a.href);
});

function openSettings() {
  els.tokenInput.value = settings.token;
  els.weakInput.value = settings.weakPoints.join("\n");
  els.browserTtsInput.checked = settings.browserTts;
  const reg = registry();
  els.registryInfo.textContent = `Registro errori: ${units.length} sessioni analizzate, ${reg.active.length} punti deboli attivi.`;
  els.settings.showModal();
}
els.settingsBtn.addEventListener("click", openSettings);
els.settings.addEventListener("close", () => {
  settings = {
    token: els.tokenInput.value.trim(),
    weakPoints: els.weakInput.value.split("\n").map((s) => s.trim()).filter(Boolean).slice(0, 5),
    browserTts: els.browserTtsInput.checked,
  };
  store.set("tutor.settings", settings);
  speaker.serverTts = !settings.browserTts;
  engine = null; // con un token nuovo si riprova Azure
  if (settings.token) { getEngine().catch(() => {}); loadTaxonomy(); loadTopics(); }
});
els.resetRegistry.addEventListener("click", () => {
  if (!confirm("Azzerare il registro errori e i punti deboli attivi? Le sessioni salvate non cambiano.")) return;
  units = [];
  store.set("tutor.units", units);
  els.registryInfo.textContent = "Registro errori azzerato.";
});

// ---------- Argomento della sessione ----------
let topicsList = [];

function renderTopicBar() {
  // La scelta vale solo prima del primo turno; dopo, l'argomento resta quello inviato a ogni richiesta.
  const visible = session.mode !== "exercise" && session.messages.length === 0;
  els.topicBar.hidden = !visible;
  if (!visible) return;
  const t = session.topic;
  const idx = t && t.area !== "Own topic" ? topicsList.findIndex((x) => x.title === t.title) : -1;
  els.topicSelect.value = !t ? "" : t.area === "Own topic" ? "own" : idx >= 0 ? String(idx) : "";
  els.topicOwn.hidden = els.topicSelect.value !== "own";
  els.topicStart.hidden = !session.topic?.title;
  els.topicInfo.textContent = t && t.area !== "Own topic" ? `${[t.area, t.source].filter(Boolean).join(" · ")}${t.area || t.source ? ": " : ""}${t.summary}` : "";
}

async function loadTopics() {
  if (!settings.token) return;
  const today = new Date().toISOString().slice(0, 10);
  const cached = store.get("tutor.topics", null);
  if (cached?.date === today && cached.topics?.length) topicsList = cached.topics;
  else {
    els.topicInfo.textContent = "Carico i temi di attualità…";
    try {
      const res = await api("/api/topics");
      if (!res.ok) throw await apiError(res);
      const data = await res.json();
      topicsList = Array.isArray(data) ? data : data.topics ?? [];
      store.set("tutor.topics", { date: today, topics: topicsList });
    } catch (err) {
      topicsList = cached?.topics ?? [];
      els.topicInfo.textContent = `Temi di attualità non disponibili: ${err.message}`;
    }
  }
  els.topicSelect.replaceChildren(
    new Option("Conversazione libera", ""),
    ...topicsList.map((t, i) => new Option((t.area ? `${t.area}: ${t.title}` : t.title).slice(0, 90), String(i))),
    new Option("Un argomento mio…", "own"),
  );
  renderTopicBar();
}

els.topicSelect.addEventListener("change", () => {
  const v = els.topicSelect.value;
  if (v === "") { session.topic = null; session.mode = "free"; }
  else if (v === "own") { session.topic = null; session.mode = "free"; }
  else { session.topic = topicsList[Number(v)] ?? null; session.mode = session.topic ? "news" : "free"; }
  saveSession();
  renderTopicBar();
  if (v === "own") els.topicOwn.focus();
});
els.topicOwn.addEventListener("input", () => {
  const title = els.topicOwn.value.trim().slice(0, 120);
  session.topic = title ? { area: "Own topic", title, summary: "", opener: "" } : null;
  session.mode = "free";
  saveSession();
  els.topicStart.hidden = !title;
});
els.topicStart.addEventListener("click", () => {
  unlockAudio();
  if (session.topic) send(`Let's talk about this: ${session.topic.title}`);
});

function updateControls() {
  renderTopicBar();
  els.exitEx.hidden = !(session.mode === "exercise" && !session.ended);
  els.analyze.textContent = session.review && session.reviewTurns === session.messages.length ? "Vedi analisi" : "Analizza";
}

// ---------- Analisi di fine sessione ----------
function analysisPayload(s) {
  const isEx = s.mode === "exercise";
  return {
    mode: s.mode ?? "free",
    topic: !isEx && s.topic?.title ? s.topic.title.slice(0, 120) : null,
    exercise: isEx ? { exerciseType: s.exercise.exerciseType, stage: s.exercise.stage, items: s.exercise.items } : null,
    activePoints: (s.activePoints ?? []).slice(0, 5),
    knownPatterns: knownPatterns(registry()),
    // index = posizione nella sessione, 0-based e con utente e tutor insieme (come Turn.index di iOS).
    turns: s.messages.map((m, index) => ({
      index, role: m.role, content: m.content.slice(0, 6000),
      ...(m.role === "user" && m.pronunciation ? { pronunciation: m.pronunciation } : {}),
    })),
  };
}

function showReview(review) {
  renderReview(els.reviewBody, review, catTitle);
  els.reviewDialog.showModal();
}

async function analyzeSession(target = session) {
  if (analyzing) return;
  if (target.review && target.reviewTurns === target.messages.length) { showReview(target.review); return; }
  if (target.messages.filter((m) => m.role === "user").length < 3) { setStatus(CODE_MESSAGES.too_short); return; }
  if (!settings.token) { openSettings(); return; }
  interrupt();
  if (!taxonomy) await loadTaxonomy(); // per i nomi delle categorie e il calcolo dei gruppi
  analyzing = true;
  els.analyze.disabled = true;
  const t0 = performance.now();
  const tick = setInterval(() => setStatus(`Analisi in corso… ${Math.round((performance.now() - t0) / 1000)} s (può durare fino a circa 100 s)`), 1000);
  setStatus("Analisi in corso… (può durare fino a circa 100 s)");
  try {
    const res = await api("/api/analyze", analysisPayload(target));
    if (!res.ok) throw await apiError(res);
    const { review } = await res.json();
    if (!Array.isArray(review?.corrections) || !review.summary) throw new ApiError(CODE_MESSAGES.bad_output);
    target.review = review;
    target.reviewTurns = target.messages.length;
    units = upsertUnit(units, buildUnit(target, review));
    store.set("tutor.units", units);
    if (target === session) { saveSession(); updateControls(); showReview(review); setStatus("Analisi pronta."); }
    else setStatus("Analisi della sessione precedente salvata nel registro.");
  } catch (err) {
    setStatus(`${err instanceof ApiError ? err.message : "Analisi non riuscita: riprova."} Tocca Analizza per riprovare.`);
  } finally {
    clearInterval(tick);
    analyzing = false;
    els.analyze.disabled = false;
  }
}
els.analyze.addEventListener("click", () => analyzeSession());

// ---------- Esercizio a voce ----------
const EX_TYPES_FALLBACK = ["repeat_and_correct", "transform_sentence", "minimal_pairs", "listen_and_repeat_words",
  "prosody_shadowing", "produce_in_context", "targeted_role_play"];
let exPoints = []; // punti attivi mostrati nel menu: stesso ordine delle opzioni

function drillType(category, stage) {
  const family = taxonomy?.categories?.find((c) => c.id === category)?.drillFamily;
  return taxonomy?.drillTable?.[family]?.[stage] ?? "produce_in_context";
}
function setTypeAndItems(type) {
  els.exType.value = type;
  els.exItems.value = taxonomy?.exerciseTypes?.[type]?.items ?? 7;
}

function fillExercise(spec) {
  els.exWeak.value = spec?.weakPoint ?? "";
  if (spec) els.exCategory.value = spec.category;
  els.exStage.value = spec?.stage ?? "controlled";
  setTypeAndItems(spec?.exerciseType ?? drillType(els.exCategory.value, els.exStage.value));
  if (spec) els.exItems.value = spec.items;
  els.exExamples.value = (spec?.examples ?? []).map((e) => `${e.said} | ${e.target}`).join("\n");
  els.exModels.value = (spec?.modelSentences ?? []).join("\n");
}

async function openExerciseDialog() {
  if (!settings.token) { openSettings(); return; }
  if (!taxonomy) await loadTaxonomy();
  const cats = taxonomy?.categories ?? [{ id: "other_error", titleIt: "Altro" }];
  els.exCategory.replaceChildren(...cats.map((c) => new Option(`${taxonomy?.groups?.[c.group] ?? c.group ?? ""}: ${c.titleIt}`.replace(/^: /, ""), c.id)));
  const types = Object.keys(taxonomy?.exerciseTypes ?? {});
  els.exType.replaceChildren(...(types.length ? types : EX_TYPES_FALLBACK).map((t) => new Option(taxonomy?.exerciseTypes?.[t]?.titleIt ?? t, t)));

  const reg = registry();
  exPoints = reg.active;
  els.exPoint.replaceChildren(new Option("Altro punto (compilo io)", "manual"),
    ...exPoints.map((p, i) => new Option(`${p.label} (${catTitle(p.category)})`, String(i))));
  const proposal = proposeExercise(reg, taxonomy);
  if (proposal) { els.exPoint.value = String(exPoints.findIndex((p) => p.key === proposal.key)); fillExercise(proposal); }
  else fillExercise(null);
  els.exInfo.textContent = exPoints.length ? "" : "Nessun punto debole attivo: analizza qualche sessione, oppure compila a mano.";
  els.exDialog.returnValue = "";
  els.exDialog.showModal();
}

els.exPoint.addEventListener("change", () => {
  const p = exPoints[Number(els.exPoint.value)];
  fillExercise(p ? exerciseForPoint(p, taxonomy) : null);
});
els.exCategory.addEventListener("change", () => setTypeAndItems(drillType(els.exCategory.value, els.exStage.value)));
els.exStage.addEventListener("change", () => setTypeAndItems(drillType(els.exCategory.value, els.exStage.value)));
els.exType.addEventListener("change", () => setTypeAndItems(els.exType.value));

function readExercise() {
  const weakPoint = cleanPoint(els.exWeak.value);
  const lines = (el) => el.value.split("\n").map((l) => l.trim()).filter(Boolean);
  const p = exPoints[Number(els.exPoint.value)];
  const category = els.exCategory.value;
  return {
    // key serve solo alla PWA (registro e punto controllato dall'analisi): non va nel corpo della richiesta.
    key: p?.key ?? `${category}/${slug(weakPoint.split(":")[0])}`,
    weakPoint,
    category,
    exerciseType: els.exType.value,
    stage: els.exStage.value,
    items: Math.min(10, Math.max(3, Math.round(Number(els.exItems.value) || 7))),
    examples: lines(els.exExamples).map((l) => l.split("|").map((x) => x.replace(/"/g, "'").trim()))
      .filter(([said, target]) => said && target).slice(0, 4).map(([said, target]) => ({ said: said.slice(0, 120), target: target.slice(0, 120) })),
    modelSentences: lines(els.exModels).slice(0, 4).map((l) => l.replace(/"/g, "'").slice(0, 160)),
  };
}

function startExercise(spec) {
  if (session.messages.length && !(session.review && session.reviewTurns === session.messages.length) &&
      !confirm("La sessione attuale non è stata analizzata. Iniziare comunque l'esercizio?")) return;
  interrupt();
  session = newSession();
  session.mode = "exercise";
  session.exercise = spec;
  session.weakPoints = [];
  // In esercizio l'analisi controlla il solo punto allenato.
  session.activePoints = [{ key: spec.key, label: spec.weakPoint.split(":")[0].slice(0, 80) }];
  session.frozen = true;
  saveSession();
  renderAll();
  unlockAudio();
  send("I'm ready, let's start.");
}

async function finishExercise(target) {
  await speaker.whenIdle(); // lascia finire l'ultima frase del tutor
  target.ended = true;
  if (target === session) { saveSession(); updateControls(); }
  setStatus("Esercizio concluso. Preparo l'analisi…");
  await analyzeSession(target);
}

els.exercise.addEventListener("click", () => { openExerciseDialog(); });
els.exDialog.addEventListener("close", () => { if (els.exDialog.returnValue === "go") startExercise(readExercise()); });
els.exitEx.addEventListener("click", () => {
  interrupt();
  session.ended = true;
  saveSession();
  updateControls();
  if (session.messages.filter((m) => m.role === "user").length >= 3) analyzeSession(session);
  else setStatus("Esercizio interrotto: troppo breve per l'analisi.");
});

// ---------- Avvio ----------
renderAll();
showLatency();
if (!settings.token) openSettings(); else { getEngine().catch(() => {}); loadTaxonomy(); loadTopics(); }
if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js").catch(() => {});
