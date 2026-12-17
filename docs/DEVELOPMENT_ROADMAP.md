# Household Cue development roadmap

## Baseline and product boundary

Household development started from `0ea7d0d`, the revision used by TV workflow build 422. The server VERSION and Android workflow number are separate. Existing household traffic, owners, profiles, media and downloads stay on the current deployment. Only the household branch may change this stack. Cue Public has an independent roadmap and package on `codex/cue-public-tv`.

The household server embeds Watch and the management UI. Clients authenticate to Cue, select a profile, request the catalog and stream through the existing playback and Live TV services. The optional library manager owns downloads, indexers, notifications, books, music and file operations. See [architecture](ARCHITECTURE.md) and [features](FEATURES.md) for the module inventory. Keep the [platform matrix](PLATFORMS.md) current.

## What the audit found

| Area | Finding | Development change |
|---|---|---|
| Apple TV | Startup waited for all shelves. Rail movement could replace a page prematurely and old player callbacks could restart closed streams. | Share progressive Home results within a profile, gate focus on page readiness and scope saves and recovery to the active session. Run [the device checks](../appletv/README.md#device-checks-before-promotion) on a real Siri Remote and Apple TV before release. |
| Watch startup | After sign-in, all shelves, title details and service rankings held up the first usable row. Management code, large font files and offscreen posters competed for bandwidth. | Start Home alongside the Watch bundle. Send filtered snapshots, share title lookups, self-host compressed Latin fonts with full fallbacks and load posters close to the viewport. |
| Watch navigation | Repeated titles, late results and menu overlays could put focus on a different row or page. | Remember the originating row and control. Cancel pending restores on input. Keep Ask Cue in memory for the current profile. Test keyboard, remote and touch against the built site. |
| Watch rendering | Fast navigation triggered redundant artwork lookups. Covered banners could keep decoding video. | Share and cancel lookups, limit concurrent artwork metadata reads to three and frame images to two per banner. Release hidden previews. Keep Light mode focus visible without animated effects. |
| Watch playback | Stream selection could race resume, channel changes and decoder setup. | Scope requests to the current title or tune. Save outgoing progress. Bound live recovery, stop hidden Multiview streams and cap Light mode at two tiles. Verify provider, PiP, casting and background behavior on real browsers and TVs before release. |
| Frame reporting | The server pooled TV and Home builds for one model. A zero-frame menu sample yielded 4950 ms percentiles. | Separate model, app and build. Label frame-weighted averages. Discard invalid samples, report gaps and require 20 frames on each side of a nightly comparison. |
| Rendering | Light mode still scheduled per-card animations and tint work. Fast moves queued artwork for transient selections. | Keep a clear static focus treatment, skip invisible drawing, wait for wide cards to settle and limit distinct metadata requests to three. |
| Remote | Shortcuts could return to Profile. Hidden pages could handle Back or reclaim focus. Emulator runs 423 and 424 caught the rail taking focus on return from a title and on entry to Ask Cue. | Return to the parent rail item and limit restoration to the active screen. Keep Browse scroll positions, restore from cached cards and protect focus while Search and Ask Cue switch places. Test both Back and deliberate menu entry. |
| Playback | The loading animation ran while hidden. Seeking launched repeated frame requests. Saved Multiview scenes could bypass Light mode. | Stop hidden animations, coalesce previews, handle explicit media keys and restrict decoder work to visible tiles. |
| Outbound HTTP | The dialer could see an environment proxy instead of the destination. | Check blocked IP literals before proxy selection on each request. A trusted proxy must enforce the same policy for names resolved remotely. |
| Delivery | Household APK publication ran before screen, lint and emulator results. Manual image builds could run on development refs. | Make publication depend on build and walkthrough jobs. Restrict cloud image and full rebuild jobs to main. |

## P0 — validate before any promotion

**Time signed-in Home.** Compare cold and warm loads with the same network, profile and catalog on the target browser. Record time to first selectable title, time to Play, complete rows and initial poster requests separately. Check the staging proxy forwards the first record promptly with a slow provider. Validate age-limited and unrestricted profiles, including no history and a saved episode. Check [web regression steps](tv-remote-checks.md#household-watch-web-checks).

1. **Repeat the remote matrix.** On both flavors and both Light settings, start cold and warm. Enter Settings with OK and Right, Back to the same rail item, then Home. Try a shortcut, nested Browse, Ask Cue, Search, title stack, empty results and slow artwork. Hold the D-pad while pages fade. Require one predictable move per key, visible focus after every transition and no delayed jumps. Exercise the launcher Apps and Home buttons separately.
2. **Measure an actual budget TCL.** Compare build 422 with an optimized candidate on the same model, OS, resolution, refresh rate, profile, content and network. Warm caches consistently. Record startup separately. Repeat Home scroll, rail switches, Search, Live guide, title and Settings at least three times. Use Settings → System → Problems, Perfetto FrameTimeline and the commands below. Record jank, p50/p90/p99, slow UI and bitmap uploads, process PSS, decoder counts and rebuffering. Require no repeatable regression and no sustained memory growth across ten player open/close cycles. Investigate outliers before setting device budgets.
3. **Stress playback.** Use controlled VOD and live fixtures for resume, credits, seek, subtitles, speed, alternate streams, surround fallback, casting audio to phone, parties, catch-up, channel switching, retries, backgrounding, recording and Multiview. Verify old requests cannot replace a new selection, hidden players release resources, and Light mode stays at two tiles. Check 4K, HDR, Dolby and frame-rate switching on supported devices.
4. **Verify household compatibility.** Run the feature matrix below on isolated staging. Review failures and screenshots. Record build, environment, evidence and outstanding risks. Owner approval is mandatory before promotion.

```sh
# Use a dedicated test TV. Substitute app.cue.home for the launcher.
adb shell dumpsys gfxinfo app.cue.tv reset
# Perform one repeatable interaction here.
adb shell dumpsys gfxinfo app.cue.tv framestats
adb shell dumpsys meminfo app.cue.tv
```

The saved SwiftShader recording at `d8ec9d7` predates the baseline by 13 commits. All 317 rendered frames were late. Five of 18 stretches contained at least 20 frames. Search had 44 frames, a 300 ms p90, 36 slow UI events and 13 slow bitmap uploads. Settings had 53 frames, a 250 ms p90 and 19 slow uploads. The rail had zero frames. These results identify what to trace first. They do not establish a regression or a frame-time improvement on TCL hardware. Preserve the raw run locally and compare equivalent recordings only.

## P1 — close verification gaps

| Surface | Automated evidence | Still required |
|---|---|---|
| Auth and data | Go API, permissions, migrations and settings tests | New and returning owner, two-step login, invitation, PIN and profile isolation, backups and restored upgrades |
| Watch and library | Go and web suites, remote checks, screenshot fixtures | Search, discovery, recommendations, watch progress, downloads, queue retries, optional services, music, books and disabled modules with staged providers |
| Live TV | Guide, planner and player tests | Guide refresh, reminders, recording conflicts, provider limits, favorites, hidden channels and live recovery |
| Other screens | LG mock walkthrough, Apple TV simulator workflow | Physical remotes, playback, phone layouts, accessibility and cross-device progress. Review Apple TV PRs #109 and #111 independently. |
| Operations | Image workflow checks and Compose review | Validate the deployed Compose project, running binary, digest, poller, private backup and rollback rehearsal per [release notes](household-release.md) |

The optional offline Cardigann check against Prowlarr/Indexers `84efb45`
(v11) supported 582 of 586 definitions. Track regex lookaround limits in
`animetosho-xyz`, `metaltracker` and `nyaasi` and the selector error in
`puntotorrent`. Preserve bounded parsing and test with offline fixtures
before expanding compatibility.

## P2 — design polish after stability

Review actual focus transitions against [motion rules](motion-rulebook.md). Compare type sizes, contrast, loading states and clipped labels at 720p, 1080p and 4K. Keep the reduced-motion path clear. Add coverage for any reproduced problems before expanding features.
