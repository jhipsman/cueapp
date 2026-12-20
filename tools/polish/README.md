# The nightly polish run

Every night, `.github/workflows/polish.yml` walks the TV app on an Android TV
emulator, the Apple TV app in the Apple TV simulator, and the web app in a browser (desktop and phone) with the screen
recorded, and cuts each transition into a contact sheet. Every morning a
Claude Code session reviews the run against
[docs/motion-rulebook.md](../../docs/motion-rulebook.md), checks for new
crashes, fixes small issues in one pull request and suggests the bigger ones.

| File | What it does |
|---|---|
| `tv-walk.sh` | Inside the emulator: builds, records the screen in 170 s parts, runs the walk-through (`android/app/src/androidTest`), and keeps the log with times. |
| `appletv-walk.sh` | On a macOS runner: builds the Apple TV app and its walk-through (`appletv/Walk`, in an Xcode project XcodeGen makes from `appletv/project.yml`, so `appletv/CueTV.xcodeproj` is untouched), starts the stand-in server `tools/appletv/fake_cue.py`, records the simulator's screen while the walk presses the remote's buttons (sign-in, Home, each place on the side menu, Browse > a service > a title and back, a title from Home, the Live TV guide, Search), then photographs the screens a walk can't reach with the app's `-shot` screens (Up Next). A screen the walk can't find gets an `unreached-…` screenshot and the walk goes on, so new screens appear without changing the walk; only the app stopping fails it. |
| `web-walk.mjs` | Signs in to a throwaway Cue in demo mode and goes through **Watch**, the streaming side (Home, Movies, Shows, a title and back, Live TV, Browse and a service, My List, Search, Ask Cue, Settings, a menu), clicking from page to page as a person does, with video on, marking when each step starts. Demo mode fills Watch and Live TV with made-up titles and channels (`web/src/demo.ts`). Failed requests (5xx) are recorded with their address. The library manager's pages (Library, Calendar, Activity, its Settings) are left out: Cue is used as a streaming app. |
| `frames.mjs` | How smoothly each stretch of the TV walk drew, from Android's own frame counts (`dumpsys gfxinfo`, reset at each step): frames drawn, the share that were janky, and the 50th/90th/99th percentile frame time. Compares with last night's and names the stretches that got worse. The emulator draws in software, so compare night to night, not with a target. |
| `sheets.mjs` | Cuts each step out of the recordings onto a contact sheet (frames left to right, top to bottom; `index.json` gives the frame interval). |

## The `polish` artifact and the `polish-latest` branch

The branch holds the same files without the videos and the full log.

```
summary.txt              walkthrough status, crash and error counts, commit
sheets/index.json        one entry per sheet: app, viewport, step, frameMs
sheets/tv-NN-<step>.jpg  a TV step, 10 fps, from the key press until it settled
sheets/appletv-NN-<step>.jpg  an Apple TV step, the same way
sheets/web-<vp>-NN-<step>.jpg  a web step, 12 fps
tv/cue-shots/*.png       the settled screen at each TV step
tv/crashes.txt           FATAL EXCEPTION blocks from the log (only if any)
tv/steps.txt             each step and key press, with times
tv/frames.txt            the frame counts for each stretch (CueFrames log lines)
tv/frames.json           the same per stretch, with last night's numbers and which got worse
tv/rec/part-NN.mp4       the TV recording
appletv/cue-shots/NN-<step>.png  the settled screen at each Apple TV step (4K)
appletv/cue-shots/shot-<name>.png  screens opened straight (Up Next)
appletv/crashes.txt      the start of each crash report (only if any)
appletv/steps.txt        each step and button press, with times
appletv/unknown-requests.txt  what the app asked the stand-in server that it doesn't answer (only if any)
appletv/rec/part-01.mp4  the Apple TV recording
web/<vp>/NN-<step>.png   the settled page at each web step
web/<vp>/walk.webm       the web recording
web/errors.json          console errors and page crashes
```

To run a walk yourself, start the workflow by hand (Actions > Polish
recordings > Run workflow). The web walk also runs locally against any Cue
with an administrator `polish` (password in `POLISH_PASSWORD`):

```bash
node tools/polish/web-walk.mjs http://localhost:8264 polish-out/web && node tools/polish/sheets.mjs polish-out
```

## The morning review (what the scheduled Claude session does)

1. **Get the latest run.** `git fetch origin polish-latest` and
   `git worktree add ../polish-latest FETCH_HEAD` (the run's sheets, screenshots and
   logs, without the videos, which stay in the run's `polish` artifact). Check its
   date with `git log -1 FETCH_HEAD` and the run with
   `gh api "repos/jhipsman/cueapp/actions/workflows/polish.yml/runs?per_page=1"`.
   If the run failed or is older than 36 hours, say so first and read its job logs.
2. **Crashes first.** Read `summary.txt`, `tv/crashes.txt`, `appletv/crashes.txt`,
   `web/errors.json`, and both walk-through statuses (an Apple TV status of 2 means
   it didn't build: read `appletv/build.log`). Check open GitHub issues labelled `crash`. A crash is
   fixed in this morning's PR if the cause is clear and the fix is small;
   otherwise it heads the suggestions.
3. **Motion and look.** Open every contact sheet and its settled screenshot, the
   Apple TV's as well as the Fire TV's; Fire TV is the reference, so say where
   the Apple TV differs from it. `unreached-…` screenshots and
   `appletv/unknown-requests.txt` say where the walk or the stand-in server needs
   to catch up with the app. For each
   transition, check the rulebook (S, T, W and L rules): the curve, the timing
   (count frames × `frameMs`), flashes, blank frames, lost focus, jumps after
   settling, clipping, misalignment, and phone width. Note each finding with the
   rule, the sheet and the frame number.
   **Smoothness:** read the `tv frames` line in `summary.txt` and `tv/frames.json`.
   Require 20 or more frames in both samples and two known, different
   commits. Check `skipped` for missing data and `compared` for coverage.
   Use `slowUi`, `slowUploads` and `missedDeadlines` to choose what to trace.
   Zero-frame percentiles are invalid. A missing overall rate is written as
   null. Run `node --test tools/polish/frames.test.mjs` after parser changes.
   A stretch named "worse than last night" (at least 10 points more janky frames,
   or a 90th percentile half as long again and at least 150 ms longer) is a
   finding: say which change since last night's commit could have caused it.
   With the same commit as last night, nothing is compared ("same code as last
   night"): the emulator's frame times vary by a step or two on their own.
4. **Fix the small ones.** Only findings the rulebook calls *Small*: local, safe, a
   few lines, and no change of behaviour. Make each its own commit, run the checks
   (`go test ./...`, `gofmt -l .`, and in `web/`: `npm run lint`, `npm test`,
   `npm run build`), add one CHANGELOG line, and open **one** PR titled
   `Polish: <date>`. The PR body lists each fix with its rule and the sheet it came
   from. No PR if there's nothing small.
5. **Suggest the bigger ones.** Anything *Bigger* goes in the PR body under
   "Suggestions" (or, with no PR, in an issue titled `Polish suggestions: <date>`,
   labelled `polish`), each with the rule, what was seen, which sheet, and a
   proposed approach. Don't repeat a suggestion that is already in an open
   `polish` issue: add to that issue instead.
6. **Report.** End with a short summary: run status, crashes, what was fixed (with
   the PR link), and the top suggestions.
