// Token Tiles — общая логика веб-просмотра: проверка снимка, шкала, календарь, формат чисел.
// Модуль без зависимостей: работает в браузере и в Node (тесты site/tests).

export const PALETTES = {
  codex: ['#080808', '#101819', '#17292A', '#1E3E40', '#265556', '#326E6B', '#458780', '#62A398', '#83BFB0'],
  claude: ['#080808', '#1B1513', '#2E2320', '#43332C', '#5A463B', '#74594B', '#916F5D', '#AD8670', '#CBA089'],
};
export const ACCENT = { codex: '#75E1B7', claude: '#FFA77F' };
export const TITLE = { codex: 'ChatGPT', claude: 'Claude' };
export const FUTURE = '#212529';
export const UNCONFIRMED = '#30353A';
export const PROVIDERS = ['codex', 'claude'];
const COVERAGE = ['none', 'partial', 'full'];

/** Ранговая привязка: уникальные положительные суммы → 1…8; единственная сумма → 1. */
export function levels(values) {
  const unique = [...new Set(values.filter((v) => v > 0))].sort((a, b) => a - b);
  const map = new Map();
  if (unique.length === 1) map.set(unique[0], 1);
  else unique.forEach((v, r) => map.set(v, 1 + Math.floor((7 * r) / (unique.length - 1))));
  return map;
}

export function cellColor(value, date, today, coverage, lv, palette) {
  if (date > today) return FUTURE;
  if (value > 0) return palette[lv.get(value) ?? 1];
  return coverage === 'full' ? palette[0] : UNCONFIRMED;
}

/** Округление только при выводе: 943, 12,4 тыс., 8,4 млн, 1,2 млрд. */
export function compact(n) {
  const units = [[1e9, 'млрд'], [1e6, 'млн'], [1e3, 'тыс.']];
  for (let i = 0; i < units.length; i++) {
    const [unit, label] = units[i];
    if (n < unit) continue;
    const scaled = Math.round((n / unit) * 10) / 10;
    if (scaled >= 1000 && i > 0) return compact(units[i - 1][0]);
    let text = scaled.toFixed(1);
    if (text.endsWith('.0')) text = text.slice(0, -2);
    return text.replace('.', ',') + ' ' + label;
  }
  return String(n);
}

/** Дата YYYY-MM-DD момента `instant` в часовом поясе `timeZone`. */
export function zonedDate(instant, timeZone = 'Europe/Moscow') {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(instant);
  const get = (t) => parts.find((p) => p.type === t).value;
  return `${get('year')}-${get('month')}-${get('day')}`;
}

const DAY = 86400000;
const parseDay = (s) => Date.UTC(+s.slice(0, 4), +s.slice(5, 7) - 1, +s.slice(8, 10));
const formatDay = (t) => new Date(t).toISOString().slice(0, 10);

/** 91 день: понедельник недели `today` минус 12 недель … воскресенье этой недели. */
export function visibleDates(today) {
  const t = parseDay(today), weekday = (new Date(t).getUTCDay() + 6) % 7;
  const start = t - (84 + weekday) * DAY;
  return Array.from({ length: 91 }, (_, i) => formatDay(start + i * DAY));
}

const MONTHS_SHORT = ['янв.', 'февр.', 'март', 'апр.', 'май', 'июнь', 'июль', 'авг.', 'сент.', 'окт.', 'нояб.', 'дек.'];
const MONTHS_GEN = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
export const monthShort = (date) => MONTHS_SHORT[+date.slice(5, 7) - 1];
export const dayLabel = (date) => `${+date.slice(8, 10)} ${MONTHS_GEN[+date.slice(5, 7) - 1]}`;

function isRealDate(s) {
  if (typeof s !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  return formatDay(parseDay(s)) === s;
}
const isCount = (v) => Number.isSafeInteger(v) && v >= 0;

/**
 * Проверка снимка schemaVersion 1. Возвращает { ok, errors, snapshot }.
 * snapshot: { generatedAt: Date, timezone, today, providers: { id: { coverage, days: Map(date → {main, subagents, unknown, total}) } } }
 */
export function validate(doc) {
  const errors = [];
  const fail = (m) => { if (errors.length < 12) errors.push(m); };
  if (!doc || typeof doc !== 'object' || Array.isArray(doc)) return { ok: false, errors: ['Файл не является JSON-объектом снимка Token Tiles.'] };
  if (doc.schemaVersion !== 1) fail(`Неподдерживаемая версия схемы: ${JSON.stringify(doc.schemaVersion)} (нужна 1).`);
  let timezone = doc.timezone;
  if (typeof timezone !== 'string' || !timezone) fail('Нет поля timezone.');
  else { try { new Intl.DateTimeFormat('en', { timeZone: timezone }); } catch { fail(`Неизвестный часовой пояс: ${timezone}.`); } }
  const generatedOk = typeof doc.generatedAt === 'string' && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/.test(doc.generatedAt) && !Number.isNaN(Date.parse(doc.generatedAt));
  if (!generatedOk) fail('generatedAt должен быть временем в формате ISO 8601 с часовым поясом.');
  if (!Array.isArray(doc.providers) || doc.providers.length === 0) fail('Нет списка providers.');
  const providers = {}, keys = new Set();
  for (const [pi, p] of (Array.isArray(doc.providers) ? doc.providers : []).entries()) {
    const where = `providers[${pi}]`;
    if (!p || typeof p !== 'object') { fail(`${where}: не объект.`); continue; }
    if (!PROVIDERS.includes(p.id)) { fail(`${where}: неизвестный id ${JSON.stringify(p.id)}.`); continue; }
    if (providers[p.id]) { fail(`${where}: провайдер ${p.id} повторяется.`); continue; }
    if (!COVERAGE.includes(p.coverage)) fail(`${p.id}: coverage должно быть none, partial или full.`);
    if (!Array.isArray(p.days)) { fail(`${p.id}: нет списка days.`); continue; }
    const days = new Map();
    for (const [di, d] of p.days.entries()) {
      const at = `${p.id}.days[${di}]`;
      if (!d || typeof d !== 'object') { fail(`${at}: не объект.`); continue; }
      if (!isRealDate(d.date)) { fail(`${at}: дата должна быть YYYY-MM-DD.`); continue; }
      const key = `${p.id}/${d.date}`;
      if (keys.has(key)) { fail(`${at}: день ${d.date} повторяется.`); continue; }
      keys.add(key);
      if (![d.main, d.subagents, d.unknown, d.total].every(isCount)) { fail(`${at} (${d.date}): значения должны быть целыми неотрицательными.`); continue; }
      if (d.main + d.subagents + d.unknown !== d.total) { fail(`${at} (${d.date}): total ≠ main + subagents + unknown.`); continue; }
      days.set(d.date, { main: d.main, subagents: d.subagents, unknown: d.unknown, total: d.total });
    }
    providers[p.id] = { coverage: COVERAGE.includes(p.coverage) ? p.coverage : 'partial', days };
  }
  if (errors.length) return { ok: false, errors };
  const generatedAt = new Date(doc.generatedAt);
  return { ok: true, errors: [], snapshot: { generatedAt, timezone, today: zonedDate(generatedAt, timezone), providers } };
}

/** Синтетический снимок для демо: одинаковые дни у обоих сервисов, как на странице дизайна. */
export function demoDocument(now = new Date()) {
  const today = zonedDate(now);
  let seed = 0x70c3;
  const days = [];
  visibleDates(today).forEach((date, i) => {
    if (date > today) return;
    seed = (Math.imul(seed, 1103515245) + 12345) >>> 0;
    const noise = (seed >>> 8) % 1000 / 1000;
    if ((i % 7 === 6 && noise < 0.7) || noise < 0.12) return;
    const total = Math.round(2_000_000 * (0.25 + (0.75 * i) / 90) * (0.25 + 2 * noise * noise)) + i * 137;
    const subagents = Math.round((total * (10 + noise * 30)) / 100);
    days.push({ date, main: total - subagents, subagents, unknown: 0, total });
  });
  return {
    schemaVersion: 1,
    timezone: 'Europe/Moscow',
    generatedAt: now.toISOString(),
    providers: PROVIDERS.map((id) => ({ id, coverage: 'full', days })),
  };
}
