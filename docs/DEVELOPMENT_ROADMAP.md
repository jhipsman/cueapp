# Cue Public development roadmap

## Product and baseline

The development baseline is 0.4.1, version code 7, at `69a1530`. Cue Public is a standalone commercial player in development. It consumes a playlist supplied by the viewer. It ships neither content nor household services. The checkout also contains older household sources. Only the following two build contexts belong to this product.

| Context | Responsibilities | Data boundary |
|---|---|---|
| [public-tv](../public-tv/README.md) | Android TV, Google TV and Fire TV player, manual or QR setup, search, groups, favorites, playback | The app connects directly to the viewer’s HTTPS provider. The source is encrypted locally. Display preferences hold local profile data, URL digests and a resume offset. |
| [public-site](../public-site/README.md) | Standalone Node website with a simulated TV, phone setup and sample clip | The in-memory relay handles a fictional display name and demo selection. It has no provider, household or TV access. Sessions expire after five minutes. |

Real phone setup and the website demonstration use independent protocols. On TV, a temporary listener binds a private IPv4 address. The QR fragment supplies a one-use key. The phone encrypts the payload with AES-GCM. The listener stops after a successful transfer, cancellation or expiry. Encryption protects the payload but cannot authenticate client code delivered over HTTP.

## P0 — distribution blockers

1. **Authenticate the phone client.** Keep LAN setup limited to trusted test networks and dummy accounts until a signed client or an independently hosted authenticated flow is designed and tested. Bind the session to the intended TV, expire it on exit and verify cancellation, replay rejection, malformed input, offline recovery, clock changes and phone rescan. Retain manual TV setup.
2. **Prove isolation.** Verify the APK identity, manifest, assets, signing certificate, network destinations and release pipeline. Run the static package check in CI. Inspect traffic from first launch to source deletion with a controlled provider and test redirects. Confirm no household traffic, logging of credentials, shared cookies, copied configuration or access to other apps. Review provider error messages and Media3 diagnostics. Treat the static check as a regression test with limited coverage.
3. **Separate distribution.** Assign an independent signing key, updates, private staging infrastructure and production approval process. Build the preview image only from its allowlisted files. Configure exact HTTPS origin, request rate limits, no body logging and an isolated proxy route. Keep the existing household domain and Docker Compose stack untouched. Complete licensing and privacy review before commercial use.

## P1 — verify stability on budget hardware

The current changes reuse group labels, reduce whole-screen redraws during list movement, preserve caller focus, avoid a full playlist digest scan on favorite removal and set a smaller Media3 allocator target on constrained devices. The demo protects session IDs from request URLs, rejects extra fields, cancels stale sessions and bounds canvas work.

| Scenario | Acceptance check |
|---|---|
| Onboarding | Cold start without internet, offline demo, QR renewal, Back at each step, manual URL, Xtream export, invalid provider response and interrupted import. No stranded focus or stale commit. |
| Catalog | Import 20,000 synthetic rows including quoted groups and duplicates, then test the 8 MiB ceiling and cancellation. Hold arrows, switch groups, search, remove the last favorite, exit a filtered list and cancel source removal. Verify the intended row or toolbar button regains focus. |
| Playback | Repeated channel changes and Back, pause during retry, Home and resume, provider denial, transient timeout, high bitrate, VOD checkpoint, end credits, cold restart and source removal. No background audio or cross-source resume. |
| Visual review | Inspect Inter, contrast, clipping and focus at 720p, 1080p and 4K. Include long names, empty states, a slow network and the low-memory path. |
| Demo | Run the browser walkthrough with synthetic data. Exercise keyboard navigation, Escape, one-time phone submission, expiry and sample playback. Inspect the request destinations and confirm the phone token stays out of HTTP URLs. |

For each TCL run, record the model, OS, memory class, low-RAM flag, resolution, refresh rate and build. Compare the baseline and candidate with the same playlist and streams. Use at least three runs each. Separate cold startup, steady navigation and the first decoded frame. Capture frame percentiles, missed deadlines, PSS and rebuffer time. Check for sustained growth over ten open/close loops.

```sh
adb shell dumpsys gfxinfo me.cuetv.player reset
# Repeat one interaction with the same fixture.
adb shell dumpsys gfxinfo me.cuetv.player framestats
adb shell dumpsys meminfo me.cuetv.player
```

On low-RAM devices or heaps up to 128 MiB the trial buffer target is one sixth of the heap, clamped to 8–24 MiB. This tunes the allocator only. Larger devices retain Media3 defaults. Compare stalls and time to first frame before accepting this tuning. Never enable household telemetry for these measurements.

## P2 — after the acceptance checks

Resolve measured regressions first. Plan broader provider compatibility, guide data and commercial activation independently once onboarding, data isolation and playback pass device review. Keep household and public release decisions separate.
