# Cue on iPhone

A native SwiftUI app for your Cue server, for iPhone (iOS 17 or later).

Every screen is SwiftUI, drawn from the web app's own sizes, icons, type and
colours at phone width, so the two look the same side by side. When the web
app's phone layout changes, change it here too. `CueIconPaths.swift` holds
the web app's icons as plain paths; `tools/apple/phone_icons.py` makes it
again from `web/src/components/Icon.tsx`.

| File | What it draws |
|---|---|
| `PhoneLook.swift`, `CueIcon.swift` | Type, colours, glass, buttons, cards, icons |
| `PhoneShell.swift` | The header, the bottom bar, More, the profile menu |
| `HomeTab.swift`, `BrowseTab.swift` | Home, Movies, Shows, Browse, Top 10, Coming soon, My List |
| `NoticesPage.swift` | Notifications, behind the account button |
| `TitlePage.swift`, `SearchTab.swift`, `AskPage.swift` | Titles, people, Search, genres, Ask Cue |
| `LiveTab.swift`, `SportsPage.swift` | Live TV, the guide, Sports |
| `SettingsPage.swift`, `ProfilesPage.swift`, `ReportsPage.swift`, `YearPage.swift`, `SignIn.swift` | Settings, profiles, reports, Your year, signing in |
| `PlayerScreen.swift`, `PhonePlayer.swift`, `PhoneSubtitles.swift` | The player's controls, what plays, subtitles |

The player turns sideways. Tap for the controls, double-tap a side to go 10
seconds, pinch to fill the screen, swipe down to close.

Not here yet: trailers, the TV remote, watch parties, recordings and
Multiview, and alerts on the Lock Screen (Cue on the Home Screen from Safari
has those).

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
and photographs its screens against `tools/appletv/fake_cue.py`, onto the
`iphone-shots` branch.
