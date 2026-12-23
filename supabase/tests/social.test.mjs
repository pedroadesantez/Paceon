import test, { before } from 'node:test';
import assert from 'node:assert/strict';
import { fresh } from './db.mjs';
let h, ann, bob, cat, run, hidden;
before(async () => {
  h = await fresh();
  [ann, bob, cat] = [await h.user('ann'), await h.user('bob'), await h.user('cat', { isPrivate: true })];
  run = (await h.sync(ann)).id; hidden = (await h.sync(ann, { visibility: 'private', start: Date.now() - 2 * 86400e3 })).id;
});
const denied = /permission denied|row-level security/;
const inbox = (u, type) => h.as(u, 'select * from notifications where type = $1', [type]);

test('usernames are unique and validated', async () => {
  await assert.rejects(h.user('ann'), /duplicate key/);
  for (const bad of ['ab', 'Has Space', 'UPPER', 'x'.repeat(25)]) await assert.rejects(h.user(bad), /check constraint/);
  const free = async (n) => (await h.as(bob, 'select username_available($1) a', [n]))[0].a;
  assert.deepEqual([await free('ann'), await free('newname'), await free('No')], [false, true, false]);
});
test('follow, request, accept, reject, unfollow', async () => {
  const follow = async (u, t) => (await h.as(u, 'select follow_user($1) r', [t]))[0].r;
  assert.equal(await follow(bob, ann), 'following');
  assert.equal(await follow(bob, ann), 'following');
  assert.equal((await inbox(ann, 'follow')).length, 1);
  assert.equal(await follow(bob, cat), 'requested');
  await assert.rejects(h.as(ann, 'select respond_follow_request($1, true)', [bob]), /no longer exists/);
  await h.as(cat, 'select respond_follow_request($1, false)', [bob]);
  assert.equal((await h.admin('select * from followers where followee_id = $1', [cat])).length, 0);
  await follow(bob, cat); await h.as(cat, 'select respond_follow_request($1, true)', [bob]);
  assert.equal((await inbox(bob, 'follow_accepted')).length, 1);
  assert.equal((await h.as(bob, 'delete from followers where followee_id = $1', [cat])).affected, 1);
  await follow(ann, cat);
  await h.as(cat, 'update profiles set is_private = false where id = $1', [cat]);
  assert.equal((await h.as(ann, `select * from list_connections($1, 'following')`, [ann])).length, 1, 'opening the account accepts requests');
});
test('feed shows followed athletes and pages without gaps', async () => {
  for (let i = 3; i < 8; i++) await h.sync(ann, { start: Date.now() - i * 86400e3, metres: 500 });
  const seen = []; let last = [null, null];
  for (;;) {
    const page = await h.as(bob, 'select id, started_at::text s from get_feed($1, $2, 2)', last);
    if (!page.length) break;
    seen.push(...page.map((r) => r.id)); last = [page.at(-1).s, page.at(-1).id];
  }
  assert.equal(seen.length, 6); assert.equal(new Set(seen).size, 6); assert.ok(!seen.includes(hidden));
  assert.equal((await h.as(cat, 'select * from get_feed()')).length, 0);
});
test('kudos: once, reversible, never on your own', async () => {
  const give = (u, a = run) => h.as(u, 'insert into kudos (activity_id) values ($1)', [a]);
  await give(bob); await assert.rejects(give(bob), /duplicate key/);
  await assert.rejects(give(ann), denied); await assert.rejects(give(bob, hidden), denied);
  const [c] = await h.as(bob, 'select * from activity_cards where id = $1', [run]);
  assert.equal(Number(c.kudos_count), 1); assert.equal(c.i_gave_kudos, true);
  await h.as(bob, 'delete from kudos where activity_id = $1', [run]); await give(bob);
  assert.equal((await inbox(ann, 'kudos')).length, 1, 'toggling does not spam');
});
test('comments: author edits, author or activity owner deletes', async () => {
  const add = async (u, b) => (await h.as(u, 'insert into comments (activity_id, body) values ($1, $2) returning id', [run, b]))[0].id;
  const id = await add(bob, 'Strong finish');
  assert.equal((await inbox(ann, 'comment')).length, 1);
  assert.equal((await h.as(cat, `update comments set body = 'x' where id = $1`, [id])).affected, 0);
  assert.equal((await h.as(cat, 'delete from comments where id = $1', [id])).affected, 0);
  await h.as(bob, `update comments set body = 'Very strong finish' where id = $1`, [id]);
  assert.ok((await h.as(cat, 'select edited_at from comments where id = $1', [id]))[0].edited_at);
  assert.equal((await h.as(ann, 'delete from comments where id = $1', [id])).affected, 1);
  await assert.rejects(add(bob, '  '), /check constraint/);
  await assert.rejects(h.as(bob, `insert into comments (activity_id, body) values ($1, 'hi')`, [hidden]), denied);
  await assert.rejects(h.as(bob, `insert into comments (activity_id, user_id, body) values ($1, $2, 'fake')`, [run, ann]), denied);
});
test('comment flooding is limited', async () => {
  await assert.rejects(async () => { for (let i = 0; i < 25; i++) await h.as(cat, `insert into comments (activity_id, body) values ($1, 'spam')`, [run]); }, /Too many requests/);
});
test('notification preferences and read state', async () => {
  await h.as(ann, 'update user_settings set notify_kudos = false');
  await h.as(cat, 'insert into kudos (activity_id) values ($1)', [run]);
  assert.equal((await inbox(ann, 'kudos')).length, 1);
  await h.as(ann, 'update notifications set read_at = now() where read_at is null');
  assert.equal((await h.as(ann, 'select 1 from notifications where read_at is null')).length, 0);
  await assert.rejects(h.as(ann, `update notifications set type = 'follow'`), denied);
  assert.equal((await h.as(bob, 'select 1 from notifications where user_id = $1', [ann])).length, 0);
});
test('messages need a follow or an earlier message', async () => {
  const send = (f, t) => h.as(f, `select send_message($1, 'hey')`, [t]);
  await assert.rejects(send(bob, ann), /athletes who follow you/);
  await send(ann, bob); await send(bob, ann);
  assert.equal((await h.as(cat, 'select * from messages')).length, 0);
  const [c] = await h.as(bob, 'select * from list_conversations()');
  assert.equal(c.username, 'ann'); assert.equal(Number(c.unread), 1); assert.equal(c.mine, true);
  assert.equal((await h.as(ann, 'update messages set read_at = now() where sender_id = $1', [ann])).affected, 0);
  assert.equal((await h.as(bob, 'update messages set read_at = now() where recipient_id = $1', [bob])).affected, 1);
});
test('reports are write-only for athletes', async () => {
  await h.as(bob, `insert into reports (target_type, target_id, reason) values ('activity', $1, 'cheating')`, [run]);
  await assert.rejects(h.as(bob, 'select * from reports'), denied);
});
test('communities and events', async () => {
  const c = (await h.as(ann, `insert into communities (name, sport, city) values ('Nairobi Runners', 'run', 'Nairobi') returning id`))[0].id;
  await h.as(bob, 'insert into community_members (community_id) values ($1)', [c]);
  const ev = (u) => h.as(u, `insert into events (community_id, title, meeting_place, starts_at) values ($1, 'Sunday long run', 'Karura gate', now() + interval '3 days') returning id`, [c]);
  await assert.rejects(ev(bob), denied);
  const e = (await ev(ann))[0].id;
  await h.as(bob, 'insert into event_attendees (event_id) values ($1)', [e]);
  const [card] = await h.as(bob, 'select * from event_cards');
  assert.deepEqual([Number(card.attendees), card.going, card.community_name], [1, true, 'Nairobi Runners']);
  assert.equal(Number((await h.as(cat, 'select members from community_cards'))[0].members), 2);
  assert.equal((await h.as(ann, 'delete from community_members where community_id = $1', [c])).affected, 0, 'owner cannot leave');
});
test('export is complete and account deletion leaves nothing behind', async () => {
  const [{ e }] = await h.as(ann, 'select export_my_data() e');
  assert.ok(e.activities.length >= 6 && e.activities[0].track.length); assert.ok(!('location_salt' in e.settings));
  await h.admin('delete from auth.users where id = $1', [ann]);
  for (const [t, col] of [['profiles', 'id'], ['activities', 'user_id'], ['activity_tracks', 'user_id'], ['comments', 'user_id'], ['messages', 'sender_id'], ['communities', 'owner_id'], ['notifications', 'user_id']])
    assert.equal((await h.admin(`select 1 from ${t} where ${col} = $1`, [ann])).length, 0, t);
  assert.equal((await h.admin('select 1 from activity_gps_points where activity_id = $1', [run])).length, 0);
});
