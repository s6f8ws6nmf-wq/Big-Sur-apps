'use strict';
const { app, powerSaveBlocker, BrowserWindow, WebContentsView, Menu, shell, session, dialog, ipcMain, Notification, nativeTheme } = require('electron');
const path = require('path');
const fs = require('fs');
const bridge = require('./wa-bridge');
const updater = require('./updater');

const NAME = 'WhatsApp Big Sur';
const HOME = process.env.WBS_HOME || 'https://web.whatsapp.com/';   // WBS_HOME iba pre testy
const PARTITION = 'persist:whatsapp';
// Chromium 128 (Electron 32) – ohlási sa ako obyčajný Chrome, aby ho WhatsApp Web bral ako podporovaný prehliadač.
const UA = `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${process.versions.chrome} Safari/537.36`;

// Aby skryté okno nebolo utlmené (inak WhatsApp na pozadí nedostáva správy, nechodí odznak ani notifikácie)
for (const f of ['disable-renderer-backgrounding', 'disable-background-timer-throttling', 'disable-backgrounding-occluded-windows']) app.commandLine.appendSwitch(f);
app.setName(NAME);
if (!app.requestSingleInstanceLock()) { app.quit(); }

let win = null;
let wa = null;      // WhatsApp Web
let side = null;    // postranný panel s pripnutými chatmi
const SIDE_W = 250, TOP_H = 58;
const GENERIC = /^(info o skupine|info o kontakte|údaje o profile|údaje o skupine|group info|contact info|profile details|click here for|klikni|business info|info o firme)/i;
let settings = { pins: [], side: true, layout: 'top', info: {} };
let scanData = { loggedIn: false, current: '', chats: {} };
let titleBadge = 0;
const lastUnread = {};          // chat → posledný známy počet neprečítaných (na zistenie nových správ)
const notifiedAt = {};          // chat → kedy WhatsApp sám ukázal notifikáciu (aby sa neduplikovala)
let baseline = false;
const notify = (title, body, onClick) => {
  if (process.env.WBS_TEST) console.log('NOTIFY', title, '|', body);
  const n = new Notification({ title, body });
  if (onClick) n.on('click', onClick);
  n.show();
};
const settingsFile = () => path.join(app.getPath('userData'), 'settings.json');
function loadSettings() { try { Object.assign(settings, JSON.parse(fs.readFileSync(settingsFile(), 'utf8'))); } catch (_) {} if (!Array.isArray(settings.pins)) settings.pins = []; settings.pins = settings.pins.filter((n) => n && !GENERIC.test(n)); }
function saveSettings() { try { fs.writeFileSync(settingsFile(), JSON.stringify(settings, null, 1)); } catch (_) {} }
let quitting = false;
let retryTimer = null;

function isWhatsApp(url) {
  try {
    const h = new URL(url).hostname.toLowerCase();
    return h === 'whatsapp.com' || h.endsWith('.whatsapp.com') || h.endsWith('.whatsapp.net') || h === 'wa.me';
  } catch (_) { return false; }
}

function setupSession() {
  const ses = session.fromPartition(PARTITION);
  ses.setUserAgent(UA);
  ses.setPermissionRequestHandler((wc, permission, cb) => {
    cb(['notifications', 'media', 'clipboard-read', 'clipboard-sanitized-write', 'fullscreen', 'mediaKeySystem', 'audioCapture', 'videoCapture'].includes(permission));
  });
  ses.setPermissionCheckHandler(() => true);
  // Stiahnuté súbory idú rovno do priečinka Stiahnuté
  ses.on('will-download', (e, item) => {
    const dest = path.join(app.getPath('downloads'), item.getFilename());
    item.setSavePath(dest);
    item.once('done', (ev, state) => {
      if (state === 'completed') {
        app.dock && app.dock.downloadFinished(dest);
        const n = new Notification({ title: 'Stiahnuté', body: path.basename(dest) });
        n.on('click', () => shell.showItemInFolder(dest));
        n.show();
      }
    });
  });
  return ses;
}

function loadHome() {
  clearTimeout(retryTimer);
  if (wa && !wa.webContents.isDestroyed()) wa.webContents.loadURL(HOME, { userAgent: UA });
}

function layout() {
  if (!win || win.isDestroyed()) return;
  const [w, h] = win.getContentSize();
  const top = settings.layout === 'top';
  const on = settings.side;
  if (top) {
    const th = on ? TOP_H : 0;
    side.setBounds({ x: 0, y: 0, width: w, height: th });
    wa.setBounds({ x: 0, y: th, width: w, height: Math.max(0, h - th) });
  } else {
    const sw = on ? SIDE_W : 0;
    side.setBounds({ x: 0, y: 0, width: sw, height: h });
    wa.setBounds({ x: sw, y: 0, width: Math.max(0, w - sw), height: h });
  }
  side.setVisible(on);
}

function setLayout(l) {
  settings.layout = l; settings.side = true; saveSettings(); layout(); pushState();
  const m = Menu.getApplicationMenu();
  for (const [id, v] of [['lay-top', 'top'], ['lay-side', 'side']]) { const it = m && m.getMenuItemById(id); if (it) it.checked = l === v; }
  const it = m && m.getMenuItemById('side'); if (it) it.checked = true;
}

function setSide(v) {
  settings.side = v; saveSettings(); layout(); pushState();
  const item = Menu.getApplicationMenu() && Menu.getApplicationMenu().getMenuItemById('side');
  if (item) item.checked = v;
}

function pushState() {
  if (!side || side.webContents.isDestroyed()) return;
  const pins = settings.pins.map((n) => { const c = settings.info[n] || {}; return { name: n, unread: c.unread || 0, preview: c.preview || '', avatar: c.avatar || (settings.avatars && settings.avatars[n]) || '' }; });
  side.webContents.send('state', { layout: settings.layout, pins, current: scanData.current || '', loggedIn: !!scanData.loggedIn });
}

function updateBadge() {
  let n = titleBadge;
  if (!n) n = Object.values(scanData.chats || {}).filter((c) => c.unread > 0 && !c.muted).length;
  if (app.dock) app.dock.setBadge(n ? String(n) : '');
}

function windowFocused() { return !!(win && !win.isDestroyed() && win.isVisible() && win.isFocused() && !win.isMinimized()); }

// Záložné upozornenie: ak WhatsApp sám nenotifikoval (utlmená stránka, zakázané povolenie), upozorní appka podľa nárastu neprečítaných
function checkNew(chats) {
  if (!baseline) { for (const n in chats) lastUnread[n] = chats[n].unread; baseline = true; return; }
  for (const name in chats) {
    const c = chats[name], before = lastUnread[name];
    lastUnread[name] = c.unread;
    if (c.unread > 0 && c.unread > (before === undefined ? 0 : before) && !c.muted && !(windowFocused() && scanData.current === name)) {
      setTimeout(() => {
        if (Date.now() - (notifiedAt[name] || 0) < 15000) return;      // WhatsApp už upozornil sám
        notify(name, settings.noPreview ? 'Nová správa' : (c.preview || `Nové správy: ${c.unread}`), () => { showWindow(); openChat(name); });
      }, 4000);
    }
  }
}

async function scan() {
  if (!wa || wa.webContents.isDestroyed() || wa.webContents.isLoading()) return;
  try {
    const r = await wa.webContents.executeJavaScript(bridge.scan);
    if (r && typeof r === 'object') {
      if (r.loggedIn) checkNew(r.chats); else baseline = false;
      scanData = r;
      // pripnuté chaty: posledné známe info (ostáva aj po reštarte a keď chat práve nie je v zozname)
      let ch = false; settings.avatars = settings.avatars || {}; settings.info = settings.info || {};
      for (const n of settings.pins) {
        const c = r.chats[n]; if (!c) continue;
        const o = settings.info[n] || {};
        if (o.unread !== c.unread || o.preview !== c.preview) { settings.info[n] = { unread: c.unread, preview: c.preview }; ch = true; }
        if (c.avatar && settings.avatars[n] !== c.avatar) { settings.avatars[n] = c.avatar; ch = true; }
      }
      if (ch) saveSettings();
      updateBadge();
      pushState();
    }
  } catch (_) {}
}

async function openChat(name) {
  if (!wa || wa.webContents.isDestroyed()) return;
  try { await wa.webContents.executeJavaScript(bridge.open(String(name))); } catch (_) {}
  wa.webContents.focus();
  setTimeout(scan, 400);
}

function createWindow() {
  win = new BrowserWindow({
    width: 1220, height: 800, minWidth: 760, minHeight: 500,
    title: NAME, backgroundColor: nativeTheme.shouldUseDarkColors ? '#111b21' : '#f0f2f5',
  });
  wa = new WebContentsView({ webPreferences: {
    partition: PARTITION, preload: path.join(__dirname, 'preload.js'),
    contextIsolation: true, nodeIntegration: false, sandbox: false, spellcheck: true, backgroundThrottling: false,
  } });
  side = new WebContentsView({ webPreferences: {
    preload: path.join(__dirname, 'panel', 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: true, backgroundThrottling: false,
  } });
  win.contentView.addChildView(side);
  win.contentView.addChildView(wa);
  side.webContents.loadFile(path.join(__dirname, 'panel', 'index.html'));
  win.on('resize', layout);
  win.on('enter-full-screen', layout); win.on('leave-full-screen', layout);
  layout();
  const wc = wa.webContents;
  wc.setUserAgent(UA);

  // Externé odkazy do bežného prehliadača, WhatsApp zostáva v okne
  wc.setWindowOpenHandler(({ url }) => {
    if (/^(https?|mailto|tel):/i.test(url) && !(isWhatsApp(url) && new URL(url).hostname === 'web.whatsapp.com')) shell.openExternal(url);
    return { action: 'deny' };
  });
  wc.on('will-navigate', (e, url) => {
    if (!isWhatsApp(url)) { e.preventDefault(); if (/^(https?|mailto|tel):/i.test(url)) shell.openExternal(url); }
  });

  // Odznak na ikone v Docku z titulku „(3) WhatsApp“
  wc.on('page-title-updated', (e, title) => {
    const m = /^\((\d+)\)/.exec(title);
    titleBadge = m ? +m[1] : 0; updateBadge();
  });

  // Chyba siete → skúsiť znova
  wc.on('did-fail-load', (e, code, desc, url, isMain) => {
    if (!isMain || code === -3) return;
    const msg = String(desc).replace(/[&<]/g, '');
    wc.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(
      `<!doctype html><meta charset=utf-8><body style="font:14px -apple-system,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;background:#f0f2f5;color:#444"><div style="text-align:center"><h2>WhatsApp sa nepodarilo načítať</h2><p>${msg}</p><p>Skúsim to znova o 10 sekúnd…</p><button onclick="location.href='${HOME}'" style="font-size:14px;padding:6px 18px">Skúsiť hneď</button></div>`));
    clearTimeout(retryTimer);
    retryTimer = setTimeout(loadHome, 10000);
  });
  wc.on('render-process-gone', () => loadHome());

  wc.on('context-menu', (e, p) => {
    const items = [];
    if (p.linkURL) items.push({ label: 'Otvoriť odkaz v prehliadači', click: () => shell.openExternal(p.linkURL) }, { label: 'Kopírovať odkaz', click: () => require('electron').clipboard.writeText(p.linkURL) }, { type: 'separator' });
    if (p.isEditable) items.push({ role: 'cut', label: 'Vystrihnúť' }, { role: 'copy', label: 'Kopírovať' }, { role: 'paste', label: 'Vložiť' }, { role: 'selectAll', label: 'Vybrať všetko' });
    else if (p.selectionText) items.push({ role: 'copy', label: 'Kopírovať' });
    if (items.length) Menu.buildFromTemplate(items).popup({ window: win });
  });

  // Zatvorenie okna ho iba skryje – WhatsApp ostane pripojený a notifikuje (⌘Q ukončí)
  win.on('close', (e) => { if (!quitting) { e.preventDefault(); win.hide(); } });
  loadHome();
  wc.setBackgroundThrottling(false);
  setInterval(scan, 2000);
}

function showWindow() {
  if (!app.isReady()) return;          // „activate“ môže prísť skôr, než je Electron pripravený (pád „Cannot create BrowserWindow before app is ready“)
  if (!win || win.isDestroyed()) createWindow();
  if (win.isMinimized()) win.restore();
  win.show(); if (wa) wa.webContents.focus();
}

async function pinCurrent() {
  await scan();
  const n = scanData.current;
  if (n && !GENERIC.test(n) && !settings.pins.includes(n)) { settings.pins.push(n); saveSettings(); if (!settings.side) setSide(true); pushState(); }
}

ipcMain.on('panel:ready', pushState);
ipcMain.on('panel:pin', pinCurrent);
ipcMain.on('panel:hide', () => setSide(false));
ipcMain.on('panel:layout', () => setLayout(settings.layout === 'top' ? 'side' : 'top'));
ipcMain.on('panel:unpin', (e, n) => { settings.pins = settings.pins.filter((x) => x !== n); saveSettings(); pushState(); });
ipcMain.on('panel:move', (e, from, to) => {
  if (!(from >= 0 && from < settings.pins.length && to >= 0 && to < settings.pins.length)) return;
  const [x] = settings.pins.splice(from, 1); settings.pins.splice(to, 0, x); saveSettings(); pushState();
});
ipcMain.on('panel:open', (e, name) => openChat(name));
ipcMain.on('wbs:notified', (e, t) => { notifiedAt[String(t)] = Date.now(); });

async function resetData() {
  const r = await dialog.showMessageBox(win, {
    type: 'warning', buttons: ['Vymazať a načítať znova', 'Zrušiť'], defaultId: 1, cancelId: 1,
    message: 'Vymazať údaje WhatsAppu?',
    detail: 'Vymažú sa cookies, vyrovnávacia pamäť a prihlásenie – potom znova naskenuješ QR kód v telefóne. Správy ostanú v telefóne.',
  });
  if (r.response !== 0) return;
  const ses = session.fromPartition(PARTITION);
  await ses.clearStorageData(); await ses.clearCache();
  loadHome();
}

function buildMenu() {
  const t = [
    { label: NAME, submenu: [
      { role: 'about', label: `O aplikácii ${NAME}` }, { type: 'separator' },
      { label: 'Spustiť po prihlásení do Macu', type: 'checkbox', checked: app.getLoginItemSettings().openAtLogin, click: (m) => app.setLoginItemSettings({ openAtLogin: m.checked }) },
      { label: 'Hľadať aktualizácie…', click: () => updater.check(true) },
      { label: 'Vymazať údaje WhatsAppu a načítať znova…', accelerator: 'Alt+Shift+CmdOrCtrl+R', click: resetData },
      { type: 'separator' },
      { role: 'hide', label: `Skryť ${NAME}` }, { role: 'hideOthers', label: 'Skryť ostatné' }, { role: 'unhide', label: 'Zobraziť všetko' },
      { type: 'separator' }, { role: 'quit', label: `Ukončiť ${NAME}` } ] },
    { label: 'Upraviť', submenu: [
      { role: 'undo', label: 'Späť' }, { role: 'redo', label: 'Znova' }, { type: 'separator' },
      { role: 'cut', label: 'Vystrihnúť' }, { role: 'copy', label: 'Kopírovať' }, { role: 'paste', label: 'Vložiť' },
      { role: 'pasteAndMatchStyle', label: 'Vložiť ako čistý text' }, { role: 'selectAll', label: 'Vybrať všetko' } ] },
    { label: 'Zobraziť', submenu: [
      { id: 'side', label: 'Pripnuté chaty (zobraziť / skryť)', type: 'checkbox', checked: settings.side, accelerator: 'Ctrl+CmdOrCtrl+S', click: (m) => setSide(m.checked) },
      { id: 'lay-top', label: 'Pripnuté chaty: lišta hore (zľava doprava)', type: 'radio', checked: settings.layout === 'top', click: () => setLayout('top') },
      { id: 'lay-side', label: 'Pripnuté chaty: panel vľavo', type: 'radio', checked: settings.layout === 'side', click: () => setLayout('side') },
      { label: 'Pripnúť otvorený chat', accelerator: 'CmdOrCtrl+D', click: pinCurrent },
      { type: 'separator' },
      { label: 'Obnoviť', accelerator: 'CmdOrCtrl+R', click: () => wa && wa.webContents.reload() },
      { type: 'separator' },
      { role: 'resetZoom', label: 'Skutočná veľkosť' }, { role: 'zoomIn', label: 'Zväčšiť' }, { role: 'zoomOut', label: 'Zmenšiť' },
      { type: 'separator' }, { role: 'togglefullscreen', label: 'Celá obrazovka' },
      { type: 'separator' }, { role: 'toggleDevTools', label: 'Nástroje pre vývojárov' } ] },
    { label: 'Okno', submenu: [
      { role: 'minimize', label: 'Minimalizovať' }, { role: 'zoom', label: 'Zväčšiť okno' }, { role: 'close', label: 'Zavrieť okno' },
      { type: 'separator' }, { label: NAME, accelerator: 'CmdOrCtrl+1', click: showWindow } ] },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(t));
}

app.on('second-instance', showWindow);
app.on('activate', showWindow);
app.on('before-quit', () => { quitting = true; });
ipcMain.on('wbs:show', showWindow);
app.on('window-all-closed', () => { /* ostáva bežať */ });

app.whenReady().then(() => {
  loadSettings();
  powerSaveBlocker.start('prevent-app-suspension');   // bez App Nap – appka na pozadí ostane pripojená
  setupSession();
  buildMenu();
  createWindow();
  updater.init({ win: () => win, name: NAME, beforeQuit: () => { quitting = true; } });
});
