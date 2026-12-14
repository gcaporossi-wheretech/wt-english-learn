// PWA minima del tutor: voce (Azure Speech con valutazione di pronuncia, o STT del browser)
// -> proxy /api/chat (SSE) -> TTS frase per frase.
import { createSpeechEngine } from "./speech.js";

const $ = (id) => document.getElementById(id);
const els = {
  transcript: $("transcript"), status: $("status"), mic: $("micBtn"), engine: $("engine"), wrap: $("wrapBtn"),
  newBtn: $("newBtn"), exportBtn: $("exportBtn"), typeForm: $("typeForm"), typeInput: $("typeInput"),
  latency: $("latency"), settingsBtn: $("settingsBtn"), settings: $("settings"),
  tokenInput: $("tokenInput"), weakInput: $("weakInput"), browserTtsInput: $("browserTtsInput"),
};

const store = {
  get: (k, d) => { try { return JSON.parse(localStorage.getItem(k)) ?? d; } catch { return d; } },
  set: (k, v) => localStorage.setItem(k, JSON.stringify(v)),
};

let settings = store.get("tutor.settings", { token: "", weakPoints: [], browserTts: false });
let session = store.get("tutor.session", null) ?? newSession();
let latencies = store.get("tutor.latencies", []);
let inflight = null;
// Velocità chiesta a voce ("slower, please"): il proxy la manda come evento "speed".
let ttsSpeed = "normal";
const BROWSER_RATE = { slow: 0.8, normal: 1, fast: 1.1 };

function newSession() {
  return { id: crypto.randomUUID(), startedAt: new Date().toISOString(), messages: [] };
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
  constructor() { this.queue = []; this.playing = false; this.onFirstAudio = null; this.serverTts = !settings.browserTts; this.gen = 0; }
  reset() {
    this.gen++; // invalida la catena di riproduzione in corso
    this.queue = []; this.playing = false; this.onFirstAudio = null;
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
    if (!item) { this.playing = false; if (!inflight) setStatus("Tocca il microfono e rispondi."); return; }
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
function api(path, body, signal) {
  const headers = { Authorization: `Bearer ${settings.token}` };
  if (body === undefined) return fetch(path, { headers, signal });
  return fetch(path, {
    method: "POST",
    headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal,
  });
}

async function send(text, pronunciation = null) {
  text = text.trim();
  if (!text) return;
  if (!settings.token) { openSettings(); return; }
  interrupt();
  const tSend = performance.now();
  const turn = { role: "user", content: text };
  if (pronunciation) turn.pronunciation = pronunciation;
  session.messages.push(turn);
  saveSession();
  addBubble("user", text, pronunciation);
  setStatus("Il tutor sta rispondendo…");

  const controller = new AbortController();
  inflight = controller;
  const bubble = addBubble("assistant", "…");
  let reply = "";
  speaker.onFirstAudio = () => recordLatency(performance.now() - tSend);
  const splitter = makeSentenceSplitter((s) => speaker.enqueue(s));

  try {
    const isFirstTurn = session.messages.length === 1;
    const res = await api("/api/chat", {
      messages: session.messages,
      weakPoints: isFirstTurn ? settings.weakPoints : [],
    }, controller.signal);
    if (res.status === 401) throw new Error("Token non valido: controlla le impostazioni");
    if (!res.ok || !res.body) throw new Error((await res.json().catch(() => ({}))).error ?? `Errore ${res.status}`);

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
        const evt = JSON.parse(data);
        if (evt.type === "text") {
          reply += evt.text;
          bubble.textContent = reply;
          els.transcript.scrollTop = els.transcript.scrollHeight;
          splitter.push(evt.text);
        } else if (evt.type === "speed") {
          ttsSpeed = evt.value;
        } else if (evt.type === "error") {
          throw new Error(evt.error);
        }
      }
    }
    splitter.flush();
    if (reply) {
      session.messages.push({ role: "assistant", content: reply });
      saveSession();
    } else {
      bubble.remove();
    }
  } catch (err) {
    if (err.name === "AbortError") {
      // Interrotto dall'utente: teniamo la parte già detta, così la storia resta coerente.
      if (reply) { session.messages.push({ role: "assistant", content: reply }); saveSession(); }
      else bubble.remove();
    } else {
      bubble.remove();
      // Il turno dell'utente non ha avuto risposta: lo togliamo per poterlo ripetere.
      session.messages.pop();
      saveSession();
      setStatus(err.message);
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

els.wrap.addEventListener("click", () => { unlockAudio(); send("Let's wrap up for today."); });

els.newBtn.addEventListener("click", () => {
  if (session.messages.length && !confirm("Iniziare una nuova sessione? Esporta prima quella attuale se ti serve.")) return;
  interrupt();
  session = newSession();
  saveSession();
  renderAll();
  setStatus("Nuova sessione. Tocca il microfono e parla in inglese.");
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
  if (settings.token) getEngine().catch(() => {});
});

// ---------- Avvio ----------
renderAll();
showLatency();
if (!settings.token) openSettings(); else getEngine().catch(() => {});
if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js").catch(() => {});
