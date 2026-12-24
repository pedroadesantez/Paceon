import test, { before } from 'node:test';
import assert from 'node:assert/strict';
import { fresh, HOME } from './db.mjs';
let h, ann, fan, eve, priv, ids = {};
before(async () => {
  h = await fresh();
  [ann, fan, eve] = [await h.user('ann'), await h.user('fan'), await h.user('eve')];
  priv = await h.user('priv', { isPrivate: true });
  await h.as(fan, 'select follow_user($1)', [ann]);
  let d = 1;
  for (const v of ['public', 'followers', 'private']) ids[v] = (await h.sync(ann, { visibility: v, start: Date.now() - d++ * 86400e3 })).id;
  ids.priv = (await h.sync(priv, { visibility: 'public' })).id;
});
const sees = async (u, id) => (await h.as(u, 'select id from activities where id = $1', [id])).length === 1;
const denied = /permission denied|row-level security/;

test('activity visibility', async () => {
  assert.deepEqual([await sees(ann, ids.private), await sees(fan, ids.private), await sees(eve, ids.private)], [true, false, false]);
  assert.deepEqual([await sees(fan, ids.followers), await sees(eve, ids.followers)], [true, false]);
  assert.deepEqual([await sees(fan, ids.public), await sees(eve, ids.public)], [true, true]);
  assert.equal(await sees(eve, ids.priv), false, 'public activity of a private account');
});
test('signed-out visitors can read nothing', async () => {
  const tables = await h.admin(`select c.relname n from pg_class c where relnamespace = 'public'::regnamespace and relkind in ('r', 'v')`);
  for (const { n } of tables) await assert.rejects(h.as(null, `select * from public."${n}"`, [], 'anon'), denied, n);
  const fns = await h.admin(`select p.oid::regprocedure::text n from pg_proc p where pronamespace in ('public'::regnamespace, 'private'::regnamespace)
    and has_function_privilege('anon', p.oid, 'execute')`);
  assert.deepEqual(fns, []);
});
test('every table has RLS and internal functions stay internal', async () => {
  assert.deepEqual(await h.admin(`select relname from pg_class where relnamespace in ('public'::regnamespace, 'private'::regnamespace) and relkind = 'r' and not relrowsecurity`), []);
  const open = await h.admin(`select proname from pg_proc where pronamespace = 'private'::regnamespace and has_function_privilege('authenticated', oid, 'execute') order by 1`);
  assert.deepEqual(open.map((r) => r.proname), ['can_view', 'can_view_activity', 'can_view_profile', 'is_blocked']);
  await assert.rejects(h.as(eve, 'select * from private.rate_events'), denied);
});
test('exact GPS data is readable by its owner only', async () => {
  for (const t of ['activity_gps_points', 'activity_tracks', 'activity_best_efforts']) {
    const count = async (u) => (await h.as(u, `select 1 from ${t} where activity_id = $1`, [ids.public])).length;
    assert.ok(await count(ann) > 0, t); assert.equal(await count(fan), 0, t); assert.equal(await count(eve), 0, t);
  }
});
test('the shared route hides start and end without centring on them', async () => {
  const near = async (id) => (await h.admin(`select extensions.st_distance(public_route,
    extensions.st_setsrid(extensions.st_makepoint($2, $3), 4326)::extensions.geography) d from activities where id = $1`, [id, HOME.lng, HOME.lat]))[0].d;
  const gaps = [];
  for (const id of [ids.public, ids.followers, ids.private]) gaps.push(await near(id));
  assert.ok(gaps[0] >= 200 && gaps[0] <= 410, `gap ${gaps[0]}`);
  assert.ok(Math.max(...gaps) - Math.min(...gaps) < 1, 'same place must give the same circle');
  await h.as(ann, 'select set_hidden_radius(800)');
  assert.ok(await near(ids.public) > gaps[0], 'existing routes are re-trimmed');
  await h.as(ann, 'select set_hidden_radius(1600)');
  assert.equal((await h.as(eve, 'select public_polylines p from activity_cards where id = $1', [ids.public]))[0].p.length, 0);
  await h.as(ann, 'select set_hidden_radius(200)');
  await assert.rejects(h.as(ann, 'update user_settings set hide_radius_m = 0'), denied);
  await assert.rejects(h.as(ann, 'select location_salt from user_settings'), denied);
});
test('the chosen distance is always the least that is hidden, for any secret', async () => {
  const [r] = await h.admin(`with t as (select extensions.st_setsrid(extensions.st_makepoint($1, $2), 4326) p),
    a as (select t.p, private.hidden_area(t.p, gen_random_uuid(), r) g, r from t, generate_series(1, 400), unnest(array[200, 1600]) r)
    select min(extensions.st_distance(p::extensions.geography, extensions.st_boundary(g)::extensions.geography) / r) nearest,
      max(extensions.st_distance(p::extensions.geography, extensions.st_boundary(g)::extensions.geography) / r) furthest_nearest,
      min(extensions.st_distance(p::extensions.geography, extensions.st_centroid(g)::extensions.geography) / r) off_centre,
      count(distinct round(degrees(extensions.st_azimuth(p, extensions.st_centroid(g))) / 45)) directions, bool_and(extensions.st_contains(g, p)) inside from a`, [HOME.lng, HOME.lat]);
  assert.ok(r.inside && r.nearest >= 1 && r.furthest_nearest < 1.4, JSON.stringify(r));
  assert.ok(r.off_centre >= 0.19 && Number(r.directions) >= 8, JSON.stringify(r));
});
test('published routes are trimmed too', async () => {
  const make = (p) => h.as(ann, `select create_route('Loop', '', 'run', $1, $2) id`, [p, ids.public]);
  const pub = (await make(true))[0].id, own = (await make(false))[0].id;
  const seen = await h.as(eve, 'select id, distance_m, start_lng from route_cards');
  assert.deepEqual(seen.map((r) => r.id), [pub]);
  assert.ok(seen[0].distance_m < 2900 && seen[0].start_lng - HOME.lng > 0.0004);
  await assert.rejects(h.as(ann, 'update routes set is_public = true where id = $1', [own]), denied);
  await assert.rejects(h.as(eve, `select create_route('x', '', 'run', true, $1)`, [ids.public]), /not found/);
  await assert.rejects(h.as(eve, 'insert into saved_routes (route_id) values ($1)', [own]), denied);
});
test('clients cannot write statistics or other people\'s rows', async () => {
  await assert.rejects(h.as(eve, `insert into activities (id, user_id, sport, title, started_at, ended_at, duration_s, elapsed_s, distance_m)
    values (gen_random_uuid(), $1, 'run', 'x', now(), now(), 1, 1, 99999)`, [eve]), denied);
  await assert.rejects(h.as(ann, 'update activities set distance_m = 1e6 where id = $1', [ids.public]), denied);
  assert.equal((await h.as(eve, 'delete from activities where id = $1', [ids.public])).affected, 0);
  assert.equal((await h.as(eve, `update profiles set bio = 'hacked' where id = $1`, [ann])).affected, 0);
  await assert.rejects(h.as(eve, `insert into profiles (id, username, display_name) values ($1, 'zed', 'z')`, [ann]), denied);
  await assert.rejects(h.as(eve, 'insert into followers values ($1, $2)', [eve, priv]), denied);
  await assert.rejects(h.as(eve, `insert into user_achievements (user_id, achievement_id) values ($1, 'marathon')`, [eve]), denied);
  await assert.rejects(h.as(eve, `insert into notifications (user_id, type) values ($1, 'kudos')`, [ann]), denied);
  assert.equal((await h.as(eve, 'select * from user_settings where user_id = $1', [eve]).catch(() => 'denied')), 'denied');
  assert.equal((await h.as(eve, 'select units from user_settings')).length, 1);
});
test('private profile details stay hidden until accepted', async () => {
  await h.as(priv, `update profiles set bio = 'secret bio', location = 'Karen' where id = $1`, [priv]);
  await assert.rejects(h.as(eve, 'select bio from profiles'), denied);
  const get = async (u) => (await h.as(u, 'select get_profile($1) p', [priv]))[0].p;
  let p = await get(eve);
  assert.deepEqual([p.can_view, p.bio, p.location, p.activities], [false, '', '', 0]);
  await h.as(eve, 'select follow_user($1)', [priv]);
  await h.as(priv, 'select respond_follow_request($1, true)', [eve]);
  p = await get(eve);
  assert.deepEqual([p.can_view, p.bio, p.activities], [true, 'secret bio', 1]);
  assert.equal(await sees(eve, ids.priv), true);
});
test('profile totals never include what the viewer cannot see', async () => {
  const n = async (u) => (await h.as(u, 'select get_profile($1) p', [ann]))[0].p.activities;
  assert.deepEqual([await n(ann), await n(fan), await n(eve)], [3, 2, 1]);
});
test('photo files follow activity visibility', async () => {
  const put = async (u, name) => h.as(u, `insert into storage.objects (bucket_id, name) values ('activity-photos', $1)`, [name]);
  const path = `${ann}/${ids.followers}/a.jpg`;
  await put(ann, path);
  await assert.rejects(put(eve, `${ann}/x.jpg`), denied);
  const reads = async (u) => (await h.as(u, 'select 1 from storage.objects where name = $1', [path])).length;
  assert.equal(await reads(fan), 0, 'not attached yet');
  await h.as(ann, 'insert into activity_photos (activity_id, path) values ($1, $2)', [ids.followers, path]);
  assert.deepEqual([await reads(ann), await reads(fan), await reads(eve)], [1, 1, 0]);
  await assert.rejects(h.as(eve, 'insert into activity_photos (activity_id, path) values ($1, $2)', [ids.public, `${eve}/${ids.public}/b.jpg`]), denied);
});
test('photo pins never show a place the route hides', async () => {
  const east = (m) => HOME.lng + m / 111195 / Math.cos((HOME.lat * Math.PI) / 180);
  const add = async (name, lat, lng) => {
    const path = `${ann}/${ids.public}/${name}.jpg`;
    await h.as(ann, 'insert into activity_photos (activity_id, path) values ($1, $2)', [ids.public, path]);
    if (lat != null) await h.as(ann, 'select place_photo($1, $2, $3)', [path, lat, lng]);
    return path;
  };
  const middle = await add('middle', HOME.lat, east(1500));
  await add('door', HOME.lat, east(20)); await add('finish', HOME.lat, east(2990));
  await add('elsewhere', HOME.lat + 0.01, east(1500)); await add('gallery');
  const pins = async (u, id = ids.public) => (await h.as(u, 'select * from photo_places($1)', [id])).map((r) => r.path.split('/').at(-1).slice(0, -4));
  assert.deepEqual((await pins(ann)).sort(), ['door', 'elsewhere', 'finish', 'middle'], 'the owner sees all that have a place');
  assert.deepEqual(await pins(eve), ['middle']);
  const [row] = await h.as(eve, 'select * from photo_places($1)', [ids.public]);
  assert.ok(Math.abs(row.lat - HOME.lat) < 1e-9 && Math.abs(row.lng - east(1500)) < 1e-9);
  await h.as(ann, 'select set_hidden_radius(1600)');
  assert.deepEqual(await pins(eve), [], 'a larger hidden distance applies to old photos');
  await h.as(ann, 'select set_hidden_radius(0)');
  assert.deepEqual((await pins(eve)).sort(), ['door', 'finish', 'middle'], 'nothing hidden: still not places off the route');
  await h.as(ann, 'select set_hidden_radius(200)');
  assert.deepEqual(await pins(eve, ids.private), []);
  await assert.rejects(h.as(eve, 'select place_photo($1, 1, 1)', [middle]), /not found/);
  await assert.rejects(h.as(ann, 'select place_photo($1, 91, 1)', [middle]), /not valid/);
  await assert.rejects(h.as(eve, 'select * from private.photo_places'), denied);
  await assert.rejects(h.as(null, 'select * from photo_places($1)', [ids.public], 'anon'), denied);
  const data = (await h.as(ann, 'select export_my_data() d'))[0].d.photos;
  assert.equal(data.filter((x) => x.lat != null).length, 4, 'places are in the export');
  assert.equal((await h.as(eve, 'select export_my_data() d'))[0].d.photos.length, 0);
  await h.as(ann, 'delete from activity_photos where activity_id = $1', [ids.public]);
  assert.equal((await h.admin('select * from private.photo_places')).length, 0, 'the place goes with the photo');
});
test('blocking hides both people from each other', async () => {
  await h.as(ann, 'insert into blocked_users (blocker_id, blocked_id) values ($1, $2)', [ann, fan]);
  assert.equal(await sees(fan, ids.public), false);
  assert.equal((await h.as(fan, 'select get_profile($1) p', [ann]))[0].p, null);
  assert.equal((await h.as(fan, `select * from search_athletes('ann')`)).length, 0);
  assert.equal((await h.as(ann, `select * from search_athletes('fan')`)).length, 0);
  await assert.rejects(h.as(fan, 'select follow_user($1)', [ann]), /not available/);
  assert.equal((await h.admin('select * from followers where follower_id = $1', [fan])).length, 0);
  assert.equal((await h.as(fan, 'select * from blocked_users')).length, 0, 'the blocked person is not told');
  assert.deepEqual((await h.as(ann, 'select username from list_blocked()')).map((r) => r.username), ['fan']);
  assert.equal((await h.as(fan, 'select * from list_blocked()')).length, 0);
  assert.equal((await h.as(ann, 'delete from blocked_users where blocked_id = $1', [fan])).affected, 1);
  assert.equal(await sees(fan, ids.public), true, 'unblocking restores public access');
});
