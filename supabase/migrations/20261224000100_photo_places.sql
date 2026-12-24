-- Where photos were taken, for pins on the map. Kept apart from activity_photos, which everyone
-- who sees the activity can read: exact places may only leave through photo_places().
create table private.photo_places (
  photo_id uuid primary key references public.activity_photos (id) on delete cascade,
  position extensions.geography(Point, 4326) not null
);
alter table private.photo_places enable row level security;
revoke all on private.photo_places from public, anon, authenticated;

-- Safe to retry: the same photo keeps one place.
create function public.place_photo(p_path text, p_lat float8, p_lng float8) returns void
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare pid uuid;
begin
  if p_lat is null or p_lng is null or not (p_lat between -90 and 90 and p_lng between -180 and 180) then
    raise exception 'The place is not valid' using errcode = '22023'; end if;
  select id into pid from activity_photos where path = p_path and user_id = auth.uid();
  if not found then raise exception 'Photo not found' using errcode = '22023'; end if;
  insert into private.photo_places values (pid, st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography)
    on conflict (photo_id) do update set position = excluded.position;
end $$;

-- The owner gets every place. Others get only places beside the part of the route they can see and
-- outside the hidden circles, so a photo cannot give away what trim_route() hides. Worked out on
-- every read: changing the hidden distance also applies to photos already shared.
create function public.photo_places(p_activity uuid) returns table (path text, lat float8, lng float8)
language sql stable security definer set search_path = public, extensions, pg_temp as $$
  select ph.path, st_y(pp.position::geometry), st_x(pp.position::geometry)
  from activities a
  join user_settings s on s.user_id = a.user_id
  join activity_photos ph on ph.activity_id = a.id
  join private.photo_places pp on pp.photo_id = ph.id
  left join activity_tracks t on t.activity_id = a.id
  where a.id = p_activity and private.can_view_activity(a.id) and (a.user_id = auth.uid()
    or (coalesce(st_dwithin(pp.position, a.public_route, 100), false) and (s.hide_radius_m = 0 or not st_intersects(
      pp.position::geometry, st_union(
        private.hidden_area(st_startpoint(st_geometryn(t.route::geometry, 1)), s.location_salt, s.hide_radius_m),
        private.hidden_area(st_endpoint(st_geometryn(t.route::geometry, st_numgeometries(t.route::geometry))),
          s.location_salt, s.hide_radius_m))))))
  order by ph.created_at $$;

revoke all on function public.place_photo(text, float8, float8), public.photo_places(uuid) from public, anon;
grant execute on function public.place_photo(text, float8, float8), public.photo_places(uuid) to authenticated;

-- As before, with the place of each photo.
create or replace function public.export_my_data() returns jsonb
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
    'photos', (select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object(
        'lat', st_y(pp.position::geometry), 'lng', st_x(pp.position::geometry))), '[]')
      from activity_photos x left join private.photo_places pp on pp.photo_id = x.id where x.user_id = u),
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
