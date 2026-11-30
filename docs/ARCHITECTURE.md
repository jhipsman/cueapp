# How Cue is put together

What each part is for, what Cue can't do without, and where the redesign
stands. For the look, see [DESIGN.md](DESIGN.md); for movement,
[motion-rulebook.md](motion-rulebook.md).

## The goal, and what it needs

**Browse anything, press Play, and it streams; Live TV beside it; on the
TV, the phone and the web.** Everything Cue must keep serves that:

| Part | Where | Why it's essential |
|---|---|---|
| Playing anything | `internal/api/play*.go`, `internal/stremio`, `internal/premiumize`, `internal/archiveorg`, `internal/youtube` | Finds a version, tries the next by itself when one fails, converts what a browser can't open. Cue's reason to exist. |
| The watch catalog | `internal/api/watch*.go`, `browse.go`, `top10.go`, `internal/watch`, `internal/metadata` | Home's rows, title pages, profiles, progress, My List. The server decides what's on Home, so every app shows the same. |
| Live TV | `internal/api/live*.go`, `internal/iptv`, `internal/chancat` | Channel names and order, guides (and extra guides), time-shift, recordings, reminders. Providers allow few connections: one copy per channel, stopped when no one watches. |
| Accounts | `internal/auth`, `internal/api/handlers_auth*.go`, `handlers_tvlink.go` | Sign-in (and the TV link code), profiles, permissions, the LG app's header sign-in. |
| The TV app | `android/` | Plays everything (4K, HDR, Dolby, frame-rate matching) a web app on a TV can't. Two builds: Cue, and Cue Home (the home screen). |
| The web app | `web/src/watch/` | Watch in any browser, and the phone's remote. |

## The server's areas

`internal/api` registers its routes by area, each in its own file:

| Area | File | Routes |
|---|---|---|
| Accounts | `routes_accounts.go` | 39 |
| Watch | `routes_watch.go` | 82 |
| Live TV | `routes_live.go` | 37 |
| System (settings, updates, backups, problems) | `routes_system.go` | 46 |
| **The library manager** | `routes_library.go` | 241 |
| Signed-out (sign-in, signed addresses) | `server.go` (`Routes`) | — |

`protectedRoutes` (server.go) makes the access groups and calls each area;
`routes_access_test.go` still checks every route is a member or admin route.

**The library manager** (Radarr / Sonarr / Prowlarr / SABnzbd / torrents /
VPN / music / books / moving over from other apps) is kept, as a module:
Cue starts "streaming only" with it hidden, and nothing in watch, live or
accounts depends on its routes. It's about half the server and half the web
app, so it stays behind this boundary: new work on watching never reaches
into it, and it can be left alone.

## The apps

| App | Where | State |
|---|---|---|
| Cue for TV (Fire TV, Google TV, Android TV) | `android/`, build `tv` | Kept in step |
| Cue Home (Google TV / Android TV home screen) | `android/`, build `home` (`app/src/home`) | Kept in step: the same code as Cue, plus its Home page, Apps page and Home button |
| Web | `web/src/watch/` (watching), `web/src/pages/` (the library manager) | Kept in step |
| LG (webOS) | `lgtv/` | Kept in step for the look; Live TV still to come |
| Apple TV | `appletv/` | Kept as it is; not updated with the others |

Each build of the TV app differs only through `Flavor.kt` (`app/src/tv` and
`app/src/home`): the Home page, the Apps page, and where updates come from.
Tests: `app/src/testTv` and `app/src/androidTestTv` (Cue), `app/src/testHome`
(Cue Home).

## The redesign: done, and next

Done:

1. Cue Home and the TV app are one Android project with two builds.
2. One design for every app: [DESIGN.md](DESIGN.md), with the motion
   rulebook corrected (the highlight grows in place; Light mode jumps).
3. Badges come from the server (TOP 10 now; NEW, IN THEATERS and the rest
   already did).
4. The server's routes are split by area, with the library manager behind
   its own boundary.
5. The TV player is being taken apart: pausing live TV (`TimeShift.kt`) and
   signed-in requests (`CueHttp.kt`) are their own pieces, shared with
   Multiview.

Next, in order:

- **The TV player, the rest of the way.** `PlayerActivity.kt` (about 2,800
  lines, Android's older Views) still holds live channel changing,
  watch-party sync, subtitles and the controls. Take each out as its own
  class the way TimeShift was (live zapping and typed numbers next, then
  the party, then subtitles), then redraw the controls in Compose, keeping
  the ExoPlayer setup (sound passthrough, frame-rate matching, tunnelling)
  as it is. Each step needs checking on a real TV: those parts can't be
  seen in the screen pictures.
- **Featured title and row sizes from the server**, as badges now are, so
  the TV, web and LG apps can't disagree about them.
- **The web app's two halves** as two entry points (watching, and the
  library manager), so a watching-only Cue doesn't load the other.
- **LG**: Live TV, then the Live TV features the TV app has (pause,
  multiview, lists).
