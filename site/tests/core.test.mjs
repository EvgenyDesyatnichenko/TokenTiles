import test from 'node:test';
import assert from 'node:assert/strict';
import { levels, cellColor, compact, visibleDates, validate, demoDocument, PALETTES, FUTURE, UNCONFIRMED, zonedDate, dayLabel, monthShort } from '../core.js';

const doc = (providers, extra = {}) => ({ schemaVersion: 1, timezone: 'Europe/Moscow', generatedAt: '2026-11-30T21:30:00+03:00', providers, ...extra });
const day = (date, main, subagents = 0, unknown = 0) => ({ date, main, subagents, unknown, total: main + subagents + unknown });

test('шкала: суммы 0…8 и повтор 2 → уровни 0…8, повтор того же цвета', () => {
  const lv = levels([0, 1, 2, 3, 4, 5, 6, 7, 8, 2]);
  assert.deepEqual([1, 2, 3, 4, 5, 6, 7, 8].map((v) => lv.get(v)), [1, 2, 3, 4, 5, 6, 7, 8]);
  assert.equal(levels([5_000_000]).get(5_000_000), 1);
  assert.equal(levels([0, 0]).size, 0);
  assert.equal(PALETTES.codex[1], '#101819'); assert.equal(PALETTES.claude[2], '#2E2320');
});

test('цвет: будущее, ноль при полном и неполном покрытии', () => {
  assert.equal(cellColor(9, '2026-12-01', '2026-11-30', 'full', new Map([[9, 8]]), PALETTES.codex), FUTURE);
  assert.equal(cellColor(0, '2026-11-29', '2026-11-30', 'full', new Map(), PALETTES.claude), '#080808');
  assert.equal(cellColor(0, '2026-11-29', '2026-11-30', 'partial', new Map(), PALETTES.claude), UNCONFIRMED);
});

test('календарь и подписи (МСК)', () => {
  const d = visibleDates('2026-11-30');
  assert.equal(d.length, 91); assert.equal(d[0], '2026-09-07'); assert.equal(d[90], '2026-12-06');
  assert.equal(zonedDate(new Date('2026-11-25T20:59:00Z')), '2026-11-25');
  assert.equal(zonedDate(new Date('2026-11-25T21:01:00Z')), '2026-11-26');
  assert.equal(dayLabel('2026-11-19'), '19 ноября'); assert.equal(monthShort('2026-09-07'), 'сент.');
});

test('формат чисел как в приложении', () => {
  assert.deepEqual([943, 12_400, 8_400_000, 1_200_000_000, 1000, 999_950].map(compact), ['943', '12,4 тыс.', '8,4 млн', '1,2 млрд', '1 тыс.', '1 млн']);
});

test('валидный снимок', () => {
  const r = validate(doc([{ id: 'codex', coverage: 'full', days: [day('2026-11-29', 40, 15, 5)] }, { id: 'claude', coverage: 'partial', days: [] }]));
  assert.equal(r.ok, true, r.errors.join('; '));
  assert.equal(r.snapshot.today, '2026-11-30');
  assert.equal(r.snapshot.providers.codex.days.get('2026-11-29').total, 60);
});

test('отклоняет: версия, повтор дня, неравенство сумм, дробь, плохая дата, лишний провайдер', () => {
  assert.match(validate(doc([], { schemaVersion: 2 })).errors[0], /версия схемы/);
  const bad = validate(doc([{ id: 'codex', coverage: 'full', days: [day('2026-11-29', 1), day('2026-11-29', 2), { date: '2026-11-28', main: 1, subagents: 1, unknown: 0, total: 3 }, { date: '2026-11-27', main: 1.5, subagents: 0, unknown: 0, total: 1.5 }, day('2026-02-30', 1)] }, { id: 'gemini', coverage: 'full', days: [] }]));
  assert.equal(bad.ok, false);
  const text = bad.errors.join('\n');
  for (const re of [/повторяется/, /total ≠/, /целыми/, /YYYY-MM-DD/, /неизвестный id/]) assert.match(text, re);
  assert.equal(validate(null).ok, false);
  assert.equal(validate(doc([{ id: 'codex', coverage: 'full', days: [] }], { generatedAt: 'вчера' })).ok, false);
});

test('демо проходит собственную проверку и одинаково для обоих сервисов', () => {
  const d = demoDocument(new Date('2026-11-28T12:00:00Z')), r = validate(d);
  assert.equal(r.ok, true, r.errors.join('; '));
  assert.deepEqual([...r.snapshot.providers.codex.days.keys()], [...r.snapshot.providers.claude.days.keys()]);
  assert.ok(r.snapshot.providers.codex.days.size > 50);
});
