-- A single bad GPS altitude, often near sea level, used to count as a climb of a thousand metres.

-- Drops altitudes more than 50 m from the middle value of the 15 readings around them. The window
-- crosses pauses, because bad readings are most common just after GPS starts again. Points are at
-- least 3 m apart, so a real hill does not change this much within it. Mirrored in the app.
create function private.clean_altitudes(alt float8[]) returns float8[]
language sql immutable as $$
  select array_agg(case when abs(v - (select percentile_disc(0.5) within group (order by x) from unnest(near) x)) <= 50
    then v end order by i)
  from (select i, v, array_agg(v) over (order by i rows between 7 preceding and 7 following) near
    from unnest(alt) with ordinality u(v, i)) w $$;
revoke all on function private.clean_altitudes(float8[]) from public, anon, authenticated;

-- As before, except that climb and the elevation chart use the cleaned altitudes.
create or replace function public.sync_activity(payload jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  uid uuid := auth.uid();
  aid uuid := (payload->>'id')::uuid;
  sp sport := (payload->>'sport')::sport;
  t0 timestamptz := to_timestamp((payload->>'started_ms')::float8 / 1000);
  t1 timestamptz := to_timestamp((payload->>'ended_ms')::float8 / 1000);
  active int := (payload->>'duration_s')::int;
  pts jsonb := coalesce(payload->'points', '[]');
  existing activities; cfg user_settings;
  n int; dist float8 := 0; vmax float8 := 0; in_seg float8 := 0;
  d float8[]; ta float8[]; tw float8[]; alts float8[]; segs int[];
  full_route geometry; pub geometry; reason text; avg float8; e float8; target int;
begin
  if uid is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  if aid is null or sp is null or t0 is null or t1 is null or active is null then
    raise exception 'Incomplete activity' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(uid::text, 1));

  select * into existing from activities where id = aid;
  if found then
    if existing.user_id <> uid then raise exception 'Not allowed' using errcode = '42501'; end if;
    return jsonb_build_object('status', 'exists', 'id', aid);
  end if;
  if exists (select 1 from private.deleted_activities where id = aid) then
    return jsonb_build_object('status', 'deleted', 'id', aid); end if;

  select * into cfg from user_settings where user_id = uid;
  if not found then raise exception 'Create a profile first' using errcode = '42501'; end if;
  perform private.rate_limit('sync', 200, interval '1 hour');

  if t1 < t0 or t1 > now() + interval '10 minutes' or t0 < '2015-01-01' or t1 - t0 > interval '72 hours' then
    raise exception 'Activity times are not valid' using errcode = '22023'; end if;
  if active < 0 or active > extract(epoch from t1 - t0) + 1 then
    raise exception 'Duration is longer than the activity' using errcode = '22023'; end if;
  if jsonb_typeof(pts) <> 'array' or jsonb_array_length(pts) > 100000 then
    raise exception 'GPS data is not valid' using errcode = '22023'; end if;

  create temp table if not exists _pts (seq int, segment int, at timestamptz, geog geography,
    alt float8, acc float8, spd float8) on commit drop;
  truncate _pts;
  insert into _pts
  select o, (p->>0)::int, to_timestamp((p->>1)::float8 / 1000),
    st_setsrid(st_makepoint((p->>3)::float8, (p->>2)::float8), 4326)::geography,
    (p->>4)::float8, (p->>5)::float8, (p->>6)::float8
  from jsonb_array_elements(pts) with ordinality x(p, o)
  where abs((p->>2)::float8) <= 90 and abs((p->>3)::float8) <= 180;
  get diagnostics n = row_count;
  if n <> jsonb_array_length(pts) or exists (select 1 from (
      select at, segment, lag(at) over w pa, lag(segment) over w ps from _pts window w as (order by seq)) q
      where at is null or segment is null or at < pa or segment < ps
        or at < t0 - interval '1 minute' or at > t1 + interval '1 minute') then
    raise exception 'GPS data is not valid' using errcode = '22023'; end if;

  if n > 0 then
    -- use_spheroid = false matches the haversine formula in the app.
    with fixed as (
      select p.*, c.v calt from _pts p join unnest(private.clean_altitudes((select array_agg(alt order by seq) from _pts)))
        with ordinality c(v, i) on c.i = p.seq),
    steps as (
      select *, coalesce(st_distance(geog, lag(geog) over w, false), 0) dd,
        coalesce(extract(epoch from at - lag(at) over w), 0)::float8 dt
      from fixed window w as (partition by segment order by seq)),
    smooth as (
      select *, sum(dd) over (order by seq) cd, sum(dt) over (order by seq) ct,
        avg(calt) over (partition by segment order by seq rows between 2 preceding and 2 following) sa
      from steps),
    speeds as (
      select *, case when lag(at, 4) over w is not null and at > lag(at, 4) over w
        then (cd - lag(cd, 4) over w) / extract(epoch from at - lag(at, 4) over w) end v
      from smooth window w as (partition by segment order by seq))
    select max(cd), max(ct), coalesce(max(v), 0), array_agg(cd order by seq), array_agg(ct order by seq),
      array_agg(extract(epoch from at)::float8 order by seq), array_agg(sa order by seq), array_agg(segment order by seq)
      into dist, in_seg, vmax, d, ta, tw, alts, segs from speeds;
    select st_multi(st_collect(line order by segment)) into full_route from (
      select segment, st_makeline(geog::geometry order by seq) line from _pts group by segment having count(*) >= 2) l;
  end if;
  if in_seg > active + 5 then
    raise exception 'Duration is shorter than the GPS track' using errcode = '22023'; end if;

  avg := case when active > 0 then dist / active else 0 end;
  reason := case
    when coalesce((payload->>'mocked')::boolean, false) then 'mock_location'
    when full_route is null or dist < 100 then 'too_short'
    when avg > (case sp when 'run' then 7 when 'walk' then 3 when 'hike' then 3.5 else 17 end)
      or vmax > (case sp when 'run' then 12.5 when 'walk' then 5 when 'hike' then 7 else 33 end) then 'implausible_speed'
    when exists (select 1 from activities a where a.user_id = uid
      and tstzrange(a.started_at, a.ended_at) && tstzrange(t0, t1)) then 'overlap' end;

  pub := private.trim_route(full_route, cfg.location_salt, cfg.hide_radius_m);
  insert into activities (id, user_id, sport, title, description, started_at, ended_at, duration_s, elapsed_s,
    distance_m, avg_speed_mps, max_speed_mps, avg_pace_s_per_km, elevation_gain_m, elevation_profile,
    splits_km, splits_mi, public_route, public_polylines, visibility, ranking_eligible, ineligible_reason)
  values (aid, uid, sp, btrim(payload->>'title'), coalesce(payload->>'description', ''), t0, t1, active,
    greatest(active, extract(epoch from t1 - t0)::int), dist, avg, greatest(vmax, avg),
    case when dist >= 10 then active / (dist / 1000) end, private.elevation_gain(alts, segs),
    coalesce((select jsonb_agg(jsonb_build_array(round(d[i]::numeric), round(alts[i]::numeric, 1)) order by i)
      from generate_series(1, n, greatest(1, n / 120)) i where alts[i] is not null), '[]'),
    private.splits(d, ta, 1000), private.splits(d, ta, 1609.344),
    pub::geography, private.polylines(pub),
    coalesce((payload->>'visibility')::visibility, cfg.default_visibility), reason is null, reason);
  insert into activity_gps_points select aid, seq, segment, at, geog, alt, acc, spd from _pts;
  insert into activity_tracks values (aid, uid, full_route::geography, private.polylines(full_route));
  foreach target in array array[1000, 5000, 10000, 21097, 42195] loop
    e := case when reason is null then private.best_effort(d, tw, target) end;
    if e is not null then insert into activity_best_efforts values (aid, target, e); end if;
  end loop;
  perform private.after_activity_saved(uid, aid);
  return jsonb_build_object('status', 'created', 'id', aid);
end $$;

-- Repairs what was already saved. Run once below, and kept so that it can be tested.
create function private.repair_climb() returns int
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare a activities; raw float8[]; clean float8[]; alts float8[]; segs int[]; d float8[]; gain float8; prof jsonb;
  repaired int := 0;
begin
  for a in select * from activities where elevation_gain_m is not null loop
    select array_agg(altitude_m::float8 order by seq) into raw from activity_gps_points where activity_id = a.id;
    clean := private.clean_altitudes(raw);
    continue when clean is not distinct from raw;
    with pts as (
      select p.segment, p.position, c.i, c.v
      from (select *, row_number() over (order by seq) i from activity_gps_points where activity_id = a.id) p
      join unnest(clean) with ordinality c(v, i) on c.i = p.i),
    steps as (
      select *, coalesce(st_distance(position, lag(position) over (partition by segment order by i), false), 0) dd,
        avg(v) over (partition by segment order by i rows between 2 preceding and 2 following) sa from pts),
    sums as (select *, sum(dd) over (order by i) cd from steps)
    select array_agg(cd order by i), array_agg(sa order by i), array_agg(segment order by i) into d, alts, segs from sums;
    gain := private.elevation_gain(alts, segs);
    prof := coalesce((select jsonb_agg(jsonb_build_array(round(d[i]::numeric), round(alts[i]::numeric, 1)) order by i)
      from generate_series(1, cardinality(d), greatest(1, cardinality(d) / 120)) i where alts[i] is not null), '[]');
    -- Routes copy these figures from the activity they were made from.
    update routes set elevation_gain_m = gain, elevation_profile = prof
      where owner_id = a.user_id and elevation_gain_m = a.elevation_gain_m and elevation_profile = a.elevation_profile;
    update activities set elevation_gain_m = gain, elevation_profile = prof where id = a.id;
    repaired := repaired + 1;
  end loop;
  if repaired > 0 then
    -- Takes back climbing badges that no activity supports any more, with their notifications.
    with lost as (
      delete from user_achievements u using achievements x
      where x.id = u.achievement_id and x.kind = 'climb' and not exists (select 1 from activities y
        where y.user_id = u.user_id and y.ranking_eligible and y.elevation_gain_m >= x.threshold)
      returning u.user_id, u.achievement_id)
    delete from notifications n using lost where n.user_id = lost.user_id and n.achievement_id = lost.achievement_id;
  end if;
  return repaired;
end $$;
revoke all on function private.repair_climb() from public, anon, authenticated;
select private.repair_climb();
