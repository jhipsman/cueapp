# Cue on Apple TV

A native Apple TV app for your Cue server, in the look of Apple's own TV apps:

- **The look of Cue on Fire TV / Google TV**: a side menu (Search, Home,
  Movies, Shows, Live TV, Sports, Browse and the profile), the highlighted
  title's picture behind the page, and cards that lift when highlighted.
- **Home** shows available Continue Watching titles as the catalog loads.
  Home, Movies and Shows share the current profile’s results. The
  banner follows the highlight. Other rows include On Now (live
  channels), Continue Watching and rows of posters that lift and catch the
  light when focused.
- **A title's page**: the artwork big, Play or Resume, My List, a show's
  seasons and episodes, More Like This.
- **Live TV**: a programme guide with channel tiles, shows across a timeline,
  a line at now and LIVE on what's on; press and hold a channel for
  Favorites.
- **Browse**: Top 10 and Coming Soon (Remind Me on a film not out yet),
  then each streaming service, collections and film series.
- **Ask Cue**, from the top of Search: ask for something to watch.
- **Thumbs** on a title's page; press and hold a card on Continue Watching
  to remove it, or Not for Me on any card.
- **Playing in Apple's own player**, with Skip Intro and Skip Recap, Up
  Next at the credits (the picture steps aside and the next episode counts
  down from 20), speeds and Other Version. Files Apple's player
  can't open (MKV) are converted by your Cue server as they play, keeping
  4K, HDR, Dolby Vision and surround; it resumes where you left off and
  plays the next episode at the end.

## Installing it (free Apple ID, no paid developer account)

You need a Mac with Xcode 15.2 or later and its tvOS platform (Xcode >
Settings > Components). An older Mac can't run the newest Xcode: take the
newest one its macOS allows from developer.apple.com/download/all (Xcode 15.2
on Ventura, 16.2 on Sonoma) rather than the Mac App Store.

1. Clone this repository in Xcode (Integrate > Clone, with a GitHub account
   added under Xcode > Settings > Accounts), or download it (Code > Download
   ZIP on GitHub), and open `appletv/CueTV.xcodeproj`. To see it without an
   Apple TV, pick an Apple TV simulator and press Run.
2. Xcode > Settings > Accounts: add your Apple ID.
3. Click "CueTV" in the left column, then the CueTV target > Signing &
   Capabilities: tick "Automatically manage signing" and pick your
   "(Personal Team)". If Xcode says the bundle identifier is taken, change
   `me.cuetv.appletv` to something of your own, like `me.cuetv.appletv.yourname`.
4. On the Apple TV: Settings > Remotes and Devices > Remote App and Devices.
   With the Mac on the same network, Xcode > Window > Devices and Simulators
   shows the Apple TV: click Pair and type the code the TV shows.
5. Pick the Apple TV at the top of Xcode's window and press Run (▶).

With a free Apple ID the app stops opening after 7 days: open the project
and press Run again to renew it. To update, Integrate > Pull (or download
again) and press Run.

If the Apple TV doesn't appear under Discovered: keep it on the Remote App
and Devices screen, put both on the same network (not a guest network),
restart the Apple TV and quit and reopen Xcode.

If Xcode says the Apple TV's tvOS is newer than it supports, your Mac's
Xcode is too old for that Apple TV; OpenCore Legacy Patcher can put a newer
macOS (and Xcode) on an older Mac.

## Testing Apple TV

From the repository root, run `sh tools/appletv/check.sh` with Swift 5.9+
and Python 3.9+. This parses the app and runs Swift model and stream tests,
plus loopback HTTP fixture tests. Only Xcode builds the tvOS target.

Pushes that change Apple TV build the simulator app and UI tests on GitHub's
Mac runners. The simulator opens ten screens against a local test server.
The workflow checks that Home requested the progressive feed and reached
the featured title. An XCUITest then sends Siri Remote button presses
through Home, Movies, Shows and title details. It checks the focused
control after each move, including Back from a title.
Download `apple-tv-screens` from the workflow run.
Only a push to main updates the shared `appletv-shots` branch.

Run the remote test locally with the stand-in server below running.
Choose the CueRemoteTests scheme and an Apple TV simulator, then
Product > Test. For regular app use, choose the CueTV scheme.

To inspect a screen locally, run `python3 tools/appletv/fake_cue.py 8899`.
Set the Debug scheme's Run arguments to
`-server http://127.0.0.1:8899 -profileToken shots -profileName Sam -shot home`.
Available screens include home, title, browse, top10, coming, ask, upnext,
live, sports and person. Remove the test arguments before using a real account.

## Device checks before promotion

- Return to the Apple TV Home Screen. Check the Cue mark with and without focus, then move Cue to the top row and check the Top Shelf artwork.

- Launch with a saved profile, an expired PIN token and an offline server.
  Check Retry and Change Server. Verify that other profiles never see
  the previous profile's titles, reminders or search results.
- Slow the feed after the first row. Select a resume card, switch quickly
  between Home, Movies and Shows, then open a title and press Back.
  Check that the selected card stays visible as additional shelves load.
- Use Left, Up, Down, Right, Select and Back on the Siri Remote. Repeat
  with Reduce Motion enabled. Check a long title and missing logo.
- Resume a film and an episode. Try a different version, interrupt a
  stream, background while paused, then return. Verify the saved position,
  one Next Episode transition and the selected audio/subtitles.
- Try hidden favorites, a channel switch during a slow tune and a failed
  direct stream with a working server relay. Check for stale audio after
  leaving playback. Verify 4K, HDR, surround sound and Infuse on hardware.
