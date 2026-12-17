# Cue Public for TV • development build

A separate Android TV, Google TV and Fire TV player. The Android package is
`me.cuetv.player`. It does not sign into a Cue server, read the household
database or import configuration from Cue TV or Cue Home. Leave those apps
installed. Never point this build at personal infrastructure or supply
household credentials for testing.

From the repository root with JDK 17 and Android SDK 35 installed, run

    bash android/gradlew -p public-tv testDebugUnitTest assembleDebug

Only the Gradle launcher is reused. Open the separate public-tv directory
in Android Studio. Use a separate signing key for any future production build.
Do not publish under the existing TV or Home release tags.

## Smoke test

1. Check that Cue TV still launches independently. Install the public debug
   APK alongside it. Start Cue Public offline and choose Try the offline demo.
2. Select Color and motion. The three-second synthetic clip should loop.
   Verify Back, exit demo, and return to setup.
3. Use a test HTTPS M3U URL or a provider's HTTPS Xtream get.php login.
   Verify channel names, groups, remote navigation and playback.
4. Force stop and reopen. The app should refresh from the saved source.
   Remove the playlist and reopen to verify the welcome screen.
5. Verify the original app retains its sign-in and services. Remove only
   me.cuetv.player to roll back this installation.

The provider URL is encrypted using Android Keystore and stored in the
app's no-backup directory. Playlist contents stay in memory. The public
player contacts user-selected providers and stream hosts directly.
No analytics, public account service, billing or pairing backend is included.
Use trusted test playlists only. This is a debug prototype. Audit provider
traffic, media library logging and device compatibility before distribution.

Only HTTPS sources and HTTPS channels are supported. Imports are capped at
8 MiB. Xtream uses the M3U export, not the entire catalog API. No EPG,
subscription checks, cloud activation or automatic updates yet.

The bundled test.mp4 was generated using FFmpeg testsrc2. The Cue mark is
adapted from branding/cue-lockup-dark.svg. Repository license applies.

## Phone pairing in 0.2

Select Set up with phone on a trusted private LAN. Open the QR address in
a browser on that network. Match the six characters, set a display name,
and select a test HTTPS playlist, Xtream export or the offline demo.
No mobile installation is needed. Guest isolation or a VPN may prevent
local access. Manual TV setup remains available.

The TV serves a temporary HTTP form bound to its private IPv4 interface.
The QR fragment supplies a one-use AES-GCM key. Only the encrypted message
is posted back. The listener expires after five minutes or one valid
submission. The display code identifies the session, not the server's
identity. The HTTP page itself can be modified by an active network attacker.
Use test accounts only. Require authenticated delivery of the phone client
before production. The hosted browser demo uses sample data and a separate
temporary relay, and never needs access to the household deployment.

Run the JVM tests and checks/phone.cjs after building. The fixed AES-GCM
test vector must pass in both runtimes. Also test on a physical TV before
release, including leaving setup, rescanning and rejecting old codes.

### Navigation and performance checks (0.3.1)

With multiple groups, Left on a channel opens Groups. Back cancels the
picker and returns to the same list. Back from a filtered channel list
returns to All channels. Playback and group changes remember row positions
until the source changes. Verify pressing Back while importing, quickly
retrying, and cancelling Remove source on the target TV.

The import regression fixture streams 20,000 rows, verifies group order
and checks cancellation and the byte limit. JVM timings are diagnostic,
not a physical TV benchmark.

### 0.4.0 TV controls

Use Search to match words across channel and group names. Press Right on
a channel to add or remove a favorite. Favorites are local to this TV.
They use a digest of each stream URL, so rotating provider URLs may need
to be starred again. Removing the source clears favorites. Demo changes
are temporary. Back from playback restores the previous list position.

### 0.4.1 playback

Channel Up/Down or Media Next/Previous changes streams within the active
list. Back restores the current channel in that list. Only the demo loops.
One seekable video at least a minute long can resume on the same device
when its URL is unchanged. The display preferences store its URL digest
and offset, cleared with Remove source. Live and short clips are excluded.
Transient timeouts and server errors have a bounded retry budget. Access
denials and unsupported formats go directly to manual controls.

Test on hardware with a licensed playlist. Switch repeatedly, go Home
during a reconnect, verify silent background, then return and press Play.
Check the last video after a cold launch and after removing the source.
