-- Routes, communities, events and Explore queries.
create table public.routes (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 80),
  description text not null default '' check (char_length(description) <= 500),
  sport public.sport not null,
  distance_m double precision not null check (distance_m >= 100),
  elevation_gain_m double precision,
  elevation_profile jsonb not null default '[]',
  path extensions.geography(MultiLineString, 4326) not null,
  polylines text[] not null,
  start_point extensions.geography(Point, 4326) not null,
  end_point extensions.geography(Point, 4326) not null,
  is_public boolean not null default false, -- fixed at creation: public paths are trimmed once
  created_at timestamptz not null default now()
);
create index routes_start on public.routes using gist (start_point);
create index routes_owner on public.routes (owner_id, created_at desc);
create table public.saved_routes (
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  route_id uuid not null references public.routes (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, route_id)
);
create index saved_routes_route on public.saved_routes (route_id);

-- From one of your activities, or from points drawn on the map as [[lat, lng], ...].
create function public.create_route(p_name text, p_description text, p_sport public.sport, p_public boolean,
  p_activity uuid default null, p_points jsonb default null) returns uuid
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare g geometry; a activities; rid uuid; dist float8;
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  perform private.rate_limit('route', 30, interval '1 hour');
  if p_activity is not null then
    select * into a from activities where id = p_activity and user_id = auth.uid();
    if not found then raise exception 'Activity not found' using errcode = 'P0002'; end if;
    select case when p_public then a.public_route::geometry else t.route::geometry end into g
      from activity_tracks t where t.activity_id = p_activity;
  else
    if jsonb_typeof(p_points) is distinct from 'array' or jsonb_array_length(p_points) not between 2 and 2000 then
      raise exception 'Draw at least two points' using errcode = '22023'; end if;
    if exists (select 1 from jsonb_array_elements(p_points) p where p->>0 is null or p->>1 is null
        or abs((p->>0)::float8) > 90 or abs((p->>1)::float8) > 180) then
      raise exception 'Route points are not valid' using errcode = '22023'; end if;
    select st_multi(st_makeline(st_setsrid(st_makepoint((p->>1)::float8, (p->>0)::float8), 4326) order by o)) into g
      from jsonb_array_elements(p_points) with ordinality x(p, o);
  end if;
  dist := st_length(g::geography, false);
  if g is null or dist < 100 then raise exception 'This route is too short to save' using errcode = '22023'; end if;
  insert into routes (owner_id, name, description, sport, distance_m, elevation_gain_m, elevation_profile, path, polylines,
    start_point, end_point, is_public)
  values (auth.uid(), btrim(p_name), p_description, p_sport, dist, a.elevation_gain_m, coalesce(a.elevation_profile, '[]'),
    g::geography, private.polylines(g), st_startpoint(st_geometryn(g, 1))::geography,
    st_endpoint(st_geometryn(g, st_numgeometries(g)))::geography, p_public) returning id into rid;
  return rid;
end $$;

create view public.route_cards with (security_invoker = true) as
  select r.id, r.owner_id, r.name, r.description, r.sport, r.distance_m, r.elevation_gain_m, r.elevation_profile,
    r.polylines, r.is_public, r.created_at, p.username, p.display_name, p.avatar_path, r.start_point,
    extensions.st_y(r.start_point::extensions.geometry) as start_lat, extensions.st_x(r.start_point::extensions.geometry) as start_lng,
    extensions.st_y(r.end_point::extensions.geometry) as end_lat, extensions.st_x(r.end_point::extensions.geometry) as end_lng,
    -- Only rated when climb is known. Metres climbed per km, scaled up with length.
    case when r.elevation_gain_m is null then null
      when r.elevation_gain_m / (r.distance_m / 1000) * sqrt(r.distance_m / 10000) < 10 then 'easy'
      when r.elevation_gain_m / (r.distance_m / 1000) * sqrt(r.distance_m / 10000) < 25 then 'moderate' else 'hard' end as difficulty,
    exists (select 1 from saved_routes s where s.route_id = r.id and s.user_id = auth.uid()) as saved
  from routes r join profiles p on p.id = r.owner_id;

create function public.discover_routes(p_lat float8 default null, p_lng float8 default null, p_radius_m float8 default 25000,
  p_sport public.sport default null, p_min_m float8 default 0, p_max_m float8 default null, p_limit int default 20, p_offset int default 0)
returns setof public.route_cards language sql stable security invoker set search_path = public, extensions, pg_temp as $$
  select c.* from route_cards c
  where c.is_public and (p_sport is null or c.sport = p_sport) and c.distance_m >= p_min_m and (p_max_m is null or c.distance_m <= p_max_m)
    and (p_lat is null or st_dwithin(c.start_point, st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography, least(p_radius_m, 200000)))
  order by case when p_lat is null then 0 else st_distance(c.start_point, st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography) end,
    c.created_at desc, c.id limit least(greatest(p_limit, 1), 50) offset greatest(p_offset, 0) $$;

create function public.discover_activities(p_lat float8 default null, p_lng float8 default null, p_radius_m float8 default 25000,
  p_sport public.sport default null, p_days int default 30, p_limit int default 20, p_offset int default 0)
returns setof public.activity_cards language sql stable security invoker set search_path = public, extensions, pg_temp as $$
  select c.* from activity_cards c join activities a on a.id = c.id
  where a.visibility = 'public' and a.started_at > now() - make_interval(days => least(p_days, 365))
    and (p_sport is null or a.sport = p_sport)
    and (p_lat is null or st_dwithin(a.public_route, st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography, least(p_radius_m, 200000)))
  order by c.kudos_count desc, c.started_at desc, c.id limit least(greatest(p_limit, 1), 50) offset greatest(p_offset, 0) $$;

create table public.communities (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 3 and 60),
  description text not null default '' check (char_length(description) <= 500),
  sport public.sport,
  city text not null default '' check (char_length(city) <= 80),
  created_at timestamptz not null default now()
);
create unique index communities_name on public.communities (lower(name));
create table public.community_members (
  community_id uuid not null references public.communities (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (community_id, user_id)
);
create index community_members_user on public.community_members (user_id);
create function private.join_own_community() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin insert into community_members (community_id, user_id) values (new.id, new.owner_id); return null; end $$;
create trigger communities_owner after insert on public.communities for each row execute function private.join_own_community();
create trigger communities_rate before insert on public.communities
  for each row execute function private.rate_limit_trigger('community', '5', '1 day');

create table public.events (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.communities (id) on delete cascade,
  creator_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null check (char_length(btrim(title)) between 3 and 80),
  description text not null default '' check (char_length(description) <= 1000),
  meeting_place text not null check (char_length(btrim(meeting_place)) between 2 and 120),
  starts_at timestamptz not null,
  created_at timestamptz not null default now()
);
create index events_time on public.events (starts_at);
create index events_community on public.events (community_id, starts_at);
create table public.event_attendees (
  event_id uuid not null references public.events (id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
create index event_attendees_user on public.event_attendees (user_id);
create trigger events_rate before insert on public.events
  for each row execute function private.rate_limit_trigger('event', '20', '1 day');

create view public.community_cards with (security_invoker = true) as
  select c.*, (select count(*) from community_members m where m.community_id = c.id) as members,
    exists (select 1 from community_members m where m.community_id = c.id and m.user_id = auth.uid()) as joined
  from communities c;
create view public.event_cards with (security_invoker = true) as
  select e.*, c.name as community_name, c.sport, c.city,
    (select count(*) from event_attendees t where t.event_id = e.id) as attendees,
    exists (select 1 from event_attendees t where t.event_id = e.id and t.user_id = auth.uid()) as going
  from events e join communities c on c.id = e.community_id;

-- Everything Paceon holds about the caller.
create function public.export_my_data() returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  perform private.rate_limit('export', 5, interval '1 hour');
  return jsonb_build_object('exported_at', now(),
    'profile', (select to_jsonb(p) from profiles p where id = u),
    'settings', (select to_jsonb(s) - 'location_salt' from user_settings s where user_id = u),
    'activities', (select coalesce(jsonb_agg(to_jsonb(a) - 'public_route' || jsonb_build_object('track', t.polylines)), '[]')
      from activities a left join activity_tracks t on t.activity_id = a.id where a.user_id = u),
    'photos', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from activity_photos x where user_id = u),
    'followers', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from followers x where followee_id = u),
    'following', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from followers x where follower_id = u),
    'follow_requests', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from follow_requests x where u in (requester_id, target_id)),
    'blocked', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from blocked_users x where blocker_id = u),
    'kudos_given', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from kudos x where user_id = u),
    'comments', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from comments x where user_id = u),
    'messages', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from messages x where u in (sender_id, recipient_id)),
    'notifications', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from notifications x where user_id = u),
    'challenges', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from challenge_participants x where user_id = u),
    'achievements', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from user_achievements x where user_id = u),
    'goals', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from goals x where user_id = u),
    'routes', (select coalesce(jsonb_agg(to_jsonb(x) - 'path'), '[]') from routes x where owner_id = u),
    'saved_routes', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from saved_routes x where user_id = u),
    'communities', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from community_members x where user_id = u),
    'events', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from event_attendees x where user_id = u),
    'reports', (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from reports x where reporter_id = u));
end $$;
