// Funkcie, ktoré main.js spúšťa v stránke WhatsApp Web (čítanie zoznamu chatov, otvorenie chatu podľa mena).
module.exports = {
  scan: `(function () {
    var UNREAD = /unread|nepre|nepře|ungelesen|non lu|olvasatlan|nieprzecz|не ?прочит|непрочит|não lid|ongelezen/i;
    var pane = document.getElementById('pane-side');
    var cur = '';
    var GEN = /^(info o skupine|info o kontakte|údaje o profile|údaje o skupine|group info|contact info|profile details|click here for|klikni|kliknite|business info|info o firme)/i;
    var hd = document.querySelector('#main header');
    if (hd) {
      var sp = hd.querySelectorAll('span[dir="auto"]');
      for (var k = 0; k < sp.length && !cur; k++) { var tx = (sp[k].textContent || '').trim(); if (tx && !GEN.test(tx)) cur = tx; }
      if (!cur) { var ts = hd.querySelectorAll('[title]'); for (var q = 0; q < ts.length && !cur; q++) { var tt = (ts[q].getAttribute('title') || '').trim(); if (tt && !GEN.test(tt)) cur = tt; } }
    }
    var out = { loggedIn: !!pane, current: cur, chats: {} };
    if (!pane) return out;
    var rows = pane.querySelectorAll('[role="listitem"]'); if (!rows.length) rows = pane.querySelectorAll('[role="row"]');
    Array.prototype.forEach.call(rows, function (row) {
      var titled = row.querySelectorAll('[title]'); if (!titled.length) return;
      var name = (titled[0].getAttribute('title') || '').replace(/\\s+/g, ' ').trim(); if (!name) return;
      var unread = 0, lab = row.querySelectorAll('[aria-label]');
      for (var i = 0; i < lab.length; i++) { var l = lab[i].getAttribute('aria-label') || ''; if (UNREAD.test(l)) { var m = /(\\d+)/.exec(l) || /(\\d+)/.exec(lab[i].textContent || ''); unread = m ? +m[1] : 1; break; } }
      if (!unread) {
        var w = document.createTreeWalker(row, NodeFilter.SHOW_TEXT, null), n, last = '';
        while ((n = w.nextNode())) { var s = (n.nodeValue || '').trim(); if (/^\\d{1,4}$/.test(s) && !(n.parentElement && n.parentElement.closest('[title]'))) last = s; }
        if (last) unread = +last;
      }
      var prev = ''; for (var z = titled.length - 1; z > 0; z--) { var pt = (titled[z].getAttribute('title') || '').trim(); if (pt && pt !== name && !titled[z].contains(titled[0])) { prev = pt; break; } }
      var img = row.querySelector('img[src^="https:"]');
      out.chats[name] = { unread: unread, avatar: img ? img.src : '', preview: prev, muted: !!row.querySelector('[data-icon*="muted"]') };
    });
    return out;
  })()`,
  open: (name) => `(function (name) {
    function fire(el) {
      var r = el.getBoundingClientRect();
      var o = { bubbles: true, cancelable: true, view: window, button: 0, clientX: r.left + Math.min(r.width / 2, 40), clientY: r.top + r.height / 2 };
      try { el.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 1 }, o))); } catch (e) {}
      el.dispatchEvent(new MouseEvent('mousedown', Object.assign({ buttons: 1 }, o)));
      try { el.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 0 }, o))); } catch (e) {}
      el.dispatchEvent(new MouseEvent('mouseup', o)); el.dispatchEvent(new MouseEvent('click', o));
    }
    function find() {
      var pane = document.getElementById('pane-side'); if (!pane) return null;
      var rows = pane.querySelectorAll('[role="listitem"]'); if (!rows.length) rows = pane.querySelectorAll('[role="row"]');
      var low = name.toLowerCase(), loose = null;
      for (var i = 0; i < rows.length; i++) {
        var t = rows[i].querySelector('[title]'); if (!t) continue;
        var s = (t.getAttribute('title') || '').replace(/\\s+/g, ' ').trim();
        if (s === name) return t; if (!loose && s.toLowerCase() === low) loose = t;
      }
      return loose;
    }
    var el = find(); if (el) { fire(el); return 'ok'; }
    var box = document.querySelector('#side [contenteditable="true"]') || document.querySelector('#side input[type="text"]') || document.querySelector('#side input:not([type])');
    if (!box) return 'nobox';
    box.focus();
    if (box.isContentEditable) { document.execCommand('selectAll', false, null); document.execCommand('insertText', false, name); }
    else { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(box, name); box.dispatchEvent(new Event('input', { bubbles: true })); }
    var tries = 0, t = setInterval(function () {
      var f = find();
      if (f || ++tries > 16) { clearInterval(t); if (f) fire(f); }
    }, 250);
    return 'search';
  })(${JSON.stringify(name)})`,
};
