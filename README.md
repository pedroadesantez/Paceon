# Paceon

Record runs, walks, rides and hikes with GPS, on or offline, and share them with the people you
move with. Flutter app for Android and iOS; Supabase (PostgreSQL + PostGIS) backend.

## Run it

You need Flutter 3.50+ and Node 22.18+. Android builds also need JDK 21 or newer (the map plugin requires it)
and Android SDK 37.

**On a computer without Docker (Windows)** a small local backend is included. It runs real
PostgreSQL, PostGIS, row level security and PostgREST. Sign-in email is simulated: every code is
`123456`. Data is lost when it stops. It needs `libpq.dll`, which any PostgreSQL install provides.

    cd supabase/local && npm install && npm start
    cd app && flutter run --dart-define-from-file=env/local-emulator.json   # Android emulator

**With Docker**, use the Supabase CLI: `supabase start`, then put its URL and publishable key in a
copy of `app/env/example.json`.

**With a hosted project**, follow [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

## Test it

See [docs/TESTING.md](docs/TESTING.md) for every command, and for what has not been tested.

## Documents

| | |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | layout, decisions, platform limits |
| [API](docs/API.md) | tables, functions, errors |
| [Deployment](docs/DEPLOYMENT.md) | Supabase, Android, iOS, costs, checklist |
| [Privacy](docs/PRIVACY.md) | what is stored, who can see it, Kenyan law, moderation |
| [Design system](docs/DESIGN_SYSTEM.md) | colour, type, motion, charts |

Map data © OpenStreetMap contributors (ODbL), tiles by OpenFreeMap. Satellite imagery: Esri, Vantor, Earthstar Geographics, and the GIS User
Community. Elevation: Mapzen Terrain Tiles on AWS. Fonts: Barlow (OFL).
