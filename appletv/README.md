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
- **Live TV** shows what’s on now and coming up in the programme guide.
  Press and hold a channel for Favorites. The guide decodes listings in
  the background and retries pending or failed requests every 30 seconds
  while open. Changes to Favorites and hidden channels appear after Cue
  saves them. If a change fails, the previous order stays in place.
  Select a past or upcoming programme to check its airtime. Multiview
  releases hidden tiles when the layout shrinks and stops tuning while
  the app is in the background.
- **Browse**: Top 10 and Coming Soon (Remind Me on a film not out yet),
  then each streaming service, collections and film series.
- **Ask Cue**, from the top of Search: ask for something to watch.
- **Thumbs** on a title's page; press and hold a card on Continue Watching
  to remove it, or Not for Me on any card.
- **Release reminders**. Hold Select on a movie in Out now and choose
  **Dismiss Reminder**, or use the same button on the title page. This
  clears the current profile’s reminder across Cue and leaves My List,
  viewing progress and ratings alone. **Profile → Playback → Release
  reminders** hides the Out now row and its screensaver suggestions for all
  profiles on just this Apple TV. A movie in another row can still appear.
  This preference leaves phone and live channel notifications alone.

## Watching movies and episodes

Cue’s controls run on top of AVPlayer. To use the standard tvOS controls,
choose **Profile → Playback → Player controls → Apple TV** before opening
a movie or episode. Live TV, recordings and external Infuse playback keep
their own controls.

| On the Siri Remote | What happens in Cue |
| --- | --- |
| Play/Pause, or Select with the controls hidden | Pause or resume. Controls hide after five seconds of uninterrupted playback. |
| Down with controls hidden | Show controls. Move between buttons and press Select. |
| Left or Right with controls hidden | Jump ten seconds. The control bar also has ten-second jumps and Start over. |
| Up to the timeline, then Left or Right | Preview a position. Repeated moves cover more time. Select jumps there and Back cancels. Images depend on the stream. |
| Episodes | Choose a season and an aired episode without leaving playback. Selecting the current episode returns to it. |
| Audio & Subtitles | Choose among tracks in the playing version. The startup preference stays in Playback settings. |
| Current speed (1× by default) | Choose 0.5× to 2×. |
| Other version | See which version is playing. Select to switch source at the current position, keeping your pause state and speed. |
| Back | Close a menu, cancel a preview, hide the controls or leave playback, one step at a time. |

Skip Intro and Skip Recap depend on the timing information available for
the playing version. Cue sends the full video length when it becomes
available. With a valid credits marker, choose the next episode or Watch
Credits. Cue counts down for up to 20 seconds of playback, pausing while
buffering or using menus. Watch Credits lets the episode finish before
advancing. Without a marker, Next Episode remains available manually and
autoplay waits for the video to end. Turn off **Profile → Playback →
Autoplay next episode** to stop when the episode ends.

Cue saves progress periodically, after a successful restart and on exit.
For files that require conversion, Cue uses the actual start of the stream to calculate the
position. Seeking outside the available video can take a moment while
your server starts another stream.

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
5. Choose Product > Scheme > CueTV and select your Apple TV as the destination.
   Press Command-R to install and open Cue. In this project, Run also launches
   Cue if Xcode happens to select CueRemoteTests. Use that scheme with
   Command-U only for the simulator checks below.

With a free Apple ID the app stops opening after 7 days: open the project
and press Run again to renew it. To update, Integrate > Pull (or download
again) and press Run. Keep the same team and bundle identifier on updates so
Xcode replaces the copy you already use. On the TV, open **Profile → About**
and look for **Cue for Apple TV**. The menu and title row changes are in
**Version 1.0 (build 2)**. The separate Cue server version can differ.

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
Mac runners. A disposable simulator opens ten screens against a local test
server. The workflow checks the progressive Home feed, featured title and
distinct captures. With the simulator-only flag `-checkLayout YES`, Home,
title details, Ask Cue and Live TV also check that expected text regions
were measured and do not overlap. This uses no network diagnostic viewer.

XCUITest uses Siri Remote commands to navigate Home, Movies, Shows, Search,
Ask Cue, Settings, Sports, Browse and title details. The Browse fixture
holds its response until the remote changes direction or cancels and
re-enters the page. A second fixture fails
the first Browse request so the remote must reach Try Again. Settings
checks include scrolling past an expanded profile QR code and returning
to the correct section. It checks the focused control after
each move, including Back to the exact card that opened a title. It dismisses
a synthetic release reminder and checks that the same movie is still in
Continue Watching. It also scrolls into Live TV Favorites, selects an
unavailable channel and returns to the same row. A Multiview test checks
that two tiles load, only the focused player is unmuted, and Back returns
to the guide. Player tests cover a failed start, Retry, the seek bar,
preview cancellation, the embedded subtitle track, changing speed and Back.
The movie test switches sources while paused and checks the position and
speed. The series test resumes an episode and checks that a pinned score and a long
reminder stay clear of the title and timeline. It opens Episodes, checks
that the overlays hide, then moves to the next episode before returning
to the original poster. The 90-second video with a visible clock and subtitle track lives only in
tools/appletv. It is excluded from the app target.

The title tests use three additional fixture profiles with `-shot home`.
`shelf-shots` includes a 20-film strip and six more collections of
different lengths. The remote goes beyond the first screenful, switches
between long and short rows, opens details, then returns through the rail
and after a visit to Shows. Home, Movies and Shows keep independent
positions until you leave the profile.
`late-hero` sends only Continue Watching until the viewer opens Signal
Fire. The title should open even though the featured buttons are still
missing. Once they arrive, Back should highlight Signal Fire again.
The Browse test opens a service, descends through six title rows, returns
to its original poster and opens a film from the last row of a series.
`refresh-shelves` holds the full catalog until Signal Fire opens. Back
should return to the wide Continue Watching poster even though the same
movie now also appears in Out now above it.
The series walkthrough switches seasons, plays a specific episode,
opens the actor currently highlighted, then opens a related title.
Back must return to the same episode, actor or poster each time.
On the Household development branch, the workflow also builds the CueTV
scheme in Release for the simulator without signing. It checks the executable
and compiled artwork and excludes viewer settings and the sample video.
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
- Move at least eight posters right, then down through a mix of short and
  long rows. Select a title, return with Back and go up to the first row.
  Verify both the focused poster and its caption remain visible. Repeat
  with fast touch-surface swipes and while new titles are arriving.
- Resume a film and an episode. Try a different version, interrupt a
  stream, background while paused, then return. Verify the saved position,
  one Next Episode transition and the selected audio/subtitles.
- In the stand-in server, hold Select on Signal Fire under Out now.
  Dismiss the reminder and verify the card remains in Continue Watching.
  Restart the fixture to restore the reminder. Hide and restore Out now
  under Profile → Playback and check both Home and Movies.
- Resume a title, pause, choose Start over and leave once the clock reaches
  zero. Reopen the title and verify the old resume time is gone. On a show
  with no timing data, verify the last scene plays all the way to the end.
- In Cue controls try a long seek on a converted episode, a seek back
  before the resume time, choosing another season, Watch Credits and
  autoplay off. Try the Apple TV controls again before promotion.
- Try hidden favorites, a channel switch during a slow tune and a failed
  direct stream with a working server relay. Check for stale audio after
  leaving playback. Verify 4K, HDR, surround sound and Infuse on hardware.
- Change Multiview from nine tiles to two while the last channel loads.
  Check that only visible tiles continue playing and that audio follows
  focus. Move the ninth channel to the first tile, expand to nine again
  and check that each channel appears once. Open one full screen, return,
  then background and reopen Cue.
  Try the same interruption while paused in a recording. Leave the
  player open longer than three minutes and check for stray idle slides.

## Remote diagnostics on a trusted home network

1. When updating, stop the old viewer with Control-C first. Use the viewer
   and app from the same ZIP so both recognize the same events.
   On the Mac, unzip the project into a writable folder. Open Terminal there and run
   `bash appletv/Start.command` (or `bash Start.command` inside appletv). Requires Python 3.9+
   and Xcode with tvOS. Allow inbound connections for Python on your home network.
   If a VPN hides the Mac's LAN address, append `--ip` and the Mac's Wi-Fi IPv4 address.
2. Leave Terminal open. The script opens the [local viewer](http://127.0.0.1:8798/)
   and writes an ignored CueTV/Local.xcconfig. Open CueTV.xcodeproj **after** starting it.
   Use the CueTV scheme, your usual signing team and bundle ID, and Run in Debug on
   your Apple TV. Allow Local Network if prompted. A signed-in, foreground session
   sends a heartbeat about every two seconds. No attached debugger is needed.
3. From Home press Back, Up to Search, Select, then Select on Ask Cue. Return with Back.
   Move down the side menu to Profile, select it, move down to Playback and press
   Select. Subtitles should highlight. Repeat the path where controls stop responding.
4. Save report exports a local JSON file. For optional live review, use the owner-only
   diagnostics link on the **same Mac** in Chrome. Expand Share in the local viewer,
   paste the viewer code into that private page and choose Share live. Grant local
   network access to the page. Never post that code or the local config. Leave the tab
   open and notify the reviewer. Stop clears the shared feed. Closing the tab stops
   forwarding and the private workspace discards disconnected feeds after 15 minutes.
5. Control-C in Terminal stops reception and invalidates the sharing code. For normal
   builds remove CueTV/Local.xcconfig and rebuild, or use Release. If the Mac address
   changes, run the script again and rebuild. Do not distribute configured Debug apps.

Only fixed codes are sent. No titles, queries, screenshots, account data, URLs, audio
or raw device logs. The TV sends signed, unencrypted HTTP events to the Mac on TCP
8799. Use only on a trusted LAN. Never forward this port. Only loopback can read the
Mac viewer. It keeps the last 500 events for up to 15 minutes in memory. A page name
refers to the underlying rail page even when a detail screen covers it.

Look for a wide card or poster focus event, Select, a navigation push, then
Details opened and Details loaded. The card press signal is optional and can
also occur during a long press. If the poster stays focused for over a
second after Select with no sign of a press or navigation, the viewer
flags that click. Details failed to load means the app reached
the title screen but its request failed. The viewer reports repeated inputs
once per burst and resets the count on focus changes or observed actions.

Treat flags as leads. Three identical presses within four seconds without a focus
change can indicate a boundary. A missed rail Select or delayed transfer can also be
loading. Swipes may produce only focus updates. The layout check compares stable
frames in Home, Live TV, title and Ask Cue headers, Search and Settings
controls, the focused poster and its captions, and the player title,
episode line, timeline, controls and hints. A focused poster outside the
visible rows or a caption under the banner raises a separate warning.
Only the warning code leaves the TV. It cannot see every rendered
glyph. A main thread delay means the app took a late sample. A lost heartbeat can mean
backgrounding, a network failure, a hang or a crash. Use Xcode device reports for
crash stacks. There is no automatic screenshot or crash upload.
