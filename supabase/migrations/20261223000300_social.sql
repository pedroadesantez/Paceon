-- Kudos, comments, notifications, messages, reports and profile functions.
create table public.kudos (
  activity_id uuid not null references public.activities (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (activity_id, user_id)
);
create index kudos_user on public.kudos (user_id);

create table public.comments (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null references public.activities (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  hidden_at timestamptz, -- set by moderators
  created_at timestamptz not null default now(),
  edited_at timestamptz
);
create index comments_activity on public.comments (activity_id, created_at);
create index comments_user on public.comments (user_id);
create trigger comments_rate before insert on public.comments
  for each row execute function private.rate_limit_trigger('comment', '20', '1 minute');
create function private.mark_edited() returns trigger language plpgsql as $$
begin if new.body <> old.body then new.edited_at := now(); end if; return new; end $$;
create trigger comments_edited before update on public.comments
  for each row execute function private.mark_edited();

create type public.notification_type as enum ('follow', 'follow_request', 'follow_accepted',
  'kudos', 'comment', 'challenge', 'achievement');
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  actor_id uuid references public.profiles (id) on delete cascade,
  type public.notification_type not null,
  activity_id uuid references public.activities (id) on delete cascade,
  comment_id uuid references public.comments (id) on delete cascade,
  challenge_id uuid,
  achievement_id text,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index notifications_inbox on public.notifications (user_id, created_at desc);
create index notifications_unread on public.notifications (user_id) where read_at is null;
-- Toggling kudos or follow must not spam the other person.
create unique index notifications_once on public.notifications
  (user_id, type, actor_id, activity_id) nulls not distinct
  where type in ('follow', 'follow_request', 'follow_accepted', 'kudos');

create function private.notify(p_user uuid, p_type public.notification_type, p_actor uuid,
  p_activity uuid default null, p_comment uuid default null, p_challenge uuid default null,
  p_achievement text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_user = p_actor or (p_actor is not null and private.is_blocked(p_user, p_actor)) then return; end if;
  if not exists (select 1 from user_settings s where s.user_id = p_user and case
      when p_type in ('follow', 'follow_request', 'follow_accepted') then s.notify_follows
      when p_type = 'kudos' then s.notify_kudos
      when p_type = 'comment' then s.notify_comments
      when p_type = 'challenge' then s.notify_challenges
      else s.notify_achievements end) then return; end if;
  insert into notifications (user_id, type, actor_id, activity_id, comment_id, challenge_id, achievement_id)
  values (p_user, p_type, p_actor, p_activity, p_comment, p_challenge, p_achievement)
  on conflict do nothing;
end $$;

create function private.on_kudos() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.notify((select user_id from activities where id = new.activity_id), 'kudos', new.user_id, new.activity_id);
  return null;
end $$;
create trigger kudos_notify after insert on public.kudos for each row execute function private.on_kudos();
create trigger kudos_rate before insert on public.kudos
  for each row execute function private.rate_limit_trigger('kudos', '60', '1 minute');

create function private.on_comment() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.notify((select user_id from activities where id = new.activity_id),
    'comment', new.user_id, new.activity_id, new.id);
  return null;
end $$;
create trigger comments_notify after insert on public.comments for each row execute function private.on_comment();

-- Following. Returns 'following' or 'requested'.
create function public.follow_user(p_user uuid) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare me uuid := auth.uid(); target profiles;
begin
  select * into target from profiles where id = p_user;
  if not found or me is null or p_user = me or private.is_blocked(me, p_user) then
    raise exception 'This athlete is not available' using errcode = '42501'; end if;
  if private.is_following(me, p_user) then return 'following'; end if;
  perform private.rate_limit('follow', 60, interval '1 hour');
  if target.is_private then
    insert into follow_requests values (me, p_user) on conflict do nothing;
    perform private.notify(p_user, 'follow_request', me);
    return 'requested';
  end if;
  insert into followers values (me, p_user) on conflict do nothing;
  perform private.notify(p_user, 'follow', me);
  return 'following';
end $$;

create function public.respond_follow_request(p_requester uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from follow_requests where requester_id = p_requester and target_id = auth.uid();
  if not found then raise exception 'That request no longer exists' using errcode = 'P0002'; end if;
  delete from notifications where user_id = auth.uid() and actor_id = p_requester and type = 'follow_request';
  if p_accept then
    insert into followers values (p_requester, auth.uid()) on conflict do nothing;
    perform private.notify(p_requester, 'follow_accepted', auth.uid());
  end if;
end $$;

-- Opening a private account accepts everyone who was waiting.
create function private.on_profile_opened() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into followers select requester_id, target_id from follow_requests where target_id = new.id on conflict do nothing;
  delete from follow_requests where target_id = new.id;
  return null;
end $$;
create trigger profiles_opened after update of is_private on public.profiles
  for each row when (old.is_private and not new.is_private) execute function private.on_profile_opened();

create function private.on_block() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from followers where (follower_id, followee_id) in ((new.blocker_id, new.blocked_id), (new.blocked_id, new.blocker_id));
  delete from follow_requests where (requester_id, target_id) in ((new.blocker_id, new.blocked_id), (new.blocked_id, new.blocker_id));
  delete from notifications where (user_id, actor_id) in ((new.blocker_id, new.blocked_id), (new.blocked_id, new.blocker_id));
  return null;
end $$;
create trigger blocks_cleanup after insert on public.blocked_users for each row execute function private.on_block();

-- Private accounts show name and photo only until a follow is accepted.
create function public.get_profile(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', p.id, 'username', p.username, 'display_name', p.display_name,
    'avatar_path', p.avatar_path, 'is_private', p.is_private, 'created_at', p.created_at,
    'can_view', v.ok,
    'bio', case when v.ok then p.bio else '' end,
    'location', case when v.ok then p.location else '' end,
    'fitness_goal', case when v.ok then p.fitness_goal else '' end,
    'preferred_sports', case when v.ok then to_jsonb(p.preferred_sports) else '[]' end,
    'followers', (select count(*) from followers where followee_id = p.id),
    'following', (select count(*) from followers where follower_id = p.id),
    'is_following', private.is_following(auth.uid(), p.id),
    'follows_me', private.is_following(p.id, auth.uid()),
    'requested', exists (select 1 from follow_requests where requester_id = auth.uid() and target_id = p.id),
    'activities', t.n, 'distance_m', t.d, 'duration_s', t.s)
  from profiles p
  cross join lateral (select private.can_view_profile(p.id) ok) v
  cross join lateral (select count(*) n, coalesce(sum(distance_m), 0) d, coalesce(sum(duration_s), 0) s
    from activities a where a.user_id = p.id and v.ok and private.can_view(a.user_id, a.visibility)) t
  where p.id = p_id and auth.uid() is not null and not private.is_blocked(auth.uid(), p.id) $$;

create function public.username_available(p_username text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and p_username ~ '^[a-z0-9_.]{3,24}$'
    and not exists (select 1 from profiles where username = p_username and id <> auth.uid()) $$;

create function public.search_athletes(p_query text, p_limit int default 20, p_offset int default 0)
returns table (id uuid, username text, display_name text, avatar_path text, is_private boolean, is_following boolean)
language sql stable security invoker set search_path = public, extensions, pg_temp as $$
  select p.id, p.username, p.display_name, p.avatar_path, p.is_private,
    exists (select 1 from followers f where f.follower_id = auth.uid() and f.followee_id = p.id)
  from profiles p
  where p.id <> auth.uid() and (btrim(p_query) = ''
    or p.username ilike '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%'
    or p.display_name ilike '%' || replace(replace(replace(btrim(p_query), '\', '\\'), '%', '\%'), '_', '\_') || '%')
  order by (p.username = lower(btrim(p_query))) desc, similarity(p.username, p_query) desc, p.created_at desc, p.id
  limit least(greatest(p_limit, 1), 50) offset greatest(p_offset, 0) $$;

create function public.list_connections(p_user uuid, p_kind text, p_limit int default 50, p_offset int default 0)
returns table (id uuid, username text, display_name text, avatar_path text, is_private boolean, is_following boolean)
language sql stable security definer set search_path = public, pg_temp as $$
  select p.id, p.username, p.display_name, p.avatar_path, p.is_private, private.is_following(auth.uid(), p.id)
  from followers f join profiles p on p.id = case when p_kind = 'followers' then f.follower_id else f.followee_id end
  where private.can_view_profile(p_user) and not private.is_blocked(auth.uid(), p.id)
    and case when p_kind = 'followers' then f.followee_id else f.follower_id end = p_user
  order by f.created_at desc, p.id limit least(greatest(p_limit, 1), 100) offset greatest(p_offset, 0) $$;

-- Blocking hides profiles both ways, so the blocker needs this to know whom to unblock.
create function public.list_blocked() returns table (id uuid, username text, display_name text, avatar_path text, is_private boolean)
language sql stable security definer set search_path = public, pg_temp as $$
  select p.id, p.username, p.display_name, p.avatar_path, p.is_private
  from blocked_users b join profiles p on p.id = b.blocked_id
  where b.blocker_id = auth.uid() order by b.created_at desc limit 500 $$;

-- Direct messages. You can write to someone who follows you or who wrote to you first.
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles (id) on delete cascade,
  recipient_id uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  check (sender_id <> recipient_id)
);
create index messages_pair on public.messages (least(sender_id, recipient_id), greatest(sender_id, recipient_id), created_at desc);
create index messages_inbox on public.messages (recipient_id, created_at desc);
create index messages_sent on public.messages (sender_id, created_at desc);

create function public.send_message(p_to uuid, p_body text) returns public.messages
language plpgsql security definer set search_path = public, pg_temp as $$
declare me uuid := auth.uid(); m messages;
begin
  if me is null or private.is_blocked(me, p_to) or not (private.is_following(p_to, me)
      or exists (select 1 from messages where sender_id = p_to and recipient_id = me)) then
    raise exception 'You can message athletes who follow you' using errcode = '42501'; end if;
  perform private.rate_limit('message', 30, interval '1 minute');
  insert into messages (sender_id, recipient_id, body) values (me, p_to, p_body) returning * into m;
  return m;
end $$;

create function public.list_conversations() returns table (id uuid, username text, display_name text,
  avatar_path text, body text, mine boolean, created_at timestamptz, unread bigint)
language sql stable security definer set search_path = public, pg_temp as $$
  select p.id, p.username, p.display_name, p.avatar_path, m.body, m.sender_id = auth.uid(), m.created_at,
    (select count(*) from messages u where u.sender_id = p.id and u.recipient_id = auth.uid() and u.read_at is null)
  from (select distinct on (o) *, case when sender_id = auth.uid() then recipient_id else sender_id end o
        from messages where auth.uid() in (sender_id, recipient_id) order by o, messages.created_at desc) m
  join profiles p on p.id = m.o where not private.is_blocked(auth.uid(), p.id)
  order by m.created_at desc limit 100 $$;

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  target_type text not null check (target_type in ('profile', 'activity', 'comment', 'message', 'community', 'route')),
  target_id uuid not null,
  reason text not null check (reason in ('spam', 'harassment', 'inappropriate', 'cheating', 'privacy', 'other')),
  details text not null default '' check (char_length(details) <= 1000),
  status text not null default 'open' check (status in ('open', 'reviewed', 'dismissed')),
  created_at timestamptz not null default now(),
  unique (reporter_id, target_type, target_id)
);
create trigger reports_rate before insert on public.reports
  for each row execute function private.rate_limit_trigger('report', '20', '1 hour');

-- Everything a feed card needs. security_invoker keeps RLS in force.
create view public.activity_cards with (security_invoker = true) as
  select a.id, a.user_id, a.sport, a.title, a.description, a.started_at, a.ended_at, a.duration_s, a.elapsed_s,
    a.distance_m, a.avg_speed_mps, a.max_speed_mps, a.avg_pace_s_per_km, a.elevation_gain_m, a.elevation_profile,
    a.splits_km, a.splits_mi, a.public_polylines, a.visibility, a.ranking_eligible, a.ineligible_reason,
    a.created_at, a.updated_at, p.username, p.display_name, p.avatar_path,
    (select count(*) from kudos k where k.activity_id = a.id) as kudos_count,
    (select count(*) from comments c where c.activity_id = a.id) as comment_count,
    exists (select 1 from kudos k where k.activity_id = a.id and k.user_id = auth.uid()) as i_gave_kudos,
    coalesce((select array_agg(ph.path order by ph.created_at) from activity_photos ph
      where ph.activity_id = a.id), '{}') as photos
  from activities a join profiles p on p.id = a.user_id;

create function public.get_feed(p_before timestamptz default null, p_before_id uuid default null, p_limit int default 20)
returns setof public.activity_cards language sql stable security invoker set search_path = public, pg_temp as $$
  select c.* from activity_cards c
  where (c.user_id = auth.uid() or c.user_id in (select followee_id from followers where follower_id = auth.uid()))
    and (p_before is null or (c.started_at, c.id) < (p_before, p_before_id))
  order by c.started_at desc, c.id desc limit least(greatest(p_limit, 1), 50) $$;
