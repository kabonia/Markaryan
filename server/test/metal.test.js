// Навес, ангар, забор: рейсы и мелкие тонны.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const { config } = await import('../src/config.js');
config.dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'metal-trips-'));
const metal = await import('../src/metal.js');
const trips = (r) => r.sections.find((s) => s.title === 'Техника и доставка').items;

test('навес 6×4: трубы и кровлю везёт одна «газель»; металл — до килограмма', () => {
  const r = metal.estimate({ type: 'canopy', length: 6, width: 4, height: 2.7, roof: 'single', cover: 'polycarb', city: 'Москва' });
  const vans = trips(r).filter((i) => i.name.startsWith('Доставка «газелью»'));
  assert.deepEqual(vans.map((i) => i.quantity), [1]);
  assert.equal(vans[0].basis, '0,4 т труб длиной 6 м и 0,05 т листа, панелей и ворот');
  assert.equal(r.sections.find((s) => s.title === 'Металлокаркас').items[0].quantity, 0.384);
});

test('ангар: песок под пол привозит продавец, отдельного самосвала нет; одинаковых строк доставки нет нигде', () => {
  const hangar = metal.estimate({ type: 'hangar', length: 24, width: 12, height: 6, walls: 'sandwich', floor: true, city: 'Москва' });
  assert.ok(!trips(hangar).some((i) => i.name.startsWith('Доставка сыпучих')));
  for (const length of [6, 12, 20, 40]) for (const type of ['canopy', 'hangar', 'fence']) {
    const names = trips(metal.estimate({ type, length, width: 6, height: 3, cover: 'metaltile', city: 'Москва' })).map((i) => i.name);
    assert.equal(new Set(names).size, names.length, `${type} ${length}: ${names}`);
  }
});

test('навес, ангар, забор: сказано про организацию и прибыль; земля под колонны ангара оплачена один раз', () => {
  for (const type of ['canopy', 'hangar', 'fence']) {
    const r = metal.estimate({ type, length: 18, width: 12, height: 5, city: 'Москва' });
    assert.ok(r.assumptions.some((a) => /15–20 % на организацию стройки и прибыль/.test(a)), type);
    assert.ok(!r.sections.some((s) => s.title === 'Организация стройки'), type);
    const names = r.sections.flatMap((s) => s.items.map((i) => i.name));
    assert.ok(!names.some((n) => /экскаватор/i.test(n)), type);
    assert.equal(names.filter((n) => /котлован/i.test(n)).length, type === 'hangar' ? 1 : 0, type);
  }
});
