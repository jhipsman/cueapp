# Cue Public development roadmap

## 0.5.0 • private development build

Version code 8 brings one IPTV playlist and one Real-Debrid account together on a single TV. Either service works alone. Home keeps **Live TV** and **My videos** in stable positions while they refresh independently. Each row offers a full list and up to three playback shortcuts. Search, Favorites and one Continue watching entry span both sources. The offline demo has three sample channels and three sample videos.

Cue supplies no programming or subscriptions. There is no Cue billing, cloud account or public Connect deployment. Only these three build contexts belong to the public product.

| Context | Responsibilities | Data boundary |
|---|---|---|
| [public-tv](../public-tv/README.md) | Android TV, Google TV and Fire TV player. Manual setup, account management and Media3 playback. | The TV connects directly to providers. The encrypted local record holds the profile and logins. Catalogs stay in memory. |
| [public-connect](../public-connect/README.md) | Optional HTTPS phone client and one-use setup relay. | The phone encrypts the submission. The relay holds ciphertext, secret hashes and session state in memory. Sessions expire after five minutes. The relay makes no provider calls. |
| [public-site](../public-site/README.md) | Standalone website and simulated TV setup. | Sample data only. The browser demo has its own temporary sessions and no connection to a TV, Connect or a provider. |

By default the TV’s local HTTP QR page can only open the offline demo. Account setup by phone requires a build configured for an approved HTTPS origin. The QR fragment carries a write secret and an independent AES key. The TV keeps the read secret, decrypts the submission and asks for confirmation. It verifies all submitted services before saving any. Omitted services retain their logins and progress.

## P0 — private staging and isolation

The [Compose integration test](../public-connect/README.md#test-the-complete-https-stack) runs a disposable TLS proxy, isolated relay and Chromium phone flow. The Android JVM suite checks the Kotlin relay client over loopback HTTPS. These cover synthetic setup. A dedicated DigitalOcean endpoint, trusted certificate, real provider test accounts and physical devices are still required for staging acceptance.

1. **Run the [checks](../AGENTS.md#verification).** Cover the TV unit tests, lint, debug APK, static isolation checks, both Node services and both Playwright walkthroughs. Use a clean Android TV emulator for the offline D-pad and playback walk. Keep the optional GitHub variable `CUE_CONNECT_ORIGIN` unset until a dedicated service is ready. It configures the debug APK only.
2. **Verify Connect after staging approval.** Match the server’s `CONNECT_ORIGIN` to the APK origin. Isolate the HTTPS proxy, static assets, certificates, routes and network. Protect the served JavaScript because it handles plaintext before encryption. Disable logging and caching, block relay egress and rate-limit clients. The single-process relay loses sessions on restart. Test a real phone and TV through the proxy. Cover expiry, cancellation on Back or pause, lost connectivity, replay, rescan, an unexpected submission and Discard.
3. **Inspect actual traffic and storage.** Verify package identity, assets and signing certificate. Trace a controlled import through playback, redirects and account removal. Check Media3 diagnostics, proxy logs, cookies and saved state for secrets. Confirm the bearer token reaches only the Real-Debrid downloads endpoint and no traffic reaches household systems. Static checks alone cannot establish isolation.

## P1 — device acceptance

| Scenario | Acceptance check |
|---|---|
| Accounts | Open an older saved playlist. Try both services separately and together. Cancel an import or fail one check in a combined update. Verify previous accounts survive. Refresh with one source offline. Replace or remove one service and confirm the other retains its data. |
| Catalog | Test 20,000 synthetic playlist rows, groups, duplicates, the 8 MiB cap and cancellation. Check the 100-entry, 1 MiB Real-Debrid history limits, expired links, denied tokens and empty results. |
| Remote and display | Hold arrows, open shortcuts, switch groups, search both sources, remove the last favorite and cancel account removal. Verify caller focus and readable long names at 720p, 1080p and 4K. |
| Playback | Switch streams, leave during a retry and confirm silent background. Exercise high bitrates, denied access, timeouts, resume after cold start, end credits and removal. Verify no progress crosses accounts. |

For each TCL run, record model, OS, memory class, low-RAM flag, resolution, refresh rate and build. Compare at least three runs per build with the same media. Separate cold startup, navigation and first decoded frame. Record frame percentiles, missed deadlines, PSS and rebuffer time. Check for growth over ten open/close loops.

```sh
adb shell dumpsys gfxinfo me.cuetv.player reset
# Repeat one interaction with the same fixture.
adb shell dumpsys gfxinfo me.cuetv.player framestats
adb shell dumpsys meminfo me.cuetv.player
```

On low-RAM devices or heaps up to 128 MiB, the Media3 allocator target is one sixth of the heap, clamped to 8–24 MiB. Compare startup and stalls on hardware before accepting this tuning. Keep household telemetry disabled.

## P2 — distribution

Resolve device regressions first. Complete privacy, licensing and provider terms review. Treat personal Real-Debrid tokens as a development option. Before commercial distribution, register a separate app and verify provider-approved device authorization, revocation and renewal. Establish independent signing, updates and rollback before a limited pilot. Deployment, publication and domain changes each require owner approval. Plan guide data, broader provider support and commercial activation separately. Keep household infrastructure and release jobs untouched.
