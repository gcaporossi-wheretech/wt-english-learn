// Prova a fumo della PWA in un browser vero (Chrome installato), contro un proxy già avviato.
// Uso: NODE_PATH=<cartella con playwright-core> node browser.mjs [baseUrl] [token] [cartella schermate]
// Con REAL=1 il proxy ha chiavi vere: i controlli non cercano le frasi fisse del finto servizio ma
// risposte non vuote, e i tempi di attesa sono quelli di Claude vero (analisi con Opus: fino a 2 minuti).
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright-core");

const base = process.argv[2] ?? "http://127.0.0.1:8099";
const token = process.argv[3] ?? "test";
const shots = process.argv[4] ?? ".";
const real = process.env.REAL === "1";
let failed = 0;
const check = (name, ok, detail = "") => { console.log(`${ok ? "ok  " : "FAIL"} ${name}${detail ? ": " + detail : ""}`); if (!ok) failed++; };

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ viewport: { width: 420, height: 900 }, serviceWorkers: "block" });
await context.addInitScript((t) => {
  if (!localStorage.getItem("tutor.settings")) localStorage.setItem("tutor.settings", JSON.stringify({ token: t, weakPoints: [], browserTts: true }));
}, token);
const page = await context.newPage();
const errors = [];
page.on("pageerror", (e) => errors.push(String(e)));
page.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });

await page.goto(base + "/");
await page.waitForTimeout(1500);
check("pagina caricata", (await page.title()) === "English Tutor");
// I temi veri richiedono una ricerca web: la prima chiamata della giornata dura decine di secondi.
if (real) await page.waitForFunction(() => document.querySelectorAll("#topicSelect option").length >= 4, null, { timeout: 110000 }).catch(() => {});
const options = await page.locator("#topicSelect option").allTextContents();
check("temi di attualità nel menu", real ? options.length >= 4 : options.some((o) => o.includes("Sample topic")), options.join(" | ").slice(0, 200));

const say = async (text) => {
  const before = await page.locator("#transcript > *").count();
  await page.fill("#typeInput", text);
  await page.press("#typeInput", "Enter");
  await page.waitForFunction((n) => document.querySelectorAll("#transcript > *").length >= n + 2, before, { timeout: real ? 60000 : 15000 });
  await page.waitForTimeout(real ? 6000 : 800);
};
for (const t of ["I work here since ten years.", "Actually we have forty customers.", "We are agree with the plan."]) await say(t);
const transcript = await page.locator("#transcript").innerText();
check("risposta del tutor nel trascritto", real ? transcript.length > 250 : transcript.includes("Tell me more about your project"), real ? transcript.slice(-200).replace(/\n/g, " / ") : "");
check("nessun tag nel trascritto", !/<\s*(speed|end)/i.test(transcript));
await page.screenshot({ path: `${shots}/pwa-1-conversazione.png` });

await page.click("#analyzeBtn");
await page.waitForSelector("#reviewDialog[open]", { timeout: real ? 130000 : 20000 });
await page.waitForFunction(() => document.querySelector("#reviewBody").innerText.includes("Correzioni"), null, { timeout: real ? 130000 : 20000 });
const review = await page.locator("#reviewBody").innerText();
check("analisi mostrata con una correzione", real ? /Correzioni \([1-9]/.test(review) : review.includes("sample text"), review.slice(0, 260).replace(/\n/g, " / "));
await page.screenshot({ path: `${shots}/pwa-2-analisi.png` });
const units = await page.evaluate(() => JSON.parse(localStorage.getItem("tutor.units") ?? "[]").length);
check("unità salvata nel registro", units === 1, String(units));
await page.click("#reviewDialog button[value=ok]");

await page.click("#exerciseBtn");
await page.waitForSelector("#exerciseDialog[open]");
await page.fill("#exWeak", "present perfect with for and since");
await page.fill("#exItems", "3");
await page.screenshot({ path: `${shots}/pwa-3-esercizio-form.png` });
await page.click("#exerciseDialog button[value=go]");
// L'esercizio apre una sessione nuova: il trascritto riparte da capo, quindi si aspetta la prima battuta del tutor.
await page.waitForFunction(() => !document.querySelector("#exitExBtn").hidden && document.querySelector("#transcript").innerText.length > 60, null, { timeout: real ? 60000 : 15000 });
check("esercizio avviato", true);
if (real) {
  // Con il tutor vero l'esercizio dura quanti giri decide lui: si risponde finché l'app non torna
  // alla conversazione (il pulsante "Esci dall'esercizio" sparisce) o per al massimo 10 giri.
  for (let i = 0; i < 10 && (await page.locator("#exitExBtn").isVisible()); i++) {
    // Alla chiusura l'app lancia da sola l'analisi e apre la finestra: da lì non si scrive più.
    if (await page.locator("#reviewDialog[open]").count()) break;
    try { await say("I've worked here for ten years."); } catch (e) {
      const state = await page.evaluate(() => ({ review: !!document.querySelector("#reviewDialog[open]"), exit: !document.querySelector("#exitExBtn").hidden, status: document.querySelector("#status").innerText, last: document.querySelector("#transcript").innerText.slice(-300) }));
      console.log("stato al timeout del giro " + (i + 1) + ": " + JSON.stringify(state));
      await page.screenshot({ path: `${shots}/pwa-timeout.png` });
      break;
    }
  }
  await page.waitForFunction(() => !!document.querySelector("#reviewDialog[open]") || document.querySelector("#exitExBtn").hidden, null, { timeout: 130000 }).catch(() => {});
  if (await page.locator("#reviewDialog[open]").count()) await page.click("#reviewDialog button[value=ok]").catch(() => {});
  await page.waitForTimeout(4000);
  const after = await page.locator("#transcript").innerText();
  check("esercizio svolto con risposte del tutor", after.length > 300, after.slice(-200).replace(/\n/g, " / "));
  check("esercizio chiuso dal tutor (evento end)", !(await page.locator("#exitExBtn").isVisible()));
} else {
  await say("I've worked here for ten years.");
  await say("I've worked here for ten years.");
  await page.waitForTimeout(3000);
  const after = await page.locator("#transcript").innerText();
  check("esercizio chiuso dal tutor", after.includes("That was the last one"), after.slice(-160).replace(/\n/g, " / "));
}
const after = await page.locator("#transcript").innerText();
check("nessun tag dopo l'esercizio", !/<\s*(speed|end)/i.test(after));
await page.screenshot({ path: `${shots}/pwa-4-esercizio-fine.png` });

// Senza chiave Azure il proxy risponde 501 a speech-token e tts: la PWA ripiega sul browser, non è un errore.
const serious = errors.filter((e) => !e.includes("501"));
check("nessun errore in console", serious.length === 0, serious.slice(0, 5).join(" || "));
await browser.close();
process.exitCode = failed ? 1 : 0;
