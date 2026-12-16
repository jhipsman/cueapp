# Reviewing TV navigation

Use the TV app workflow screens and the Android TV walkthrough together.
The static captures use generated placeholders. The walkthrough navigates
with a remote on an emulator. Check a real TV for display scaling and motion.

* On Home, the closed sidebar should end before the Play button. The current
  section has a soft background and accent marker. Remote focus is white.
* Press Left, move through the rail, then press Right into the current page.
* Check that Play, My List and More info remain distinct from the next row.
* On a title, move through Play, list, like and dislike. Check captions and
  verify that leaving the row does not move the season selector.
* Check guide navigation, a long channel title and a return from playback.

Keep 44 dp actions and the more compact guide filters separate. Preserve the
fixed rail layout and animate opacity only to avoid remeasuring each item.
