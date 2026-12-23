import test, { before } from 'node:test';
import assert from 'node:assert/strict';
import { fresh } from './db.mjs';
let h, ann, bob, cat; const day = 86400e3, now = Date.now();
const from = new Date(now - 40 * day).toISOString(), to = new Date(now + day).toISOString();
before(async () => {
  h = await fresh();
  [ann, bob, cat] = [await h.user('ann'), await h.user('bob'), await h.user('cat', { isPrivate: true })];
  await h.as(ann, 'select follow_user($1)', [bob]);
  await h.sync(ann, { metres: 5100, start: now - 2 * day });
  await h.sync(ann, { metres: 9000, speed: 7, sport: 'ride', start: now - 3 * day });
  await h.sync(ann, { metres: 4000, visibility: 'private', start: now - 4 * day });
  await h.sync(ann, { metres: 9000, speed: 11, start: now - 5 * day }); // too fast to rank
  await h.sync(bob, { metres: 6000, start: now - 2 * day });
  await h.sync(bob, { metres: 2000, visibility: 'followers', start: now - 3 * day });
  await h.sync(cat, { metres: 8000, start: now - 2 * day });
});
const km = (v) => Math.round(v / 100) / 10;

test('leaderboards count eligible, visible activities only', async () => {
  const board = async (u, scope, sport = null, metric = 'distance') => (await h.as(u, 'select * from leaderboard($1, $2, $3, $4, $5)', [scope, metric, from, to, sport]))
    .map((r) => [Number(r.rank), r.username, metric === 'distance' ? km(r.value) : r.value]);
  assert.deepEqual(await board(ann, 'global'), [[1, 'ann', 14.1], [2, 'bob', 6]]);
  assert.deepEqual(await board(ann, 'global', 'run'), [[1, 'bob', 6], [2, 'ann', 5.1]]);
  assert.deepEqual(await board(ann, 'friends', 'run'), [[1, 'bob', 8], [2, 'ann', 5.1]]);
  assert.deepEqual(await board(ann, 'friends', null, 'activities'), [[1, 'ann', 2], [1, 'bob', 2]]);
});
test('challenge progress, completion, and correction after deletion', async () => {
  const c = (await h.as(bob, `insert into challenges (creator_id, title, metric, sport, target, starts_at, ends_at)
    values ($1, 'Run ten', 'distance', 'run', 10000, now() - interval '20 days', now() + interval '5 days') returning id`, [bob]))[0].id;
  const join = (u) => h.as(u, 'insert into challenge_participants (challenge_id) values ($1)', [c]);
  await join(ann); await join(bob); await assert.rejects(join(ann), /duplicate/);
  const mine = async () => (await h.as(ann, 'select * from list_challenges(p_id => $1)', [c]))[0];
  assert.equal(km((await mine()).progress), 5.1);
  assert.deepEqual((await h.as(ann, 'select * from challenge_rankings($1)', [c])).map((r) => r.username), ['bob', 'ann']);
  const { id } = await h.sync(ann, { metres: 5000, start: now - 6 * day });
  assert.ok((await mine()).completed_at);
  const told = async () => (await h.as(ann, `select 1 from notifications where type = 'challenge'`)).length;
  assert.equal(await told(), 1);
  await h.as(ann, 'delete from activities where id = $1', [id]);
  assert.equal((await mine()).completed_at, null);
  await h.sync(ann, { metres: 5000, start: now - 7 * day });
  assert.ok((await mine()).completed_at); assert.equal(await told(), 1, 'one notification per challenge');
  await assert.rejects(h.as(ann, 'update challenge_participants set completed_at = now()'), /permission denied/);
});
test('recurring challenges are created once and are current', async () => {
  const a = await h.as(ann, 'select * from list_challenges()'), b = await h.as(bob, 'select * from list_challenges()');
  assert.equal(a.filter((c) => !c.creator_id).length, 6); assert.equal(b.filter((c) => !c.creator_id).length, 6);
  assert.ok(a.every((c) => c.ends_at > new Date()));
});
test('achievements unlock once', async () => {
  const names = async () => (await h.as(ann, 'select achievement_id a from user_achievements where user_id = $1 order by 1', [ann])).map((r) => r.a);
  const first = await names();
  assert.ok(first.includes('first-activity') && first.includes('first-5k') && !first.includes('first-10k'));
  await h.sync(ann, { metres: 10100, start: now - 10 * day });
  assert.ok((await names()).includes('first-10k'));
  assert.equal((await h.as(ann, `select 1 from notifications where achievement_id = 'first-5k'`)).length, 1);
});
test('week streak', async () => {
  const u = await h.user('streaker');
  for (let w = 0; w < 4; w++) await h.sync(u, { metres: 500, start: now - (w * 7 + 1) * day });
  assert.equal((await h.as(u, `select 1 from user_achievements where achievement_id = 'streak-4' and user_id = $1`, [u])).length, 1);
});
test('records use ranked activities', async () => {
  const r = Object.fromEntries((await h.as(bob, `select * from personal_records('run')`)).map((x) => [x.record, x.value]));
  assert.equal(km(r.longest_distance), 6); assert.ok(Math.abs(r.fastest_5000 - 5000 / 3) < 2); assert.ok(!('fastest_10000' in r));
});
test('analytics match the saved activities and fill empty days', async () => {
  const [s] = await h.as(bob, 'select * from progress_summary($1, $2)', [from, to]);
  assert.deepEqual([Number(s.activities), km(s.distance_m), Number(s.active_days)], [2, 8, 2]);
  const series = await h.as(bob, `select * from progress_series('day', $1, $2)`, [new Date(now - 6 * day).toISOString(), new Date(now).toISOString()]);
  assert.ok(series.length >= 6 && series.length <= 8);
  assert.equal(km(series.reduce((t, r) => t + r.distance_m, 0)), 8);
  assert.equal((await h.as(bob, 'select * from sport_distribution($1, $2)', [from, to]))[0].sport, 'run');
});
test('buckets follow the athlete\'s time zone', async () => {
  const u = await h.user('nairobi');
  await h.as(u, `update user_settings set timezone = 'Africa/Nairobi'`);
  const late = new Date(now - 10 * day); late.setUTCHours(22, 30, 0, 0); // already tomorrow in Nairobi
  await h.sync(u, { metres: 600, start: +late });
  const rows = await h.as(u, `select bucket::text b, activities from progress_series('day', $1, $2)`, [from, to]);
  assert.equal(rows.find((r) => Number(r.activities) === 1).b, new Date(+late + 3 * 3600e3).toISOString().slice(0, 10));
  await assert.rejects(h.as(u, `update user_settings set timezone = 'Mars/Base'`), /Unknown time zone/);
});
test('goals', async () => {
  const u = await h.user('goalie');
  await h.as(u, `insert into goals (metric, period, target) values ('count', 'month', 5)`);
  await assert.rejects(h.as(u, `insert into goals (metric, period, target) values ('count', 'month', 9)`), /duplicate/);
  await h.sync(u, { metres: 300, start: now - 200e3 });
  assert.equal((await h.as(u, 'select * from goal_progress()'))[0].value, 1);
});
test('discovery finds nearby public routes and activities', async () => {
  const draw = (pub) => h.as(bob, `select create_route('Karura loop', '', 'run', $1, null, '[[-1.24,36.83],[-1.25,36.84],[-1.24,36.85]]')`, [pub]);
  await draw(true); await draw(false);
  const near = async (lat) => (await h.as(ann, 'select * from discover_routes($1, 36.83, 10000)', [lat])).length;
  assert.deepEqual([await near(-1.24), await near(5)], [1, 0]);
  assert.equal((await h.as(ann, 'select difficulty from route_cards limit 1'))[0].difficulty, null, 'no rating without elevation');
  const acts = await h.as(ann, 'select username from discover_activities(-1.29, 36.82, 20000)');
  assert.ok(acts.some((a) => a.username === 'bob') && !acts.some((a) => a.username === 'cat'));
});
