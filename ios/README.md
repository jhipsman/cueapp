# Cue on iPhone

Cue's web app in an iPhone app (iOS 17 or later): the same screens and the
same player as Cue in a phone browser, from your server, so a server update
updates the app too.

- **The first time**, type your server's address, then sign in on Cue's own
  page (two-step codes and profiles included). **Change server** is on the
  sign-in page, and on the page shown when the server can't be reached.
- **Films, episodes and full-screen channels** turn the phone sideways and
  hide the clock. The player's full-screen button turns it upright and back.
- **Links** to other sites open in Safari, and Infuse or VLC in their own
  apps. Downloads end in the share sheet.
- **Not yet**: alerts on the phone (iOS gives web push only to Safari and
  home-screen websites), and nothing is kept for watching offline.

`CuePhone/WebApp.swift` is the web view and what surrounds it;
`CuePhone/page.js` runs in Cue's pages before their own code (full screen,
no zooming when typing). The web app knows it's in the iPhone app from
`web/src/phoneApp.ts`.

## Building

The project file is made from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
cd ios && xcodegen generate && open CuePhone.xcodeproj
```

The "iPhone app" GitHub workflow builds it and photographs its screens,
showing the branch's web app in demo mode from `tools/apple/fake_web.py`.
