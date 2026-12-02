# Cue design

One look for every Cue app: the web, Cue for TV and Cue Home (`android/`),
the LG app (`lgtv/`) and the Apple TV app (`appletv/`). Each app draws it
with its own toolkit, from the values here. When a value changes, it changes
here first, then in each app (the file for each is named below), so the
apps stop drifting apart.

How things move is in [motion-rulebook.md](motion-rulebook.md); this file is
how things look, how the remote moves between them, and what a slow TV can
afford.

## Principles

1. **Pictures first, few words.** A card is its artwork. Text sits on a
   shade at the bottom, or under the card: a title, and one line (genre ·
   year, or the episode). No paragraphs on cards.
2. **One bright thing.** On any screen, the one thing to press is solid
   white (Play); everything else is quiet grey until highlighted.
3. **Black, white and one accent.** The page is near-black, text is white or
   dim grey, and colour comes from the artwork. The accent is the profile's
   colour (Cue's own is a soft white, `#E4E4E7`); it marks progress bars and
   small labels, never large areas.
4. **The server decides what's shown.** Rows, their order, the featured
   title and the badges come from the server (`/api/watch/home`), so every
   app shows the same thing. An app decides only how to draw it.
5. **Smooth on the slowest TV.** Design for a TV with Google TV built in
   (see Performance). A look that stutters there is wrong, not "heavy".

## Colours

| Token | Value | Web (`web/src/watch/watch.css`) | TV (`android/.../home/Parts.kt`) | LG (`lgtv/src/styles.css`) |
|---|---|---|---|---|
| Background | `#0B0B0C` | `--wx-bg` | `Background` | `--bg` |
| Panel | `#171719` | `--wx-panel` | `Panel` | `--panel` |
| Text | `#F4F4F5` | `--wx-text` | `Color.White` | `--text` |
| Dim text | `#A6A8AE` | `--wx-dim` | `Dim` | `--dim` |
| Accent (default) | `#E4E4E7` | `--wx-accent` | `CueWhite` / `CueTheme.accent` | — (white) |
| Text on accent | `#0B0B0C` | `--wx-accent-text` | `Color(0xFF0B0C0F)` | — |
| Live | `#D7263D` (badge), `#FF6B6B` (label) | — | in `Launcher.kt` | — |

Profiles may choose another accent and a background (black, midnight,
slate, tinted); graphite (`#0B0B0C` / `#171719`) is the default. The Cue mark (the
logo, the app icons, the favicon) is Cue white on dark and graphite
(`#3F3F46`) on light; it was teal and is no longer. A new profile's picture
is grey (`#52525B`); teal stays one of the colours to choose.

## Type

TV sizes are in sp at 1080p (the web scales them by about 1.25).

| Use | TV | Weight |
|---|---|---|
| Featured title (when there's no logo art) | 32–38 | Bold, display face |
| Featured title's logo art | up to 300×90 dp | — |
| Kicker above it (CONTINUE, FOR YOU, ● LIVE · CHANNEL) | 11, letter spacing 2 | Bold |
| Facts line (★ 7.4 · 2015 · Series · S2:E4) | 13 | Regular, chips for the episode and rating |
| A line about it | 12–13, at most 2 lines | Regular, 85% white |
| Row title | 14 | SemiBold |
| Card title (under or on a card) | 11–15 | Medium–Bold |
| Card's second line | 10 | Regular, dim |
| Badge | 8 | Bold, letter spacing 0.4 |

## Layout

- **Gutter**: 48 dp on TV (`Gutter`); everything starts there. Web:
  `--wx-gutter` (16–56 px).
- **Corners**: cards 12 dp (`CardCorner`), panels 20 dp (`PanelCorner`),
  buttons fully round, badges 4–5 dp.
- **Cards** (TV, dp):

  | Card | Size | Picture |
  |---|---|---|
  | Poster | 112 × 168 | the poster |
  | Wide (Continue watching, new episodes) | 224 × 126 | the episode's or title's wide picture |
  | Cue Home's picture cards (Continue watching, Live TV) | 248 × 140 | as above; a channel's logo on a dark card |
  | Top 10 | poster with its number beside it | the poster |
  | Service / app | 150 × 84 | the logo or the app's banner |

- **Top of a page** (Home, Movies, Shows): the featured title (logo art, the
  facts, a line about it) over its picture, which fades into the page to the
  left and below. Under it, the featured title's buttons, then the rows.
  Moving down into the rows, the top follows the highlight and the buttons
  hide.

## Buttons

- **Play** (or Resume): white when highlighted, the only primary button.
  `Pill(primary = true)` on TV.
- **Others** (My List, More info, Other version…): frosted grey (white at
  14–25%) with white words; white with dark words when highlighted.
- **Small actions** on a title's page are icons with their label below
  (My List, Rate, Watch together), not a row of equal pills.
- Height 36 dp on TV; grows 1.05× when highlighted.

## Badges

Top-left on a card, white with black words, at most one:

| Badge | When | Source |
|---|---|---|
| NEW EPISODE / NEW | an episode out in the last two weeks | `new` on the card |
| TOP 10 | the title is in a Top 10 today (not on the Top 10 row itself) | `top10` on the card |
| IN THEATERS / OUT NOW / Streaming <day> | not streaming yet / just out | `inTheaters`, `outNow`, `soon` + `outDate` |

Top-right, dark with white words: the score, for 8.0 and up (`★ 8.3`), on
posters. Badges come from the server's card fields; an app never works one
out by itself.

## Focus and the remote

- **Exactly one highlight**, always visible (motion T1).
- **The highlight**: a white edge (2–3 dp) and growth in place (posters
  1.08–1.11×, wide cards 1.05×, buttons 1.05×). **Never move a highlighted
  card** (no rise, no slide): focus search uses its drawn position, and a
  card that moves up counts its row-neighbours as "below" it, so Down goes
  sideways. Grow it around its centre.
- **Say where the edges go.** The TV's own "nearest in that direction"
  search misses in places (Left from a button row didn't reach the side
  menu). Where a row's start meets the side menu, or a page's top meets its
  buttons, name the target (`focusProperties { left = … }`).
- **Rows remember** the card that had the highlight (`keepRowFocus`).
- **A page opens on its primary action** (Home: the featured Play), and
  waits for it to be laid out before taking the highlight; it never takes
  the highlight back from the side menu later.
- Back: in a page → the side menu → Home → out (Cue Home: Home stays).

## Performance (slow TVs)

Measured on a TCL with Google TV built in (Realtek RTD6748, 1.8 GB): the
old home screen took 90–125 ms a frame (about 8–11 a second). What it cost,
and what to do instead:

| Costly | Instead |
|---|---|
| Clipping a picture to rounded corners (`clip(RoundedCornerShape)`) | Draw the picture as a rounded shape (a shader brush) in the card's one drawing pass (`ArtCard` in `Launcher.kt`) |
| The TV toolkit's `Card` (clip, layers, animated colours) for every card | A plain box with a background, a border and `focusable()`, drawn in one pass |
| Several full-screen gradients over a full-screen picture | The picture only behind the top of the page, faded by one pass over just that part |
| Glides and fades on every move | In Light mode: jump (motion T11) |
| Recomposing the whole page when the highlight moves | Keep "what's highlighted" in state only the top reads |
| Decoding drawables while a row scrolls | Draw each once and keep it |
| A sideloaded build running uncompiled | `adb shell cmd package compile -m speed -f <package>` after installing |

**Light mode** turns these on by itself on TVs with Google TV built in
(TCL, Hisense, Sony, Philips…) and on any with under 2.6 GB of memory
(`LightMode` in `Living.kt`); Settings switches it either way. Anything new
on a TV screen is checked in Light mode with the screen pictures
(`./gradlew testTvDebugUnitTest testHomeDebugUnitTest`).

## Where each app keeps it

| App | Colours and sizes | Components |
|---|---|---|
| Web | `web/src/watch/watch.css` (`--wx-*`) | `web/src/watch/parts.tsx`, `VideoControls.tsx` |
| Cue for TV, Cue Home | `android/.../home/Parts.kt`, `Look.kt` | `PosterCard`, `CardRow`, `Pill`, `Chip` (Parts/Look), `ArtCard` (Launcher) |
| LG | `lgtv/src/styles.css` | `lgtv/src/ui.tsx` |
| Apple TV | `appletv/` | kept as it is; not updated with the others |
