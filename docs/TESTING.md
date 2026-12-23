# Testing

| What | Command | Needs |
|---|---|---|
| Schema, policies, privacy, statistics | `cd supabase/tests && npm ci && node build-snapshot.mjs && node --test --test-concurrency=4` | Node |
| GPS engine, recorder, sync, screens | `cd app && flutter test` | Flutter |
| The app's own code against a live API | `flutter test --dart-define=API=http://127.0.0.1:54321` | `npm start` in `supabase/local` |
| The installed app on an emulator | `python tool/device.py journey`, then `offline` | emulator, debug app, local backend |

The API tests are skipped, and say so, when `API` is not set.

`app/test/fixtures/track.json` is read by both the database tests and the Dart tests. It proves the
phone and the server report the same distance, climb, speed and splits for one track.

## Where each required scenario is tested

| Scenario | Database | App against live API | Device |
|---|---|---|---|
| Register, verify, log in, log out, reset password | | `sessions` | `journey` (register) |
| Create a profile | `privacy` | `profile and settings` | `journey` |
| Start, pause, resume, finish | | `recorder_test` (no API) | `journey` |
| Save GPS data, view the route | `sync` | `record, upload, read back` | `journey` |
| Record offline, recover, sync later | | `sync_test` (no API) | `offline` |
| Follow, kudos, comment | `social` | `follow, feed paging` | |
| Join a challenge, leaderboards | `progress` | `challenges, leaderboards` | |
| Change privacy, delete an activity | `privacy`, `sync` | `record, upload, read back` | |
| Refuse unauthorised access | `privacy` | throughout | |

`python tool/seed.py EMAIL` fills the local backend with athletes and history, and `tool/device.py tour`
and `more` photograph the main screens. The seeding tool only talks to localhost.

## Last run: 23 December 2026

| | Result |
|---|---|
| Database, policies, statistics | 45 passed, 0 failed |
| App, including 9 tests against a live API | 54 passed, 0 failed |
| `dart analyze` | no issues |
| Device journey, debug and release builds (Android 15 emulator) | passed |
| Device social and account run (`tool/device.py social EMAIL`, after `journey` and `seed.py`), debug build: kudos, comment, join a community, units, sign out, wrong password, sign in, delete account | passed |
| Device offline, process killed, recovered, synced (debug build) | passed |

The release build was tested before the last change, which gave the tabs, Record, recording controls
and kudos their screen reader actions. Build and check it again before publishing.

## Not tested

- **TalkBack itself.** A test activates the five main tabs through the accessibility tree; nobody has used
  the app with a screen reader switched on.
- **A real phone, outdoors.** GPS positions were injected into the emulator. Long recordings,
  battery use and vendors that stop background apps are unproven.
- **iOS.** Never built or run. It needs a Mac.
- **A hosted Supabase project.** Real email delivery, live updates (Realtime), the storage service
  and the deployed `delete-account` function. Its deletion logic is tested; its HTTP wrapper is not.
- **PostgreSQL 17.** Tests run on PGlite (PostgreSQL 19). Hosted Supabase uses 17.
- **Taking or choosing photos on a device.** Upload and access rules are tested through the API.
- **Load.** Nothing has been measured with many users.
- **The CI workflow.** It has not run, because nothing has been pushed.
