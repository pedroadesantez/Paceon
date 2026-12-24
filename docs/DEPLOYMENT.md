# Deployment

## 1. Supabase

1. Create a project at supabase.com. Pick the region nearest your users.
2. Install the CLI, then from the repository root:

        supabase login
        supabase link --project-ref YOUR-REF
        supabase db push --remote
        supabase config push
        supabase functions deploy delete-account --use-api

3. **Set up SMTP before inviting anyone** (Authentication > SMTP). The built-in sender allows
   about 2 emails an hour and only delivers to members of your Supabase organisation, so
   registration will not work for the public without it.

   On the Free plan, `supabase config push` also refuses Paceon's email templates until SMTP is set.
   Until then Supabase sends its own email, which has a link and no code. The link confirms the account
   and then opens a page that does not load; go back to the app and sign in with the password.
   Password reset needs the code, so it does not work yet. After setting SMTP, run
   `supabase config push` again and check that the email shows a code.
   ([Supabase: custom SMTP](https://supabase.com/docs/guides/auth/auth-smtp),
   [rate limits](https://supabase.com/docs/guides/auth/rate-limits))
4. Check that the email templates show the 6-digit code (`{{ .Token }}`).
5. Run Database > Advisors and resolve anything it reports.

The app needs only the project URL and the **publishable** key. Never put the secret or
service-role key in the app; the Edge Function receives it from Supabase.

## 2. App configuration

Copy `app/env/example.json` to `app/env/prod.json` (ignored by Git) and fill it in.

## 3. Android

1. The application id is `app.paceon` in `app/android/app/build.gradle.kts`. It can never change
   after the first store upload. Change it now if you do not control that name.
2. Create an upload key and keep a backup outside the project:

        keytool -genkey -v -keystore paceon-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias paceon

3. Copy `app/android/key.properties.example` to `key.properties` and fill it in.
4. `flutter build appbundle --release --dart-define-from-file=env/prod.json`

Without `key.properties` the release is unsigned on purpose.

`invalid source release: 21` means Gradle is using an older JDK. A line
`org.gradle.java.home=...` in your personal `~/.gradle/gradle.properties` overrides `JAVA_HOME`.
Change it, or override it for one build: `GRADLE_OPTS=-Dorg.gradle.java.home=<path to JDK 21>`.

Play Console asks for: a declaration for the *location* foreground service and one for precise
location, a data safety form, a privacy policy URL, and a web page where people can request
account deletion. ([Play: permissions declarations](https://support.google.com/googleplay/android-developer/answer/9799150))
Paceon does not request background location: recording starts while the app is open and continues
in a visible foreground service.

## 4. iOS

Needs a Mac with Xcode and an Apple Developer account. Open `app/ios/Runner.xcworkspace`, choose
your team, confirm the bundle id `app.paceon`, then
`flutter build ipa --release --dart-define-from-file=env/prod.json`.
Explain in App Review notes that background location is used only while recording.

## What it costs

| Service | Free | When you pay |
|---|---|---|
| Supabase | 500 MB database, 1 GB files, 5 GB egress, 50,000 monthly users. Paused after a week without use | Pro, from about $25 a month: no pausing. ([pricing](https://supabase.com/pricing)) |
| SMTP provider | Several have small free plans | By volume |
| OpenFreeMap tiles | Free, no key, no uptime guarantee | Self-host, or change `MAP_STYLE_*` to a paid provider |
| Esri satellite imagery | The public address needs no key, but Esri does not clearly allow it in released apps | **Before release:** get an ArcGIS Location Platform key (about 2 million free tiles a month), put its address in `app/tool/map_styles.py` and run it |
| Terrain Tiles on AWS (hill shading) | Free public dataset, no key, no uptime guarantee | Self-host, or change `MAP_STYLE_TERRAIN` |
| Google Play | | One-time registration fee |
| Apple Developer | | Yearly fee |

Prices were looked up in December 2026; check them before you rely on them. GPS points fill the
free database first. Measure `activity_gps_points` with real use and plan the upgrade from that.

## Not included, and why

- **Push notifications** need your Firebase and Apple keys. Notifications are in-app.
- **Weather**: free sources we looked at do not allow commercial use.
- **Path-snapping when drawing routes** needs a routing server (Valhalla or OSRM, self-hosted).
- **Web links to activities** need a website and domain. Sharing sends text or a GPX file.

## Checklist

- [ ] `supabase db push --remote` ran cleanly and the advisors are clear
- [ ] SMTP works: register with an address outside your organisation
- [ ] Password reset and account deletion tried on the hosted project
- [ ] Two real accounts: a private activity is invisible to the other one
- [ ] A 60-minute outdoor recording with the screen off, on at least one Samsung and one Tecno, Infinix or Xiaomi
- [ ] The same on an iPhone
- [ ] Privacy policy and account-deletion pages online
- [ ] Someone is responsible for reading reports (see PRIVACY.md)
- [ ] Backups: the free plan has none you can restore yourself, so upgrade or schedule `supabase db dump`
- [ ] Signing key backed up in two places
