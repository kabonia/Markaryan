// Дом из приложения: window.LIVE кладёт загрузчик страницы (house.json). Здесь план поворачивается так, чтобы вход смотрел
// на зрителя (+z), а дом стоял от нуля. Обратный поворот нужен, когда сцена говорит приложению, где что стоит.
export const LIVE = window.LIVE || { levels: [] };
const o = LIVE.out || [0, 1], len = Math.hypot(o[0], o[1]) || 1, c = o[1] / len, s = o[0] / len;
const rot = p => [p[0] * c - p[1] * s, p[0] * s + p[1] * c];
const src = (LIVE.levels || []).filter(l => l.level >= 0 && l.rooms.length).sort((a, b) => a.level - b.level);
const all = src.flatMap(l => l.rooms.flatMap(r => r.poly.map(rot)));
const ox = all.length ? Math.min(...all.map(p => p[0])) : 0, oz = all.length ? Math.min(...all.map(p => p[1])) : 0;
/** план приложения → сцена и обратно */
export const fwd = p => { const q = rot(p); return [q[0] - ox, q[1] - oz]; };
export const inv = q => { const x = q[0] + ox, z = q[1] + oz; return [x * c + z * s, z * c - x * s]; };
export const turn = Math.atan2(s, c) * 180 / Math.PI;
const near = (v, e = 1e-6) => Math.abs(v - Math.round(v)) < e ? Math.round(v) : v;
const dir = p => rot(p).map(v => near(v, 1e-3));
const room = r => ({
  ...r, poly: r.poly.map(fwd), open: (r.open || []).map(q => ({ ...q, a: fwd(q.a), b: fwd(q.b) })),
  faces: r.faces.map((f, i) => ({ ...f, key: r.id + ':' + i, a: fwd(f.a), b: fwd(f.b), c: fwd(f.c), d: fwd(f.d), o: dir(f.o) })),
  fur: (r.fur || []).map(f => { const p = fwd([f.x, f.y]); return { ...f, x: p[0], y: p[1], r: f.r + turn }; }),
});
export const V = { levels: src.map(l => ({ level: l.level, h: l.h || Math.max(2.4, ...l.rooms.map(r => r.h || 2.7)), rooms: l.rooms.map(room) })) };
export const engine = e => ({
  circ: e.circ || [], runs: (e.runs || []).map(r => ({ ...r, l: src.findIndex(l => l.level === r.l), n: r.n.map(p => { const q = fwd([p[0], p[2]]); return [q[0], p[1], q[1]]; }) })).filter(r => r.l >= 0),
  devs: (e.devs || []).map(d => { const q = fwd([d.p[0], d.p[2]]); return { ...d, l: src.findIndex(l => l.level === d.l), p: [q[0], d.p[1], q[1]] }; }).filter(d => d.l >= 0),
});
/** снятый двор: граница, деревья, терраса, дорожки – уже в осях сцены */
export const YARD = LIVE.yard ? {
  ...LIVE.yard, poly: (LIVE.yard.poly || []).map(fwd), terrace: (LIVE.yard.terrace || []).map(fwd),
  trees: (LIVE.yard.trees || []).map(t => { const p = fwd([t.x, t.y]); return { ...t, x: p[0], z: p[1] }; }),
} : null;
export const PLOT = LIVE.plot ? [[LIVE.plot[0], LIVE.plot[1]], [LIVE.plot[2], LIVE.plot[1]], [LIVE.plot[2], LIVE.plot[3]], [LIVE.plot[0], LIVE.plot[3]]].map(fwd) : [];
// ——— слова: русский – исходный, остальные языки приходят из каталога приложения
const TR = LIVE.tr || {};
/** язык чисел; незнакомый браузеру – как в английском, а не ошибка в каждой карточке */
export const LOC = (() => { try { (1).toLocaleString(LIVE.locale || 'ru-RU'); return LIVE.locale || 'ru-RU'; } catch (_) { return 'en-US'; } })();
/** t('Стена: %@, %@ м²', a, b) */
export const t = (k, ...a) => { let i = 0; return (TR[k] || k).replace(/%(?:(\d)\$)?@/g, (_, n) => a[n ? n - 1 : i++] ?? ''); };
export const num = (v, d = 1) => (+(+v).toFixed(d)).toLocaleString(LOC, { maximumFractionDigits: d });
const MONEY = LIVE.money || { sym: '₽', k: 1, after: true, step: 100 };
export const rub = v => { const x = v * MONEY.k, n = (Math.round(x / MONEY.step) * MONEY.step).toLocaleString(LOC); return MONEY.after ? n + '\u00a0' + MONEY.sym : MONEY.sym + n; };
/** цена примерная; знак и число не разрываются строкой */
export const about = v => '≈\u00a0' + rub(v);
