# Cue Public development

Start with [the roadmap](docs/DEVELOPMENT_ROADMAP.md), [TV build notes](public-tv/README.md), [Cue Connect](public-connect/README.md) and [browser demo notes](public-site/README.md). Prioritize stability, remote control, playback performance and legibility before features.

## Product boundaries

- Run `git status -sb` and `git worktree list`. Keep this work on `codex/cue-public-tv`. Household changes belong on `codex/cue-household` in a separate worktree. Never merge the product branches into one another. There is household source in this branch’s history and checkout. It must stay out of all public artifacts.
- Build the independent `public-tv/` Gradle project with application ID `me.cuetv.player`. Reuse only the Android Gradle launcher. Never link household code, its signing identity, authentication, server defaults, data, API, update routes or release channels.
- Build the sample website from `public-site/` and the phone setup service from `public-connect/`. Each directory is its entire Docker context. Give each a separate origin, Compose project, network, credentials and proxy route. Never mount a household volume, send a household cookie or use the root Dockerfile for Cue Public.
- No production merge, release, signing, publication, deployment, domain or DigitalOcean changes without explicit owner approval. Do not dispatch inherited household release jobs. Never commit provider secrets, live QR codes, private logs or screenshots of real setup.
- Use synthetic fixtures, offline clips and controlled test accounts only. The website preview must never accept provider credentials or contact a TV, Connect or the household server. The unauthenticated LAN page can only launch the offline demo. Never fall back to it for account setup.

## Implementation

- `MainActivity.kt` hosts Compose state and lifecycle. `Home.kt` shows Live TV and My videos. Keep focus stable while each loads. `MenuRows.kt` and `ChannelMenu.kt` handle lists, groups, favorites and search. Keep directional movement local to the affected rows. Restore focus to the actual caller after Back.
- `Accounts.kt` refreshes each service independently. Verify all submitted accounts before replacing any. Preserve omitted accounts and erase only the removed service’s data. `Vault.kt` protects the profile and credentials with Android Keystore in no-backup storage. Keep HTTPS imports bounded in `Playlist.kt` and `Debrid.kt`. Send the Real-Debrid token only to its downloads API.
- `Phone.kt` selects LAN demo (`Pairing.kt`) or HTTPS Connect (`Relay.kt`) at build time. Keep the two schemas separate in `RelaySubmission.kt`. Preserve one-use sessions, five-minute expiry, cancellation on pause and confirmation on TV. Connect must keep the AES key out of requests and encrypted submissions in memory only.
- `Playback.kt` and `StreamRecovery.kt` handle Media3, retry limits, resume and background pause. Release the decoder on exit. Do not write plaintext URLs to diagnostics or preferences.
- Preserve the original visual language, Inter typography, stable control sizes, high contrast and visible D-pad focus. Keep costly decoding, playlist work and QR generation off the UI thread.

## Verification

Use JDK 17, SDK 35, Node 22+, Python 3 and Playwright with Chromium or Chrome (`CHROMIUM_PATH`). Run from the repository root. Build before checking the bundled phone script. Leave `CUE_CONNECT_ORIGIN` unset for the default preview. Only use an approved HTTPS origin for a configured build.

```sh
bash android/gradlew -p public-tv testDebugUnitTest assembleDebug assembleDebugAndroidTest lintDebug
node public-tv/checks/phone.cjs
python3 public-tv/checks/isolation.py public-tv/build/outputs/apk/debug/CuePublic-debug.apk
node public-connect/check.mjs
node public-connect/check-browser.cjs
bash public-connect/check-compose.sh --browser
node public-site/check.mjs
node public-site/check-browser.cjs
bash android/gradlew -p public-tv -PcueConnectOrigin= connectedDebugAndroidTest
git diff --check
```

The Compose test needs Linux Docker Engine 25+, Compose 2.20.2+, OpenSSL, certutil and an installed Chromium executable. Use a dedicated isolated test host for [staging](public-connect/README.md#stage-on-a-dedicated-digitalocean-host). Run `node public-connect/check-https.mjs` against the approved origin before configuring the TV client.

Verify the APK identity with `aapt dump badging`. Use a clean Android TV emulator for the offline remote walk and a disposable TV for hardware checks. Keep screenshot protection enabled outside offline instrumentation. Record any failed or unavailable tests. Never infer physical TV performance from host JVM timings.
