// The phone and the server must report the same numbers for the same track. Both read this
// fixture: here against PostgreSQL, and in app/test/engine/contract_test.dart against Dart.
// Regenerate with: UPDATE_FIXTURE=1 node --test contract.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { fresh } from './db.mjs';
const file = new URL('../../app/test/fixtures/track.json', import.meta.url);

function track() {
  let seed = 42; const rnd = () => ((seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648) - 0.5;
  const t0 = 1766300000000, points = []; let lat = -1.2921, lng = 36.8219, t = 0;
  for (let i = 0; i < 1400; i++) {
    const seg = i < 800 ? 0 : 1; if (i === 800) { t += 420; lat += 0.002; }
    const v = 2.8 + Math.sin(i / 90) * 0.7; t += 3;
    lat += (Math.cos(i / 160) * v * 3 + rnd() * 2) / 111195; lng += (Math.sin(i / 160) * v * 3 + rnd() * 2) / 111195;
    points.push([seg, t0 + t * 1000, +lat.toFixed(7), +lng.toFixed(7), i % 50 === 7 ? null : +(1650 + Math.sin(i / 120) * 38 + rnd() * 5).toFixed(1), 6, +v.toFixed(2)]);
  }
  // Bad altitudes: one alone, ten the same in a row, and two where the second segment starts.
  for (let i = 500; i < 510; i++) points[i][4] = 1029;
  for (const [i, v] of [[300, 3.5], [800, -14], [801, -12.5]]) points[i][4] = v;
  return { started_ms: t0, ended_ms: t0 + t * 1000 + 5000, duration_s: 4200, points };
}

test('server statistics match the shared fixture', async (ctx) => {
  const h = await fresh(); ctx.after(() => h.db.close());
  const u = await h.user('ann'), t = track();
  const { id } = await h.sync(u, { sport: 'run', ...t });
  const [a] = await h.admin('select distance_m, max_speed_mps, elevation_gain_m, splits_km, splits_mi from activities where id = $1', [id]);
  if (process.env.UPDATE_FIXTURE) writeFileSync(file, JSON.stringify({ points: t.points, expected: a }));
  const f = JSON.parse(readFileSync(file));
  assert.deepEqual(f.points, t.points);
  for (const k of ['distance_m', 'max_speed_mps', 'elevation_gain_m']) assert.ok(Math.abs(a[k] - f.expected[k]) < 1e-6 * Math.max(1, a[k]), k);
  assert.deepEqual(a.splits_km, f.expected.splits_km); assert.deepEqual(a.splits_mi, f.expected.splits_mi);
});
