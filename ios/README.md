# Cue on iPhone

A native SwiftUI app for your Cue server, for iPhone (iOS 17 or later).

- **Sign in** with your server's address, username and password, and the
  code from your authenticator app when two-step sign-in is on. Then choose
  who's watching.
- **Home**: the featured title, then Cue's rows. A Continue Watching card
  plays on a tap; press and hold a card to remove it or say Not for Me.
- **A title's page**: Play or Resume, My List, thumbs, Remind Me for films
  not out yet, seasons and episodes (Mark Watched, Notify Me), the film
  series, the cast and More Like This.
- **Search**: suggestions and genre tiles before you type, then results.
- **Live TV**: what's on now and next, Favorites, Recent and each category.
  Swipe a channel to add or take away a favourite.
- **My List** and **You** (switch profile, autoplay the next episode, change
  server, sign out).
- **Playing** uses Apple's own player: scrubbing, AirPlay, picture in
  picture, subtitles and audio tracks. Cue resumes where you left off, saves
  your place every 15 seconds and moves on to the next episode.

Files Apple's player can't open (MKV) are converted by Cue as they play, as
on Apple TV. Skipping far ahead in one only reaches what's been converted so
far.

## Building

The project file is made from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
cd ios && xcodegen generate && open CuePhone.xcodeproj
```

The app compiles the Apple TV app's server and data code from
`appletv/CueTV` (`Cue.swift`, `Models.swift`, `HomeStream.swift`,
`Theme.swift`, `LivePlaybackSupport.swift`, `ArtworkStore.swift`), so a
change there affects both apps. The "iPhone app" GitHub workflow builds it
and photographs its screens against `tools/appletv/fake_cue.py`.
