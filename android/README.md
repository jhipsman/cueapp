# Cue for TV

The Fire TV, Google TV and Android TV app. Its screens are native (Compose
for TV, the toolkit Google TV's own apps use) and talk to your Cue server
directly; videos play in its own player (Media3 ExoPlayer).

**Screens**: Who's watching?, then tabs along the top (Home, Shows, Movies,
Live TV, Search, My List and the profile). Home's banner is a rounded card
that shows whatever the highlight is on (its picture, logo artwork, scores
and story), with that picture glowing softly behind the whole screen; the
rows slide beneath it. A title's page fills the screen with its picture,
logo, IMDb, Rotten Tomatoes and Metacritic scores, who directed or created
it, Play or Resume and My List, a show's seasons and episodes, and More
Like This. Live TV lists the groups and channels with what's on now and next;
the full guide grid opens in the web view (as does Profile > Web version).

**Search**: what's popular until something's typed, then matches as you
type. Speak where the TV lets apps listen (Google TV, Android TV). On a Fire
TV, whose remote microphone belongs to Alexa, scan the QR code on Search with
a phone and type or say it there: the words show up on the TV as you go.

**Previews**: rest on a title's page and a muted moment of the episode or film
itself plays behind it (from the stream Play will use, so Play then starts
sooner). Home's banner holds still, so the rows stay quick.

**The remote**: Back in a page goes up to the tabs, then to Home, then out.
Coming back to a row or a title puts the highlight where it was.

**The player**: a rounded control panel with the time, speeds (0.5x to 2x),
Next episode, Other version, Audio, Subtitles and Surround. It plays MKV and
MP4, H.264, HEVC, AV1, 4K, HDR and Dolby Vision as far as the TV can,
decodes with the TV's own chip (FFmpeg only for sound it can't decode, such
as DTS), sends Dolby and DTS to a receiver or soundbar as they are (Surround
on, the default) or decodes them on the TV (off), and matches the TV's
refresh rate to the film's, or plays tunneled on TVs that stay at 60 Hz.
Skip Intro, the next episode at the credits, subtitles and frames on the
time bar are there too. Press up while playing for a stats line (picture,
frame rate, the TV's refresh rate, bitrate, buffer, dropped frames, the
decoder and how the sound leaves the TV).

## Install on a Fire TV or Google TV

1. On the Fire TV: Settings > My Fire TV > Developer options > turn on
   **Apps from Unknown Sources** (or **Install unknown apps** > Downloader).
   No Developer options? Settings > My Fire TV > About, then press OK on the
   device name seven times.
   On a Google TV: Settings > Apps > Security & restrictions > Unknown
   sources > turn on **Downloader**.
2. Install **Downloader** from the Amazon Appstore (Fire TV) or the Play
   Store (Google TV).
3. In Downloader, enter your Cue server's address followed by `/tv.apk` (for
   example `https://cue.example.com/tv.apk`, or `http://192.168.1.20:8264/tv.apk`
   at home) and install.
4. Open Cue, enter the server's address, sign in, and pick your profile.

To update: Cue offers each new build itself. When there's one, a card says
**A new version of Cue is ready** on opening (and Profile shows **Update
Cue**): choose Update, and Android's installer asks to install it over this
one. The first time, Android asks you to allow Cue to install apps (on a Fire
TV: Settings > My Fire TV > Developer options > Install unknown apps > Cue).
Or do step 3 again: each new build installs over the last.

## Cue Home: Cue as the TV's home screen

The same app in a second build, `cue-home.apk` (it installs beside Cue,
signed in the same way), for Google TV and Android TV: the remote's Home
button opens it, and its Home page has what you were watching (from Cue,
and from Netflix and the other apps), Live TV on now, your services, your
apps, and Cue's rows; the side menu adds **Apps** (everything on the TV).
Not for Fire TV: Amazon doesn't let another app be the home screen. What
differs from Cue is in `app/src/home` (and `app/src/tv` for Cue's side).

1. Install it with Downloader from `http://<your Cue server>:8264/home.apk`.
2. **From the TV alone**: open Cue Home, then Settings > Cue Home > **Turn on
   the Home button** (Accessibility > *Cue Home: the Home button*). The
   remote's Home button then opens Cue Home.
3. **Once, from a computer** on the same Wi-Fi, for the rest (starting on
   Cue Home after the TV restarts, and the other apps' Continue watching):
   - On the TV: Settings > System > About, press **Android TV OS build**
     seven times; then Settings > System > Developer options > **USB
     debugging** on. (Many Google TVs, TCL's among them, have no *Wireless
     debugging*: USB debugging also works over Wi-Fi.)
   - On the computer, with Android's platform-tools (on Windows: `winget
     install Google.PlatformTools`): `adb connect <the TV's address>` and
     allow the computer on the TV, then run `scripts/use-cue-home.sh <the
     TV's address>` (or `scripts\use-cue-home.bat`). `use-original-home`
     puts the TV's own home screen back.
4. **On a slow TV** (most TVs with Google TV built in): a new install runs
   uncompiled for days. `adb shell cmd package compile -m speed -f
   app.cue.home`, then `adb shell am force-stop app.cue.home`, makes it
   smooth at once. Cue Home starts in Light mode on these TVs (Settings).

The Home button service and the setup scripts follow Horizon Home Kit's
(github.com/jyotiprakash101/horizon-home-kit, MIT licence).

## How it is built

GitHub Actions (`.github/workflows/android.yml`) builds both on every change in
this folder and publishes `cue-tv.apk` as the `tv-latest` release and
`cue-home.apk` as `home-latest`. To build them yourself: Android Studio, or
`./gradlew assembleTvRelease assembleHomeRelease` with the Android SDK. The
screen pictures: `./gradlew testTvDebugUnitTest testHomeDebugUnitTest`
(`app/build/screens`, `app/build/screens-home`).

`app/cue-tv.keystore` signs every build with the same key, so updates
install over the app already there. It is in the repository on purpose, for
a personal, sideloaded app: anyone could sign an APK with it, so only install
Cue from your own server or this repository's releases.
