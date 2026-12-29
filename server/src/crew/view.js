/* eslint-disable no-var, prefer-template, object-shorthand */
// Рисует страницу мастера из её состояния. Одна функция на сервер и телефон: сервер отдаёт готовый текст (видно, даже пока
// скрипт не загрузился), а браузер перерисовывает тем же кодом после отправки. Поэтому — старый JavaScript (ES5) без
// внешних имён: функция уходит на страницу своим исходным текстом (page.js).

/**
 * S — состояние (crew.js, stateOf), T — слова, base — адрес страницы, today — «ГГГГ-ММ-ДД» по часам читающего,
 * pending — что ещё в пути с этого телефона: { id работы или замечания: true }.
 */
export function crewView(S, T, base, today, pending) {
  function esc(value) {
    return String(value === null || value === undefined ? '' : value).replace(/[&<>"'`]/g, function (c) { return '&#' + c.charCodeAt(0) + ';'; });
  }
  function fill(text, a, b) {
    var values = [a, b], i = 0;
    return esc(text).replace(/%s/g, function () { var v = values[i]; i += 1; return esc(v); });
  }
  function br(text) { return esc(text).replace(/\n/g, '<br>'); }
  function icon(name) { return '<svg class="i" aria-hidden="true"><use xlink:href="#i-' + name + '"></use></svg>'; }
  function dots(parts) {
    var out = [], i;
    for (i = 0; i < parts.length; i += 1) if (parts[i]) out.push(parts[i]);
    return out.join(' · ');
  }
  /** Возвращённое — первым, принятое — отдельно. Остальное по порядку: после «Готово» карточка остаётся на своём месте. */
  function open(list) {
    var first = [], rest = [], i;
    for (i = 0; i < list.length; i += 1) if (list[i].state === 'back') first.push(list[i]); else if (list[i].state !== 'done') rest.push(list[i]);
    return first.concat(rest);
  }
  function finished(list) {
    var out = [], i;
    for (i = 0; i < list.length; i += 1) if (list[i].state === 'done') out.push(list[i]);
    return out;
  }
  function button(act, id, ic, title) {
    return '<button type="button" class="btn need" data-act="' + act + '" data-id="' + esc(id) + '">' + icon(ic) + '<span>' + esc(title) + '</span></button>';
  }
  function state(kind, ic, title, text) {
    return '<div class="state ' + kind + '">' + icon(ic) + '<p><b>' + esc(title) + '</b>' + (text ? '<br>' + br(text) : '') + '</p></div>';
  }
  function image(folder, id, mark, cls) {
    var src = base + '/' + folder + '/' + esc(id) + '.jpg';
    return '<button type="button" class="' + cls + '" data-act="zoom" data-src="' + src + '" aria-label="' + esc(T.openPhoto) + '"><img src="' + src + '" alt="" loading="lazy">'
      + (mark ? '<span class="tag">' + esc(mark) + '</span>' : '') + '</button>';
  }
  /** Срок: прошёл — красным. */
  function due(day, text, open) {
    if (!text) return '';
    if (open && day && day < today) return '<b class="late">' + fill(T.was, text) + '</b>';
    return '';
  }
  /** Первые `max` карточек сразу, остальные — под «Показать все». */
  function folded(cards, max, key) {
    if (cards.length <= max + 1) return cards.join('');
    return cards.slice(0, max).join('') + '<details class="rest" data-key="' + key + '"><summary>' + fill(T.more, cards.length) + '</summary>' + cards.slice(max).join('') + '</details>';
  }
  /** Что происходит с работой или замечанием сейчас и что с ними можно сделать. */
  function actions(item, act, title, returned) {
    if (pending[item.id]) return state('wait', 'clock', T.sending, '');
    if (item.state === 'sent') return state('wait', 'clock', T.waits, '') + '<button type="button" class="quiet need" data-act="undo" data-id="' + esc(item.id) + '">' + esc(T.undo) + '</button>';
    if (item.state === 'done') return state('ok', 'check', T.accepted, '');
    return (item.state === 'back' ? state('bad', 'alert', returned, item.note) : '') + button(act, item.id, 'check', title);
  }
  function waits(item) { return item.state === 'todo' || item.state === 'back'; }
  function job(item) {
    var shoot = waits(item) ? T.doneShoot : T.done;
    var late = due(item.to, item.toText, waits(item)), when = late || esc(item.when) || (item.toText ? fill(T.until, item.toText) : '');
    return '<div class="card">' + (item.photo ? image('i', item.photo, T.before, 'shot') : '') + '<h3>' + esc(item.title) + '</h3><p class="sub">' + dots([esc(item.place), when]) + '</p>'
      + (item.size ? '<p class="text">' + esc(item.size) + '</p>' : '') + actions(item, 'done', shoot, T.redo) + '</div>';
  }
  function fix(item) {
    var late = due(item.due, item.dueText, waits(item));
    return '<div class="card">'
      + (item.state === 'back' && item.back ? image('i', item.back, T.now, 'shot') : (item.photo ? image('i', item.photo, T.before, 'shot') : ''))
      + '<p class="sub">' + dots([item.number ? fill(T.number, item.number) : '', esc(item.where)]) + '</p><h3>' + esc(item.title) + '</h3>'
      + (item.detail ? '<p class="text">' + br(item.detail) + '</p>' : '')
      + (item.dueText && waits(item) ? '<p class="sub">' + (late || fill(T.until, item.dueText)) + '</p>' : '')
      + actions(item, 'fixed', T.fixed, T.notYet) + '</div>';
  }
  function cards(list, render) {
    var out = [], i;
    for (i = 0; i < list.length; i += 1) out.push(render(list[i]));
    return out;
  }
  /** Принятое — короткими строками под одной: гордиться приятно, но дела важнее. */
  function accepted(list, key) {
    var i, out = '';
    if (!list.length) return '';
    for (i = 0; i < list.length; i += 1) out += '<li>' + icon('check') + '<span>' + esc(dots([list[i].title, list[i].place || list[i].where])) + '</span></li>';
    return '<details class="done" data-key="' + key + '"><summary>' + icon('check') + fill(T.acceptedAll, list.length) + '</summary><ul>' + out + '</ul></details>';
  }
  function sentRow(item) {
    var i, kept = '', gone = 0, title = item.title, ic = 'message';
    for (i = 0; i < item.photos.length; i += 1) { if (item.photos[i]) kept += image('p', item.photos[i], '', 'thumb'); else gone += 1; }
    if (item.kind === 'done') { title = T.done + ': ' + title; ic = 'check'; }
    if (item.kind === 'fixed') { title = T.fixed + ': ' + title; ic = 'check'; }
    if (item.kind === 'report' && item.photos.length) ic = 'camera';
    var level = [T.level0, T.level1, T.level2, T.accepted.toLowerCase()][item.level];
    return '<li class="sent"><div class="line">' + icon(ic) + '<div>' + (title ? '<b>' + esc(title) + '</b>' : '')
      + (item.text ? '<p>' + br(item.text) + '</p>' : '') + (item.needs ? '<p>' + fill(T.needs, '') + br(item.needs) + '</p>' : '')
      + (gone ? '<p class="small">' + fill(T.photos, item.photos.length) + '</p>' : '')
      + (kept ? '<div class="thumbs">' + kept + '</div>' : '')
      + '<p class="small' + (item.level > 1 ? ' good' : '') + '"><time data-at="' + Number(item.at) + '"></time>' + icon(item.level ? 'twice' : 'check') + esc(level) + '</p></div></div></li>';
  }
  function sizes() {
    var i, out = '';
    if (!S.rooms.length && !S.materials.length) return '';
    if (S.rooms.length) out += '<h3>' + esc(T.rooms) + '</h3>';
    for (i = 0; i < S.rooms.length; i += 1) out += '<div class="room"><b>' + esc(S.rooms[i].name) + '</b><p>' + esc(S.rooms[i].line) + '</p>' + (S.rooms[i].photo ? image('i', S.rooms[i].photo, '', 'plan') : '') + '</div>';
    if (S.materials.length) out += '<h3>' + esc(T.materials) + '</h3><ul class="plain">';
    for (i = 0; i < S.materials.length; i += 1) out += '<li>' + esc(S.materials[i]) + '</li>';
    if (S.materials.length) out += '</ul>';
    return '<details class="card sizes" data-key="sizes"><summary>' + icon('ruler') + '<span>' + esc(T.sizes) + '</span></summary>' + out + '</details>';
  }

  /** Сегодня: идёт в эти дни, срок прошёл или вернули. Без дат — тоже сейчас. */
  function now(item) { return item.state === 'back' || item.state === 'sent' || !(item.from || item.to) || (item.from || item.to) <= today; }
  function part(list, wanted) { var out = [], i; for (i = 0; i < list.length; i += 1) if (now(list[i]) === wanted) out.push(list[i]); return out; }
  /** Сначала — что сделать сегодня, остальное — ниже. Сегодня ничего нет — просто «Ваши работы». */
  function works(list) {
    var first = part(list, true), rest = part(list, false);
    if (!first.length || !rest.length) return '<h2>' + esc(first.length ? T.todayJobs : T.works) + '</h2>' + folded(cards(list, job), 5, 'jobs');
    return '<h2>' + esc(T.todayJobs) + '<b class="count">' + first.length + '</b></h2>' + folded(cards(first, job), 5, 'jobs') + '<h2>' + esc(T.nextJobs) + '</h2>' + folded(cards(rest, job), 3, 'jobs-next');
  }

  var html = '', jobs = open(S.jobs), fixes = open(S.fixes), left = 0, i, row = '';
  for (i = 0; i < fixes.length; i += 1) if (fixes[i].state !== 'sent') left += 1;
  if (S.notice) html += '<div class="card due"><div class="state wait">' + icon('alert') + '<p><b>' + br(S.notice) + '</b></p></div></div>';
  html += '<section>' + (jobs.length ? works(jobs) : '<h2>' + esc(T.works) + '</h2>' + (S.jobs.length ? '' : '<div class="card"><p class="text">' + esc(T.worksNone) + '</p></div>'))
    + accepted(finished(S.jobs), 'jobs-done') + '</section>';
  if (S.fixes.length) {
    html += '<section><h2>' + esc(T.fixes) + (left ? '<b class="count">' + left + '</b>' : '') + '</h2>' + folded(cards(fixes, fix), 6, 'fixes') + accepted(finished(S.fixes), 'fixes-done') + '</section>';
  }
  for (i = 0; i < S.sent.length; i += 1) row += sentRow(S.sent[i]);
  if (row) html += '<section><h2>' + esc(T.history) + '</h2><ul class="card list">' + row + '</ul></section>';
  html += '<section>' + sizes() + '</section>';
  html += '<footer><p>' + fill(T.privacy, S.keep) + '</p><p>' + esc(T.madeWith) + '</p></footer>';
  return html;
}
