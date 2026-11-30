// Token Tiles — веб-просмотр. Файл снимка читается в браузере и никуда не отправляется
// (Content-Security-Policy страницы запрещает любые сетевые запросы: connect-src 'none').
import { PALETTES, ACCENT, TITLE, PROVIDERS, levels, cellColor, compact, visibleDates, monthShort, dayLabel, validate, demoDocument } from './core.js';

const $ = (sel) => document.querySelector(sel);
const cardsEl = $('#cards'), errorsEl = $('#errors'), sourceEl = $('#source');
const clock = new Intl.DateTimeFormat('ru-RU', { timeZone: 'Europe/Moscow', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });

function el(tag, cls, props = {}) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  Object.assign(node, props);
  return node;
}
const place = (node, x, y, w, h) => {
  Object.assign(node.style, { left: `${x}px`, top: `${y}px`, ...(w ? { width: `${w}px` } : {}), ...(h ? { height: `${h}px` } : {}) });
  return node;
};
const box = (i) => ({ x: 43 + Math.floor(i / 7) * 22, y: 69 + (i % 7) * 18, w: 17, h: 15 });

function renderCard(id, data, today) {
  const card = el('section', 'card');
  card.style.setProperty('--accent', ACCENT[id]);
  card.setAttribute('aria-label', TITLE[id]);
  card.append(place(el('span', 'dot'), 16, 20, 7, 7), place(el('h2', 'title', { textContent: TITLE[id] }), 31, 10));
  const status = !data ? 'Нет данных в снимке' : data.coverage === 'partial' ? 'Часть журналов недоступна' : data.coverage === 'none' ? 'Журналы не найдены' : '';
  if (status) card.append(el('span', 'status' + (data?.coverage === 'partial' ? ' warning' : ''), { textContent: status }));

  const dates = visibleDates(today), days = data?.days ?? new Map(), coverage = data?.coverage ?? 'none';
  const lv = levels(dates.map((d) => days.get(d)?.total ?? 0));
  let lastMonth = '';
  for (let col = 0; col < 13; col++) {
    const m = dates[col * 7].slice(5, 7);
    if (m !== lastMonth) {
      if (col > 0 || dates[7].slice(5, 7) === m) card.append(place(el('span', 'month', { textContent: monthShort(dates[col * 7]).toUpperCase() }), 43 + col * 22, 48));
      lastMonth = m;
    }
  }
  ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'].forEach((s, r) => card.append(place(el('span', 'weekday', { textContent: s }), 16, 70 + 18 * r)));

  const tip = el('div', 'tip');
  dates.forEach((date, i) => {
    const b = box(i), day = days.get(date), value = day?.total ?? 0;
    const cell = place(el('button', 'cell' + (date === today ? ' today' : ''), { type: 'button' }), b.x, b.y, b.w, b.h);
    cell.style.background = cellColor(value, date, today, coverage, lv, PALETTES[id]);
    const rows = [];
    let title = dayLabel(date);
    if (date > today) rows.push(['Впереди']);
    else if (value > 0) {
      title += '  ·  ' + compact(value);
      rows.push(['Основные сессии', compact(day.main)], ['Подагенты', compact(day.subagents)]);
      if (day.unknown > 0) rows.push(['Без метки', compact(day.unknown)]);
    } else if (coverage === 'full') { title += '  ·  0'; rows.push(['Токены не расходовались']); }
    else rows.push(['Нет данных'], [coverage === 'partial' ? 'Часть журналов не прочитана' : 'Журналы не найдены']);
    cell.setAttribute('aria-label', [title, ...rows.map((r) => r.join(' '))].join(', '));
    const show = () => showTip(card, tip, b, title, rows);
    cell.addEventListener('mouseenter', show);
    cell.addEventListener('focus', show);
    cell.addEventListener('mouseleave', () => (tip.hidden = true));
    cell.addEventListener('blur', () => (tip.hidden = true));
    card.append(cell);
  });
  card.append(place(el('div', 'divider'), 16, 204, 316, 1));
  card.append(place(el('span', 'limits', { textContent: 'Лимиты подписки — в приложении на Mac' }), 16, 219));
  tip.hidden = true;
  card.append(tip);
  return card;
}

function showTip(card, tip, anchor, title, rows) {
  tip.replaceChildren(el('strong', '', { textContent: title }), ...rows.map(([label, value]) => {
    const row = el('div', 'row');
    row.append(el('span', '', { textContent: label }));
    if (value) row.append(el('b', '', { textContent: value }));
    return row;
  }));
  tip.hidden = false;
  const w = tip.offsetWidth, h = tip.offsetHeight;
  const x = Math.max(6, Math.min(348 - w - 6, anchor.x + anchor.w / 2 - w / 2));
  let y = anchor.y - h - 5 >= 6 ? anchor.y - h - 5 : anchor.y + anchor.h + 4;
  y = Math.min(y, 252 - h - 6);
  place(tip, x, y);
}

function show(doc, label) {
  const { ok, errors, snapshot } = validate(doc);
  errorsEl.replaceChildren(...errors.map((e) => el('li', '', { textContent: e })));
  errorsEl.hidden = ok;
  if (!ok) return;
  cardsEl.replaceChildren(...PROVIDERS.map((id) => renderCard(id, snapshot.providers[id], snapshot.today)));
  sourceEl.textContent = `${label} · снимок от ${clock.format(snapshot.generatedAt)} МСК`;
}

async function openFile(file) {
  if (!file) return;
  try { show(JSON.parse(await file.text()), `Файл ${file.name}`); }
  catch { errorsEl.replaceChildren(el('li', '', { textContent: 'Не удалось прочитать JSON. Экспортируйте снимок заново из меню Token Tiles.' })); errorsEl.hidden = false; }
}

$('#file').addEventListener('change', (e) => openFile(e.target.files[0]));
$('#demo').addEventListener('click', () => show(demoDocument(), 'Демо на синтетических данных'));
document.addEventListener('dragover', (e) => { e.preventDefault(); document.body.classList.add('dragging'); });
document.addEventListener('dragleave', (e) => { if (!e.relatedTarget) document.body.classList.remove('dragging'); });
document.addEventListener('drop', (e) => { e.preventDefault(); document.body.classList.remove('dragging'); openFile(e.dataTransfer.files[0]); });
show(demoDocument(), 'Демо на синтетических данных');
