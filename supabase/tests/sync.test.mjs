import test, { before } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { fresh, activity } from './db.mjs';
let h, ann, bob;
before(async () => { h = await fresh(); ann = await h.user('ann'); bob = await h.user('bob'); });
const row = async (id) => (await h.admin('select * from activities where id = $1', [id]))[0];
const day = 86400e3;

test('server computes distance, pace, splits and efforts from GPS points', async () => {
  const { id, status } = await h.sync(ann, { metres: 5200, speed: 3.25, start: Date.now() - 2 * day });
  assert.equal(status, 'created');
  const a = await row(id);
  assert.ok(Math.abs(a.distance_m - 5200) < 1, `distance ${a.distance_m}`);
  assert.ok(Math.abs(a.avg_pace_s_per_km - 1000 / 3.25) < 0.5);
  assert.ok(Math.abs(a.max_speed_mps - 3.25) < 0.05);
  assert.equal(a.splits_km.length, 6);
  assert.ok(Math.abs(a.splits_km[0].s - 307.7) < 0.5);
  assert.ok(Math.abs(a.splits_km[5].m - 200) < 2);
  assert.equal(a.ranking_eligible, true);
  const best = await h.admin('select * from activity_best_efforts where activity_id = $1 order by 1, 2', [id]);
  assert.deepEqual(best.map((b) => b.distance_m), [1000, 5000]);
  assert.ok(Math.abs(best[1].seconds - 5000 / 3.25) < 1);
});

test('retrying an upload does not duplicate it', async () => {
  const a = activity({ start: Date.now() - 3 * day });
  const send = () => h.as(ann, 'select sync_activity($1) r', [a]);
  assert.equal((await send())[0].r.status, 'created');
  assert.equal((await send())[0].r.status, 'exists');
  assert.equal((await h.admin('select count(*)::int n from activities where id = $1', [a.id]))[0].n, 1);
  assert.equal((await h.admin('select count(*)::int n from activity_gps_points where activity_id = $1', [a.id]))[0].n, a.points.length);
  await assert.rejects(h.as(bob, 'select sync_activity($1)', [a]), /Not allowed/);
});

test('a late retry cannot revive a deleted activity', async () => {
  const a = activity({ start: Date.now() - 4 * day });
  await h.as(ann, 'select sync_activity($1)', [a]);
  assert.equal((await h.as(ann, 'delete from activities where id = $1', [a.id])).affected, 1);
  assert.equal((await h.as(ann, 'select sync_activity($1) r', [a]))[0].r.status, 'deleted');
});

test('the line between two segments is not distance', async () => {
  const a = activity({ metres: 2000, speed: 2.5, start: Date.now() - 5 * day });
  const mid = a.points.length / 2 | 0, gap = 600e3;
  a.points = a.points.map((p, i) => i < mid ? p : [1, p[1] + gap, p[2], p[3] + 0.05, ...p.slice(4)]);
  a.ended_ms += gap;
  await h.as(ann, 'select sync_activity($1)', [a]);
  const r = await row(a.id);
  assert.ok(r.distance_m > 1950 && r.distance_m < 2001, `distance ${r.distance_m}`);
  assert.equal(r.elapsed_s - r.duration_s, 600);
  assert.equal((await h.admin('select cardinality(polylines) n from activity_tracks where activity_id = $1', [a.id]))[0].n, 2);
});

test('altitude noise is not climb, a real hill is', async () => {
  const flat = await h.sync(ann, { start: Date.now() - 6 * day, alt: (m) => 1600 + (Math.round(m) % 2 ? 1.5 : -1.5) });
  assert.equal((await row(flat.id)).elevation_gain_m, 0);
  const hill = await h.sync(ann, { start: Date.now() - 7 * day, alt: (m) => 1600 + Math.min(m, 1000) * 0.06 });
  const gain = (await row(hill.id)).elevation_gain_m;
  assert.ok(gain > 54 && gain <= 60, `gain ${gain}`);
  const none = await h.sync(ann, { start: Date.now() - 8 * day, alt: () => null });
  assert.equal((await row(none.id)).elevation_gain_m, null);
});

test('cheating and overlaps are kept but not ranked', async () => {
  const s = Date.now() - 20 * day;
  const reason = async (o) => (await row((await h.sync(bob, o)).id)).ineligible_reason;
  assert.equal(await reason({ start: s, speed: 11 }), 'implausible_speed');
  assert.equal(await reason({ start: s + day, mocked: true }), 'mock_location');
  assert.equal(await reason({ start: s + 2 * day, metres: 50 }), 'too_short');
  assert.equal(await reason({ start: s + 3 * day }), null);
  assert.equal(await reason({ start: s + 3 * day + 60e3 }), 'overlap');
});

test('invalid uploads are rejected', async () => {
  const s = Date.now() - 30 * day;
  const bad = (o, re) => assert.rejects(h.sync(bob, { start: s, ...o }), re);
  await bad({ start: Date.now() + day }, /times are not valid/);
  await bad({ duration_s: 999999 }, /longer than/);
  await bad({ duration_s: 1 }, /shorter than/);
  await bad({ points: [[0, s, 200, 36, null, 5, 1]] }, /not valid/);
  const back = activity({ start: s }); back.points.reverse();
  await bad(back, /not valid/);
  await bad({ title: ' ' }, /check constraint/);
});

test('an edit based on an old version is reported as a conflict', async () => {
  const { id } = await h.sync(ann, { start: Date.now() - 9 * day });
  const base = (await h.admin('select updated_at::text u from activities where id = $1', [id]))[0].u;
  const edit = async (user, t, b) => (await h.as(user, `select update_activity($1, $2, '', 'public', $3) r`, [id, t, b]))[0].r;
  assert.equal((await edit(ann, 'One', base)).status, 'updated');
  assert.equal((await edit(ann, 'Two', base)).status, 'conflict');
  assert.equal((await row(id)).title, 'One');
  assert.equal((await edit(bob, 'Mine', null)).status, 'missing');
});

test('a three-hour recording saves well inside the 8 s API limit', async () => {
  const a = activity({ sport: 'ride', metres: 86400, speed: 8, step: 1, start: Date.now() - 12 * day });
  assert.equal(a.points.length, 10801);
  const t = Date.now();
  await h.as(ann, 'select sync_activity($1)', [a]);
  const ms = Date.now() - t; console.log(`# 10801 points saved in ${ms} ms (WASM)`);
  assert.ok(ms < 8000);
});
