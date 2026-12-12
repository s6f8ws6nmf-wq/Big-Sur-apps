// Beží v stránke WhatsApp Web: klik na notifikáciu vynesie okno dopredu (aj keď je skryté).
const { contextBridge, ipcRenderer, webFrame } = require('electron');
contextBridge.exposeInMainWorld('__wbs', { show: () => ipcRenderer.send('wbs:show') });
webFrame.executeJavaScript(`(function () {
  var N = window.Notification;
  if (!N || N.__wbs) return;
  class W extends N {
    constructor(t, o) { super(t, o); this.addEventListener('click', function () { try { window.__wbs.show(); } catch (e) {} }); }
  }
  W.__wbs = true;
  W.requestPermission = N.requestPermission.bind(N);
  Object.defineProperty(W, 'permission', { get: function () { return N.permission; } });
  window.Notification = W;
})();`).catch(() => {});
