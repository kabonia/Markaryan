/* Страница ссылки на 3D‑модель: загрузка с ходом, кнопки над моделью, подписи размеров, «Поставить в комнате» и «Скачать». */
(() => {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const data = JSON.parse($('data').textContent), { text } = data;
  const stage = $('stage'), canvas = $('view'), notice = $('notice'), load = $('load');
  const agent = navigator.userAgent;
  const android = /android/i.test(agent), apple = /iphone|ipad|ipod/i.test(agent) || (/macintosh/i.test(agent) && navigator.maxTouchPoints > 1);
  const phone = matchMedia('(pointer:coarse)').matches || android || apple;
  const link = document.createElement('a');
  const quickLook = Boolean(link.relList?.supports?.('ar')) || apple;

  // ---------- кнопки под моделью ----------

  const ar = $('ar'), scene = $('scene');
  if (quickLook && data.usdz) ar.hidden = false;
  else if (android && data.glb && location.hash !== '#no-ar') {
    const back = `${location.origin}${location.pathname}#no-ar`;
    scene.href = `intent://arvr.google.com/scene-viewer/1.0?file=${encodeURIComponent(location.origin + data.glb.url)}&mode=ar_preferred&title=${encodeURIComponent(data.title)}${data.fixed ? '&resizable=false' : ''}`
      + `#Intent;scheme=https;package=com.google.android.googlequicksearchbox;action=android.intent.action.VIEW;S.browser_fallback_url=${encodeURIComponent(back)};end;`;
    scene.hidden = false;
  }
  if (location.hash === '#no-ar') $('no-ar').hidden = false;
  // Своему устройству — свой файл: Apple открывает USDZ, остальные — GLB.
  if (apple && data.usdz) for (const [show, hide] of [['get-usdz', 'get-glb'], ['also-glb', 'also-usdz']]) { if ($(show)) $(show).hidden = false; if ($(hide)) $(hide).hidden = true; }

  // ---------- что вместо 3D ----------

  let viewer = null, again = null;
  function say(words, button, action) {
    load.hidden = true;
    notice.hidden = false;
    notice.querySelector('p').textContent = words;
    const b = notice.querySelector('button');
    b.hidden = !button; b.textContent = button || ''; again = action;
  }
  notice.querySelector('button').addEventListener('click', () => { notice.hidden = true; again?.(); });

  if (!data.glb) {
    // Ссылка сделана прежним приложением: в ней только файл для iPhone.
    say(quickLook ? text.oldPhone : data.poster ? text.oldPicture : text.old);
    return;
  }
  const weak = () => say(data.poster ? text.weakPicture : text.weak);
  const probe = document.createElement('canvas').getContext('webgl2');
  if (!probe || !window.ModelViewer) { weak(); return; }
  probe.getExtension('WEBGL_lose_context')?.loseContext();

  // ---------- загрузка ----------

  const connection = navigator.connection;
  const big = data.glb.bytes > 60e6 && phone, dear = data.glb.bytes > 15e6 && (connection?.saveData || /2g|3g/.test(connection?.effectiveType || ''));
  if (big || dear) say(`${data.glb.label}`, text.show, start); else start();

  async function fetchModel() {
    const answer = await fetch(data.glb.url, { credentials: 'same-origin' });
    if (!answer.ok) throw new Error(String(answer.status));
    const total = data.glb.bytes;
    if (!answer.body?.getReader) return answer.arrayBuffer();
    const all = new Uint8Array(total);
    const reader = answer.body.getReader();
    let got = 0;
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (got + value.length > total) throw new Error('size');
      all.set(value, got); got += value.length;
      const share = got / total;
      $('percent').textContent = `${Math.floor(share * 100)}%`; load.querySelector('i').style.width = `${share * 100}%`;
      load.setAttribute('aria-valuenow', String(Math.floor(share * 100)));
    }
    if (got !== total) throw new Error('size');
    return all.buffer;
  }

  const stageColor = () => {
    const c = getComputedStyle(stage).backgroundColor.match(/[\d.]+/g).slice(0, 3).map((v) => Number(v) / 255);
    return c;
  };
  async function start() {
    load.hidden = false; notice.hidden = true;
    let buffer;
    try { buffer = await fetchModel(); } catch { say(text.failed, text.again, start); return; }
    await new Promise((done) => requestAnimationFrame(() => setTimeout(done, 0)));
    try {
      viewer = await window.ModelViewer.open(canvas, buffer, {
        phone, stage: stageColor(), still: matchMedia('(prefers-reduced-motion:reduce)').matches, hidden: data.lid === 'ceiling' ? ['ceiling'] : [],
        onFrame: marks, onTouch: touched,
        onLost: () => { stage.classList.remove('ready'); document.body.classList.remove('whole'); $('tools').hidden = $('full').hidden = true; clear(); say(text.failed, text.again, () => location.reload()); },
      });
    } catch (error) { console.warn(error); weak(); return; }
    load.hidden = true;
    stage.classList.add('ready');
    canvas.tabIndex = 0;
    $('tools').hidden = $('full').hidden = false;
    $('hint').hidden = false;
    // Для проверок: страница знает, что модель показана.
    window.modelViewer = viewer;
    matchMedia('(prefers-color-scheme:dark)').addEventListener?.('change', () => viewer.stage(stageColor()));
  }

  // ---------- кнопки над моделью ----------

  const press = (button, on) => button.setAttribute('aria-pressed', String(on));
  const topButton = $('top'), sizesButton = $('sizes'), lidButton = $('lid'), full = $('full');
  function touched() { $('hint').classList.add('gone'); press(topButton, false); }
  topButton.addEventListener('click', () => {
    const top = viewer.mode !== 'top';
    if (top) viewer.top(); else viewer.around();
    press(topButton, top); $('hint').classList.add('gone');
  });
  let sizes = false;
  sizesButton?.addEventListener('click', () => { sizes = !sizes; press(sizesButton, sizes); $('hint').classList.add('gone'); if (sizes) again3D(); else clear(); });
  // «Без крыши» снимает её, «С потолком» — возвращает: потолок сначала снят, иначе внутрь не видно.
  let lid = false;
  lidButton?.addEventListener('click', () => { lid = !lid; press(lidButton, lid); viewer.show(data.lid, data.lid === 'roof' ? !lid : lid); again3D(); });
  full.addEventListener('click', () => {
    const on = document.body.classList.toggle('whole');
    full.setAttribute('aria-label', on ? text.back : text.full); press(full, on);
  });
  addEventListener('keydown', (event) => { if (event.key === 'Escape' && document.body.classList.contains('whole')) full.click(); });

  // ---------- размеры на модели ----------

  const svg = $('lines');
  let last = null;
  const labels = [0, 1, 2].map(() => { const el = document.createElement('div'); el.className = 'mark'; el.hidden = true; stage.insertBefore(el, stage.querySelector('.over')); return el; });
  const clear = () => { svg.replaceChildren(); for (const el of labels) el.hidden = true; };
  const again3D = () => { if (last) marks(...last); };
  /** Размерные линии вдоль ближних к зрителю сторон — как на чертеже: линия снаружи, засечки, число посередине. */
  function marks(project, camera) {
    last = [project, camera];
    if (!sizes) return;
    const { min, max, cut, values } = data.box;
    const far = Math.max(max[0] - min[0], max[2] - min[2]);
    const off = data.box.inside ? Math.max(0.28, far * 0.05) : far * 0.06;
    const nearX = camera[0] > (min[0] + max[0]) / 2, nearZ = camera[2] > (min[2] + max[2]) / 2;
    const z = nearZ ? max[2] + off : min[2] - off, x = nearX ? max[0] + off : min[0] - off, y = min[1];
    const edges = [[[min[0], y, z], [max[0], y, z], values[0]], [[x, y, min[2]], [x, y, max[2]], values[2]]];
    const top = camera[1] - max[1] > 6 * Math.hypot(camera[0] - (min[0] + max[0]) / 2, camera[2] - (min[2] + max[2]) / 2);
    if (!cut && !top && !(lid && data.lid === 'roof')) {
      // Высота — у бокового угла: там её линия не идёт поверх модели.
      const corners = [[x, nearZ ? min[2] : max[2]], [nearX ? min[0] : max[0], z]].map(([cx, cz]) => ({ cx, cz, at: project([cx, y, cz]) })).filter((c) => c.at);
      const corner = corners.sort((a, b) => a.at[0] - b.at[0])[0];
      if (corner) edges.push([[corner.cx, y, corner.cz], [corner.cx, max[1], corner.cz], values[1]]);
    }
    const w = stage.clientWidth, h = stage.clientHeight, lines = [];
    svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
    labels.forEach((el, i) => {
      const edge = edges[i], a = edge && project(edge[0]), b = edge && project(edge[1]);
      if (!a || !b) { el.hidden = true; return; }
      const [ax, ay, bx, by] = [a[0] * w, a[1] * h, b[0] * w, b[1] * h], length = Math.hypot(bx - ax, by - ay);
      if (length < 26) { el.hidden = true; return; }
      const nx = -(by - ay) / length * 7, ny = (bx - ax) / length * 7;
      lines.push([ax, ay, bx, by], [ax - nx, ay - ny, ax + nx, ay + ny], [bx - nx, by - ny, bx + nx, by + ny]);
      el.hidden = false; el.textContent = edge[2];
      const mx = Math.min(w - el.offsetWidth - 6, Math.max(6, (ax + bx) / 2 - el.offsetWidth / 2)), my = Math.min(h - el.offsetHeight - 66, Math.max(6, (ay + by) / 2 - el.offsetHeight / 2));
      el.style.transform = `translate(${mx.toFixed(1)}px,${my.toFixed(1)}px)`;
    });
    svg.replaceChildren(...lines.map((l) => {
      const line = document.createElementNS('http://www.w3.org/2000/svg', 'line');
      ['x1', 'y1', 'x2', 'y2'].forEach((k, i) => line.setAttribute(k, l[i].toFixed(1)));
      return line;
    }));
  }
})();
