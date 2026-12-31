import { chromium } from 'playwright-core';
import { createHash } from 'node:crypto';
const b = await chromium.launch({ channel: 'chrome', args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader'] });
const strict = process.argv[2] === 'strict';
const shots = strict ? [['music','/app/music',1200],['phone','/app/music',390],['login','/app',390],['purch','/app/music/purchases',1200],['landing','/',800]] : [['music','/app/music',1200]];
for (const [name, path, width] of shots) {
  const c = await b.newContext({ viewport: { width, height: 850 } }); const p = await c.newPage();
  p.on('console', (m) => console.log(`LOG|${name}|${m.type()}|${m.text().slice(0, 400).replaceAll('\n',' ')}`));
  p.on('pageerror', (e) => console.log(`PAGEERR|${name}|${String(e).slice(0, 300)}`));
  p.on('requestfailed', (r) => console.log(`FAILED|${name}|${r.url().slice(0,160)}|${r.failure()?.errorText}`));
  p.on('response', (r) => { if (r.status() >= 400) console.log(`STATUS|${name}|${r.status()}|${r.url().slice(0,160)}`); });
  const res = await p.goto('http://localhost:5055' + path); console.log(`HEAD|${name}|${res.status()}|${JSON.stringify(res.headers())}`);
  await p.waitForTimeout(14000);
  console.log(`URL|${name}|${p.url()}`);
  if (!strict) {
    const scripts = await p.evaluate(() => [...document.scripts].filter((s) => !s.src).map((s) => s.textContent));
    for (const s of scripts) console.log('SCRIPT|' + 'sha256-' + createHash('sha256').update(s).digest('base64') + '|' + JSON.stringify(s));
    console.log('SRC|' + JSON.stringify(await p.evaluate(() => [...document.scripts].map((s) => s.src).filter(Boolean))));
    console.log('RES|' + JSON.stringify(await p.evaluate(() => [...new Set(performance.getEntriesByType('resource').map((r) => new URL(r.name).origin))])));
  } else {
    // A script that someone slipped in.
    const ran = await p.evaluate(async () => { const s = document.createElement('script'); s.textContent = 'window.bad = 1'; document.head.append(s); const i = new Image(); i.setAttribute('onerror', 'window.bad = 2'); i.src = 'nope:x'; document.body.append(i); await new Promise((r) => setTimeout(r, 500)); return window.bad ?? 'blocked'; });
    console.log(`XSS|${name}|${ran}`);
    const s = (await p.screenshot({ type: 'jpeg', quality: 60 })).toString('base64');
    for (let i = 0; i < s.length; i += 4000) console.log(`IMG|${name}|${s.slice(i, i + 4000)}`);
  }
  await c.close();
}
await b.close();
