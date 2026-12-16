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

The emulator checks OK into Settings, Back to the same item, then Right to
enter again. On slower devices also test Light mode. Confirm startup never
covers a ready screen and a menu overlay suspends background video previews.
For speed comparisons separate startup from menu transitions and compare
identical hardware and profiles. Ignore frame samples with zero frames.
