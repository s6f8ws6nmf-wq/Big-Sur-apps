'use strict';
// Automatické aktualizácie: nová verzia = posledný GitHub Release „latest“ (ZIP s číslom verzie v názve).
// Stiahne sa v appke (bez karantény → bez Gatekeepera), po ukončení sa .app vymení a spustí znova.
const { app, dialog, net, Notification } = require('electron');
const { spawn, execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const os = require('os');

const REPO = 's6f8ws6nmf-wq/Big-Sur-apps';
const API = `https://api.github.com/repos/${REPO}/releases/tags/latest`;
const ARCH = process.arch === 'arm64' ? 'AppleSilicon' : 'Intel';

let busy = false;
let ctx = { win: () => null, beforeQuit: () => {}, name: '' };

const log = (m) => { try { fs.appendFileSync(path.join(app.getPath('userData'), 'update.log'), `${new Date().toISOString()} ${m}\n`); } catch (_) {} };
const parts = (v) => String(v).split('.').map((x) => parseInt(x, 10) || 0);
function newer(a, b) { const x = parts(a), y = parts(b); for (let i = 0; i < 3; i++) { if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0); } return false; }
function bundlePath() { const p = path.resolve(process.execPath, '..', '..', '..'); return p.endsWith('.app') ? p : null; }

// Súkromný repozitár (ako v TC Loggeri): read-only token (Contents: Read) sa pri zostavení uloží do appky zo secretu UPDATE_TOKEN
// (súbor update-token.txt, nie je v repozitári). Bez neho appka skúša verejný prístup.
const TOKEN = (() => { try { return fs.readFileSync(path.join(app.getAppPath(), 'update-token.txt'), 'utf8').trim(); } catch (_) { return ''; } })();
const hdr = (accept) => Object.assign({ Accept: accept || 'application/vnd.github+json', 'User-Agent': 'WhatsApp-Big-Sur' }, TOKEN ? { Authorization: 'Bearer ' + TOKEN } : {});

// asset API URL → krátkodobá podpísaná URL (GitHub odpovie presmerovaním; netreba token)
function signedUrl(apiUrl) {
  return new Promise((resolve, reject) => {
    const req = net.request({ url: apiUrl, redirect: 'manual' });
    for (const [k, v] of Object.entries(hdr('application/octet-stream'))) req.setHeader(k, v);
    req.on('redirect', (_c, _m, url) => { resolve(url); try { req.abort(); } catch (_) {} });
    req.on('response', (res) => reject(new Error('GitHub HTTP ' + res.statusCode)));
    req.on('error', reject);
    req.end();
  });
}

async function latest() {
  const r = await net.fetch(API + '?t=' + Date.now(), { headers: hdr(), cache: 'no-store' });
  if (r.status === 404 || r.status === 401) { const e = new Error('private'); e.code = 404; throw e; }
  if (!r.ok) throw new Error('HTTP ' + r.status);
  const j = await r.json();
  for (const a of j.assets || []) {
    const m = new RegExp(`^WhatsApp-Big-Sur-(\\d+\\.\\d+\\.\\d+)-${ARCH}\\.zip$`).exec(a.name);
    if (m) return { version: m[1], url: TOKEN ? a.url : a.browser_download_url, api: !!TOKEN, size: a.size };
  }
  return null;
}

async function download(url, dest, onProgress, api) {
  if (api) url = await signedUrl(url);
  const r = await net.fetch(url, { headers: { 'User-Agent': 'WhatsApp-Big-Sur' } });
  if (!r.ok) throw new Error('HTTP ' + r.status);
  const total = +r.headers.get('content-length') || 0;
  const out = fs.createWriteStream(dest);
  let got = 0;
  const reader = r.body.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    got += value.length; out.write(Buffer.from(value));
    if (total) onProgress(got / total);
  }
  await new Promise((res, rej) => { out.end(res); out.on('error', rej); });
}

async function install(info) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'wbs-upd-'));
  const zip = path.join(dir, 'u.zip');
  const w = ctx.win();
  const title = w && w.getTitle();
  try {
    await download(info.url, zip, (p) => { if (w && !w.isDestroyed()) { w.setProgressBar(p); w.setTitle(`${ctx.name} – sťahujem aktualizáciu ${Math.round(p * 100)} %`); } }, info.api);
    execFileSync('/usr/bin/ditto', ['-x', '-k', zip, path.join(dir, 'x')]);
    const newApp = path.join(dir, 'x', fs.readdirSync(path.join(dir, 'x')).find((f) => f.endsWith('.app')));
    const plist = fs.readFileSync(path.join(newApp, 'Contents', 'Info.plist'), 'utf8');
    if (!plist.includes(`<string>${info.version}</string>`)) throw new Error('Stiahnutý balík má inú verziu');
    const old = bundlePath();
    if (!old) throw new Error('Appka nebeží z .app');
    fs.accessSync(path.dirname(old), fs.constants.W_OK);
    const sh = path.join(dir, 'swap.sh');
    fs.writeFileSync(sh, `#!/bin/bash
PID=$1; NEW="$2"; OLD="$3"
exec >>"$4" 2>&1
while kill -0 $PID 2>/dev/null; do sleep 0.5; done
sleep 0.5
rm -rf "$OLD.bak"
if mv "$OLD" "$OLD.bak" && mv "$NEW" "$OLD"; then rm -rf "$OLD.bak"; else echo "výmena zlyhala"; [ ! -d "$OLD" ] && mv "$OLD.bak" "$OLD"; fi
xattr -cr "$OLD" 2>/dev/null
open "$OLD"
`, { mode: 0o755 });
    log(`install ${info.version}`);
    spawn('/bin/bash', [sh, String(process.pid), newApp, old, path.join(app.getPath('userData'), 'update.log')], { detached: true, stdio: 'ignore' }).unref();
    ctx.beforeQuit(); app.quit();
  } catch (e) {
    log('chyba: ' + e.message);
    if (w && !w.isDestroyed()) { w.setProgressBar(-1); w.setTitle(title); }
    dialog.showMessageBox(w || undefined, { type: 'error', message: 'Aktualizácia sa nepodarila', detail: `${e.message}\\n\\nStiahni novú verziu ručne zo stránky vydaní na GitHube.` });
  }
}

async function check(manual) {
  if (busy) return; busy = true;
  try {
    if (!app.isPackaged && !process.env.WBS_UPD_TEST) { if (manual) dialog.showMessageBox({ message: 'Aktualizácie fungujú iba v nainštalovanej appke.' }); return; }
    const info = await latest();
    const cur = app.getVersion();
    log(`check: aktuálna ${cur}, na serveri ${info ? info.version : '-'}`);
    if (info && newer(info.version, cur)) {
      const w = ctx.win();
      const r = await dialog.showMessageBox(w || undefined, {
        type: 'info', buttons: ['Aktualizovať teraz', 'Neskôr'], defaultId: 0, cancelId: 1,
        message: `Je dostupná nová verzia ${info.version}`, detail: `Máš ${cur}. Appka sa stiahne, vymení a sama sa znova spustí.`,
      });
      if (r.response === 0) await install(info);
    } else if (manual) {
      dialog.showMessageBox(ctx.win() || undefined, { type: 'info', message: 'Máš najnovšiu verziu', detail: `${ctx.name} ${cur}` });
    }
  } catch (e) {
    log('check zlyhal: ' + e.message);
    if (manual) dialog.showMessageBox(ctx.win() || undefined, { type: 'warning', message: 'Aktualizácie sa nepodarilo skontrolovať',
      detail: e.code === 404 ? 'Stránka vydaní je súkromná a appka nemá prístupový kľúč (secret UPDATE_TOKEN pri zostavení).' : e.message });
  } finally { busy = false; }
}

function init(c) {
  ctx = Object.assign(ctx, c);
  setTimeout(() => check(false), 15000);
  setInterval(() => check(false), 4 * 3600 * 1000);
}

module.exports = { init, check };
