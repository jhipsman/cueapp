# Cue Public development

Start with [the roadmap](docs/DEVELOPMENT_ROADMAP.md), [TV build notes](public-tv/README.md) and [browser demo notes](public-site/README.md). Prioritize stability, remote control, playback performance and legibility before features.

## Product boundaries

- Run `git status -sb` and `git worktree list`. Keep this work on `codex/cue-public-tv`. Household changes belong on `codex/cue-household` in a separate worktree. Never merge the product branches into one another. There is household source in this branch’s history and checkout. It must stay out of all public artifacts.
- Build the independent `public-tv/` Gradle project with application ID `me.cuetv.player`. Reuse only the Android Gradle launcher. Never link household code, its signing identity, authentication, server defaults, data, API, update routes or release channels.
- Build the demo with `public-site/` as the entire Docker context. Use a dedicated origin, Compose project, network, credentials and storage. Never mount a household volume, send a household cookie, share a reverse proxy route or use the root Dockerfile for Cue Public.
- No production merge, release, signing, publication, deployment, domain or DigitalOcean changes without explicit owner approval. Do not dispatch inherited household release jobs. Never commit provider secrets, live QR codes, private logs or screenshots of real setup.
- Use synthetic fixtures, the bundled offline clip and test accounts only. The LAN-delivered phone client is a development prototype. Its HTTP delivery is unauthenticated. The website preview must never accept provider credentials or connect to the TV or household server.

## Implementation

- `MainActivity.kt` hosts Compose state and lifecycle. `MenuRows.kt` and `ChannelMenu.kt` handle focus, groups, favorites and search. Keep directional movement local to the affected rows. Restore focus to the actual caller after Back.
- `Phone.kt` and `Pairing.kt` handle the one-use LAN session. `Vault.kt` stores the encrypted source in no-backup storage with Android Keystore. `Playlist.kt` streams bounded HTTPS playlists. Preserve cancellation, data erasure and HTTPS restrictions.
- `Playback.kt` and `StreamRecovery.kt` handle Media3, retry limits, resume and background pause. Release the decoder on exit. Do not write plaintext URLs to diagnostics or preferences.
- Preserve the original visual language, Inter typography, stable control sizes, high contrast and visible D-pad focus. Keep costly decoding, playlist work and QR generation off the UI thread.

## Verification

Use JDK 17, SDK 35, Node 22+ and Python 3. Run from the repository root after changes. The phone check needs the generated Gradle assets.

```sh
bash android/gradlew -p public-tv testDebugUnitTest assembleDebug assembleDebugAndroidTest lintDebug
node public-tv/checks/phone.cjs
python3 public-tv/checks/isolation.py public-tv/build/outputs/apk/debug/CuePublic-debug.apk
node public-site/check.mjs
node public-site/check-browser.cjs
bash android/gradlew -p public-tv connectedDebugAndroidTest
git diff --check
```

Confirm the APK filename under `public-tv/build/outputs/apk/debug/` and verify its identity with `aapt dump badging`. The browser walk requires Playwright and Chromium. The remote walk uses a clean Android TV emulator and the offline demo only. Use a disposable test TV for physical verification. Keep screenshot protection enabled outside offline instrumentation. Record any failed or unavailable tests. Never infer physical TV performance from a host JVM timing.
