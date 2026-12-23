-- Challenges, leaderboards, achievements, goals and analytics.
create table public.challenges (
  id uuid primary key default gen_random_uuid(),
  slug text unique, -- set for the recurring challenges Paceon runs
  creator_id uuid references public.profiles (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 80),
  description text not null default '' check (char_length(description) <= 500),
  metric text not null check (metric in ('distance', 'count')),
  sport public.sport,
  target double precision not null check (target > 0 and target <= 10000000),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at and ends_at - starts_at <= interval '366 days')
);
create index challenges_window on public.challenges (ends_at, starts_at);
create index challenges_creator on public.challenges (creator_id);
create table public.challenge_participants (
  challenge_id uuid not null references public.challenges (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  joined_at timestamptz not null default now(),
  completed_at timestamptz,
  primary key (challenge_id, user_id)
);
create index participants_user on public.challenge_participants (user_id);
alter table public.notifications add foreign key (challenge_id) references public.challenges (id) on delete cascade;

create function private.challenge_progress(c public.challenges, p_user uuid) returns float8
language sql stable security definer set search_path = public, pg_temp as $$
  select case c.metric when 'distance' then coalesce(sum(a.distance_m), 0) else count(*) end::float8
  from activities a where a.user_id = p_user and a.ranking_eligible and a.visibility <> 'private'
    and a.started_at >= c.starts_at and a.started_at < c.ends_at and (c.sport is null or a.sport = c.sport) $$;

create function private.refresh_challenges(p_user uuid, p_at timestamptz) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare c challenges; done boolean; was timestamptz;
begin
  for c in select ch.* from challenges ch join challenge_participants cp on cp.challenge_id = ch.id
    where cp.user_id = p_user and p_at >= ch.starts_at and p_at < ch.ends_at loop
    done := private.challenge_progress(c, p_user) >= c.target;
    select completed_at into was from challenge_participants where challenge_id = c.id and user_id = p_user for update;
    if done and was is null then
      update challenge_participants set completed_at = now() where challenge_id = c.id and user_id = p_user;
      if not exists (select 1 from notifications where user_id = p_user and challenge_id = c.id) then
        perform private.notify(p_user, 'challenge', null, null, null, c.id); end if;
    elsif not done and was is not null then
      update challenge_participants set completed_at = null where challenge_id = c.id and user_id = p_user;
    end if;
  end loop;
end $$;

create function private.on_activity_changed() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare a activities := coalesce(new, old);
begin
  -- During account deletion the profile is already gone.
  if exists (select 1 from profiles where id = a.user_id) then
    perform private.refresh_challenges(a.user_id, a.started_at); end if;
  return null;
end $$;
create trigger activities_challenges after insert or delete or update of visibility on public.activities
  for each row execute function private.on_activity_changed();
create function private.on_join() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.refresh_challenges(new.user_id, (select starts_at from challenges where id = new.challenge_id));
  return null;
end $$;
create trigger participants_joined after insert on public.challenge_participants
  for each row execute function private.on_join();

-- Creates this week's and month's challenges on first view; no scheduler needed.
create function private.ensure_recurring_challenges() returns void
language sql security definer set search_path = public, pg_temp as $$
  with w as (select date_trunc('week', now() at time zone 'utc') at time zone 'utc' s, 'week' k
    union all select date_trunc('month', now() at time zone 'utc') at time zone 'utc', 'month'),
  t(k, code, title, description, metric, sport, target) as (values
    ('week', 'run-15', 'Weekly 15K Run', 'Run 15 km before Sunday ends.', 'distance', 'run'::sport, 15000),
    ('week', 'walk-20', 'Weekly 20K Walk', 'Walk 20 km this week.', 'distance', 'walk', 20000),
    ('week', 'active-3', 'Three This Week', 'Record three activities of any kind.', 'count', null, 3),
    ('month', 'run-60', 'Monthly 60K Run', 'Run 60 km this month.', 'distance', 'run', 60000),
    ('month', 'ride-250', 'Monthly 250K Ride', 'Ride 250 km this month.', 'distance', 'ride', 250000),
    ('month', 'move-100', 'Monthly 100K', 'Cover 100 km, any sport.', 'distance', null, 100000))
  insert into challenges (slug, title, description, metric, sport, target, starts_at, ends_at)
  select t.code || '-' || to_char(w.s at time zone 'utc', 'YYYYMMDD'), t.title, t.description, t.metric, t.sport, t.target,
    w.s, (w.s at time zone 'utc' + ('1 ' || t.k)::interval) at time zone 'utc'
  from t join w using (k) on conflict (slug) do nothing $$;

create function public.list_challenges(p_filter text default 'active', p_sport public.sport default null, p_id uuid default null)
returns table (id uuid, title text, description text, metric text, sport public.sport, target float8, starts_at timestamptz,
  ends_at timestamptz, creator_id uuid, participants bigint, joined boolean, completed_at timestamptz, progress float8)
language plpgsql security definer set search_path = public, pg_temp as $$
#variable_conflict use_column
begin
  if auth.uid() is null then return; end if;
  perform private.ensure_recurring_challenges();
  return query select c.id, c.title, c.description, c.metric, c.sport, c.target, c.starts_at, c.ends_at, c.creator_id,
    (select count(*) from challenge_participants x where x.challenge_id = c.id), cp.user_id is not null, cp.completed_at,
    case when cp.user_id is null then 0 else private.challenge_progress(c, auth.uid()) end
  from challenges c left join challenge_participants cp on cp.challenge_id = c.id and cp.user_id = auth.uid()
  where (p_id is null or c.id = p_id) and (p_sport is null or c.sport = p_sport)
    and (c.creator_id is null or not private.is_blocked(auth.uid(), c.creator_id))
    and (p_id is not null or case p_filter when 'joined' then cp.user_id is not null
      when 'past' then cp.user_id is not null and c.ends_at <= now() else c.ends_at > now() end)
  order by (cp.user_id is not null) desc, c.ends_at, c.id limit 100;
end $$;

create function public.challenge_rankings(p_challenge uuid, p_limit int default 50, p_offset int default 0)
returns table (rank bigint, user_id uuid, username text, display_name text, avatar_path text, value float8, completed_at timestamptz)
language sql stable security definer set search_path = public, pg_temp as $$
  select rank() over (order by v.value desc), p.id, p.username, p.display_name, p.avatar_path, v.value, cp.completed_at
  from challenges c join challenge_participants cp on cp.challenge_id = c.id join profiles p on p.id = cp.user_id
  cross join lateral (select private.challenge_progress(c, p.id) value) v
  where c.id = p_challenge and auth.uid() is not null and private.can_view_profile(p.id)
  order by v.value desc, cp.joined_at, p.id limit least(greatest(p_limit, 1), 100) offset greatest(p_offset, 0) $$;

create function public.leaderboard(p_scope text, p_metric text, p_from timestamptz, p_to timestamptz,
  p_sport public.sport default null, p_limit int default 50, p_offset int default 0)
returns table (rank bigint, user_id uuid, username text, display_name text, avatar_path text, value float8)
language sql stable security definer set search_path = public, pg_temp as $$
  with totals as (
    select a.user_id, case p_metric when 'activities' then count(*)::float8 else sum(a.distance_m) end v
    from activities a join profiles o on o.id = a.user_id
    where a.ranking_eligible and a.started_at >= p_from and a.started_at < p_to and (p_sport is null or a.sport = p_sport)
      and case when p_scope = 'friends'
        then a.visibility <> 'private' and (a.user_id = auth.uid() or private.is_following(auth.uid(), a.user_id))
        else a.visibility = 'public' and not o.is_private end
    group by a.user_id)
  select rank() over (order by t.v desc), p.id, p.username, p.display_name, p.avatar_path, t.v
  from totals t join profiles p on p.id = t.user_id
  where auth.uid() is not null and not private.is_blocked(auth.uid(), p.id)
  order by t.v desc, p.username limit least(greatest(p_limit, 1), 100) offset greatest(p_offset, 0) $$;

create table public.achievements (
  id text primary key, name text not null, description text not null, icon text not null,
  kind text not null check (kind in ('count', 'single_distance', 'total_distance', 'month_distance', 'week_streak', 'climb')),
  threshold double precision not null, sort int not null
);
create table public.user_achievements (
  user_id uuid not null references public.profiles (id) on delete cascade,
  achievement_id text not null references public.achievements (id) on delete cascade,
  activity_id uuid references public.activities (id) on delete set null,
  unlocked_at timestamptz not null default now(),
  primary key (user_id, achievement_id)
);
alter table public.notifications add foreign key (achievement_id) references public.achievements (id) on delete cascade;
insert into public.achievements values
  ('first-activity', 'Off the line', 'Record your first activity.', 'flag', 'count', 1, 1),
  ('ten-activities', 'Regular', 'Record 10 activities.', 'repeat', 'count', 10, 2),
  ('hundred-activities', 'Centurion', 'Record 100 activities.', 'medal', 'count', 100, 3),
  ('first-5k', 'First 5K', 'Cover 5 km in one activity.', 'route', 'single_distance', 5000, 4),
  ('first-10k', 'Double digits', 'Cover 10 km in one activity.', 'route', 'single_distance', 10000, 5),
  ('half-marathon', 'Half marathon', 'Cover 21.1 km in one activity.', 'medal', 'single_distance', 21097, 6),
  ('marathon', 'Marathon', 'Cover 42.2 km in one activity.', 'trophy', 'single_distance', 42195, 7),
  ('total-50k', 'Fifty and counting', 'Reach 50 km in total.', 'globe', 'total_distance', 50000, 8),
  ('total-500k', 'Long haul', 'Reach 500 km in total.', 'globe', 'total_distance', 500000, 9),
  ('month-100k', 'Big month', 'Cover 100 km in a calendar month.', 'calendar', 'month_distance', 100000, 10),
  ('streak-4', 'Four-week rhythm', 'Be active four weeks in a row.', 'flame', 'week_streak', 4, 11),
  ('streak-12', 'Season built', 'Be active twelve weeks in a row.', 'flame', 'week_streak', 12, 12),
  ('climb-500', 'Hill seeker', 'Climb 500 m in one activity.', 'mountain', 'climb', 500, 13);

create function private.after_activity_saved(p_user uuid, p_activity uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare a activities; tz text; ach achievements; v float8;
begin
  select * into a from activities where id = p_activity;
  select timezone into tz from user_settings where user_id = p_user;
  for ach in select * from achievements x where not exists (
      select 1 from user_achievements u where u.user_id = p_user and u.achievement_id = x.id) order by sort loop
    v := case ach.kind
      when 'count' then (select count(*) from activities where user_id = p_user and ineligible_reason is distinct from 'mock_location')
      when 'single_distance' then case when a.ranking_eligible then a.distance_m end
      when 'climb' then case when a.ranking_eligible then a.elevation_gain_m end
      when 'total_distance' then (select sum(distance_m) from activities where user_id = p_user and ranking_eligible)
      when 'month_distance' then (select sum(distance_m) from activities where user_id = p_user and ranking_eligible
        and date_trunc('month', started_at at time zone tz) = date_trunc('month', a.started_at at time zone tz))
      when 'week_streak' then (select max(n) from (select count(*) n from (
          select wk, wk - (row_number() over (order by wk) * interval '7 days') g from (
            select distinct date_trunc('week', started_at at time zone tz) wk from activities
            where user_id = p_user and ranking_eligible) q) r group by g) s) end;
    if v >= ach.threshold then
      insert into user_achievements (user_id, achievement_id, activity_id) values (p_user, ach.id, p_activity) on conflict do nothing;
      if found then perform private.notify(p_user, 'achievement', null, p_activity, null, null, ach.id); end if;
    end if;
  end loop;
end $$;

create table public.goals (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  metric text not null check (metric in ('distance', 'duration', 'count')),
  period text not null check (period in ('week', 'month')),
  sport public.sport,
  target double precision not null check (target > 0 and target <= 10000000),
  created_at timestamptz not null default now(),
  unique nulls not distinct (user_id, metric, period, sport)
);

create function public.goal_progress() returns table (id uuid, metric text, period text, sport public.sport, target float8, value float8)
language sql stable security invoker set search_path = public, pg_temp as $$
  select g.id, g.metric, g.period, g.sport, g.target, coalesce((
    select case g.metric when 'distance' then sum(a.distance_m) when 'duration' then sum(a.duration_s) else count(*) end::float8
    from activities a where a.user_id = auth.uid() and (g.sport is null or a.sport = g.sport)
      and a.started_at at time zone s.timezone >= date_trunc(g.period, now() at time zone s.timezone)), 0)
  from goals g join user_settings s on s.user_id = g.user_id where g.user_id = auth.uid() order by g.created_at $$;

create function public.progress_summary(p_from timestamptz, p_to timestamptz, p_sport public.sport default null)
returns table (activities bigint, distance_m float8, duration_s bigint, elevation_gain_m float8, avg_speed_mps float8, active_days bigint)
language sql stable security invoker set search_path = public, pg_temp as $$
  select count(*), coalesce(sum(a.distance_m), 0), coalesce(sum(a.duration_s), 0), coalesce(sum(a.elevation_gain_m), 0),
    coalesce(sum(a.distance_m) / nullif(sum(a.duration_s), 0), 0),
    count(distinct (a.started_at at time zone (select timezone from user_settings where user_id = auth.uid()))::date)
  from activities a where a.user_id = auth.uid() and a.started_at >= p_from and a.started_at < p_to
    and (p_sport is null or a.sport = p_sport) $$;

create function public.progress_series(p_bucket text, p_from timestamptz, p_to timestamptz, p_sport public.sport default null)
returns table (bucket date, activities bigint, distance_m float8, duration_s bigint, elevation_gain_m float8)
language sql stable security invoker set search_path = public, pg_temp as $$
  with cfg as (select timezone tz, case when p_bucket in ('day', 'week', 'month') then p_bucket else 'week' end b
    from user_settings where user_id = auth.uid()),
  days as (select generate_series(date_trunc(b, greatest(p_from, p_to - interval '10 years') at time zone tz),
    (p_to - interval '1 second') at time zone tz, ('1 ' || b)::interval) d from cfg)
  select days.d::date, count(a.id), coalesce(sum(a.distance_m), 0), coalesce(sum(a.duration_s), 0), coalesce(sum(a.elevation_gain_m), 0)
  from days cross join cfg left join activities a on a.user_id = auth.uid() and a.started_at >= p_from and a.started_at < p_to
    and (p_sport is null or a.sport = p_sport) and date_trunc(cfg.b, a.started_at at time zone cfg.tz) = days.d
  group by days.d order by days.d $$;

create function public.sport_distribution(p_from timestamptz, p_to timestamptz)
returns table (sport public.sport, activities bigint, distance_m float8, duration_s bigint)
language sql stable security invoker set search_path = public, pg_temp as $$
  select a.sport, count(*), sum(a.distance_m), sum(a.duration_s) from activities a
  where a.user_id = auth.uid() and a.started_at >= p_from and a.started_at < p_to group by a.sport order by 3 desc $$;

create function public.personal_records(p_sport public.sport) returns table (record text, value float8, activity_id uuid, achieved_at timestamptz)
language sql stable security invoker set search_path = public, pg_temp as $$
  with mine as (select * from activities where user_id = auth.uid() and sport = p_sport and ranking_eligible)
  (select 'longest_distance', distance_m, id, started_at from mine order by distance_m desc, started_at limit 1)
  union all (select 'longest_duration', duration_s, id, started_at from mine order by duration_s desc, started_at limit 1)
  union all (select 'most_climb', elevation_gain_m, id, started_at from mine where elevation_gain_m > 0 order by elevation_gain_m desc, started_at limit 1)
  union all (select * from (select distinct on (e.distance_m) 'fastest_' || e.distance_m, e.seconds, m.id, m.started_at
    from activity_best_efforts e join mine m on m.id = e.activity_id order by e.distance_m, e.seconds, m.started_at) f) $$;
