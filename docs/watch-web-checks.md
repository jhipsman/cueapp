# Household Watch web checks

After building `web`, run `npm run test:watch` there with Playwright
Chromium installed. It loads the built app with an isolated catalog and
sample movie. Repeat on the target TV browser, desktop and phone.

For startup, sign in and open Home with a cold browser cache. Slow down
a catalog provider on a test server. An unrestricted profile with saved
progress should see eligible unfinished titles while metadata loads.
Select one before the rest arrive. Check that focus and the banner's
Play target survive the update. Repeat for Movies, Shows, a restricted
profile and a profile with no history. Leave Home mid-load and switch
profiles. Earlier titles must never appear on the new profile.

The web app opts into `GET /api/watch/home?progressive=1` while downloading
the Watch bundle. It reads newline-delimited JSON. Each `partial: true`
record replaces the visible rows and the last record is a complete Home.
Verify the proxy streams each record, no response is cached and a broken
connection leaves visible cards usable. A plain `GET /api/watch/home`
still returns one JSON object for existing clients. The browser also
accepts a single JSON reply from an older server.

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
