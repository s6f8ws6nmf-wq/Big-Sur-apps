const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('api', {
  onState: (cb) => { ipcRenderer.on('state', (e, s) => cb(s)); ipcRenderer.send('panel:ready'); },
  open: (name) => ipcRenderer.send('panel:open', name),
  pin: () => ipcRenderer.send('panel:pin'),
  unpin: (name) => ipcRenderer.send('panel:unpin', name),
  move: (from, to) => ipcRenderer.send('panel:move', from, to),
  layout: () => ipcRenderer.send('panel:layout'),
  hide: () => ipcRenderer.send('panel:hide'),
});
