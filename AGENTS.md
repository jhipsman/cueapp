# Cue household development

Read [the roadmap](docs/DEVELOPMENT_ROADMAP.md), [architecture](docs/ARCHITECTURE.md), [TV remote checks](docs/tv-remote-checks.md) and [release notes](docs/household-release.md). Work on reliability, remote usability and rendering before new features.

## Boundaries

- Check `git status -sb` and `git worktree list` first. Make household changes on `codex/cue-household`. Use a separate worktree for `codex/cue-public-tv`. Do not merge these branches into one another. Reimplement shared ideas independently.
- Keep the household server, API, profiles, library, service integrations, credentials and build settings out of Cue Public. This repository is publicly readable. Never commit production data, secrets, real playlists, raw device logs, pairing codes or private screenshots.
- Preserve existing features and upgrades. Maintain authentication, member/admin and profile boundaries, streaming-only mode, disabled modules, migration compatibility and existing application IDs. Use isolated test accounts and local fixtures.
- No merge to main, production tag, release, deployment, domain or DigitalOcean change without explicit owner approval. A push to main can publish packages, APKs and images that installed systems consume automatically. Never use a production workflow to test a branch.

## Code map

- `cmd/app` starts the Go service. `internal/api` registers routes by area and access level. Keep integrations in domain packages under `internal/`. SQLite migrations live in `db/`. Preserve previous migrations. Regenerate reference docs with `go run ./tools/docgen` after route or setting changes.
- `web/src/watch` contains playback and TV browsing. `web/src/pages` contains management and settings. `web/embed.go` embeds the built Vite output into the server.
- `android/app/src/main` contains shared Kotlin, Compose, Coil and Media3 code. The TV and launcher flavors install as `app.cue.tv` and `app.cue.home`. Keep changes working on both. Apple TV uses Swift in `appletv/`, webOS uses React in `lgtv/`.
- Keep Inter legible at viewing distance and focus visible without moving adjacent rows. Keep network work and bitmap decoding off the UI thread. Honor Light mode and explicit user overrides. Bound concurrent work, cancel stale tasks, release surfaces and pause on backgrounding.

## Verification

Run relevant checks after edits. For cross-cutting work, run the full set and record any missing hardware, failures and coverage limits. Use the Go version in go.mod, Node 22+, JDK 21 and Android SDK 35.

```sh
(cd web && npm ci && node --experimental-strip-types checks/remote.mjs && npm test && npm run build && npm run lint)
(cd web && npx playwright install --only-shell chromium && npm run test:watch)
go build ./...
go vet ./...
go test -timeout 20m ./...
go run ./tools/docgen -check
node --test tools/polish/frames.test.mjs
bash android/gradlew -p android testTvDebugUnitTest testHomeDebugUnitTest
bash android/gradlew -p android assembleTvRelease assembleHomeRelease lintTvRelease lintHomeRelease
bash android/gradlew -p android connectedTvDebugAndroidTest
(cd lgtv && npm ci && npm run build && npx playwright install chromium && npm test)
git diff --check
```

Build web before Go. The existing general CI suite omits torrentclient, so record its result separately. Run instrumentation only on a disposable TV emulator with demo data. The walkthrough resets app preferences. On a Mac, follow `appletv/README.md` and the simulator workflow. Check matching docs and CHANGELOG.md for user-facing changes. Passing JVM or emulator tests alone cannot verify a physical TCL, playback with real providers, or a server deployment.
