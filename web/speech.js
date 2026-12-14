// Voce in ingresso. Due motori con la stessa interfaccia push-to-talk:
// - Azure Speech: trascrizione + valutazione di pronuncia e prosodia (consigliato);
// - Web Speech API del browser: solo trascrizione, se Azure non è configurato.

let sdkPromise = null;
function loadAzureSdk() {
  sdkPromise ??= new Promise((resolve, reject) => {
    if (window.SpeechSDK) return resolve(window.SpeechSDK);
    const s = document.createElement("script");
    s.src = "vendor/speech-sdk.js";
    s.onload = () => resolve(window.SpeechSDK);
    s.onerror = () => { sdkPromise = null; reject(new Error("SDK Azure Speech non caricato")); };
    document.head.appendChild(s);
  });
  return sdkPromise;
}

/** Riassume i risultati JSON di Azure di un turno in un oggetto compatto per il proxy e la UI. */
export function summarizeAssessment(segments) {
  let words = [];
  let totals = { overall: 0, accuracy: 0, fluency: 0, prosody: 0, prosodyN: 0, n: 0 };
  for (const seg of segments) {
    const best = seg?.NBest?.[0];
    const pa = best?.PronunciationAssessment;
    const segWords = (best?.Words ?? []).filter((w) => w.PronunciationAssessment);
    if (!pa || segWords.length === 0) continue;
    const k = segWords.length;
    totals.overall += (pa.PronScore ?? 0) * k;
    totals.accuracy += (pa.AccuracyScore ?? 0) * k;
    totals.fluency += (pa.FluencyScore ?? 0) * k;
    if (typeof pa.ProsodyScore === "number") { totals.prosody += pa.ProsodyScore * k; totals.prosodyN += k; }
    totals.n += k;
    words = words.concat(segWords);
  }
  if (totals.n === 0) return null;

  const r = (x) => Math.round(x);
  const scored = words.map((w) => ({
    word: w.Word,
    accuracy: r(w.PronunciationAssessment.AccuracyScore ?? 0),
    error: w.PronunciationAssessment.ErrorType ?? "None",
    phonemes: (w.Phonemes ?? [])
      .map((p) => ({ p: p.Phoneme, score: r(p.PronunciationAssessment?.AccuracyScore ?? 100) }))
      .filter((p) => p.p && p.score < 70)
      .sort((a, b) => a.score - b.score)
      .slice(0, 2),
    prosody: w.PronunciationAssessment.Feedback?.Prosody ?? null,
  }));

  const weak = scored
    .filter((w) => w.accuracy < 80 || w.error === "Mispronunciation")
    .sort((a, b) => a.accuracy - b.accuracy)
    .slice(0, 5)
    .map(({ word, accuracy, error, phonemes }) => ({ word, accuracy, error, phonemes }));

  const prosodyIssues = [];
  if (scored.some((w) => w.error === "Monotone" || w.prosody?.Intonation?.ErrorTypes?.includes("Monotone"))) {
    prosodyIssues.push("monotone delivery, little pitch variation");
  }
  for (let i = 0; i < scored.length && prosodyIssues.length < 4; i++) {
    const br = scored[i].prosody?.Break;
    const types = br?.ErrorTypes ?? [];
    if (types.includes("UnexpectedBreak") && (br.UnexpectedBreak?.Confidence ?? 1) >= 0.75) {
      prosodyIssues.push(`unexpected pause before "${scored[i].word}"`);
    } else if (types.includes("MissingBreak") && (br.MissingBreak?.Confidence ?? 1) >= 0.75) {
      prosodyIssues.push(`missing pause before "${scored[i].word}"`);
    }
  }

  return {
    overall: r(totals.overall / totals.n),
    accuracy: r(totals.accuracy / totals.n),
    fluency: r(totals.fluency / totals.n),
    ...(totals.prosodyN > 0 ? { prosody: r(totals.prosody / totals.prosodyN) } : {}),
    words: weak,
    prosodyIssues,
  };
}

class AzureEngine {
  constructor(getToken) { this.getToken = getToken; this.name = "azure"; }

  async start({ onInterim }) {
    const SDK = await loadAzureSdk();
    const { token, region } = await this.getToken();
    const speechConfig = SDK.SpeechConfig.fromAuthorizationToken(token, region);
    speechConfig.speechRecognitionLanguage = "en-US"; // la prosodia è disponibile solo in en-US
    speechConfig.outputFormat = SDK.OutputFormat.Detailed;
    const audioConfig = SDK.AudioConfig.fromDefaultMicrophoneInput();
    const recognizer = new SDK.SpeechRecognizer(speechConfig, audioConfig);

    const pa = new SDK.PronunciationAssessmentConfig(
      "", // senza testo di riferimento: valutazione del parlato libero
      SDK.PronunciationAssessmentGradingSystem.HundredMark,
      SDK.PronunciationAssessmentGranularity.Phoneme,
      false,
    );
    pa.phonemeAlphabet = "IPA";
    pa.enableProsodyAssessment = true;
    pa.applyTo(recognizer);

    this.segments = [];
    this.texts = [];
    recognizer.recognizing = (_s, e) => onInterim([...this.texts, e.result.text].join(" "));
    recognizer.recognized = (_s, e) => {
      if (e.result.reason !== SDK.ResultReason.RecognizedSpeech || !e.result.text) return;
      this.texts.push(e.result.text);
      try {
        this.segments.push(JSON.parse(e.result.properties.getProperty(SDK.PropertyId.SpeechServiceResponse_JsonResult)));
      } catch { /* segmento senza JSON: resta solo il testo */ }
      onInterim(this.texts.join(" "));
    };
    this.recognizer = recognizer;
    await new Promise((res, rej) => recognizer.startContinuousRecognitionAsync(res, (err) => rej(new Error(err))));
  }

  async stop() {
    const recognizer = this.recognizer;
    if (!recognizer) return { text: "" };
    await new Promise((res) => recognizer.stopContinuousRecognitionAsync(res, res));
    recognizer.close();
    this.recognizer = null;
    return { text: this.texts.join(" ").trim(), pronunciation: summarizeAssessment(this.segments) };
  }
}

class BrowserEngine {
  constructor() {
    this.name = "browser";
    this.Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
  }

  get available() { return Boolean(this.Recognition); }

  async start({ onInterim }) {
    if (!this.Recognition) throw new Error("Riconoscimento vocale non disponibile: usa Safari o Chrome, oppure scrivi.");
    const rec = new this.Recognition();
    rec.lang = "en-US";
    rec.interimResults = true;
    rec.continuous = true;
    this.finalText = "";
    this.ended = new Promise((resolve) => { rec.onend = resolve; });
    rec.onresult = (e) => {
      let interim = "";
      for (let i = e.resultIndex; i < e.results.length; i++) {
        const r = e.results[i];
        if (r.isFinal) this.finalText += r[0].transcript; else interim += r[0].transcript;
      }
      onInterim(this.finalText + interim);
    };
    rec.onerror = (e) => { if (e.error !== "no-speech" && e.error !== "aborted") onInterim(`Microfono: ${e.error}`); };
    rec.start();
    this.rec = rec;
  }

  async stop() {
    if (!this.rec) return { text: "" };
    this.rec.stop();
    await this.ended;
    this.rec = null;
    return { text: this.finalText.trim(), pronunciation: null };
  }
}

/** Sceglie il motore: Azure se il proxy rilascia token, altrimenti il browser. */
export async function createSpeechEngine(api) {
  let cached = null;
  const getToken = async () => {
    if (cached && cached.expires > Date.now()) return cached;
    const res = await api("/api/speech-token");
    if (!res.ok) throw new Error(`Token Azure Speech non disponibile (${res.status})`);
    const { token, region } = await res.json();
    cached = { token, region, expires: Date.now() + 9 * 60_000 };
    return cached;
  };
  try {
    await getToken();
    return new AzureEngine(getToken);
  } catch {
    return new BrowserEngine();
  }
}
