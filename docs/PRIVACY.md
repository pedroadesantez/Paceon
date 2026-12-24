# Privacy and safety

This describes how Paceon behaves. It is not legal advice.

| Data | Who can see it |
|---|---|
| Email | You |
| Exact GPS points and full route | You |
| Route with hidden start and end, statistics, photos | Whoever the activity's visibility allows |
| Where a photo was taken during an activity | You. Others who can see the activity get the pin only beside the visible route, never inside the hidden start and end |
| Name, username, photo | Any signed-in person you have not blocked |
| Messages | The two people in the conversation. They are not end-to-end encrypted |
| Settings, goals, blocked list, reports | You (reports: also whoever runs the database) |

- The first and last 200 m of every route are hidden by default. The hidden circle is not centred
  on the start, and stays the same for repeated activities, so it cannot be averaged out.
- Turning on "private account" or blocking someone takes effect at once, in the database.
- The phone keeps recordings in the app's private storage, excluded from Android backup. The
  session is in the system keystore. Nothing about location is written to logs.
- "Delete account" removes the user, files and rows. Database backups expire on Supabase's schedule.

## Kenya Data Protection Act, 2019: for a lawyer to confirm

- **Registration** with the ODPC. Small organisations may be exempt (sources give under KES 5
  million turnover *and* fewer than 10 staff).
  ([ODPC guidance](https://www.odpc.go.ke/wp-content/uploads/2024/02/ODPC-Guidance-Note-on-Registration-of-Data-Controllers-and-Data-Processors.pdf),
  [regulations](https://new.kenyalaw.org/akn/ke/act/ln/2021/265/eng@2022-12-31))
- **Impact assessment**: location tracking at scale probably needs one.
- **Transfers abroad**: Supabase stores data outside Kenya; the policy must say where and on what basis.
- **Breaches**: agree in advance who notifies the Commissioner and users, and within what deadline.
- **Children**: decide a minimum age. The app does not ask for one today.
- **Rights**: access and portability (Export your data), correction (edit), erasure (Delete account).

## Handling reports

There is no moderator app. Read reports in the Supabase SQL editor:

    select * from reports order by created_at desc;

Delete the offending row there, or remove an account under Authentication > Users. App stores
expect reports of user content to be handled promptly.
