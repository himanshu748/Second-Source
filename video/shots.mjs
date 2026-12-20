import puppeteer from "puppeteer-core";
const [chrome, out, base] = process.argv.slice(2);
const sleep = ms => new Promise(r => setTimeout(r, ms));
const browser = await puppeteer.launch({ executablePath: chrome, args: ["--no-sandbox", "--force-device-scale-factor=1"] });
const page = await browser.newPage();
await page.setViewport({ width: 1920, height: 1080, deviceScaleFactor: 1 });
await page.goto(base, { waitUntil: "networkidle0", timeout: 120000 });
await sleep(4000);
await page.screenshot({ path: `${out}/ss-top.png` });
await page.screenshot({ path: `${out}/ss-full.png`, fullPage: true });
const run = await page.$("#btn-run-opt"); if (run) { await run.click(); await sleep(6000); }
await page.screenshot({ path: `${out}/ss-opt-full.png`, fullPage: true });
const shot = async (sel, name) => { const el = await page.$(sel); if (el) await el.screenshot({ path: `${out}/${name}.png` }); };
await shot("#panel-optimizer", "ss-panel-optimizer");
for (const tab of ["suppliers", "fefo", "humidity", "revenue", "transient"]) {
  await page.click(`[data-tab="${tab}"]`); await sleep(2500);
  if (tab === "fefo") { const b = await page.$("#btn-fefo-query"); if (b) { await b.click(); await sleep(3000); } }
  if (tab === "transient") { const b = await page.$("#btn-demo-quote"); if (b) { await b.click(); await sleep(3000); } }
  await shot(`#panel-${tab}`, `ss-panel-${tab}`);
  await page.screenshot({ path: `${out}/ss-view-${tab}.png` });
}
await browser.close();
