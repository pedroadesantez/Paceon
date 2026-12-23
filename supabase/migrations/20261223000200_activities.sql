-- Activities, exact tracks (owner only) and server-side statistics.
create table public.activities (
  id uuid primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  sport public.sport not null,
  title text not null check (char_length(btrim(title)) between 1 and 100),
  description text not null default '' check (char_length(description) <= 2000),
  started_at timestamptz not null,
  ended_at timestamptz not null,
  duration_s int not null check (duration_s >= 0),
  elapsed_s int not null check (elapsed_s >= 0),
  distance_m double precision not null check (distance_m >= 0),
  avg_speed_mps double precision not null default 0,
  max_speed_mps double precision not null default 0,
  avg_pace_s_per_km double precision,
  elevation_gain_m double precision,
  elevation_profile jsonb not null default '[]',
  splits_km jsonb not null default '[]',
  splits_mi jsonb not null default '[]',
  -- Trimmed route: safe for anyone who may see the activity.
  public_route extensions.geography(MultiLineString, 4326),
  public_polylines text[] not null default '{}',
  visibility public.visibility not null default 'followers',
  weather jsonb,
  ranking_eligible boolean not null default false,
  ineligible_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ended_at >= started_at),
  check (duration_s <= elapsed_s + 1)
);
create index activities_user_time on public.activities (user_id, started_at desc, id desc);
create index activities_time on public.activities (started_at desc, id desc) where visibility = 'public';
create index activities_rank on public.activities (started_at, sport) include (user_id, distance_m)
  where ranking_eligible and visibility <> 'private';
create index activities_public_route on public.activities using gist (public_route);
create trigger activities_touch before update on public.activities
  for each row execute function private.touch_updated_at();

create table public.activity_gps_points (
  activity_id uuid not null references public.activities (id) on delete cascade,
  seq int not null,
  segment int not null check (segment >= 0),
  recorded_at timestamptz not null,
  position extensions.geography(Point, 4326) not null,
  altitude_m real,
  accuracy_m real not null check (accuracy_m >= 0),
  speed_mps real,
  primary key (activity_id, seq)
);

create table public.activity_tracks (
  activity_id uuid primary key references public.activities (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  route extensions.geography(MultiLineString, 4326),
  polylines text[] not null default '{}'
);
create index activity_tracks_user on public.activity_tracks (user_id);

create table public.activity_best_efforts (
  activity_id uuid not null references public.activities (id) on delete cascade,
  distance_m int not null,
  seconds double precision not null check (seconds > 0),
  primary key (activity_id, distance_m)
);

create table public.activity_photos (
  id uuid primary key default gen_random_uuid(),
  activity_id uuid not null references public.activities (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  path text not null unique,
  created_at timestamptz not null default now(),
  check (path like user_id::text || '/' || activity_id::text || '/%')
);
create index activity_photos_activity on public.activity_photos (activity_id, created_at);

create function private.limit_photos() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform 1 from activities where id = new.activity_id for update;
  if (select count(*) from activity_photos where activity_id = new.activity_id) >= 8 then
    raise exception 'An activity can have up to 8 photos' using errcode = '22023';
  end if;
  return new;
end $$;
create trigger photos_limit before insert on public.activity_photos
  for each row execute function private.limit_photos();

-- Stops a late retry from reviving an activity deleted on another device.
create table private.deleted_activities (
  id uuid primary key, user_id uuid not null, deleted_at timestamptz not null default now()
);
create function private.record_deletion() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into private.deleted_activities (id, user_id) values (old.id, old.user_id) on conflict do nothing;
  return old;
end $$;
create trigger activities_tombstone after delete on public.activities
  for each row execute function private.record_deletion();

create function private.can_view_activity(p_id uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from activities a where a.id = p_id and private.can_view(a.user_id, a.visibility)) $$;

create function private.polylines(g extensions.geometry) returns text[]
language sql immutable set search_path = public, extensions, pg_temp as $$
  select coalesce(array_agg(st_asencodedpolyline(st_simplify(d.geom, 0.00002, true)) order by d.path), '{}')
  from st_dump(g) d where st_geometrytype(d.geom) = 'ST_LineString' and st_npoints(d.geom) >= 2 $$;

-- A circle that hides at least `radius` metres around p in every direction without being
-- centred on it: 1.52 radii wide, shifted by up to half a radius. The shift depends on a secret
-- and a coarse grid cell, so repeated activities from one place share one circle and cannot
-- be averaged to find the centre.
create function private.hidden_area(p extensions.geometry, salt uuid, radius int)
returns extensions.geometry language sql immutable set search_path = public, extensions, pg_temp as $$
  with h as (select hashtextextended(salt::text || st_astext(st_snaptogrid(p, 0.005)), 7) as v)
  select st_buffer(st_project(p::geography,
    radius * (0.2 + 0.3 * (abs(v % 1000) / 1000.0)),
    radians(abs((v / 1000) % 360)::float8)), radius * 1.52)::geometry from h $$;

create function private.trim_route(route extensions.geometry, salt uuid, radius int)
returns extensions.geometry language plpgsql immutable set search_path = public, extensions, pg_temp as $$
declare first_pt geometry; last_pt geometry; result geometry;
begin
  if route is null or radius = 0 then return route; end if;
  first_pt := st_startpoint(st_geometryn(route, 1));
  last_pt := st_endpoint(st_geometryn(route, st_numgeometries(route)));
  -- Cut each segment separately; differencing the whole would merge self-crossings.
  select st_multi(st_collect(piece.geom order by seg.path, piece.path)) into result
  from st_dump(route) seg
  cross join lateral st_dump(st_difference(seg.geom,
    st_union(private.hidden_area(first_pt, salt, radius), private.hidden_area(last_pt, salt, radius)))) piece
  where st_geometrytype(piece.geom) = 'ST_LineString';
  return result;
end $$;

-- d: cumulative metres, t: cumulative active seconds.
create function private.splits(d float8[], t float8[], unit float8) returns jsonb
language plpgsql immutable as $$
declare out jsonb := '[]'; mark float8 := unit; prev_t float8 := 0; x float8; n int := coalesce(array_length(d, 1), 0);
begin
  for i in 2..n loop
    while d[i] >= mark and d[i] > d[i-1] loop
      x := t[i-1] + (t[i] - t[i-1]) * (mark - d[i-1]) / (d[i] - d[i-1]);
      out := out || jsonb_build_object('m', unit, 's', round((x - prev_t)::numeric, 1));
      prev_t := x; mark := mark + unit;
    end loop;
  end loop;
  if n > 0 and d[n] - (mark - unit) >= 50 then
    out := out || jsonb_build_object('m', round((d[n] - (mark - unit))::numeric, 1), 's', round((t[n] - prev_t)::numeric, 1));
  end if;
  return out;
end $$;

-- Fastest time over a distance. t is wall-clock time, so pausing cannot improve a record.
create function private.best_effort(d float8[], t float8[], target float8) returns float8
language plpgsql immutable as $$
declare best float8; j int := 1; n int := coalesce(array_length(d, 1), 0); s float8; need float8;
begin
  for i in 2..n loop
    need := d[i] - target;
    continue when need < d[1];
    while j < i - 1 and d[j+1] <= need loop j := j + 1; end loop;
    s := t[i] - case when d[j+1] > d[j] then t[j] + (t[j+1] - t[j]) * (need - d[j]) / (d[j+1] - d[j]) else t[j] end;
    if s > 0 and (best is null or s < best) then best := s; end if;
  end loop;
  return best;
end $$;

-- Climb with hysteresis: changes under 4 m are treated as GPS noise. Mirrored in the app.
create function private.elevation_gain(alt float8[], seg int[]) returns float8
language plpgsql immutable as $$
declare gain float8 := 0; ref float8; cur int; seen boolean := false;
begin
  for i in 1..coalesce(array_length(alt, 1), 0) loop
    continue when alt[i] is null;
    if ref is null or seg[i] is distinct from cur then ref := alt[i]; cur := seg[i]; seen := true; continue; end if;
    if alt[i] - ref >= 4 then gain := gain + alt[i] - ref; ref := alt[i];
    elsif ref - alt[i] >= 4 then ref := alt[i]; end if;
  end loop;
  return case when seen then gain end;
end $$;

/* Saves a recording. Points: [segment, epoch_ms, lat, lng, altitude|null, accuracy, speed|null].
   Safe to retry: a known id returns the saved activity. */
create function public.sync_activity(payload jsonb) returns jsonb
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
    with steps as (
      select *, coalesce(st_distance(geog, lag(geog) over w, false), 0) dd,
        coalesce(extract(epoch from at - lag(at) over w), 0)::float8 dt
      from _pts window w as (partition by segment order by seq)),
    smooth as (
      select *, sum(dd) over (order by seq) cd, sum(dt) over (order by seq) ct,
        avg(alt) over (partition by segment order by seq rows between 2 preceding and 2 following) sa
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

-- Edits carry the version they were based on, so an offline edit cannot silently
-- overwrite a newer change from another device.
create function public.update_activity(p_id uuid, p_title text, p_description text,
  p_visibility public.visibility, p_base timestamptz) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare a activities;
begin
  select * into a from activities where id = p_id and user_id = auth.uid() for update;
  if not found then return jsonb_build_object('status', 'missing'); end if;
  if p_base is not null and a.updated_at > p_base then return jsonb_build_object('status', 'conflict'); end if;
  update activities set title = btrim(p_title), description = p_description, visibility = p_visibility
    where id = p_id returning * into a;
  return jsonb_build_object('status', 'updated', 'updated_at', a.updated_at);
end $$;

-- Changing the hidden radius re-trims every existing route, not just future ones.
create function public.set_hidden_radius(p_radius int) returns void
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare salt uuid;
begin
  update user_settings set hide_radius_m = p_radius where user_id = auth.uid() returning location_salt into salt;
  if salt is null then raise exception 'Create a profile first' using errcode = '42501'; end if;
  update activities a set public_route = q.g::geography, public_polylines = private.polylines(q.g)
  from (select activity_id, private.trim_route(route::geometry, salt, p_radius) g
        from activity_tracks where user_id = auth.uid()) q
  where a.id = q.activity_id;
end $$;

-- Your exact track, in the same form the phone uploads, for GPX export. Runs with the caller's
-- rights, so the owner-only policy on activity_gps_points decides who gets anything.
create function public.my_track(p_activity uuid) returns jsonb
language sql stable security invoker set search_path = public, extensions, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_array(segment, round(extract(epoch from recorded_at) * 1000)::bigint,
    st_y(position::geometry), st_x(position::geometry), altitude_m, accuracy_m, speed_mps) order by seq), '[]'::jsonb)
  from activity_gps_points where activity_id = p_activity $$;
