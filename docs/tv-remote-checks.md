# Household remote regression checks

Use a demo profile. On Android TV and Cue Home, press Back from a row.
The current menu label should expand. Move rapidly past Movies to Shows,
press OK before the preview finishes and verify focus enters Shows.
Repeat using Right. Back should return to Shows on the rail, then Home.
Try a slow or empty Browse page and verify the rail remains usable.
Open a title, then another title, and back out one level at a time.

In Watch on a TV, open a modal. Verify arrows stay inside it and never
select disabled controls. Move immediately after entering a page, then
wait two seconds and confirm the delayed restore does not steal focus.
Check password entry, search and the program guide separately.

## Household Watch web checks

After building `web`, run `npm run test:watch` there with Playwright
Chromium installed. It loads the built app with an isolated catalog and
sample movie. Repeat on the target TV browser, desktop and phone.

1. In Browse, enter a service and open a title that appears in two rows.
   Press Back twice. Check the exact card in the second row, then the
   service tile. Repeat with the keyboard. Moving or tapping during a slow
   response should cancel delayed focus changes.
2. Open More, Profile, Ask Cue and the player speed menu. Verify focus
   stays in each menu and returns to its button. In the speed menu, test
   both Escape and webOS Back (code 461). The first press closes the menu
   and the second leaves playback. Back from a recommendation
   returns to the same pick. Switching profiles clears the conversation.
3. Play, seek past 30 seconds, pause, leave and resume a long sample.
   Repeat dedicated Play and Pause keys. Test an interrupted stream, a
   slow progress response, rapid version changes and exiting during startup.
4. Switch live channels quickly. Check catch-up and timeshift separately.
   Hide and restore Multiview. Only the audible tile should have sound.
   Repeat in Light mode and check the two-tile limit and static focus ring.
5. With previews enabled on desktop, cover the banner with More, scroll
   past it, then hide the page. Confirm each releases the preview video.
   With Light mode enabled, confirm there are no preview requests.

## Android emulator and hardware

The emulator checks OK into Settings, Back to the same item, then Right to
enter again. On slower devices also test Light mode. Confirm startup never
covers a ready screen and a menu overlay suspends background video previews.
For speed comparisons separate startup from menu transitions and compare
identical hardware and profiles. Ignore frame samples with zero frames.
