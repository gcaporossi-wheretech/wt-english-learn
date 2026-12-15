// Prova a fumo della PWA in un browser vero (Chrome installato), contro un proxy già avviato.
// Uso: NODE_PATH=<cartella con playwright-core> node browser.mjs [baseUrl] [token] [cartella schermate]
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { chromium } = require("playwright-core");

const base = process.argv[2] ?? "http://127.0.0.1:8099";
const token = process.argv[3] ?? "test";
const shots = process.argv[4] ?? ".";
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
const options = await page.locator("#topicSelect option").allTextContents();
check("temi di attualità nel menu", options.some((o) => o.includes("Sample topic")), options.join(" | "));

const say = async (text) => {
  const before = await page.locator("#transcript > *").count();
  await page.fill("#typeInput", text);
  await page.press("#typeInput", "Enter");
  await page.waitForFunction((n) => document.querySelectorAll("#transcript > *").length >= n + 2, before, { timeout: 15000 });
  await page.waitForTimeout(800);
};
for (const t of ["I work here since ten years.", "Actually we have forty customers.", "We are agree with the plan."]) await say(t);
const transcript = await page.locator("#transcript").innerText();
check("risposta del tutor nel trascritto", transcript.includes("Tell me more about your project"));
check("nessun tag nel trascritto", !/<\s*(speed|end)/i.test(transcript));
await page.screenshot({ path: `${shots}/pwa-1-conversazione.png` });

await page.click("#analyzeBtn");
await page.waitForSelector("#reviewDialog[open]", { timeout: 20000 });
await page.waitForFunction(() => document.querySelector("#reviewBody").innerText.length > 40, null, { timeout: 20000 });
const review = await page.locator("#reviewBody").innerText();
check("analisi mostrata con una correzione", review.includes("sample text"), review.slice(0, 120).replace(/\n/g, " / "));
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
await page.waitForFunction(() => document.querySelector("#transcript").innerText.includes("Repeat after me"), null, { timeout: 15000 });
check("esercizio avviato", true);
await say("I've worked here for ten years.");
await say("I've worked here for ten years.");
await page.waitForTimeout(3000);
const after = await page.locator("#transcript").innerText();
check("esercizio chiuso dal tutor", after.includes("That was the last one"), after.slice(-160).replace(/\n/g, " / "));
check("nessun tag dopo l'esercizio", !/<\s*(speed|end)/i.test(after));
await page.screenshot({ path: `${shots}/pwa-4-esercizio-fine.png` });

// Senza chiave Azure il proxy risponde 501 a speech-token e tts: la PWA ripiega sul browser, non è un errore.
const real = errors.filter((e) => !e.includes("501"));
check("nessun errore in console", real.length === 0, real.slice(0, 5).join(" || "));
await browser.close();
process.exitCode = failed ? 1 : 0;
