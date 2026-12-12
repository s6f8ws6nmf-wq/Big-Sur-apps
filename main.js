'use strict';
const { app, BrowserWindow, Menu, shell, session, dialog, ipcMain, Notification, nativeTheme } = require('electron');
const path = require('path');

const NAME = 'WhatsApp Big Sur';
const HOME = 'https://web.whatsapp.com/';
const PARTITION = 'persist:whatsapp';
// Chromium 128 (Electron 32) – ohlási sa ako obyčajný Chrome, aby ho WhatsApp Web bral ako podporovaný prehliadač.
const UA = `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${process.versions.chrome} Safari/537.36`;

app.setName(NAME);
if (!app.requestSingleInstanceLock()) { app.quit(); }

let win = null;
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
  if (win && !win.isDestroyed()) win.loadURL(HOME, { userAgent: UA });
}

function createWindow() {
  win = new BrowserWindow({
    width: 1220, height: 800, minWidth: 760, minHeight: 500,
    title: NAME, backgroundColor: nativeTheme.shouldUseDarkColors ? '#111b21' : '#f0f2f5',
    webPreferences: {
      partition: PARTITION, preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true, nodeIntegration: false, sandbox: false, spellcheck: true,
    },
  });
  const wc = win.webContents;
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
    if (app.dock) app.dock.setBadge(m ? m[1] : '');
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

  // Zatvorenie okna ho iba skryje – WhatsApp ostane pripojený a notifikuje (⌘Q ukončí)
  win.on('close', (e) => { if (!quitting) { e.preventDefault(); win.hide(); } });
  loadHome();
}

function showWindow() {
  if (!win || win.isDestroyed()) createWindow();
  if (win.isMinimized()) win.restore();
  win.show(); win.focus();
}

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
      { label: 'Vymazať údaje WhatsAppu a načítať znova…', accelerator: 'Alt+Shift+CmdOrCtrl+R', click: resetData },
      { type: 'separator' },
      { role: 'hide', label: `Skryť ${NAME}` }, { role: 'hideOthers', label: 'Skryť ostatné' }, { role: 'unhide', label: 'Zobraziť všetko' },
      { type: 'separator' }, { role: 'quit', label: `Ukončiť ${NAME}` } ] },
    { label: 'Upraviť', submenu: [
      { role: 'undo', label: 'Späť' }, { role: 'redo', label: 'Znova' }, { type: 'separator' },
      { role: 'cut', label: 'Vystrihnúť' }, { role: 'copy', label: 'Kopírovať' }, { role: 'paste', label: 'Vložiť' },
      { role: 'pasteAndMatchStyle', label: 'Vložiť ako čistý text' }, { role: 'selectAll', label: 'Vybrať všetko' } ] },
    { label: 'Zobraziť', submenu: [
      { label: 'Obnoviť', accelerator: 'CmdOrCtrl+R', click: () => win && win.webContents.reload() },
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
  setupSession();
  buildMenu();
  createWindow();
});
