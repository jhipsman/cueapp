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
favorites, subscription checks, QR activation or automatic updates yet.

The bundled test.mp4 was generated using FFmpeg testsrc2. The Cue mark is
adapted from branding/cue-lockup-dark.svg. Repository license applies.
