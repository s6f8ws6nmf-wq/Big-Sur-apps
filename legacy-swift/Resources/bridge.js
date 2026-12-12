/*
 * WhatsApp Big Sur bridge – injected into web.whatsapp.com at document start.
 *  1. window.Notification for WKWebView (Big Sur WebKit has none) → native macOS notifications
 *  2. blob:/data: downloads → streamed to the app, saved into ~/Downloads
 *  3. reads the chat list (#pane-side) → native sidebar; opens chats on request
 *  4. files chosen in the app → dropped into the open chat
 */
(function () {
  'use strict';
  if (window.__wsur) return;

  var H = (window.webkit && window.webkit.messageHandlers) || {};
  function post(name, msg) {
    try { if (H[name]) H[name].postMessage(msg); } catch (e) { /* ignore */ }
  }
  function log() {
    post('wsLog', Array.prototype.map.call(arguments, function (a) {
      try { return typeof a === 'string' ? a : JSON.stringify(a); } catch (e) { return String(a); }
    }).join(' '));
  }

  /* ------------------------------------------------------------------ */
  /* 1. Notifications                                                    */
  /* ------------------------------------------------------------------ */

  var notes = {};
  var noteSeq = 0;

  function blobToDataURL(blob) {
    return new Promise(function (resolve, reject) {
      var fr = new FileReader();
      fr.onload = function () { resolve(String(fr.result)); };
      fr.onerror = function () { reject(fr.error); };
      fr.readAsDataURL(blob);
    });
  }

  function iconToDataURL(icon) {
    if (!icon || typeof icon !== 'string') return Promise.resolve('');
    if (icon.indexOf('data:') === 0) return Promise.resolve(icon);
    if (icon.indexOf('blob:') !== 0 && icon.indexOf(location.origin) !== 0) return Promise.resolve('');
    var timeout = new Promise(function (resolve) { setTimeout(function () { resolve(''); }, 800); });
    var load = fetch(icon).then(function (r) { return r.blob(); }).then(blobToDataURL).catch(function () { return ''; });
    return Promise.race([load, timeout]);
  }

  class WSNotification extends EventTarget {
    constructor(title, options) {
      super();
      options = options || {};
      this.title = String(title === undefined ? '' : title);
      this.body = options.body ? String(options.body) : '';
      this.tag = options.tag ? String(options.tag) : '';
      this.icon = options.icon || '';
      this.badge = options.badge || '';
      this.image = options.image || '';
      this.data = options.data === undefined ? null : options.data;
      this.dir = options.dir || 'auto';
      this.lang = options.lang || '';
      this.silent = !!options.silent;
      this.renotify = !!options.renotify;
      this.requireInteraction = !!options.requireInteraction;
      this.timestamp = options.timestamp || Date.now();
      this.actions = [];
      this.vibrate = [];
      this.onclick = null;
      this.onshow = null;
      this.onclose = null;
      this.onerror = null;
      this.__id = 'n' + (++noteSeq) + '_' + Date.now();
      notes[this.__id] = this;
      // replace previous notification with the same tag
      if (this.tag) {
        for (var k in notes) {
          if (k !== this.__id && notes[k].tag === this.tag) delete notes[k];
        }
      }
      var self = this;
      iconToDataURL(this.icon).then(function (iconData) {
        post('wsNotify', {
          action: 'show', id: self.__id, title: self.title, body: self.body,
          tag: self.tag, silent: self.silent, icon: iconData
        });
        self.__fire('show');
      });
    }
    close() {
      post('wsNotify', { action: 'close', id: this.__id, tag: this.tag });
      delete notes[this.__id];
      this.__fire('close');
    }
    __fire(type) {
      var ev = new Event(type, { cancelable: true });
      var handler = this['on' + type];
      try { if (typeof handler === 'function') handler.call(this, ev); } catch (e) { log('notification ' + type + ' handler error', String(e)); }
      try { this.dispatchEvent(ev); } catch (e) { /* ignore */ }
      return ev;
    }
    static get permission() { return 'granted'; }
    static get maxActions() { return 0; }
    static requestPermission(callback) {
      post('wsNotify', { action: 'permission' });
      if (typeof callback === 'function') { try { callback('granted'); } catch (e) { /* ignore */ } }
      return Promise.resolve('granted');
    }
  }

  try {
    Object.defineProperty(window, 'Notification', { value: WSNotification, writable: true, configurable: true });
  } catch (e) {
    window.Notification = WSNotification;
  }

  // Notifications shown through a service worker registration
  if (window.ServiceWorkerRegistration && ServiceWorkerRegistration.prototype) {
    try {
      ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
        new WSNotification(title, options);
        return Promise.resolve();
      };
      ServiceWorkerRegistration.prototype.getNotifications = function () { return Promise.resolve([]); };
    } catch (e) { /* ignore */ }
  }

  // navigator.permissions.query({name: 'notifications'}) → granted
  if (navigator.permissions && navigator.permissions.query) {
    var origQuery = navigator.permissions.query.bind(navigator.permissions);
    try {
      navigator.permissions.query = function (desc) {
        if (desc && (desc.name === 'notifications' || desc.name === 'push')) {
          var status = new EventTarget();
          status.state = 'granted';
          status.status = 'granted';
          status.onchange = null;
          return Promise.resolve(status);
        }
        return origQuery(desc);
      };
    } catch (e) { /* ignore */ }
  }

  /* ------------------------------------------------------------------ */
  /* 2. Downloads                                                        */
  /* ------------------------------------------------------------------ */

  // WhatsApp often revokes the object URL right after clicking the link,
  // so remember blobs and delay revocation a little.
  var blobs = {};
  var origCreate = URL.createObjectURL;
  var origRevoke = URL.revokeObjectURL;
  URL.createObjectURL = function (obj) {
    var url = origCreate.apply(URL, arguments);
    if (obj instanceof Blob) blobs[url] = obj;
    return url;
  };
  URL.revokeObjectURL = function (url) {
    setTimeout(function () {
      delete blobs[url];
      try { origRevoke.call(URL, url); } catch (e) { /* ignore */ }
    }, 60000);
  };

  var MIME_EXT = {
    'image/jpeg': 'jpg', 'image/png': 'png', 'image/gif': 'gif', 'image/webp': 'webp', 'image/heic': 'heic',
    'video/mp4': 'mp4', 'video/quicktime': 'mov', 'video/3gpp': '3gp', 'audio/ogg': 'ogg', 'audio/mpeg': 'mp3',
    'audio/mp4': 'm4a', 'audio/aac': 'aac', 'audio/amr': 'amr', 'application/pdf': 'pdf', 'application/zip': 'zip',
    'text/plain': 'txt', 'text/vcard': 'vcf', 'text/x-vcard': 'vcf'
  };
  function extFor(mime) {
    mime = (mime || '').split(';')[0].trim().toLowerCase();
    if (MIME_EXT[mime]) return MIME_EXT[mime];
    var sub = mime.split('/')[1] || '';
    return /^[a-z0-9]{1,5}$/.test(sub) ? sub : 'bin';
  }
  function stamp() {
    var d = new Date();
    function p(n) { return (n < 10 ? '0' : '') + n; }
    return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + '.' + p(d.getMinutes()) + '.' + p(d.getSeconds());
  }

  var dlSeq = 0;
  var CHUNK = 3 * 1024 * 1024;
  function readBase64(blob) {
    return blobToDataURL(blob).then(function (s) { return s.slice(s.indexOf(',') + 1); });
  }
  function sendBlob(blob, name) {
    var id = 'dl' + (++dlSeq) + '_' + Date.now();
    name = (name || '').trim();
    if (!name) name = 'WhatsApp ' + stamp() + '.' + extFor(blob.type);
    else if (name.indexOf('.') < 0 && blob.type) name += '.' + extFor(blob.type);
    post('wsDownload', { action: 'start', id: id, name: name, mime: blob.type || '', size: blob.size });
    var offset = 0;
    function next() {
      if (offset >= blob.size) { post('wsDownload', { action: 'end', id: id }); return null; }
      var part = blob.slice(offset, offset + CHUNK);
      offset += CHUNK;
      return readBase64(part).then(function (b64) {
        post('wsDownload', { action: 'chunk', id: id, data: b64 });
        return next();
      });
    }
    return Promise.resolve().then(next).catch(function (e) {
      post('wsDownload', { action: 'error', id: id, name: name, message: String(e && e.message || e) });
    });
  }
  function saveURL(href, name) {
    if (href instanceof Blob) return sendBlob(href, name);
    href = String(href || '');
    if (blobs[href]) return sendBlob(blobs[href], name);
    return fetch(href).then(function (r) { return r.blob(); }).then(function (b) { return sendBlob(b, name); })
      .catch(function (e) { post('wsDownload', { action: 'error', id: '', name: name || '', message: String(e && e.message || e) }); });
  }

  function anchorDownload(a) {
    if (!a || !a.getAttribute) return false;
    var href = a.getAttribute('href') || '';
    var isBlob = href.indexOf('blob:') === 0 || href.indexOf('data:') === 0;
    if (!isBlob) return false;
    if (!a.hasAttribute('download') && a.target !== '_blank') return false;
    saveURL(a.href || href, a.getAttribute('download') || '');
    return true;
  }

  var origAnchorClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (anchorDownload(this)) return;
    return origAnchorClick.apply(this, arguments);
  };
  var origAnchorDispatch = HTMLAnchorElement.prototype.dispatchEvent;
  HTMLAnchorElement.prototype.dispatchEvent = function (ev) {
    if (ev && ev.type === 'click' && !this.isConnected && anchorDownload(this)) return false;
    return origAnchorDispatch.apply(this, arguments);
  };
  document.addEventListener('click', function (e) {
    var t = e.target;
    var a = t && t.closest ? t.closest('a[href]') : null;
    if (a && anchorDownload(a)) { e.preventDefault(); e.stopPropagation(); }
  }, true);

  var origOpen = window.open;
  window.open = function (url) {
    var s = String(url || '');
    if (s.indexOf('blob:') === 0 || s.indexOf('data:') === 0) { saveURL(s, ''); return null; }
    return origOpen.apply(window, arguments);
  };

  /* ------------------------------------------------------------------ */
  /* 3. Chat list                                                        */
  /* ------------------------------------------------------------------ */

  var hideSide = false;
  var TIME_RE = /^(\d{1,2}[:.]\d{2}(\s?([AaPp]\.?\s?[Mm]\.?|dop\.|odp\.))?|\d{1,2}[./-]\d{1,2}[./-]\d{2,4}|[^\d\s:]{2,14}\.?)$/;
  var UNREAD_RE = /unread|nepre|nepře|ungelesen|non lu|no leíd|non lett|nieprzecz|olvasatlan|necitit|не ?прочит|непрочит|não lid|ongelezen/i;

  function ensureStyle() {
    if (document.getElementById('wsur-style') || !document.head) return;
    var st = document.createElement('style');
    st.id = 'wsur-style';
    st.textContent = '[data-wsur-side]{position:fixed!important;left:-12000px!important;top:0!important;' +
      'height:100vh!important;width:420px!important;max-width:none!important;min-width:0!important;flex:none!important}';
    document.head.appendChild(st);
  }

  function sideColumn() {
    var side = document.getElementById('side');
    if (!side) return null;
    var W = window.innerWidth;
    var el = side;
    while (el.parentElement && el.parentElement !== document.body) {
      var pw = el.parentElement.getBoundingClientRect().width;
      if (pw >= W * 0.9) return el;
      el = el.parentElement;
    }
    return null;
  }

  function applyHide() {
    ensureStyle();
    var marked = document.querySelectorAll('[data-wsur-side]');
    if (!hideSide) {
      for (var i = 0; i < marked.length; i++) marked[i].removeAttribute('data-wsur-side');
      return;
    }
    var col = marked.length ? marked[0] : sideColumn();
    if (col && !col.hasAttribute('data-wsur-side')) col.setAttribute('data-wsur-side', '1');
  }

  function chatRows() {
    var pane = document.getElementById('pane-side');
    if (!pane) return [];
    var list = pane.querySelectorAll('[role="listitem"]');
    if (!list.length) list = pane.querySelectorAll('[role="row"]');
    return Array.prototype.slice.call(list);
  }

  function titledIn(row) {
    var out = [];
    var els = row.querySelectorAll('[title]');
    for (var i = 0; i < els.length; i++) {
      var t = (els[i].getAttribute('title') || '').replace(/\s+/g, ' ').trim();
      if (t) out.push({ el: els[i], t: t });
    }
    return out;
  }

  function textsIn(row) {
    var out = [];
    var walker = document.createTreeWalker(row, NodeFilter.SHOW_TEXT, null);
    var n;
    while ((n = walker.nextNode())) {
      var t = (n.nodeValue || '').replace(/\s+/g, ' ').trim();
      if (t && n.parentElement) out.push({ el: n.parentElement, t: t });
    }
    return out;
  }

  function rowY(row) {
    var m = /translateY\((-?[\d.]+)px\)/.exec(row.style && row.style.transform || '');
    if (!m && row.parentElement && row.parentElement.style) {
      m = /translateY\((-?[\d.]+)px\)/.exec(row.parentElement.style.transform || '');
    }
    if (m) return parseFloat(m[1]);
    return row.getBoundingClientRect().top;
  }

  function currentChatName() {
    var header = document.querySelector('#main header');
    if (!header) return '';
    var titled = header.querySelector('[title]');
    if (titled && titled.getAttribute('title')) return titled.getAttribute('title').trim();
    var span = header.querySelector('span[dir="auto"]');
    return span ? span.textContent.trim() : '';
  }

  function insideAny(el, list) {
    for (var i = 0; i < list.length; i++) if (list[i].el.contains(el)) return true;
    return false;
  }

  function parseRow(row, current) {
    var titled = titledIn(row);
    if (!titled.length) return null;
    var nameEl = titled[0].el;
    var name = titled[0].t;
    var preview = '';
    for (var k = titled.length - 1; k > 0; k--) {
      if (titled[k].t !== name && !titled[k].el.contains(nameEl)) { preview = titled[k].t; break; }
    }

    var texts = textsIn(row);
    var time = '';
    var after = false;
    for (var i = 0; i < texts.length; i++) {
      if (nameEl.contains(texts[i].el)) { after = true; continue; }
      if (!after) continue;
      if (texts[i].t.length <= 20 && TIME_RE.test(texts[i].t)) time = texts[i].t;
      break;
    }
    if (!preview) {
      // no titled preview: take the longest text that isn't name/time
      for (var j = 0; j < texts.length; j++) {
        var tt = texts[j].t;
        if (nameEl.contains(texts[j].el) || tt === time || /^\d{1,4}$/.test(tt)) continue;
        if (tt.length > preview.length) preview = tt;
      }
    }

    var unread = 0;
    var labelled = row.querySelectorAll('[aria-label]');
    for (var a = 0; a < labelled.length; a++) {
      var label = labelled[a].getAttribute('aria-label') || '';
      if (UNREAD_RE.test(label)) {
        var num = /(\d+)/.exec(label) || /(\d+)/.exec(labelled[a].textContent || '');
        unread = num ? parseInt(num[1], 10) : 1;
        break;
      }
    }
    if (!unread) {
      for (var b = texts.length - 1; b >= 0; b--) {
        if (/^\d{1,4}$/.test(texts[b].t) && !insideAny(texts[b].el, titled)) {
          unread = parseInt(texts[b].t, 10);
          break;
        }
      }
    }

    var img = row.querySelector('img[src*="pps.whatsapp.net"]') || row.querySelector('img[src^="https:"]');
    var selected = row.getAttribute('aria-selected') === 'true' || !!row.querySelector('[aria-selected="true"]') ||
      (!!current && current === name);
    return {
      name: name,
      preview: preview,
      time: time,
      unread: unread,
      selected: selected,
      avatar: img ? img.src : '',
      muted: !!row.querySelector('[data-icon*="muted"]'),
      pinned: !!row.querySelector('[data-icon*="pinned"]'),
      _y: rowY(row)
    };
  }

  var lastJSON = '';
  function scan() {
    try {
      applyHide();
      var pane = document.getElementById('pane-side');
      var data = { loggedIn: !!pane, chats: [] };
      if (pane) {
        var current = currentChatName();
        var items = [];
        var seen = {};
        var rows = chatRows();
        for (var i = 0; i < rows.length; i++) {
          var c = parseRow(rows[i], current);
          if (c && !seen[c.name]) { seen[c.name] = true; items.push(c); }
        }
        items.sort(function (x, y) { return x._y - y._y; });
        data.chats = items.map(function (c) { delete c._y; return c; });
      }
      var json = JSON.stringify(data);
      if (json !== lastJSON) {
        lastJSON = json;
        post('wsChats', data);
      }
    } catch (e) {
      log('scan error', String(e && e.message || e));
    }
  }

  var scanTimer = null;
  function scheduleScan() {
    if (scanTimer) return;
    scanTimer = setTimeout(function () { scanTimer = null; scan(); }, 350);
  }

  function startObserving() {
    if (!document.body) { setTimeout(startObserving, 200); return; }
    new MutationObserver(scheduleScan).observe(document.body, {
      childList: true, subtree: true, characterData: true, attributes: true,
      attributeFilter: ['title', 'aria-label', 'aria-selected', 'src', 'style']
    });
    setInterval(scan, 2500);
    scan();
  }
  startObserving();

  /* ---------- acting on the page ---------- */

  function fire(el) {
    if (!el) return;
    var r = el.getBoundingClientRect();
    var base = {
      bubbles: true, cancelable: true, view: window, button: 0,
      clientX: r.left + Math.min(r.width / 2, 40), clientY: r.top + r.height / 2
    };
    function opts(extra) { var o = {}; for (var k in base) o[k] = base[k]; for (var j in extra) o[j] = extra[j]; return o; }
    try { el.dispatchEvent(new PointerEvent('pointerdown', opts({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 1 }))); } catch (e) { /* ignore */ }
    el.dispatchEvent(new MouseEvent('mousedown', opts({ buttons: 1 })));
    try { el.dispatchEvent(new PointerEvent('pointerup', opts({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 0 }))); } catch (e) { /* ignore */ }
    el.dispatchEvent(new MouseEvent('mouseup', opts({ buttons: 0 })));
    el.dispatchEvent(new MouseEvent('click', opts({ buttons: 0 })));
  }

  function findRow(name) {
    var rows = chatRows();
    var lower = name.toLowerCase();
    var loose = null;
    for (var i = 0; i < rows.length; i++) {
      var titled = titledIn(rows[i]);
      if (!titled.length) continue;
      if (titled[0].t === name) return titled[0].el;
      if (!loose && titled[0].t.toLowerCase() === lower) loose = titled[0].el;
    }
    return loose;
  }

  function searchBox() {
    return document.querySelector('#side [contenteditable="true"]') ||
      document.querySelector('#side input[type="text"]') ||
      document.querySelector('#side input:not([type])') ||
      document.querySelector('#side input[type="search"]');
  }

  function typeInto(el, text) {
    el.focus();
    if (el.isContentEditable) {
      document.execCommand('selectAll', false, null);
      if (text) document.execCommand('insertText', false, text);
      else document.execCommand('delete', false, null);
    } else {
      var setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      setter.call(el, text);
      el.dispatchEvent(new Event('input', { bubbles: true }));
    }
  }

  function openChat(name) {
    name = String(name || '');
    if (!name) return false;
    if (currentChatName() === name) return true;
    var el = findRow(name);
    if (el) { fire(el); setTimeout(scan, 300); return true; }
    // not rendered (list is virtualised) → use WhatsApp search
    var box = searchBox();
    if (!box) return false;
    typeInto(box, name);
    var tries = 0;
    var t = setInterval(function () {
      var found = findRow(name);
      if (found || ++tries > 16) {
        clearInterval(t);
        if (found) { fire(found); setTimeout(scan, 300); }
      }
    }, 250);
    return false;
  }

  function searchChats(text) {
    var box = searchBox();
    if (box) typeInto(box, String(text || ''));
  }

  function newChat() {
    var icon = document.querySelector('[data-icon="new-chat-outline"], [data-icon="new-chat"], [data-icon*="new-chat"]');
    var target = icon ? (icon.closest('button, [role="button"]') || icon) : null;
    if (target) { fire(target); target.click && target.click(); }
  }

  function notificationClicked(id, chat) {
    try { window.focus(); } catch (e) { /* ignore */ }
    var n = notes[id];
    if (n) {
      n.__fire('click');
      delete notes[id];
    }
    setTimeout(function () {
      if (chat && currentChatName() !== chat) openChat(chat);
    }, n ? 500 : 50);
  }

  function setHideSide(v) {
    hideSide = !!v;
    applyHide();
    // let WhatsApp re-layout
    try { window.dispatchEvent(new Event('resize')); } catch (e) { /* ignore */ }
  }

  /* ------------------------------------------------------------------ */
  /* 4. Files from the app → drop into the open chat                     */
  /* ------------------------------------------------------------------ */

  var incoming = {};
  var pending = [];
  function b64ToBytes(b64) {
    var bin = atob(b64);
    var bytes = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return bytes;
  }
  function fileBegin(id, name, type) { incoming[id] = { name: name, type: type, parts: [] }; }
  function fileChunk(id, b64) { if (incoming[id]) incoming[id].parts.push(b64ToBytes(b64)); }
  function fileEnd(id) {
    var f = incoming[id];
    delete incoming[id];
    if (f) pending.push(new File(f.parts, f.name, { type: f.type || 'application/octet-stream' }));
  }
  function dropPendingFiles() {
    var files = pending;
    pending = [];
    if (!files.length) return;
    var main = document.getElementById('main');
    if (!main) {
      post('wsNotify', { action: 'info', title: 'Najprv otvor chat', body: 'Súbory sa pridajú do otvorenej konverzácie.' });
      return;
    }
    var dt;
    try {
      dt = new DataTransfer();
      files.forEach(function (f) { dt.items.add(f); });
    } catch (e) {
      post('wsNotify', { action: 'info', title: 'Pretiahni súbory do okna', body: 'Tento WebKit nevie súbory vložiť automaticky – pretiahni ich myšou z Findera do chatu.' });
      return;
    }
    function drag(type, el) {
      var ev;
      try { ev = new DragEvent(type, { bubbles: true, cancelable: true, dataTransfer: dt }); }
      catch (e) { ev = new Event(type, { bubbles: true, cancelable: true }); try { Object.defineProperty(ev, 'dataTransfer', { value: dt }); } catch (e2) { /* ignore */ } }
      el.dispatchEvent(ev);
    }
    drag('dragenter', main);
    drag('dragover', main);
    setTimeout(function () {
      var r = main.getBoundingClientRect();
      var target = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2) || main;
      drag('dragenter', target);
      drag('dragover', target);
      drag('drop', target);
    }, 200);
  }

  window.__wsur = {
    version: 1,
    openChat: openChat,
    searchChats: searchChats,
    newChat: newChat,
    notificationClicked: notificationClicked,
    setHideSide: setHideSide,
    saveURL: saveURL,
    scan: function () { lastJSON = ''; scan(); },
    fileBegin: fileBegin,
    fileChunk: fileChunk,
    fileEnd: fileEnd,
    dropPendingFiles: dropPendingFiles,
    _parseRow: parseRow
  };
})();
