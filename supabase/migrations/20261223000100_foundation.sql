-- Extensions, enums, profiles, settings and the social graph.
create schema if not exists extensions;
create schema if not exists private;  -- internal helpers; never exposed through the API
create extension if not exists postgis with schema extensions;
create extension if not exists pg_trgm with schema extensions;

create type public.sport as enum ('run', 'walk', 'ride', 'hike');
create type public.visibility as enum ('public', 'followers', 'private');

create function private.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at := clock_timestamp(); return new; end $$;

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text not null unique check (username ~ '^[a-z0-9_.]{3,24}$'),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 60),
  avatar_path text check (char_length(avatar_path) <= 300),
  bio text not null default '' check (char_length(bio) <= 300),
  location text not null default '' check (char_length(location) <= 80),
  fitness_goal text not null default '' check (char_length(fitness_goal) <= 160),
  preferred_sports public.sport[] not null default '{}',
  is_private boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index profiles_username_trgm on public.profiles using gin (username extensions.gin_trgm_ops);
create index profiles_name_trgm on public.profiles using gin (display_name extensions.gin_trgm_ops);
create trigger profiles_touch before update on public.profiles
  for each row execute function private.touch_updated_at();

create table public.user_settings (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  units text not null default 'metric' check (units in ('metric', 'imperial')),
  theme text not null default 'system' check (theme in ('system', 'light', 'dark')),
  timezone text not null default 'UTC',
  default_visibility public.visibility not null default 'followers',
  hide_radius_m int not null default 200 check (hide_radius_m in (0, 200, 400, 800, 1600)),
  location_salt uuid not null default gen_random_uuid(),
  notify_follows boolean not null default true,
  notify_kudos boolean not null default true,
  notify_comments boolean not null default true,
  notify_challenges boolean not null default true,
  notify_achievements boolean not null default true,
  updated_at timestamptz not null default now()
);
create trigger settings_touch before update on public.user_settings
  for each row execute function private.touch_updated_at();

create function private.create_settings() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin insert into user_settings (user_id) values (new.id); return new; end $$;
create trigger profiles_settings after insert on public.profiles
  for each row execute function private.create_settings();

create function private.check_timezone() returns trigger language plpgsql as $$
begin
  if not exists (select 1 from pg_timezone_names where name = new.timezone) then
    raise exception 'Unknown time zone' using errcode = '22023';
  end if;
  return new;
end $$;
create trigger settings_timezone before update of timezone on public.user_settings
  for each row execute function private.check_timezone();

create table public.followers (
  follower_id uuid not null references public.profiles (id) on delete cascade,
  followee_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, followee_id),
  check (follower_id <> followee_id)
);
create index followers_followee on public.followers (followee_id, created_at desc);

create table public.follow_requests (
  requester_id uuid not null references public.profiles (id) on delete cascade,
  target_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (requester_id, target_id),
  check (requester_id <> target_id)
);
create index follow_requests_target on public.follow_requests (target_id, created_at desc);

create table public.blocked_users (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index blocked_users_blocked on public.blocked_users (blocked_id);

-- Visibility helpers. SECURITY DEFINER so policies do not recurse into each other.
create function private.is_blocked(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from blocked_users
    where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a)) $$;

create function private.is_following(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from followers where follower_id = a and followee_id = b) $$;

create function private.can_view_profile(owner uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and (owner = auth.uid() or (
    not private.is_blocked(auth.uid(), owner)
    and exists (select 1 from profiles p where p.id = owner
      and (not p.is_private or private.is_following(auth.uid(), owner))))) $$;

create function private.can_view(owner uuid, vis public.visibility) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select owner = auth.uid() or (vis <> 'private' and private.can_view_profile(owner)
    and (vis = 'public' or private.is_following(auth.uid(), owner))) $$;

-- Rate limiting for actions that can be used to harass people.
create table private.rate_events (
  user_id uuid not null, action text not null, at timestamptz not null default clock_timestamp()
);
create index rate_events_lookup on private.rate_events (user_id, action, at);

create function private.rate_limit(p_action text, p_max int, p_window interval) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then return; end if;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || p_action, 0));
  delete from private.rate_events
    where user_id = auth.uid() and action = p_action and at < clock_timestamp() - p_window;
  if (select count(*) from private.rate_events
      where user_id = auth.uid() and action = p_action) >= p_max then
    raise exception 'Too many requests. Try again in a little while.' using errcode = 'P0429';
  end if;
  insert into private.rate_events (user_id, action) values (auth.uid(), p_action);
end $$;

-- Trigger arguments: action, maximum, window.
create function private.rate_limit_trigger() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin perform private.rate_limit(tg_argv[0], tg_argv[1]::int, tg_argv[2]::interval); return new; end $$;
