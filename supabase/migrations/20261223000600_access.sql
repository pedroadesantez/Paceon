-- All access control in one place. Supabase grants broad table access by default, so start
-- from nothing and allow only what the app needs. Signed-out visitors get no access at all.
revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all functions in schema private from public, anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
do $$ declare t record; begin
  for t in select schemaname s, tablename n from pg_tables where schemaname in ('public', 'private') loop
    execute format('alter table %I.%I enable row level security', t.s, t.n);
  end loop;
end $$;
grant usage on schema public, private, extensions to authenticated;

-- Only the helpers used inside policies and invoker functions.
grant execute on function private.is_blocked(uuid, uuid), private.can_view_profile(uuid),
  private.can_view(uuid, public.visibility), private.can_view_activity(uuid) to authenticated;

-- Profiles: bio, location and goal are readable only through get_profile().
grant select (id, username, display_name, avatar_path, is_private, created_at) on public.profiles to authenticated;
grant insert (id, username, display_name, avatar_path, bio, location, fitness_goal, preferred_sports, is_private) on public.profiles to authenticated;
grant update (username, display_name, avatar_path, bio, location, fitness_goal, preferred_sports, is_private) on public.profiles to authenticated;
create policy read on public.profiles for select to authenticated using (id = auth.uid() or not private.is_blocked(auth.uid(), id));
create policy add on public.profiles for insert to authenticated with check (id = auth.uid());
create policy edit on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

grant select (user_id, units, theme, timezone, default_visibility, hide_radius_m, notify_follows, notify_kudos,
  notify_comments, notify_challenges, notify_achievements, updated_at) on public.user_settings to authenticated;
grant update (units, theme, timezone, default_visibility, notify_follows, notify_kudos, notify_comments,
  notify_challenges, notify_achievements) on public.user_settings to authenticated;
create policy own on public.user_settings for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

grant select, delete on public.followers, public.follow_requests to authenticated;
create policy read on public.followers for select to authenticated using (auth.uid() in (follower_id, followee_id));
create policy remove on public.followers for delete to authenticated using (auth.uid() in (follower_id, followee_id));
create policy read on public.follow_requests for select to authenticated using (auth.uid() in (requester_id, target_id));
create policy remove on public.follow_requests for delete to authenticated using (auth.uid() in (requester_id, target_id));
grant select, delete, insert (blocker_id, blocked_id) on public.blocked_users to authenticated;
create policy own on public.blocked_users for all to authenticated using (blocker_id = auth.uid()) with check (blocker_id = auth.uid());

-- Activities: written only by sync_activity() and update_activity().
grant select, delete on public.activities to authenticated;
create policy read on public.activities for select to authenticated using (private.can_view(user_id, visibility));
create policy remove on public.activities for delete to authenticated using (user_id = auth.uid());
grant select on public.activity_gps_points, public.activity_tracks, public.activity_best_efforts to authenticated;
create policy own on public.activity_gps_points for select to authenticated
  using (exists (select 1 from public.activities a where a.id = activity_id and a.user_id = auth.uid()));
create policy own on public.activity_tracks for select to authenticated using (user_id = auth.uid());
create policy own on public.activity_best_efforts for select to authenticated
  using (exists (select 1 from public.activities a where a.id = activity_id and a.user_id = auth.uid()));
grant select, delete, insert (activity_id, path) on public.activity_photos to authenticated;
create policy read on public.activity_photos for select to authenticated using (private.can_view_activity(activity_id));
create policy add on public.activity_photos for insert to authenticated with check (user_id = auth.uid()
  and exists (select 1 from public.activities a where a.id = activity_id and a.user_id = auth.uid()));
create policy remove on public.activity_photos for delete to authenticated using (user_id = auth.uid());

grant select, delete, insert (activity_id) on public.kudos to authenticated;
create policy read on public.kudos for select to authenticated
  using (private.can_view_activity(activity_id) and not private.is_blocked(auth.uid(), user_id));
create policy add on public.kudos for insert to authenticated with check (user_id = auth.uid() and private.can_view_activity(activity_id)
  and not exists (select 1 from public.activities a where a.id = activity_id and a.user_id = auth.uid()));
create policy remove on public.kudos for delete to authenticated using (user_id = auth.uid());

grant select, delete, insert (activity_id, body), update (body) on public.comments to authenticated;
create policy read on public.comments for select to authenticated using (private.can_view_activity(activity_id)
  and not private.is_blocked(auth.uid(), user_id) and (hidden_at is null or user_id = auth.uid()));
create policy add on public.comments for insert to authenticated with check (user_id = auth.uid() and private.can_view_activity(activity_id));
create policy edit on public.comments for update to authenticated
  using (user_id = auth.uid() and private.can_view_activity(activity_id)) with check (user_id = auth.uid());
create policy remove on public.comments for delete to authenticated using (user_id = auth.uid()
  or exists (select 1 from public.activities a where a.id = activity_id and a.user_id = auth.uid()));

grant select, delete, update (read_at) on public.notifications to authenticated;
create policy own on public.notifications for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, update (read_at) on public.messages to authenticated;
create policy read on public.messages for select to authenticated using (auth.uid() in (sender_id, recipient_id));
create policy mark_read on public.messages for update to authenticated using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());
grant insert (target_type, target_id, reason, details) on public.reports to authenticated;
create policy add on public.reports for insert to authenticated with check (reporter_id = auth.uid());

grant select, delete, insert (creator_id, title, description, metric, sport, target, starts_at, ends_at) on public.challenges to authenticated;
create policy read on public.challenges for select to authenticated using (creator_id is null or not private.is_blocked(auth.uid(), creator_id));
create policy add on public.challenges for insert to authenticated with check (creator_id = auth.uid() and ends_at > now());
create policy remove on public.challenges for delete to authenticated using (creator_id = auth.uid());
create trigger challenges_rate before insert on public.challenges for each row when (new.creator_id is not null)
  execute function private.rate_limit_trigger('challenge', '10', '1 day');
grant select, delete, insert (challenge_id) on public.challenge_participants to authenticated;
create policy own on public.challenge_participants for select to authenticated using (user_id = auth.uid());
create policy enter on public.challenge_participants for insert to authenticated with check (user_id = auth.uid()
  and exists (select 1 from public.challenges c where c.id = challenge_id and c.ends_at > now()));
create policy leave on public.challenge_participants for delete to authenticated using (user_id = auth.uid());

grant select on public.achievements, public.user_achievements to authenticated;
create policy read on public.achievements for select to authenticated using (true);
create policy read on public.user_achievements for select to authenticated using (private.can_view_profile(user_id));
grant select, delete, insert (metric, period, sport, target), update (target) on public.goals to authenticated;
create policy own on public.goals for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

grant select, delete, update (name, description) on public.routes to authenticated;
create policy read on public.routes for select to authenticated
  using (owner_id = auth.uid() or (is_public and private.can_view_profile(owner_id)));
create policy edit on public.routes for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy remove on public.routes for delete to authenticated using (owner_id = auth.uid());
grant select, delete, insert (route_id) on public.saved_routes to authenticated;
create policy own on public.saved_routes for select to authenticated using (user_id = auth.uid());
create policy add on public.saved_routes for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.routes r where r.id = route_id));
create policy remove on public.saved_routes for delete to authenticated using (user_id = auth.uid());

grant select, delete, insert (name, description, sport, city), update (name, description, sport, city) on public.communities to authenticated;
create policy read on public.communities for select to authenticated using (not private.is_blocked(auth.uid(), owner_id));
create policy add on public.communities for insert to authenticated with check (owner_id = auth.uid());
create policy edit on public.communities for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy remove on public.communities for delete to authenticated using (owner_id = auth.uid());
grant select, delete, insert (community_id) on public.community_members to authenticated;
create policy read on public.community_members for select to authenticated using (not private.is_blocked(auth.uid(), user_id));
create policy enter on public.community_members for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.communities c where c.id = community_id));
create policy leave on public.community_members for delete to authenticated using (user_id = auth.uid()
  and not exists (select 1 from public.communities c where c.id = community_id and c.owner_id = auth.uid()));
grant select, delete, insert (community_id, title, description, meeting_place, starts_at) on public.events to authenticated;
create policy read on public.events for select to authenticated using (not private.is_blocked(auth.uid(), creator_id));
create policy add on public.events for insert to authenticated with check (creator_id = auth.uid() and starts_at > now()
  and exists (select 1 from public.communities c where c.id = community_id and c.owner_id = auth.uid()));
create policy remove on public.events for delete to authenticated using (creator_id = auth.uid());
grant select, delete, insert (event_id) on public.event_attendees to authenticated;
create policy read on public.event_attendees for select to authenticated using (not private.is_blocked(auth.uid(), user_id));
create policy enter on public.event_attendees for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.events e where e.id = event_id));
create policy leave on public.event_attendees for delete to authenticated using (user_id = auth.uid());

grant select on public.activity_cards, public.route_cards, public.community_cards, public.event_cards to authenticated;
grant execute on function
  public.sync_activity(jsonb), public.update_activity(uuid, text, text, public.visibility, timestamptz), public.set_hidden_radius(int),
  public.follow_user(uuid), public.respond_follow_request(uuid, boolean), public.get_profile(uuid), public.username_available(text),
  public.search_athletes(text, int, int), public.list_connections(uuid, text, int, int), public.send_message(uuid, text),
  public.list_conversations(), public.list_blocked(), public.my_track(uuid), public.get_feed(timestamptz, uuid, int), public.list_challenges(text, public.sport, uuid),
  public.challenge_rankings(uuid, int, int), public.leaderboard(text, text, timestamptz, timestamptz, public.sport, int, int),
  public.goal_progress(), public.progress_summary(timestamptz, timestamptz, public.sport),
  public.progress_series(text, timestamptz, timestamptz, public.sport), public.sport_distribution(timestamptz, timestamptz),
  public.personal_records(public.sport), public.create_route(text, text, public.sport, boolean, uuid, jsonb),
  public.discover_routes(float8, float8, float8, public.sport, float8, float8, int, int),
  public.discover_activities(float8, float8, float8, public.sport, int, int, int), public.export_my_data() to authenticated;

-- Files live under <user id>/... Photos are private and follow their activity's visibility.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('avatars', 'avatars', true, 2097152, array['image/jpeg', 'image/png']),
  ('activity-photos', 'activity-photos', false, 8388608, array['image/jpeg', 'image/png']);
create policy paceon_upload on storage.objects for insert to authenticated
  with check (bucket_id in ('avatars', 'activity-photos') and (storage.foldername(name))[1] = auth.uid()::text);
create policy paceon_remove on storage.objects for delete to authenticated
  using (bucket_id in ('avatars', 'activity-photos') and (storage.foldername(name))[1] = auth.uid()::text);
create policy paceon_read on storage.objects for select to authenticated
  using (bucket_id in ('avatars', 'activity-photos') and ((storage.foldername(name))[1] = auth.uid()::text
    or exists (select 1 from public.activity_photos p where p.path = name)));

alter publication supabase_realtime add table public.notifications, public.messages;
