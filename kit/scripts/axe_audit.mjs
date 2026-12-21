#!/usr/bin/env node
/**
 * AXE a11y gate. Runs axe-core (WCAG 2.0/2.1/2.2 A + AA rules) against rendered
 * HTML in headless Chrome and reports violations. Catches what the contrast/state
 * gates can't: ARIA roles, name-role-value, label associations, landmarks,
 * heading order, list structure, button/link names, etc.
 *
 * Usage: node scripts/axe_audit.mjs <file.html> [--dark]
 * Exit 1 if any serious/critical violation (or any AA violation).
 *
 * Requires Playwright (skips cleanly if absent). axe-core is injected from
 * node_modules if present, else from one pinned CDN build whose sha384 is checked
 * before it is injected; a copy that does not match is not run.
 */
import { resolve } from 'node:path';
import { existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { loadPlaywright } from './_playwright.mjs';
let chromium;
try { ({ chromium } = await loadPlaywright()); }
catch {
  // A missing browser must not read as a pass. Without DS_REQUIRE_BROWSER the gate
  // stays skippable for local convenience; CI and accuracy_report set it to 1, so a
  // machine that cannot render fails loudly instead of reporting green on nothing.
  const required = process.env.DS_REQUIRE_BROWSER === "1";
  console.log(`axe_audit: playwright not installed — ${required ? "REQUIRED, FAILING" : "SKIPPED"}`);
  process.exit(required ? 1 : 0);
}

const argv = process.argv.slice(2);
const dark = argv.includes('--dark');
const file = argv.find(a => !a.startsWith('--'));
if (!file) { console.log('usage: node scripts/axe_audit.mjs <file.html> [--dark]'); process.exit(0); }

const browser = await chromium.launch({ channel: 'chrome' }).catch(() => chromium.launch());
const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
await page.goto('file://' + resolve(file), { waitUntil: 'networkidle' }).catch(() => {});
// Before the theme flip: a colour read mid-fade is the old background under the new text.
await page.addStyleTag({ content: '*{transition:none!important;animation:none!important}' });
if (dark) await page.evaluate(() => document.documentElement.setAttribute('data-theme', 'dark'));

// The project's own axe-core when it has one. Otherwise one pinned build from the CDN,
// and only if its bytes are the ones reviewed: the version in a URL says what was asked
// for, not what came back. The hash is of axe-core 4.10.2's axe.min.js as npm publishes
// it; the CDN copy was byte-identical on 2026-12-20. Fetched here and injected as text,
// so the page never loads a script nothing has checked.
const AXE_CDN = 'https://cdnjs.cloudflare.com/ajax/libs/axe-core/4.10.2/axe.min.js';
const AXE_SHA384 = '3NYxCdpLKVHfNs2FHPtg3qqaYuhq85m4mMnlHBlN0JzSpKYKct2PMGYfsKGaKIj4';
const localAxe = resolve('node_modules/axe-core/axe.min.js');
let axeWhy = 'no local copy + no network';
try {
  if (existsSync(localAxe)) await page.addScriptTag({ path: localAxe });
  else {
    const res = await fetch(AXE_CDN);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const body = Buffer.from(await res.arrayBuffer());
    const got = createHash('sha384').update(body).digest('base64');
    if (got !== AXE_SHA384) {
      axeWhy = `the CDN copy is not the reviewed build (sha384-${got})`;
      throw new Error(axeWhy);
    }
    await page.addScriptTag({ content: body.toString('utf8') });
  }
} catch {
  // DS_REQUIRE_BROWSER means the caller (accuracy_report) counts this gate — a silent
  // skip would read as a pass, so it must fail instead.
  if (process.env.DS_REQUIRE_BROWSER) {
    console.error('axe_audit: could not load axe-core (' + axeWhy + ') — FAIL (DS_REQUIRE_BROWSER set)');
    await browser.close(); process.exit(1);
  }
  console.log('axe_audit: could not load axe-core (' + axeWhy + ') — SKIPPED');
  await browser.close(); process.exit(0);
}

const results = await page.evaluate(async () => {
  // eslint-disable-next-line no-undef
  return await axe.run(document, { runOnly: { type: 'tag', values: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'] } });
});
await browser.close();

const v = results.violations || [];
const blocking = v.filter(x => ['serious', 'critical'].includes(x.impact));
const mode = dark ? ' [dark]' : '';
console.log(`axe-core WCAG 2.2 A/AA — ${file}${mode}`);
if (!v.length) { console.log('OK: 0 violations.'); process.exit(0); }
for (const x of v) {
  console.log(`  ${(x.impact || '?').toUpperCase()}  ${x.id}: ${x.help} (${x.nodes.length} node${x.nodes.length > 1 ? 's' : ''})`);
  for (const n of x.nodes.slice(0, 3)) console.log(`      ${n.target.join(' ')}`);
}
console.log(`\n${v.length} violation(s); ${blocking.length} serious/critical.`);
process.exit(blocking.length ? 1 : (v.length ? 1 : 0));
