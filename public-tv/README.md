# Cue Public for TV • 0.5.0 development build

Cue Public (version code 8, `me.cuetv.player`) is a standalone Android TV,
Google TV and Fire TV player. Bring an IPTV playlist, a Real-Debrid account
or both. Cue provides no channels, subscriptions or cloud account. Use only
authorized test media and controlled test accounts during development.

## Build and try it

From the repository root with JDK 17, Android SDK 35 and Node 22+ installed, run

    bash android/gradlew -p public-tv testDebugUnitTest assembleDebug

The debug APK is in `public-tv/build/outputs/apk/debug/`. Only the Gradle
launcher is reused. Keep the TV and Home apps, their data, services,
signing keys and release tags separate. To roll back a test installation,
remove only `me.cuetv.player`.

1. Launch offline and choose **Try the offline demo**. Home shows **Live TV**
   and **My videos**. Try the shortcuts, **All channels** and **All videos**.
   Six entries share five synthetic clips that play on repeat. Choose
   **Exit demo** to discard changes.
2. Choose **Set up on TV** to connect one service. Use **Accounts** on Home
   to add the other, replace a login, refresh or remove a service.
3. Reopen Cue. Each service refreshes independently. Test with one unavailable.
   Removing one should leave the other usable. Removing the last should
   return to the welcome screen.

## Sources and storage

- **IPTV** accepts one HTTPS M3U playlist up to 8 MiB. An Xtream login
  requests the provider’s `get.php` M3U export. Only HTTPS channels load.
  Full Xtream catalogs and guide data are outside this build.
- **Real-Debrid** takes a personal API token. The TV requests up to 100
  recent downloads (1 MiB response limit) and lists supported video file
  types with HTTPS links. The token goes only to the downloads API.
  Playback depends on link validity and device codecs. Cue cannot add
  downloads or search beyond that history.

The TV contacts providers and media hosts directly. An Android Keystore
key protects the profile and logins in an encrypted file outside backups.
Earlier single-playlist records remain readable. Catalogs stay in memory.
Preferences store favorite and resume identifiers as digests plus one
playback offset. Changing or removing a login clears its favorites and
progress. Rotating stream URLs can break matches. For Real-Debrid, Cue
uses the download ID when available.

## Phone setup

**Default build.** The QR page only launches the offline demo. Use a trusted
private IPv4 network. The TV serves that page over unauthenticated HTTP.
Never enter account details there. Manual TV setup works without a relay.
The [browser preview](../public-site/README.md) is a separate simulation.

**Configured build.** The HTTPS [Cue Connect service](../public-connect/README.md)
has no public deployment. For an approved private test, match the service’s
`CONNECT_ORIGIN` to the TV build’s `CUE_CONNECT_ORIGIN` environment variable
or `-PcueConnectOrigin` Gradle property. Use the exact HTTPS origin, without
a path or trailing slash. The Gradle property takes precedence.
The unit suite runs the Android relay client against the local Node service
through a temporary HTTPS endpoint. It requires loopback networking. The
separate [Compose test](../public-connect/README.md#test-the-complete-https-stack)
checks the deployment proxy and mobile form in Chromium.

Scan a fresh code, verify the origin and compare the six characters on both
screens. Choose one or both services and send. The phone encrypts the
details with AES-GCM. The one-use session lasts up to five minutes. Leaving
setup stops the TV from waiting. Review the proposed changes on TV and
choose **Connect accounts** or **Discard**. Cue checks every submitted login
before saving any and keeps services omitted from the submission.

## Remote and playback checks

Search and Favorites span both sources. In a list, Right opens options
to add or remove a favorite. Left opens Groups when there are multiple
channel groups. Back leaves a group, returns to Home or exits playback.
Check that focus returns to the selected item.

Channel Up/Down and Media Next/Previous move within the active list.
**Continue watching** can resume one seekable, non-live video at least
a minute long. Verify a cold restart with the item still listed. Test
transient failures, denied access, and leaving the app during a retry.
Playback should remain paused on return.

See [verification commands](../AGENTS.md#verification) and the
[device and rollout plan](../docs/DEVELOPMENT_ROADMAP.md). No billing,
subscription checks, automatic updates or production distribution are
included. The bundled `test.mp4` uses FFmpeg testsrc2. The Cue mark is
adapted from branding/cue-lockup-dark.svg. Repository license applies.
