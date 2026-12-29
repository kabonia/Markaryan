/* eslint-disable no-var, prefer-template, object-shorthand, prefer-arrow-callback, func-names */
/* global crewView */
// Страница мастера в телефоне. Правила: ничего не теряется и ничего не задваивается.
// Всё набранное и снятое сразу лежит в памяти телефона (IndexedDB): страницу закрыли, телефон сел, связь пропала —
// откроют ссылку снова, и остальное уйдёт само. У каждого фото и каждой отправки свой номер, поэтому повтор безопасен.
// Старый JavaScript (ES5) намеренно: встроенные браузеры Telegram и WhatsApp, Android и iPhone прошлых лет.
(function () {
  'use strict';

  var D = document, W = window, URLS = W.URL || W.webkitURL;
  function el(id) { return D.getElementById(id); }
  var S, T;
  try { S = JSON.parse(el('state').textContent); T = JSON.parse(el('words').textContent); } catch (e) { return; }
  if (!URLS || !W.FileReader || !W.Uint8Array || !W.XMLHttpRequest || !D.createElement('canvas').getContext) return;
  D.documentElement.className = '';
  el('old').hidden = true;

  var LINK = '/b/' + location.pathname.split('/')[2];
  // Хозяин смотрит, что увидит мастер: ничего не отправляем и «открывал» не отмечаем.
  var PREVIEW = /[?&]see=1(&|$)/.test(location.search) || location.hash === '#own';
  var MAX = S.max || 10, SIDE = 1600;

  function esc(value) { return String(value).replace(/[&<>"'`]/g, function (c) { return '&#' + c.charCodeAt(0) + ';'; }); }
  function fill(text, a, b) { var v = [a, b], i = 0; return text.replace(/%s/g, function () { var x = v[i]; i += 1; return x; }); }
  function icon(name) { return '<svg class="i" aria-hidden="true"><use xlink:href="#i-' + name + '"></use></svg>'; }
  function two(n) { return (n < 10 ? '0' : '') + n; }
  function each(list, fn) { var i; for (i = 0; i < list.length; i += 1) fn(list[i], i); }
  function find(list, id) { var out = null; each(list, function (x) { if (x.id === id) out = x; }); return out; }
  function without(list, item) { var out = []; each(list, function (x) { if (x !== item) out.push(x); }); return out; }
  function uuid() {
    var b = new Uint8Array(16), i, out = '', c = W.crypto || W.msCrypto;
    if (c && c.getRandomValues) c.getRandomValues(b); else for (i = 0; i < 16; i += 1) b[i] = Math.random() * 256;
    b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128;
    for (i = 0; i < 16; i += 1) out += (i === 4 || i === 6 || i === 8 || i === 10 ? '-' : '') + (b[i] + 256).toString(16).slice(1);
    return out;
  }

  // ---------- память телефона ----------

  var db = null, stored = true, bufs = {};
  function openStore(done) {
    var told = false;
    function tell() { if (!told) { told = true; done(); } }
    try {
      var r = W.indexedDB.open('crew', 1);
      r.onupgradeneeded = function () { r.result.createObjectStore('notes', { keyPath: 'key' }); r.result.createObjectStore('photos', { keyPath: 'id' }); };
      r.onsuccess = function () { db = r.result; stored = true; if (told) readNotes(function (n) { adopt(n); refresh(); pump(); }); else tell(); };
      r.onerror = function () { stored = false; tell(); };
      // Память иногда не отвечает (частный режим, старый iPhone): не ждём её вечно.
      setTimeout(function () { if (!db) stored = false; tell(); }, 2500);
    } catch (e) { stored = false; tell(); }
  }
  /** Запись в память; не вышло (места нет) — живём дальше, но просим не закрывать страницу. */
  function change(store, act, value, done) {
    if (!db) { if (done) done(); return; }
    try {
      var t = db.transaction(store, 'readwrite');
      t.oncomplete = function () { if (done) done(); };
      t.onerror = t.onabort = function () { stored = false; if (done) done(); done = null; };
      t.objectStore(store)[act](value);
    } catch (e) { stored = false; if (done) done(); }
  }
  function keep(note, done) { change('notes', 'put', note, done); }
  function drop(note, done) { change('notes', 'delete', note.key, done); }
  function readNotes(done) {
    var out = [];
    if (!db) { done(out); return; }
    try {
      var r = db.transaction('notes').objectStore('notes').openCursor();
      r.onsuccess = function () { var c = r.result; if (c) { out.push(c.value); c['continue'](); } else done(out); };
      r.onerror = function () { done(out); };
    } catch (e) { done(out); }
  }
  function readPhoto(id, done) {
    if (bufs[id]) { done(bufs[id]); return; }
    if (!db) { done(null); return; }
    try {
      var r = db.transaction('photos').objectStore('photos').get(id);
      r.onsuccess = function () { done(r.result ? r.result.buf : null); };
      r.onerror = function () { done(null); };
    } catch (e) { done(null); }
  }
  function forgetPhotos(photos) { each(photos, function (p) { delete bufs[p.id]; change('photos', 'delete', p.id); }); }

  // ---------- что показываем ----------

  var queue = [], drafts = {}, closed = false, drawn = '';

  function today() { var d = new Date(); return d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()); }
  function when(at) {
    var d = new Date(at), day, clock = two(d.getHours()) + ':' + two(d.getMinutes());
    if (d.toDateString() === new Date().toDateString()) return T.today + ', ' + clock;
    try { day = d.toLocaleDateString(S.lang, { day: 'numeric', month: 'short' }).replace(/\.$/, ''); } catch (e) { day = two(d.getDate()) + '.' + two(d.getMonth() + 1); }
    return day + ', ' + clock;
  }
  function draw() {
    var host = el('view'), pending = {}, opened = {}, html;
    if (closed) return;
    each(queue, function (q) { if (!q.bad) pending[q.job || q.fix] = true; });
    html = crewView(S, T, LINK, today(), pending);
    if (html === drawn) return;
    each(host.querySelectorAll('details[data-key]'), function (x) { if (x.open) opened[x.getAttribute('data-key')] = true; });
    drawn = html;
    host.innerHTML = html;
    each(host.querySelectorAll('details[data-key]'), function (x) { if (opened[x.getAttribute('data-key')]) x.open = true; });
    times();
  }
  function times() { each(el('view').querySelectorAll('time[data-at]'), function (x) { x.textContent = when(Number(x.getAttribute('data-at'))); }); }

  /** Чем занята отправка: сколько фото ушло; что мешает. */
  function drawQueue() {
    var box = el('queue'), out = '', q = queue[0], bad = null, title, left = '';
    each(queue, function (x) { if (x.bad) bad = x; });
    if (closed) {
      box.innerHTML = queue.length ? '<div class="card"><div class="state bad">' + icon('alert') + '<p><b>' + esc(T.closedLeft) + '</b></p></div></div>' : '';
      return;
    }
    if (q && !(bad && queue.length === 1)) {
      if (trouble) {
        out += '<div class="card"><h3>' + esc(trouble === 'limit' ? T.limit : (trouble === 'busy' ? T.busy : T.noNet)) + '</h3><button type="button" class="btn" data-act="again">' + esc(T.retry) + '</button></div>';
      } else {
        title = going.total ? fill(T.sendingPhotos, going.number, going.total) : T.sending;
        out += '<div class="card"><h3 id="going">' + esc(title) + '</h3><div class="ruler"><i id="ruler"></i></div><p class="sub">' + esc(stored ? T.keepOpen : T.noStore) + '</p></div>';
      }
    }
    if (bad) {
      out += '<div class="card"><h3>' + esc(bad.title || bad.text || fill(T.photos, bad.photos.length)) + '</h3><div class="state bad">' + icon('alert') + '<p><b>' + esc(T.refused) + '</b></p></div>'
        + '<button type="button" class="btn" data-act="again">' + esc(T.retry) + '</button><button type="button" class="quiet" data-act="drop" data-id="' + bad.id + '">' + esc(T.drop) + '</button></div>';
    }
    // Начал и ушёл, не отправив: само не уходит, но и не пропадает.
    each(Object.keys(drafts), function (key) {
      var d = drafts[key], text = [];
      if (!filled(d)) return;
      if (d.photos.length) text.push(fill(T.photos, d.photos.length));
      if (d.text || d.needs) text.push(d.text || d.needs);
      left += '<div class="card"><h3>' + esc(T.unsent) + '</h3><p class="sub">' + esc((d.title ? d.title + ' · ' : '') + text.join(' · ')) + '</p><button type="button" class="btn" data-act="resume" data-id="' + esc(key) + '">' + esc(T.goOn) + '</button></div>';
    });
    box.innerHTML = out + left;
    ruler();
  }
  function ruler() { var bar = el('ruler'), head = el('going'); if (bar) bar.style.width = Math.round(going.part * 100) + '%'; if (head && going.total) head.textContent = fill(T.sendingPhotos, going.number, going.total); }
  function refresh() { draw(); drawQueue(); }
  function drawClosed() {
    closed = true; drawn = '';
    if (composing) closeComposer();
    el('nav').hidden = true;
    el('view').innerHTML = '<section><div class="card"><h2>' + esc(T.closedTitle) + '</h2><p class="text">' + esc(T.closedText) + '</p></div></section>';
    drawQueue();
  }
  var toastTimer = 0;
  function toast(text) {
    var box = el('toast');
    box.textContent = text; box.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { box.hidden = true; }, 4200);
  }

  // ---------- связь ----------

  /** Запрос: done(статус, ответ). Молчание дольше минуты — обрыв, даже если телефон считает, что связь есть. */
  function call(path, body, type, onProgress, done) {
    var x = new XMLHttpRequest(), over = false, watch = 0;
    function end(status) {
      var data = null;
      if (over) return;
      over = true; clearTimeout(watch);
      if (status) { try { data = JSON.parse(x.responseText); } catch (e) { /* страница оператора вместо ответа */ } }
      done(status, data);
    }
    function alive() { clearTimeout(watch); watch = setTimeout(function () { try { x.abort(); } catch (e) { /* уже закрыт */ } end(0); }, 60000); }
    try {
      x.open('POST', LINK + path, true);
      x.setRequestHeader('Content-Type', type);
      x.onload = function () { end(x.status); };
      x.onerror = x.onabort = function () { end(0); };
      if (onProgress && x.upload) x.upload.onprogress = function (e) { alive(); if (e.lengthComputable && e.total) onProgress(e.loaded / e.total); };
      alive();
      x.send(body);
    } catch (e) { end(0); }
  }

  var busy = false, trouble = '', tries = 0, timer = 0, going = { number: 0, total: 0, part: 0 };
  var PAUSES = [2, 4, 8, 15, 30, 60, 120];

  /** Отправить следующее из очереди. Зовём когда угодно: второй раз одновременно не начнёт. */
  function pump() {
    var item = null;
    if (busy || closed || PREVIEW) return;
    clearTimeout(timer);
    each(queue, function (q) { if (!item && !q.bad) item = q; });
    if (!item) { drawQueue(); return; }
    busy = true; trouble = '';
    step(item);
  }
  function step(item) {
    var photo = null, at = 0, total = item.photos.length;
    each(item.photos, function (p, i) { if (!photo && !p.up) { photo = p; at = i; } });
    going = { number: Math.min(at + 1, total), total: photo ? total : 0, part: total ? at / total : 0.5 };
    drawQueue();
    if (!photo) { post(item); return; }
    readPhoto(photo.id, function (buf) {
      if (!buf) { item.photos = without(item.photos, photo); keep(item); toast(T.badPhoto); step(item); return; }
      call('/p/' + photo.id, buf, 'image/jpeg', function (part) { going.part = (at + part) / total; ruler(); }, function (status, data) {
        if (status === 200 && data && data.ok) { photo.up = true; tries = 0; keep(item, function () { step(item); }); } else failed(status, data, item, photo);
      });
    });
  }
  function post(item) {
    var ids = [];
    each(item.photos, function (p) { ids.push(p.id); });
    call('/send', JSON.stringify({ id: item.id, kind: item.kind, job: item.job, fix: item.fix, title: item.title, text: item.text, needs: item.needs, photos: ids, ago: Math.max(0, Date.now() - item.made) }),
      'application/json', null, function (status, data) {
        if (status === 200 && data && data.n) { sent(item, data.state); return; }
        if (status === 200 && data && data.missing && (item.again || 0) < 3) {
          item.again = (item.again || 0) + 1;
          each(item.photos, function (p) { if (data.missing.indexOf(p.id) >= 0) p.up = false; });
          keep(item, function () { step(item); });
          return;
        }
        failed(status, data, item, null);
      });
  }
  function sent(item, state) {
    busy = false; tries = 0;
    if (state) S = state;
    queue = without(queue, item);
    drop(item); forgetPhotos(item.photos);
    if (item.kind !== 'undo') toast(T.sentNow);
    refresh(); pump();
  }
  function failed(status, data, item, photo) {
    var code = (data && data.code) || '';
    busy = false;
    if (code === 'closed') { drawClosed(); return; }
    if (code === 'limit') { later('limit', 3600); return; }
    if (code === 'busy' || status === 503) { later('busy', 60 * Math.min(tries + 1, 5)); return; }
    if (photo && (code === 'photo' || status === 413)) { item.photos = without(item.photos, photo); forgetPhotos([photo]); keep(item); toast(T.badPhoto); pump(); return; }
    // Отказал именно наш сервер, и повтор не поможет: показываем и даём убрать.
    if (code && status >= 400 && status < 500) { item.bad = true; keep(item); refresh(); pump(); return; }
    later('net', PAUSES[Math.min(tries, PAUSES.length - 1)]);
  }
  function later(why, seconds) {
    trouble = why; tries += 1;
    drawQueue();
    clearTimeout(timer);
    timer = setTimeout(pump, seconds * 1000);
  }
  /** Вернулись на страницу или появилась связь. */
  function wake() { if (!busy && trouble !== 'limit' && trouble !== 'busy' && queue.length) { tries = 0; pump(); } }

  var asked = 0;
  /** Сказать «открыл» и узнать, что поменялось: новые работы, «принято», «нужно доделать». */
  function hello() {
    if (PREVIEW || closed) return;
    asked = Date.now();
    call('/hello', '{}', 'application/json', null, function (status, data) {
      if (status === 200 && data && data.state) { S = data.state; draw(); } else if (data && data.code === 'closed') drawClosed();
    });
  }

  // ---------- фото: повернуть, уменьшить, сжать ----------

  // 1×2 точки с пометкой «повёрнута»: по ней видно, поворачивает ли браузер снимки сам.
  var PROBE = 'data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////2wBDAf//////////////////////////////////////////////////////////////////////////////////////wAARCAABAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAP/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AJgA/9k=';
  var turnsItself = true;
  (function () { var i = new Image(); i.onload = function () { turnsItself = !(i.width === 2 && i.height === 1); }; i.src = PROBE; }());

  /** Как повёрнут снимок (1…8 из EXIF) — нужно только старым браузерам, которые сами не поворачивают. */
  function turnOf(file, done) {
    var r;
    if (turnsItself) { done(1); return; }
    r = new FileReader();
    r.onerror = function () { done(1); };
    r.onload = function () {
      var v, at = 2, size, little, tiff, count, i, out = 1;
      try {
        v = new DataView(r.result);
        while (at + 10 < v.byteLength) {
          if (v.getUint16(at) === 0xffe1 && v.getUint32(at + 4) === 0x45786966) {
            tiff = at + 10; little = v.getUint16(tiff) === 0x4949;
            i = tiff + v.getUint32(tiff + 4, little); count = v.getUint16(i, little);
            for (i += 2; count > 0; count -= 1, i += 12) if (v.getUint16(i, little) === 0x112) out = v.getUint16(i + 8, little);
            break;
          }
          size = v.getUint16(at + 2);
          if ((v.getUint16(at) & 0xff00) !== 0xff00 || size < 2) break;
          at += 2 + size;
        }
      } catch (e) { out = 1; }
      done(out >= 1 && out <= 8 ? out : 1);
    };
    r.readAsArrayBuffer((file.slice || file.webkitSlice).call(file, 0, 262144));
  }
  function paint(img, w, h, turn, crop) {
    var c = D.createElement('canvas'), x = c.getContext('2d'), side = turn > 4, iw = img.naturalWidth || img.width, ih = img.naturalHeight || img.height, k;
    c.width = side ? h : w; c.height = side ? w : h;
    x.fillStyle = '#ffffff'; x.fillRect(0, 0, c.width, c.height);
    if ('imageSmoothingQuality' in x) x.imageSmoothingQuality = 'high';
    if (turn === 2) x.transform(-1, 0, 0, 1, w, 0);
    if (turn === 3) x.transform(-1, 0, 0, -1, w, h);
    if (turn === 4) x.transform(1, 0, 0, -1, 0, h);
    if (turn === 5) x.transform(0, 1, 1, 0, 0, 0);
    if (turn === 6) x.transform(0, 1, -1, 0, h, 0);
    if (turn === 7) x.transform(0, -1, -1, 0, h, w);
    if (turn === 8) x.transform(0, -1, 1, 0, 0, w);
    if (crop) { k = Math.min(iw, ih); x.drawImage(img, (iw - k) / 2, (ih - k) / 2, k, k, 0, 0, w, h); } else x.drawImage(img, 0, 0, w, h);
    return c;
  }
  function toJpeg(canvas, quality, done) {
    var r;
    function plain() {
      var raw, bytes, i;
      try {
        raw = atob(canvas.toDataURL('image/jpeg', quality).split(',')[1]);
        bytes = new Uint8Array(raw.length);
        for (i = 0; i < raw.length; i += 1) bytes[i] = raw.charCodeAt(i);
        done(bytes.buffer);
      } catch (e) { done(null); }
    }
    if (!canvas.toBlob) { plain(); return; }
    canvas.toBlob(function (blob) {
      if (!blob) { plain(); return; }
      r = new FileReader();
      r.onload = function () { done(r.result); };
      r.onerror = plain;
      r.readAsArrayBuffer(blob);
    }, 'image/jpeg', quality);
  }
  /** Снимок любого размера → JPEG до 1600 точек и маленькая картинка для списка; null — не открылся. */
  function shrink(file, done) {
    var img = new Image(), url = null, over = false, limit;
    function end(result) { if (over) return; over = true; clearTimeout(limit); if (url) URLS.revokeObjectURL(url); done(result); }
    limit = setTimeout(function () { end(null); }, 45000);
    turnOf(file, function (turn) {
      img.onerror = function () { end(null); };
      img.onload = function () {
        var w = img.naturalWidth || img.width, h = img.naturalHeight || img.height, k, thumb;
        if (!w || !h) { end(null); return; }
        try { thumb = paint(img, 200, 200, turn, true).toDataURL('image/jpeg', 0.7); } catch (e) { end(null); return; }
        (function fit(side, quality) {
          k = Math.min(1, side / Math.max(w, h));
          var canvas;
          try { canvas = paint(img, Math.max(1, Math.round(w * k)), Math.max(1, Math.round(h * k)), turn, false); } catch (e) { end(null); return; }
          toJpeg(canvas, quality, function (buf) {
            var ok = buf && buf.byteLength > 100;
            // Памяти не хватило или вышло слишком тяжело — ещё раз поменьше.
            if ((!ok || buf.byteLength > 2400000) && side > 1000) { fit(Math.round(side * 0.7), 0.7); return; }
            end(ok ? { buf: buf, thumb: thumb } : null);
          });
        }(SIDE, 0.82));
      };
      try { url = URLS.createObjectURL(file); img.src = url; } catch (e) { end(null); }
    });
  }

  // ---------- окно отправки ----------

  var composing = null, back = 0, waiting = [], preparing = false;
  function filled(d) { return d.photos.length > 0 || Boolean(d.text) || Boolean(d.needs); }
  function pendingFor(d) { var n = 0; each(waiting, function (x) { if (x.draft === d) n += 1; }); return n; }

  function compose(kind, id, focus) {
    var key = 'd:' + LINK + ':' + kind + ':' + (id || ''), item = kind === 'report' ? null : find(kind === 'done' ? S.jobs : S.fixes, id), d = drafts[key];
    if (!d) {
      d = { key: key, link: LINK, type: 'draft', kind: kind, item: id || '', photos: [], text: '', needs: '', title: item ? item.title : '', where: item ? item.place || item.where || '' : '' };
      drafts[key] = d;
    }
    d.open = true;
    keep(d);
    show(d, focus);
  }
  function show(d, focus) {
    var main = d.kind === 'report' ? T.toOwner : (d.kind === 'done' ? T.done : T.fixed), hint = d.kind === 'fixed' ? T.resultHint : (d.kind === 'done' ? T.doneHint : ''), out, source = d.kind === 'report' ? null : find(d.kind === 'done' ? S.jobs : S.fixes, d.item), was = (source && source.photo) || '';
    composing = d;
    back = W.pageYOffset || 0;
    out = '<button type="button" class="gone" data-act="close">' + icon('back') + esc(T.back) + '</button>' + (d.title ? '<p class="you">' + esc(main) + '</p>' : '')
      + '<h1 tabindex="-1" id="head">' + esc(d.title || main) + '</h1>' + (d.where ? '<p class="sub">' + esc(d.where) + '</p>' : '')
      + (was ? '<div class="was"><img src="' + LINK + '/i/' + was + '.jpg" alt=""><span class="tag">' + esc(T.before) + '</span></div><p class="hint">' + esc(T.sameSpot) + '</p>' : '') + (hint ? '<p class="hint">' + esc(hint) + '</p>' : '')
      + '<div class="two"><label class="pickup" id="shoot"><input type="file" accept="image/*" capture="environment" id="camera">' + icon('camera') + esc(d.kind === 'report' ? T.shoot : T.shootResult) + '</label>'
      + '<label class="pickup"><input type="file" accept="image/*" multiple id="gallery">' + icon('gallery') + esc(T.gallery) + '</label></div>'
      + '<p class="hint" id="say" aria-live="polite"></p><div class="strip" id="strip"></div>'
      + '<label class="field"><span>' + esc(d.kind === 'report' ? T.whatDone : T.note) + '</span><textarea id="text" rows="3" maxlength="2000" placeholder="' + (d.kind === 'report' ? esc(T.whatDoneSample) : '') + '"></textarea></label>'
      + (d.kind === 'report' ? '<label class="field"><span>' + esc(T.whatNeed) + '</span><textarea id="needs" rows="2" maxlength="1000" placeholder="' + esc(T.whatNeedSample) + '"></textarea></label>' : '')
      + '<button type="button" class="btn" id="go" data-act="submit"></button>';
    el('compose').innerHTML = out;
    el('text').value = d.text;
    if (el('needs')) el('needs').value = d.needs;
    each([el('camera'), el('gallery')], function (input) {
      input.onchange = function () { var files = [], i; for (i = 0; i < input.files.length; i += 1) files.push(input.files[i]); input.value = ''; addFiles(d, files); };
    });
    each([el('text'), el('needs')], function (box) { if (box) box.oninput = function () { typed(d); }; });
    el('page').hidden = true; el('nav').hidden = true; el('compose').hidden = false; el('toast').hidden = true;
    say('');
    strip();
    W.scrollTo(0, 0);
    layer('compose');
    if (focus === 'text') el('text').focus(); else { try { el('head').focus({ preventScroll: true }); } catch (e) { /* старый браузер */ } }
  }
  var typing = 0;
  function typed(d) {
    if (composing !== d) return;
    d.text = el('text').value.replace(/^\s+|\s+$/g, '');
    if (el('needs')) d.needs = el('needs').value.replace(/^\s+|\s+$/g, '');
    buttons();
    clearTimeout(typing);
    typing = setTimeout(function () { if (drafts[d.key] === d) keep(d); }, 400);
  }
  function say(text, bad) { var box = el('say'); if (box) { box.textContent = text || fill(T.photoHint, MAX); box.className = 'hint' + (bad ? ' bad' : ''); } }
  /** Жёлтая кнопка одна — следующее дело: сначала снять, потом отправить. */
  function buttons() {
    var d = composing, go = el('go'), shoot = el('shoot'), wait, ready, first;
    if (!d || !go) return;
    wait = pendingFor(d) > 0;
    ready = d.kind !== 'report' || filled(d);
    first = d.kind === 'report' ? !filled(d) : !d.photos.length;
    go.textContent = wait ? T.preparing : (d.kind !== 'report' && !d.photos.length ? T.sendPlain : T.send);
    go.disabled = wait || !ready;
    go.className = 'btn' + (first ? '' : ' main');
    shoot.className = 'pickup' + (first ? ' main' : '');
  }
  function strip() {
    var d = composing, out = '', box = el('strip');
    if (!d || !box) return;
    each(d.photos, function (p) { out += '<div><img src="' + p.thumb + '" alt=""><button type="button" data-act="unpick" data-id="' + p.id + '" aria-label="' + esc(T.remove) + '"><span>' + icon('close') + '</span></button></div>'; });
    each(waiting, function (x) { if (x.draft === d) out += '<div class="wait"><p>' + esc(T.preparing) + '</p></div>'; });
    box.innerHTML = out;
    buttons();
  }
  function addFiles(d, files) {
    var room = MAX - d.photos.length - pendingFor(d);
    if (!files.length) return;
    say(files.length > room ? fill(T.tooMany, MAX) : '', files.length > room);
    each(files.slice(0, Math.max(0, room)), function (file) { waiting.push({ draft: d, file: file }); });
    strip();
    prepare();
  }
  /** По одному: десять больших снимков разом старый телефон не вытянет. */
  function prepare() {
    var next = waiting[0];
    if (preparing || !next) return;
    preparing = true;
    shrink(next.file, function (result) {
      var d = next.draft, photo;
      preparing = false;
      waiting = without(waiting, next);
      if (!result) { if (composing === d) say(T.badPhoto, true); strip(); prepare(); return; }
      photo = { id: uuid(), thumb: result.thumb, bytes: result.buf.byteLength, up: false };
      bufs[photo.id] = result.buf;
      d.photos.push(photo);
      change('photos', 'put', { id: photo.id, buf: result.buf }, function () { if (drafts[d.key] === d) keep(d); });
      strip();
      prepare();
    });
  }
  function closeComposer() {
    var d = composing;
    if (!d) return;
    typed(d);
    clearTimeout(typing);
    composing = null;
    d.open = false;
    if (drafts[d.key] === d) { if (filled(d) || pendingFor(d)) keep(d); else { delete drafts[d.key]; drop(d); } }
    el('compose').hidden = true; el('compose').innerHTML = '';
    el('page').hidden = false; el('nav').hidden = closed;
    refresh();
    W.scrollTo(0, back);
  }
  function submit() {
    var d = composing, item;
    if (!d) return;
    typed(d);
    if (PREVIEW) { toast(T.preview); return; }
    if (pendingFor(d)) return;
    if (d.kind === 'report' && !filled(d)) { say(T.empty, true); return; }
    item = { id: uuid(), link: LINK, type: 'item', kind: d.kind, job: d.kind === 'done' ? d.item : '', fix: d.kind === 'fixed' ? d.item : '', title: d.title + (d.where ? ', ' + d.where : ''), text: d.text, needs: d.needs, photos: d.photos, made: Date.now() };
    item.key = 'q:' + item.id;
    queue.push(item);
    // Сначала запись в очереди, потом уходит черновик: между ними страницу могут закрыть.
    keep(item, function () { drop(d); });
    delete drafts[d.key];
    d.photos = []; d.text = ''; d.needs = '';
    leave('compose');
    back = 0; W.scrollTo(0, 0);
    pump();
  }

  // ---------- «Назад» телефона закрывает окно, а не страницу ----------

  var skip = false;
  function layer(name) { try { if (!history.state || history.state.layer !== name) history.pushState({ layer: name }, ''); } catch (e) { /* без истории */ } }
  function leave(name) {
    if (name === 'zoom') unzoom(); else closeComposer();
    try { if (history.state && history.state.layer === name) { skip = true; history.back(); setTimeout(function () { skip = false; }, 400); } } catch (e) { /* без истории */ }
  }
  W.addEventListener('popstate', function () {
    if (skip) { skip = false; return; }
    if (!el('zoom').hidden) unzoom(); else if (composing) closeComposer();
  });

  function zoom(src) { el('zoomed').src = src; el('zoom').hidden = false; layer('zoom'); }
  function unzoom() { el('zoom').hidden = true; el('zoomed').removeAttribute('src'); }

  // ---------- касания ----------

  D.addEventListener('click', function (e) {
    var t = e.target, act, id;
    while (t && t !== D && !(t.getAttribute && t.getAttribute('data-act'))) t = t.parentNode;
    if (!t || t === D) return;
    act = t.getAttribute('data-act'); id = t.getAttribute('data-id');
    if (act === 'zoom') zoom(t.getAttribute('data-src'));
    if (act === 'unzoom') leave('zoom');
    if (act === 'close') leave('compose');
    if (act === 'report') compose('report', '');
    if (act === 'write') compose('report', '', 'text');
    if (act === 'done' || act === 'fixed') compose(act, id);
    if (act === 'resume' && drafts[id]) { drafts[id].open = true; keep(drafts[id]); show(drafts[id]); }
    if (act === 'submit') submit();
    if (act === 'unpick' && composing) {
      each(composing.photos, function (p) { if (p.id === id) { composing.photos = without(composing.photos, p); forgetPhotos([p]); } });
      keep(composing); say(''); strip();
    }
    if (act === 'again') { trouble = ''; tries = 0; each(queue, function (q) { q.bad = false; q.again = 0; }); clearTimeout(timer); pump(); }
    if (act === 'drop') each(queue, function (q) { if (q.id === id) { queue = without(queue, q); drop(q); forgetPhotos(q.photos); refresh(); } });
    if (act === 'undo') undo(id);
    if (act === 'lang') speak(id);
  });
  /** Другой язык: сервер переводит и помнит его за этой ссылкой; страница открывается уже на нём. */
  function speak(lang) {
    var box = el('langsay');
    if (lang === S.lang || PREVIEW) return;
    if (box) box.textContent = T.changing;
    call('/lang', JSON.stringify({ lang: lang }), 'application/json', null, function (status, data) {
      if (status === 200 && data && data.ok) { location.reload(); return; }
      if (box) box.textContent = data && data.code === 'closed' ? T.closedTitle : T.noLanguage;
    });
  }
  function undo(id) {
    var job = find(S.jobs, id), fix = find(S.fixes, id), item;
    if (PREVIEW) { toast(T.preview); return; }
    if (!job && !fix) return;
    item = { id: uuid(), link: LINK, type: 'item', kind: 'undo', job: job ? id : '', fix: job ? '' : id, title: '', text: '', needs: '', photos: [], made: Date.now() };
    item.key = 'q:' + item.id;
    queue.push(item);
    keep(item);
    refresh(); pump();
  }

  // ---------- начало ----------

  /** Что осталось с прошлого раза: очередь и начатое. */
  function adopt(notes) {
    var other = 0;
    each(notes, function (n) {
      if (n.link !== LINK) { other += 1; return; }
      if (n.type === 'item' && !find(queue, n.id)) queue.push(n);
      if (n.type === 'draft' && !drafts[n.key]) drafts[n.key] = n;
    });
    queue.sort(function (a, b) { return a.made - b.made; });
    // Ничего не ждёт отправки ни по одной ссылке — старые снимки в памяти телефона больше не нужны.
    if (!notes.length && !other && !waiting.length && !queue.length && !composing) change('photos', 'clear');
  }

  // Сервер уже нарисовал это же самое: перерисовываем, только если изменилось, чтобы фото не грузились дважды.
  drawn = crewView(S, T, LINK, S.day || '', {});
  times();
  if (PREVIEW) { el('preview').textContent = T.preview; el('preview').hidden = false; }
  el('nav').hidden = false;
  refresh();
  openStore(function () {
    readNotes(function (notes) {
      var opened = null;
      adopt(notes);
      refresh();
      each(Object.keys(drafts), function (key) { if (drafts[key].open) opened = drafts[key]; });
      // Android умеет закрыть страницу, пока открыта камера: возвращаем человека туда, где он был.
      if (opened && !composing && !closed) show(opened);
      else { try { if (history.state && !composing) history.replaceState(null, ''); } catch (e) { /* без истории */ } }
      hello();
      pump();
    });
  });
  W.addEventListener('online', wake);
  W.addEventListener('focus', wake);
  W.addEventListener('pageshow', function (e) { if (e.persisted) { hello(); wake(); } });
  W.addEventListener('pagehide', function () { if (composing) { typed(composing); keep(composing); } });
  D.addEventListener('visibilitychange', function () {
    if (D.visibilityState !== 'visible') { if (composing) { typed(composing); keep(composing); } return; }
    times(); wake();
    if (Date.now() - asked > 30000) hello();
  });
}());
