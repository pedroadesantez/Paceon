# API

The app talks to Supabase directly: tables and views over PostgREST, functions under
`/rest/v1/rpc/`. Every request carries the user's token and passes row level security. A signed-out
request can read nothing. `max_rows` is 200, so page with `range` or `p_limit`/`p_offset`.

## Functions

| Function | Does | Notes |
|---|---|---|
| `sync_activity(payload)` | Saves a recording and computes all its statistics | Safe to repeat: same id returns the saved activity |
| `update_activity(...)` | Edits title, description, visibility | Reports a conflict if it changed since the caller read it |
| `my_track(p_activity)` | Exact points | Owner only, otherwise `[]` |
| `set_hidden_radius(p_radius)` | Changes hidden start/end distance and re-trims every activity | 0 to 1600 m |
| `get_feed`, `get_profile`, `search_athletes`, `list_connections` | Reading people and activities | Respect privacy and blocks |
| `follow_user`, `respond_follow_request`, `list_blocked` | Relationships | Private accounts get a request |
| `send_message`, `list_conversations` | Direct messages | Rate limited |
| `list_challenges`, `challenge_rankings`, `leaderboard` | Competition | Totals are queried, never stored |
| `progress_summary`, `progress_series`, `sport_distribution`, `personal_records`, `goal_progress` | Your analytics | Your data only |
| `create_route`, `discover_routes`, `discover_activities` | Routes and discovery | Public, trimmed routes only |
| `place_photo(path, lat, lng)` | Stores where your photo was taken | Your own photos only |
| `photo_places(activity)` | Map pins: path, lat, lng | Others never get places the route hides |
| `export_my_data()` | Everything held about you as JSON | |

The exact signatures are in `supabase/migrations`.

`sync_activity` payload: `{id, sport, title, description, visibility, started_ms, ended_ms,
duration_s, mocked, points: [[segment, time_ms, lat, lng, altitude|null, accuracy, speed|null], ...]}`

## Tables written directly

`profiles`, `user_settings`, `kudos`, `comments`, `followers` (delete), `blocked_users`,
`activity_photos`, `saved_routes`, `challenges`, `challenge_participants`, `goals`, `communities`,
`community_members`, `events`, `event_attendees`, `reports`, `notifications` (mark read, delete).
Column grants limit what can be set; policies limit whose rows. Nobody can insert into
`activities`, `notifications`, `user_achievements` or `messages`.

## Edge Function

`POST /functions/v1/delete-account` with `{"password": "..."}`. Removes files, then the user;
everything else cascades. Errors are `{"error": "message"}` with 401, 403 or 500.

## Storage

`avatars` is public. `activity-photos` is private: signed URLs, issued only to people who can see
the activity. Files live under `<user id>/`.
