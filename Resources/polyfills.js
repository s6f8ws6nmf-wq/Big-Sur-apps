/*
 * WhatsApp Big Sur polyfills – injected before WhatsApp's own scripts.
 * Big Sur's WebKit (Safari 14 – 16.6) lacks some newer JavaScript features that current
 * WhatsApp Web may use. Each one is added only when missing, so newer WebKit is untouched.
 */
(function () {
  'use strict';
  var G = typeof globalThis !== 'undefined' ? globalThis : window;

  function def(obj, name, value) {
    if (!obj || Object.prototype.hasOwnProperty.call(obj, name) && obj[name] !== undefined) return;
    try { Object.defineProperty(obj, name, { value: value, writable: true, configurable: true, enumerable: false }); }
    catch (e) { /* ignore */ }
  }
  function toInt(n) { n = Number(n); return n !== n ? 0 : Math.trunc(n); }
  function relIndex(len, i) { i = toInt(i); return i < 0 ? len + i : i; }

  var TypedArray = Object.getPrototypeOf(Int8Array);
  var TAProto = TypedArray && TypedArray.prototype;

  /* ---------- relative indexing / find from end (Safari 15.4) ---------- */
  function at(i) { var len = this.length >>> 0; var k = relIndex(len, i); return k < 0 || k >= len ? undefined : this[k]; }
  def(Array.prototype, 'at', at);
  def(String.prototype, 'at', function (i) { var s = String(this); var k = relIndex(s.length, i); return k < 0 || k >= s.length ? undefined : s.charAt(k); });
  def(TAProto, 'at', at);

  function findLast(fn, thisArg) { for (var i = (this.length >>> 0) - 1; i >= 0; i--) if (fn.call(thisArg, this[i], i, this)) return this[i]; return undefined; }
  function findLastIndex(fn, thisArg) { for (var i = (this.length >>> 0) - 1; i >= 0; i--) if (fn.call(thisArg, this[i], i, this)) return i; return -1; }
  def(Array.prototype, 'findLast', findLast);
  def(Array.prototype, 'findLastIndex', findLastIndex);
  def(TAProto, 'findLast', findLast);
  def(TAProto, 'findLastIndex', findLastIndex);

  /* ---------- change array by copy (Safari 16) ---------- */
  def(Array.prototype, 'toReversed', function () { return Array.prototype.slice.call(this).reverse(); });
  def(Array.prototype, 'toSorted', function (cmp) { return Array.prototype.slice.call(this).sort(cmp); });
  def(Array.prototype, 'toSpliced', function () { var a = Array.prototype.slice.call(this); a.splice.apply(a, arguments); return a; });
  def(Array.prototype, 'with', function (i, v) {
    var a = Array.prototype.slice.call(this); var k = relIndex(a.length, i);
    if (k < 0 || k >= a.length) throw new RangeError('Invalid index'); a[k] = v; return a;
  });
  def(TAProto, 'toReversed', function () { return this.slice().reverse(); });
  def(TAProto, 'toSorted', function (cmp) { return this.slice().sort(cmp); });
  def(TAProto, 'with', function (i, v) {
    var a = this.slice(); var k = relIndex(a.length, i);
    if (k < 0 || k >= a.length) throw new RangeError('Invalid index'); a[k] = v; return a;
  });

  /* ---------- Object / Map / Promise ---------- */
  def(Object, 'hasOwn', function (o, k) { return Object.prototype.hasOwnProperty.call(Object(o), k); });
  def(Object, 'groupBy', function (items, fn) {
    var out = Object.create(null); var i = 0;
    for (var it of items) { var k = fn(it, i++); (out[k] || (out[k] = [])).push(it); }
    return out;
  });
  def(Map, 'groupBy', function (items, fn) {
    var out = new Map(); var i = 0;
    for (var it of items) { var k = fn(it, i++); if (!out.has(k)) out.set(k, []); out.get(k).push(it); }
    return out;
  });
  def(Promise, 'withResolvers', function () {
    var res, rej; var p = new this(function (a, b) { res = a; rej = b; });
    return { promise: p, resolve: res, reject: rej };
  });
  def(Promise, 'try', function (fn) {
    var args = Array.prototype.slice.call(arguments, 1); var C = this;
    return new C(function (resolve) { resolve(fn.apply(undefined, args)); });
  });
  def(Array, 'fromAsync', function (items, mapFn, thisArg) {
    return (async function () {
      var out = []; var i = 0;
      if (items && items[Symbol.asyncIterator]) {
        for await (var v of items) out.push(mapFn ? await mapFn.call(thisArg, v, i++) : v);
      } else {
        for (var w of Array.from(items)) { w = await w; out.push(mapFn ? await mapFn.call(thisArg, w, i++) : w); }
      }
      return out;
    })();
  });

  /* ---------- strings ---------- */
  def(String.prototype, 'replaceAll', function (search, replacement) {
    if (search instanceof RegExp) {
      if (!search.global) throw new TypeError('replaceAll must be called with a global RegExp');
      return String(this).replace(search, replacement);
    }
    return String(this).replace(new RegExp(String(search).replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'g'), replacement);
  });
  def(String.prototype, 'isWellFormed', function () { return !/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(^|[^\uD800-\uDBFF])[\uDC00-\uDFFF]/.test(String(this)); });
  def(String.prototype, 'toWellFormed', function () {
    return String(this).replace(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])|([^\uD800-\uDBFF]|^)[\uDC00-\uDFFF]/g, function (m, p) { return (p || '') + '�'; });
  });
  def(RegExp, 'escape', function (s) { return String(s).replace(/[\\^$.*+?()[\]{}|\/\-]/g, '\\$&'); });

  /* ---------- Set methods (Safari 17) ---------- */
  function setLike(o) { return o instanceof Set ? o : new Set(o.keys ? o.keys() : o); }
  def(Set.prototype, 'union', function (o) { var r = new Set(this); setLike(o).forEach(function (v) { r.add(v); }); return r; });
  def(Set.prototype, 'intersection', function (o) { var s = setLike(o); var r = new Set(); this.forEach(function (v) { if (s.has(v)) r.add(v); }); return r; });
  def(Set.prototype, 'difference', function (o) { var s = setLike(o); var r = new Set(); this.forEach(function (v) { if (!s.has(v)) r.add(v); }); return r; });
  def(Set.prototype, 'symmetricDifference', function (o) {
    var s = setLike(o); var r = new Set(this);
    s.forEach(function (v) { if (r.has(v)) r.delete(v); else r.add(v); }); return r;
  });
  def(Set.prototype, 'isSubsetOf', function (o) { var s = setLike(o); var ok = true; this.forEach(function (v) { if (!s.has(v)) ok = false; }); return ok; });
  def(Set.prototype, 'isSupersetOf', function (o) { var self = this; var ok = true; setLike(o).forEach(function (v) { if (!self.has(v)) ok = false; }); return ok; });
  def(Set.prototype, 'isDisjointFrom', function (o) { var s = setLike(o); var ok = true; this.forEach(function (v) { if (s.has(v)) ok = false; }); return ok; });

  /* ---------- Iterator helpers (Safari 18.4) ---------- */
  var IterProto = Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]()));
  if (typeof G.Iterator === 'undefined') {
    var Iter = function Iterator() { if (new.target === Iter || new.target === undefined) throw new TypeError('Abstract class Iterator not directly constructable'); };
    Iter.prototype = IterProto;
    def(IterProto, 'constructor', Iter);
    def(G, 'Iterator', Iter);
  }
  var IteratorCtor = G.Iterator;
  def(IteratorCtor, 'from', function (o) {
    var it = typeof o === 'string' || (o && o[Symbol.iterator]) ? o[Symbol.iterator]() : o;
    if (it instanceof IteratorCtor) return it;
    return (function* () { var n; while (!(n = it.next()).done) yield n.value; })();
  });
  def(IterProto, 'map', function* (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) yield fn(v, i++); });
  def(IterProto, 'filter', function* (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) if (fn(v, i++)) yield v; });
  def(IterProto, 'take', function* (n) { n = toInt(n); if (n <= 0) return; var i = 0; for (var v of { [Symbol.iterator]: () => this }) { yield v; if (++i >= n) return; } });
  def(IterProto, 'drop', function* (n) { n = toInt(n); var i = 0; for (var v of { [Symbol.iterator]: () => this }) { if (i++ >= n) yield v; } });
  def(IterProto, 'flatMap', function* (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) yield* fn(v, i++); });
  def(IterProto, 'reduce', function (fn, init) {
    var it = this; var acc = init; var i = 0; var first = arguments.length < 2;
    for (var v of { [Symbol.iterator]: () => it }) { if (first) { acc = v; first = false; i++; continue; } acc = fn(acc, v, i++); }
    if (first) throw new TypeError('Reduce of empty iterator with no initial value');
    return acc;
  });
  def(IterProto, 'toArray', function () { var out = []; for (var v of { [Symbol.iterator]: () => this }) out.push(v); return out; });
  def(IterProto, 'forEach', function (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) fn(v, i++); });
  def(IterProto, 'some', function (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) if (fn(v, i++)) return true; return false; });
  def(IterProto, 'every', function (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) if (!fn(v, i++)) return false; return true; });
  def(IterProto, 'find', function (fn) { var i = 0; for (var v of { [Symbol.iterator]: () => this }) if (fn(v, i++)) return v; return undefined; });

  /* ---------- ArrayBuffer.transfer (Safari 17.4) ---------- */
  if (typeof ArrayBuffer !== 'undefined') {
    var transfer = function (len) {
      var n = len === undefined ? this.byteLength : toInt(len);
      var out = new ArrayBuffer(n);
      new Uint8Array(out).set(new Uint8Array(this, 0, Math.min(n, this.byteLength)));
      return out;
    };
    def(ArrayBuffer.prototype, 'transfer', transfer);
    def(ArrayBuffer.prototype, 'transferToFixedLength', transfer);
  }

  /* ---------- Uint8Array base64 / hex (Safari 18.2) ---------- */
  def(Uint8Array.prototype, 'toBase64', function (opts) {
    var s = ''; for (var i = 0; i < this.length; i += 0x8000) s += String.fromCharCode.apply(null, this.subarray(i, i + 0x8000));
    var b = btoa(s);
    if (opts && opts.alphabet === 'base64url') b = b.replace(/\+/g, '-').replace(/\//g, '_');
    if (opts && opts.omitPadding) b = b.replace(/=+$/, '');
    return b;
  });
  def(Uint8Array, 'fromBase64', function (str, opts) {
    var s = String(str).replace(/\s+/g, '');
    if (opts && opts.alphabet === 'base64url' || /[-_]/.test(s)) s = s.replace(/-/g, '+').replace(/_/g, '/');
    while (s.length % 4) s += '=';
    var bin = atob(s); var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  });
  def(Uint8Array.prototype, 'toHex', function () { var s = ''; for (var i = 0; i < this.length; i++) s += (this[i] < 16 ? '0' : '') + this[i].toString(16); return s; });
  def(Uint8Array, 'fromHex', function (str) {
    var s = String(str); if (s.length % 2) throw new SyntaxError('Invalid hex');
    var out = new Uint8Array(s.length / 2);
    for (var i = 0; i < out.length; i++) out[i] = parseInt(s.substr(i * 2, 2), 16);
    return out;
  });

  /* ---------- structuredClone (Safari 15.4) ---------- */
  def(G, 'structuredClone', function (value) {
    var seen = new Map();
    function clone(v) {
      if (v === null || typeof v !== 'object') {
        if (typeof v === 'function' || typeof v === 'symbol') throw new DOMException('Value could not be cloned', 'DataCloneError');
        return v;
      }
      if (seen.has(v)) return seen.get(v);
      var out;
      if (v instanceof Date) out = new Date(v.getTime());
      else if (v instanceof RegExp) out = new RegExp(v.source, v.flags);
      else if (typeof Blob !== 'undefined' && v instanceof Blob) out = v;
      else if (v instanceof ArrayBuffer) out = v.slice(0);
      else if (ArrayBuffer.isView(v)) { var C = v.constructor; out = v instanceof DataView ? new DataView(v.buffer.slice(0), v.byteOffset, v.byteLength) : new C(v); }
      else if (v instanceof Map) { out = new Map(); seen.set(v, out); v.forEach(function (val, key) { out.set(clone(key), clone(val)); }); return out; }
      else if (v instanceof Set) { out = new Set(); seen.set(v, out); v.forEach(function (val) { out.add(clone(val)); }); return out; }
      else if (v instanceof Error) { out = new v.constructor(v.message); if (v.stack) out.stack = v.stack; }
      else if (Array.isArray(v)) { out = new Array(v.length); seen.set(v, out); for (var i = 0; i < v.length; i++) if (i in v) out[i] = clone(v[i]); return out; }
      else { out = {}; seen.set(v, out); Object.keys(v).forEach(function (k) { out[k] = clone(v[k]); }); return out; }
      seen.set(v, out);
      return out;
    }
    return clone(value);
  });

  /* ---------- requestIdleCallback ---------- */
  def(G, 'requestIdleCallback', function (cb, opts) {
    var start = Date.now();
    return setTimeout(function () {
      cb({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); } });
    }, Math.min((opts && opts.timeout) || 1, 50));
  });
  def(G, 'cancelIdleCallback', function (id) { clearTimeout(id); });

  /* ---------- AbortSignal helpers (Safari 15.4 / 16 / 17.4) ---------- */
  if (typeof AbortSignal !== 'undefined') {
    def(AbortSignal.prototype, 'throwIfAborted', function () {
      if (this.aborted) throw (this.reason !== undefined ? this.reason : new DOMException('The operation was aborted.', 'AbortError'));
    });
    def(AbortSignal, 'timeout', function (ms) {
      var c = new AbortController();
      setTimeout(function () { c.abort(new DOMException('The operation timed out.', 'TimeoutError')); }, ms);
      return c.signal;
    });
    def(AbortSignal, 'any', function (signals) {
      var c = new AbortController();
      for (var s of signals) {
        if (s.aborted) { c.abort(s.reason); break; }
        s.addEventListener('abort', function () { c.abort(this.reason); }, { once: true });
      }
      return c.signal;
    });
    def(AbortSignal, 'abort', function (reason) { var c = new AbortController(); c.abort(reason); return c.signal; });
  }

  /* ---------- URL.canParse / URL.parse (Safari 17 / 18) ---------- */
  def(URL, 'canParse', function (u, base) { try { new URL(u, base); return true; } catch (e) { return false; } });
  def(URL, 'parse', function (u, base) { try { return new URL(u, base); } catch (e) { return null; } });

  /* ---------- crypto.randomUUID (Safari 15.4) ---------- */
  if (G.crypto && G.crypto.getRandomValues) {
    def(Object.getPrototypeOf(G.crypto), 'randomUUID', function () {
      var b = G.crypto.getRandomValues(new Uint8Array(16));
      b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
      var h = Array.prototype.map.call(b, function (x) { return (x < 16 ? '0' : '') + x.toString(16); }).join('');
      return h.slice(0, 8) + '-' + h.slice(8, 12) + '-' + h.slice(12, 16) + '-' + h.slice(16, 20) + '-' + h.slice(20);
    });
  }

  /* ---------- ReadableStream async iteration ---------- */
  if (typeof ReadableStream !== 'undefined' && !ReadableStream.prototype[Symbol.asyncIterator]) {
    var values = function () {
      var reader = this.getReader();
      return {
        next: function () { return reader.read(); },
        return: function () { reader.releaseLock(); return Promise.resolve({ done: true, value: undefined }); },
        [Symbol.asyncIterator]: function () { return this; }
      };
    };
    def(ReadableStream.prototype, 'values', values);
    def(ReadableStream.prototype, Symbol.asyncIterator, values);
  }

  /* ---------- BroadcastChannel (Safari 15.4) – single window app ---------- */
  if (typeof G.BroadcastChannel === 'undefined') {
    G.BroadcastChannel = class BroadcastChannel extends EventTarget {
      constructor(name) { super(); this.name = String(name); this.onmessage = null; this.onmessageerror = null; }
      postMessage() { /* only one WhatsApp window in this app */ }
      close() { }
    };
  }

  /* ---------- navigator.locks (Safari 15.4) – in-page exclusive locks ---------- */
  if (typeof navigator !== 'undefined' && !navigator.locks) {
    var queues = {};
    var held = {};
    var run = function (name) {
      var q = queues[name];
      if (held[name] || !q || !q.length) return;
      var job = q.shift();
      held[name] = true;
      Promise.resolve().then(function () { return job.cb({ name: name, mode: job.mode }); })
        .then(job.resolve, job.reject)
        .then(function () { held[name] = false; run(name); });
    };
    var locks = {
      request: function (name, options, cb) {
        if (typeof options === 'function') { cb = options; options = {}; }
        options = options || {};
        return new Promise(function (resolve, reject) {
          if (options.signal && options.signal.aborted) { reject(new DOMException('Aborted', 'AbortError')); return; }
          if (options.ifAvailable && held[name]) { Promise.resolve(cb(null)).then(resolve, reject); return; }
          (queues[name] || (queues[name] = [])).push({ cb: cb, mode: options.mode || 'exclusive', resolve: resolve, reject: reject });
          run(name);
        });
      },
      query: function () {
        return Promise.resolve({
          held: Object.keys(held).filter(function (k) { return held[k]; }).map(function (k) { return { name: k, mode: 'exclusive' }; }),
          pending: []
        });
      }
    };
    try { Object.defineProperty(navigator, 'locks', { value: locks, configurable: true }); } catch (e) { /* ignore */ }
  }
})();
