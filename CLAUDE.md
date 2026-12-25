# Pocket

Pocket is a macOS menu-bar app (Swift package, macOS 14+, AppKit + SwiftUI). Its Ignis timer can be driven by other
programs through a local HTTP API. This file tells an agent how to integrate something with it, and what to keep true when
changing it.

Full context for every app, the shell, data, theming and the current branch state lives in the knowledge base:
start at [docs/kb/README.md](docs/kb/README.md) and [docs/kb/handoff.md](docs/kb/handoff.md).

## Integrating with the Ignis API

Ignis is Pocket's Pomodoro timer (called Aurelius until the 2026-11-19 elements rename, when Orario became Aqua, Kairos
became Ventus and Misura became Terra). Only the names people see changed: its code, app id (`pomodoro`),
HTTP routes, data folder (`Pomodoro/board.json`), UserDefaults keys and cloud record kinds still say `pomodoro` or `board`.

Base URL `http://127.0.0.1:8977`, loopback only, JSON in and out. Pocket must be running with the Ignis app enabled;
otherwise every Ignis route answers `409`. `GET /` lists the routes.

Who may call:
- Command-line tools, scripts and native apps (no `Origin` header) are allowed.
- Browser pages are allowed only from `http://localhost:*` or `http://127.0.0.1:*`. Any other origin gets `403`, by design;
  do not widen this, since any website could otherwise start or stop the user's timer.
- Send `X-Pocket-Source: <your-tool>` on every request so Pocket's logs name you.

| Route | Does |
| --- | --- |
| `GET /pomodoro` | Current state (below) |
| `POST /pomodoro/start` | Starts focus from idle, or resumes a paused phase. Body, all optional: `{"project": "Name", "focus": 40, "rest": 8, "long": 15, "hold": true}` |
| `POST /pomodoro/pause` | Pauses a running phase; no-op otherwise |
| `POST /pomodoro/resume` | Resumes a paused phase; no-op otherwise |
| `POST /pomodoro/stop` | Back to idle. The focus in progress is discarded, not logged |
| `GET /pomodoro/projects` | `{"projects": [{id, name, minutes, sessions}]}` |
| `GET /pomodoro/sessions?since=<ISO 8601>&project=<name>` | Finished focus sessions, newest first: `{id, ended, minutes, project}` |
| `GET /pomodoro/stats` | `{"today": {minutes, sessions}, "allTime": {minutes, sessions}, "sessionMinutes": 25}` |

State from `GET /pomodoro` (every POST returns it too):

```json
{"phase": "focus", "running": true, "remaining": 2400, "endsAt": 1794813008945,
 "focusMinutes": 40, "breakMinutes": 8, "longMinutes": 8, "customPlan": true,
 "cycle": 3, "project": "Quant Question Bank"}
```

- `phase` is `idle`, `focus`, `rest` or `long`. `remaining` is in seconds; `endsAt` is epoch milliseconds and exists only while running.
- `cycle` goes up by one each time a focus phase begins. Watch it to tell "a new focus started" apart from "still the same one".

Rules that matter:
- **Durations.** `focus` 1–240, `rest` 1–90, `long` 1–120, all whole minutes. Anything else gets `400` with a message.
  Durations you leave out fall back to the user's settings, except that `long` falls back to `rest` when `rest` is given.
- **Custom durations apply only when starting from idle.** They hold until the run is stopped and are then forgotten, so they
  never touch the user's own settings. If the timer is already running, `start` keeps the current plan; check `customPlan`
  and the minutes in the response.
- **Projects.** `project` is matched to a board project by name, case-insensitively, and created when its first session is logged. A finished focus
  is logged under it; without one it lands in Unassigned. Setting `project` on a running timer re-labels the current run.
- **Declared sessions.** Sessions the user logs by hand (time worked away from the laptop) carry `"declared": true` and an
  optional `started` in `board.json`; they count like any other session.
- **Session units.** A "session" is 25 focused minutes, so a 40-minute focus counts as 1.6. Report counts the way
  `/pomodoro/stats` does, rounded to one decimal.
- **Breaks.** Pocket moves to the break and back to focus on its own; you cannot skip phases through the API. Show your own
  break screen while `phase` is `rest` or `long`.
- **Hold after break.** With `"hold": true` on a start from idle, each break ends with focus paused at full length and
  `waiting: true` instead of starting on its own; `cycle` has already gone up. `POST /pomodoro/resume` (or Start in the
  menu bar) begins it. Like custom durations, `hold` lasts until the run is stopped.

### Pattern: tie your app's work to a focus session

1. `POST /pomodoro/start` with your project and durations, and keep the returned `cycle`.
2. Poll `GET /pomodoro` once a second, and again on `visibilitychange` for web pages. Show `remaining`, or count down from `endsAt`.
3. When `phase` turns to `rest` or `long`, the focus finished and has been logged; block work until it changes back.
4. When `phase` is `focus` and `cycle` is higher than the one you kept, a new session began; load the next batch of work.
5. When `phase` is `idle`, the user stopped the timer from the menu bar; leave your session mode.
6. If a request fails because Pocket isn't running, say so in your UI and keep working without the timer; don't retry in a tight loop.

Reference integration: Preparo, the exam practice app at `~/Desktop/workspace/personal/preparo/app/app.js` (search `POCKET`) starts
40/8 sessions under "Quant Question Bank" and loads 22 questions per focus.

## Downloader API

`POST /downloader` with `{"url": "<http, https, ftp or magnet link>"}` hands a link to the Downloader app (aria2, saves to
`~/Downloads`) and answers `202`; `GET /downloader` returns `{downloads: [{id, name, status, total, done, speed, error,
path}], percent, problem}`. `409` when the Downloader app isn't enabled. Details: [docs/kb/apps/downloader.md](docs/kb/apps/downloader.md).

## Backups: setting up and restoring data

Pocket's data is six JSON files under `~/Library/Application Support/Pocket` (`$ROOT` below): `Pomodoro/board.json`
(projects and sessions), `todos.json`, `schedule.json` (Aqua routines and check-offs), `calendar.json` (Calendar
events), `runner.json` (the Ventus journal) and `calorie.json` (the Terra log). Everything else there can be rebuilt. Where copies live:

| Copy | Location |
| --- | --- |
| Daily snapshots | `$ROOT/Backups/board/board-YYYY-MM-DD.json`, `$ROOT/Backups/todos/todos-YYYY-MM-DD.json`, `$ROOT/Backups/schedule/schedule-YYYY-MM-DD.json`, `$ROOT/Backups/calendar/calendar-YYYY-MM-DD.json` |
| Kept-aside and broken files | `board-before-restore-*.json` in the same folder (`schedule-before-delete-*`, `-before-merge-*`, `-before-restore-*` for the schedule); `calendar-before-merge-*` for the calendar; unreadable originals as `$ROOT/Pomodoro/board.broken-*.json`, `$ROOT/schedule.broken-*.json` or `$ROOT/calendar.broken-*.json` |
| Git repo (optional) | `board.json`, `todos.json`, `schedule.json` and `calendar.json` at the root of the private repo in `pocket.backup.repo`, cloned to `$ROOT/DataRepo` |
| Mirror folder (optional) | `pocket.backup.folder`, or `My Drive/Pocket Backups/<name>/` when Google Drive for Desktop is installed |

The owner's data repo is the private `Gaone1906/pocket-data`, synced with the `gh` account `Gaone1906`. Never put data in
the Pocket code repo; it is public.

### Moving to another Mac (the owner, or anyone restoring their own data)

Sync will not overwrite the repo with less: if the repo holds sessions, to-dos or schedule check-offs/routines this Mac
has never seen, it holds that file back, and board settings → Backup says "GitHub has N sessions this Mac doesn't" with **Bring them in** (merge by id,
keeping everything local; the current board is kept aside first) and **Keep this Mac's** (overwrite, after a confirm).
"Seen" means present locally or pushed from this Mac before, tracked by id in `$ROOT/sync-state.json`, so deleting a
session here still syncs normally. So on a new Mac the shortest path is: install, run step 5, open Pocket, press
**Bring them in**. The manual steps below are for when you'd rather put the files in place yourself.

1. Install Pocket (`scripts/install.sh`), then quit it from the menu-bar icon's right-click menu.
2. Get the data: `gh auth login`, then `gh repo clone <owner>/pocket-data /tmp/pocket-data`. Without git, download the
   newest `board-*.json`, `todos-*.json` and `schedule-*.json` from the Drive folder (`board/`, `todos/`, `schedule/`).
3. Put it in place:
   ```bash
   mkdir -p ~/Library/Application\ Support/Pocket/Pomodoro
   cp /tmp/pocket-data/board.json ~/Library/Application\ Support/Pocket/Pomodoro/board.json
   cp /tmp/pocket-data/todos.json ~/Library/Application\ Support/Pocket/todos.json
   cp /tmp/pocket-data/schedule.json ~/Library/Application\ Support/Pocket/schedule.json
   cp /tmp/pocket-data/calendar.json ~/Library/Application\ Support/Pocket/calendar.json
   ```
4. Check it parses: `python3 -m json.tool < ~/Library/Application\ Support/Pocket/Pomodoro/board.json | head`.
5. Only now turn on sync:
   ```bash
   defaults write com.pranav.pocket pocket.backup.repo https://github.com/<owner>/pocket-data.git
   defaults write com.pranav.pocket pocket.backup.githubUser <gh login>
   ```
6. Open Pocket. `~/Library/Logs/pocket.log` should show `pocket vault started ... repo=<url>` and, within about two
   minutes, `pocket vault synced ... sessions=<n>` or `sync unchanged`. Compare `n` with the session count in the repo.

### Setting up backups for a new user

1. They create their own **private** repo with one commit (e.g. a README), so it can be cloned:
   `gh repo create <login>/pocket-data --private --add-readme`.
2. They run step 5 above with their repo and login. Pocket clones it into `$ROOT/DataRepo` on its own.
3. For Drive, they install Google Drive for Desktop; no setting needed. For any other folder (iCloud, Dropbox):
   `defaults write com.pranav.pocket pocket.backup.folder "~/Library/Mobile Documents/com~apple~CloudDocs/Pocket Backups"`.
4. Snapshots need no setup and start with the first launch.

### Restoring on the same Mac

- From a daily snapshot: board settings → Backup → Restore…, pick a day. The current board is kept aside first.
- From a schedule snapshot: Aqua's expanded window → settings sidebar → Backup → Restore…; the current schedule is kept aside first.
- By hand, or for to-dos (no restore menu): quit Pocket, copy the snapshot over `board.json`, `todos.json` or
  `schedule.json` (from `$ROOT/Backups/schedule/`, or `schedule.json` in the repo), reopen.
- From an older git version: `git -C "$ROOT/DataRepo" log --oneline -- board.json`, then
  `git -C "$ROOT/DataRepo" show <sha>:board.json > /tmp/board.json`, check it, and copy it in with Pocket quit.

### Troubleshooting sync

- Settings → Backup shows the last error, and the log has the detail: `grep "pocket vault" ~/Library/Logs/pocket.log | tail`.
- `git clone failed` / `push failed`: check `gh auth status` has the login in `pocket.backup.githubUser` and that it can
  write to the repo. Sync never prompts; it uses `gh auth token -u <login>` with `GIT_TERMINAL_PROMPT=0`.
- `pull failed` usually means two Macs pushed at once. Fix it in `$ROOT/DataRepo` (`git pull --rebase`, keep the copy with
  more sessions), or delete `$ROOT/DataRepo` and Pocket will clone it again.
- "GitHub has N … this Mac doesn't": another Mac (or an older install) pushed data this one lacks. Use the buttons
  described above; the log line `pocket vault sync held name=<board|todos|schedule|calendar> unseen=<n>` gives the counts.
- To turn sync off: `defaults delete com.pranav.pocket pocket.backup.repo`.

## Cloud sync and the web app

Ignis and Aqua (Schedule) reach every device through a Supabase table (`cloud/schema.sql`, one row per item,
open to the app's anon key, no sign-in), synced by `Sources/Pocket/CloudSync.swift` on the Mac and by the installable web app in `web/`
everywhere else. The main web app shows only the Hair routine; `web/aqua/` has all of Aqua, `web/ignis/` a view-only Ignis (no timer), `web/ventus/` the Ventus runner, `web/terra/` Terra and `web/fabula/` Fabula (friend Match pages at `web/fabula/match.html`; `web/ortus/` redirects there) and `web/momoflix/` MomoFlix, Momo's own Fabula. To-do, Calendar and Matinee stay
Mac-only. Setup, the record
kinds and the sync rules are in [docs/kb/cloud-sync.md](docs/kb/cloud-sync.md); the five web apps side by side are in
[docs/kb/web-pages.md](docs/kb/web-pages.md). Rules to keep true:
- To sync another vault file, give it a `CloudDocument.all` row and its store an `adopt(_:)` registered with `CloudSync.shared.register`.
- Never push deletes for a file that is missing, unreadable or suddenly empty; the delete guard in `sync()` stays.
- Test against `web/dev/server.mjs`, never the real project. There is no sign-in; the setup link (URL and anon key) is the only key, so never commit it.
- Mac routes: `GET /cloud`, `POST /cloud/connect {link}`, `POST /cloud/sync`, `POST /cloud/disconnect`.

## Aqua app (formerly Orario, and before that Schedule)

A weekly routine tracker (`⌥3`); its code, app id and data file still use `schedule`. Data model in `Sources/Pocket/ScheduleModel.swift` (`ScheduleStore.shared`, saved to
`$ROOT/schedule.json` through `DataVault` as `schedule`):
- `routines`: each has a name, a hue, a start day, notes, and a `plan` keyed `"<weekday>-<morning|night>"` (Calendar
  weekdays, 1 = Sunday), so 7 × 2 cells, each its own ordered list of steps (`title`, `tip`). Weeks repeat; there are no
  other repeat rules. A routine may also have `ends` (last day, inclusive) and `dated`, keyed `"<yyyy-MM-dd>-<morning|night>"`,
  whose lists replace that day's weekly cell; this is how fixed-length programs like the 21-day Fitness routine are stored.
  The editor changes only the weekly `plan`.
- `checks`: one per ticked step per day, with the deterministic id `routine|day|slot|step` (UUIDs and a `yyyy-MM-dd` day),
  so merging two copies is a union by id. Sync counts both check ids and routine ids as "seen".
- The day rolls over at 4am (`dayFrom`), so a 1am night routine still counts for the day before; the night slot starts at
  `nightFrom` (default 16:00, set in the Aqua settings). History starts 19 Nov 2026 (`ScheduleStore.startDay`).

Views: `ScheduleApp.swift` (the dropdown: today's morning/night checklist with tips), `ScheduleBoard.swift` (the expanded
window: Schedule and Calendar views, routine filter, settings sidebar with backups), `ScheduleEditor.swift` (the
"Change the schedule" weekly editor overlay). Views call the store's editing methods; the store does the logging.

## Calendar app

Pocket's own calendar (`⌥D`). It no longer reads macOS Calendar (no EventKit, no Calendars permission). Data model in
`Sources/Pocket/CalendarModel.swift` (`CalendarStore.shared`, saved to `$ROOT/calendar.json` through `DataVault` as
`calendar`, shaped `{"events": [...]}`):
- Each event has `id` (UUID), `title`, `start`, `end` (ISO 8601), `allDay`, `hue` (theme tint index), `location`,
  `notes`, `alert` (minutes before start, absent for none), `repeats` (`never`, `daily`, `weekdays`, `weekly`, `monthly`,
  `yearly`), optional `until` (last day, inclusive), `created` and `updated`. All-day events start at local midnight and
  end at the midnight after their last day. Missing fields decode to defaults.
- Merging another copy is a union by id where the newer `updated` wins. Sync counts event ids as "seen".
- The store reads and writes only through the `CalendarPersistence` protocol (`CalendarVaultPersistence` today), so a
  different backend can replace the vault file without touching views.
- Alerts are local notifications scheduled by `CalendarAlerts` for the next 14 days (at most 48, ids prefixed
  `pocket.calendar.`), rebuilt on every change, at launch, when the day changes and every 6 hours. All-day alerts fire at
  9 AM on the day, or 9 AM the day before. Clicking one opens the Calendar dropdown. Disabling Calendar clears them.

Views: `CalendarApp.swift` (the dropdown: month grid with colour dots and the selected day's agenda),
`CalendarBoard.swift` (the expanded window: Month and Week views, Up next sidebar, default alert), `CalendarEditor.swift`
(the add/edit card). Double-click a day or an hour to add an event; click an event to edit it. Everything draws with the
shared `Board` theme tokens; there is no theme picker inside Calendar.

## Ventus app

Runs today's Fitness step by step (`⌥2`); its code, app id, data file and record kind say `runner`. Details in
[docs/kb/apps/kairos.md](docs/kb/apps/kairos.md). Rules to keep true:
- Code holds only templates. Every workout number, move name, timer, cue and line lives in the `run` object on each Aqua
  step in the database, so a routine change is a data change. Never hard-code them.
- Only Fitness routines show (a step with `run.type` moves, intervals, rounds or log). Mindfulness and the journal pages
  belong to Zenda.
- No dropdown: the menu-bar icon opens the window (`KairosApp` overrides `toggle`/`show`); the right-click menu and the
  countdown title stay. The window has a rail with Today, Scheduled, Start and Review.
- `ScheduleStep.run` is loose JSON (`Loose`) and must round-trip untouched; the Aqua editor never touches it.
- Finishing a step of a scheduled session ticks Aqua through `ScheduleStore.shared.set(_:done:)` on the Mac and a
  `schedule.check` record on the web, never anything Ventus-specific. Ad-hoc runs (another day, one step) never tick.
- `$ROOT/runner.json` (`{"entries": [...]}`) through `DataVault` as `runner`, synced as `runner.entry`, holds runs, feel,
  projects (`project|<routineId>`, tag `project`) and workouts (`workout|<uuid>`, tag `workout`). Never list `project`
  or `workout` entries as writing.
- The web app is `web/ventus/`; keep `web/ventus/plan.js` and `KairosPlan`, and `web/ventus/projects.js` and
  `KairosFit`/`VentusProject` (`KairosModel.swift`), giving the same beats, day status and streaks.

## Terra app

Calorie tracker (`⌥4`); its app id, data file and record kinds say `calorie`. Details in
[docs/kb/apps/misura.md](docs/kb/apps/misura.md). Rules to keep true:
- Every personal number (birth date, height, weights, goal, dates, lowest budget, Watch share) lives in the plan in
  `$ROOT/calorie.json` (`{"plan", "entries", "weights"}`, `DataVault` name `calorie`), never in code.
- Synced as `calorie.settings` (id `book`), `calorie.entry` and `calorie.weight` (id is the day). Merge is a union by id,
  newer `updated` wins.
- Keep `MisuraMath` (`MisuraModel.swift`) and `web/terra/plan.js` giving the same numbers.
- Over the daily limit is red, under is green; eaten is orange, workout and BMR are green.

## Luna app

Sleep tracker (`⌥5`); its app id, data file and record kinds say `sleep`. Details in
[docs/kb/apps/luna.md](docs/kb/apps/luna.md), the Shortcut in [docs/kb/apps/luna-shortcut.md](docs/kb/apps/luna-shortcut.md). Rules to keep true:
- Sleep data comes only from the iPhone's Luna Sync Shortcut as `sleep.sample` rows; neither app writes samples.
- Every target (bed, wake, hours, deep, REM, tolerance) lives in `sleep.settings` (id `book`), never in code.
- Keep `LunaMath` (`LunaModel.swift`) and `web/luna/sleep.js` giving the same nights, scores and comments.
- `$ROOT/sleep.json` (`{"samples", "settings"}`, `DataVault` name `sleep`); samples carry their cloud id only locally (`detachedId`).

## Zenda app

The mindfulness side of Ventus (`⌥6`, app id `zenda`): box breathing, visualize, affirm, journal and body scan, plus
projects. Details in [docs/kb/apps/zenda.md](docs/kb/apps/zenda.md). Rules to keep true:
- A routine is Zenda's when its guided steps are mindfulness types (`box`, `say`, `write`, or `timed` with `reads` or
  `quiet`) and it has no fitness types (`moves`, `intervals`, `rounds`, `log`). `ZendaRoutines.owns` (Swift) and
  `isMindful` (`web/ventus/plan.js`) must agree; Ventus hides those routines. Never hard-code routine names.
- Sessions run on the Ventus engine (`KairosPlan`, `KairosRunner.zenda` with its own state key `zenda.run`,
  `web/ventus/plan.js`), tick Aqua the same way and journal into `runner.entry`. Zenda's books ignore the tags `project`,
  `workout` and `run`.
- Projects are data: `$ROOT/zenda.json` (`{"projects": [...]}`, `DataVault` name `zenda`), synced as `zenda.project`.
  Never seed them in code.

## Fabula app (formerly Ortus)

Movie, show and anime recommender (`⌥7`, app id `ortus`): Recommend (swipe), Watchlist, Log, Refiner, AI Mode, and Match with friends on the web. Anime comes only from MyAnimeList (`fabula-anime`, secret `MAL_CLIENT_ID`). Its app id,
data file and record kinds still say `ortus`. Details in [docs/kb/apps/fabula.md](docs/kb/apps/fabula.md). Rules to keep true:
- The film catalogue lives only in the `movies` table, filled by the `fabula-tmdb` edge function. Never hard-code films.
- Personal data is `ortus.log`, `ortus.swipe` and `ortus.unseen` records, id = TMDB id (`ortus.taste` id `book` is server-written). Both apps write them; merge by id, newer `updated` wins.
- Recommendations come only from `rpc/fabula_deck`, so the Mac and the web always agree. Change the scorer in
  `cloud/fabula.sql` and apply it to the database; never re-implement it in an app.
- The TMDB token is the `TMDB_TOKEN` edge-function secret and the Anthropic key is `ANT_KEY`; neither lives anywhere else. Friend Match links never carry the anon key: friends
  reach the locked `match_*` tables only through `fabula-match`.
- Keep the UI free of instructional or hint text (the owner's rule).
- MomoFlix (`web/momoflix/`) is a web-only second Fabula for Harshi ("Momo") that reuses the `web/fabula/` code; only its
  `profile.js` (`window.FABULA_PROFILE`), `momo.css`, icons and service worker are its own. Spell it "MomoFlix" and never use
  Netflix-style red N branding.
- Never mix profiles: each person's records carry their own `user_id` and their own kind prefix (Pranav `ortus.*` under the
  zero uuid, Momo `momo.*` under `6d6f6d6f-0000-4000-8000-000000000001`), and every pull, RPC and edge-function call names
  the person. The Mac app pulls by kind, so it never sees `momo.*`.
- A new person gets a row in `fabula_user` and `fabula_prefix` (`cloud/fabula.sql`) and a folder with its own `profile.js`;
  never fork the app code.
- MomoFlix's guided refiner is data: the `momo.guide` record id `list` holds each language's 10 seed films and its count (40); every
  later batch of 10 comes from `rpc/fabula_guide`, which adapts to her ratings. Change seeds with a db edit and the picker in
  `cloud/fabula.sql`, never in app code.

## Rollin app

New WhatsApp messages and codes as menu-bar bubbles, on the Experimental shelf; details in [docs/kb/apps/rollin.md](docs/kb/apps/rollin.md). Rules to keep true:
- New feeds get a `RollinFeed.all` row and a `RollinStore.shared.push` call where the event arrives; the dropdown lists them on its own.
- Never log message text; log the feed, lengths and queue only.
- Codes stay at the left end and messages at the right end; `RollinBar.spots` is the only layout, used for both drawing and clicks.
- The card's conversation comes from WhatsApp's own page (`WhatsAppRecall.swift`), read-only: never open a chat, mark it read or send from there. Match the
  chat only by the id in the notification's tag, never by "contains" or by name, so one person's messages can't show under another.
- Nothing is cleared by time: messages go with Dismiss, a code goes when clicked (it is copied). The message icon stays while WhatsApp is on in Rollin.
- At most two people sit in the bar, by first name; a sender with no name (a bare number) never does. Everyone else is behind the icon.

## WARP toggle

Turns Cloudflare WARP on or off through its own `warp-cli`; details in [docs/kb/apps/warp.md](docs/kb/apps/warp.md). Rules to keep true:
- It shows only while Cloudflare's app is installed (`AppSpec.needs`, `Layout.syncAvailability()`); setup offers the install otherwise.
- Never install a package that `spctl` doesn't attribute to Cloudflare, and never accept Cloudflare's terms for the user.

## Sol formula cards (web only)

A swipe deck for revising exam formulas at `web/sol/`; details in [docs/kb/apps/sol.md](docs/kb/apps/sol.md). Rules to keep true:
- Cards are `sol.card` records in the shared table; `web/sol/cards.js` is a bundled fallback that table rows override by id. Never hard-code card text elsewhere.
- Progress is one `sol.mark` record per card (`box`, `due`, `mastered`). Swipe left = confident, right = not yet, hold = Mastered.

## Changing Pocket itself

- Routes live in `Sources/Pocket/PocketServer.swift`, `route(_:)`. Add new routes to the `routes` table, which `GET /` serves,
  and to the table above.
- Timer behaviour lives in `Sources/Pocket/PomodoroApp.swift` (`remoteStart`, `remotePause`, `remoteResume`, `remoteStop`,
  `remoteState`). Sessions and projects are in `PomodoroBoardStore`, `Sources/Pocket/PomodoroBoard.swift`, saved to
  `~/Library/Application Support/Pocket/Pomodoro/board.json`.
- Never run tests against real data. Set `POCKET_DATA_DIR` to a scratch folder first (in a harness, `setenv` before
  anything touches `PocketData`). That moves the vault files, snapshots and the repo clone, but not the mirror folder,
  Scratchpad, the log or UserDefaults (so not `pocket.backup.repo`); see `docs/kb/operations.md` before a scratch run.
- `DataVault` (`Sources/Pocket/DataVault.swift`) owns safety: a dated snapshot on every save (30 days plus one per month),
  quarantine and recovery on unreadable loads, keep-aside before restore, an optional mirror folder, and git sync to
  `pocket.backup.repo`. Any new persisted file must load through the same guard and snapshot on save, and gets one row in
  `VaultFile.all` (name, source path, the noun for "GitHub has N …"); `DataVault.ids(in:name:)` says which ids count as
  "seen" for it.
- Validate input in the server and answer `400` with a readable message; never crash on a body.
- Log every remote action with the `note(...)` helper, including the source, project and the values that shaped the outcome.
- No comments in code.
- Build with `swift build`. Install and relaunch with `scripts/install.sh`. Then check routes with `curl`.
- Themes live in `Sources/Pocket/BoardTheme.swift`: `pastel(...)` for light themes and `dusk(..., ground:, glow:)` for
  dark ones (a deep tinted ground with a pastel glow). The Pocket theme covers the dropdown, Settings and most native
  apps; Aqua, Ignis, Ventus and Terra have their own colour (`AppThemeStore`, defaults Sky, Ember, Umber and Sage like their
  web apps) that tints their windows. Menu-bar icons and shelf tiles are not tinted: every app's glyph uses the normal
  label colour, and the six element glyphs (Ignis fire, Ventus wind, Aqua water, Terra leaf, Luna moon, Sol sun) are
  bold rounded strokes on a 24-unit grid. Both are picked only in Pocket Settings → Appearance
  (`SettingsWindow.swift`); see `docs/kb/theme.md`. Theme ids are persisted, so never rename one.
