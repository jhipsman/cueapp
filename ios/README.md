# Cue on iPhone

A native SwiftUI app for your Cue server, for iPhone (iOS 17 or later).

It looks like Cue on the phone website and the TVs: Sora and IBM Plex Sans,
graphite greys with your profile's colours, the picture's colour glowing
behind each page, white pills, and a floating bar along the bottom (Home,
Movies, Shows, Live TV, Browse). The header has the Cue mark, Ask Cue,
search and your profile (My List, Settings, Switch Profile).

- **Sign in** with your server's address, username and password, and the
  code from your authenticator app when two-step sign-in is on. Then choose
  who's watching.
- **Home**: the featured title, a greeting with what's waiting, then Cue's
  rows. Movies and Shows are the same, one kind each, with genre chips.
  Press and hold a card for Play, My List, Not for Me or Remove.
- **A title's page**: the picture whole at the top, Play or Resume, My
  List, thumbs, Share, IMDb and Rotten Tomatoes, Remind Me for films not out
  yet, seasons and episodes (Mark Watched, Notify Me), the film series, the
  cast and More Like This.
- **Search**: suggestions and genre tiles before you type, then results.
  A genre's page keeps loading as you scroll, sorted Popular, Newest or Top
  rated.
- **Browse**: Top 10, Coming Soon, My List, your services, collections,
  film series and genres. **Ask Cue** answers with picks.
- **Live TV**: what you last watched with LIVE on it, your lists, a channel
  search, and On Now or the Guide (a grid of the next six hours with a line
  at now, swiped sideways).
- **Settings**: your colours (kept with your profile everywhere), autoplay
  the next episode, skip intros by themselves, subtitles, switch profile,
  change server, sign out.
- **Playing** uses Cue's own player, sideways: tap for the controls, double
  tap a side to skip 10 seconds, pinch to fill the screen, swipe down to
  close. Skip Intro, Next Episode, Episodes, Audio & Subtitles, speed, other
  versions, AirPlay and picture in picture. Live channels have channel up
  and down and a Channels list. Cue resumes where you left off, saves your
  place every 15 seconds and moves on to the next episode.

Files iOS can't open (MKV) are converted by Cue as they play, as on Apple
TV. Moving past what's been converted so far opens it again from there.

## Building

The project file is made from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
cd ios && xcodegen generate && open CuePhone.xcodeproj
```

The app compiles the Apple TV app's server and data code from
`appletv/CueTV` (`Cue.swift`, `Models.swift`, `HomeStream.swift`,
`Theme.swift`, `LivePlaybackSupport.swift`, `ArtworkStore.swift`,
`PlayerTimeline.swift`, `CueMarkShape.swift`), so a
change there affects both apps. The "iPhone app" GitHub workflow builds it
and photographs its screens against `tools/appletv/fake_cue.py`.
