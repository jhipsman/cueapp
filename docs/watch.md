# Watch

Watch is the streaming side of Cue. Open it with **Watch** at the top of any page, or go to `/watch`. It looks and works like a streaming service: a banner, rows of artwork to scroll through, a search box, and a **Play** button on everything.

It needs something to play from: a [stream add-on](#stream-add-ons-comet-torrentio-mediafusion) such as Comet, or [Premiumize](downloads.md#premiumize), or both. The player streams straight from them; nothing is downloaded to your server. For IMDb ratings, add an optional OMDb key. Watch it in a browser, or in the [TV and Apple TV apps](#the-apps).

Someone not signed in who opens Cue's address sees its front page first: what Cue is, clips of the app playing, a short commercial, and how to put Cue on a Fire TV, a phone or an Apple TV, with **Sign in** at the top. Signed in, Cue opens straight to Watch. A link to anywhere else in Cue goes to sign-in and then there.

## Streaming only

Cue starts as a streaming app: opening it goes to **Who's watching?** and then Watch, and Settings shows only what streaming needs:

- **Streaming**: Premiumize, stream add-ons (Comet...), picture quality (best, up to 1080p, or up to 720p as a data saver on hotspots), and the switch below.
- **Torrent sites**: the fallback search when no add-on has a stream.
- **Movie info and ratings**: the TMDB key, and OMDb for IMDb ratings.
- **Accounts** and **System** (updates, backups, logs).

The library manager (downloading to this computer, Usenet, the torrent client and VPN, music, books, Plex/Jellyfin/Emby) is hidden and its automatic searches rest. Nothing is deleted: switch **Streaming only** off in Settings > Streaming and it all comes back. A new install can start with the full manager by setting `CUE_STREAMING_ONLY=0`.

## Profiles

Cue works like Netflix for a household: one sign-in, then **Who's watching?** and a profile per person. Each profile has its own Continue Watching, My List and progress, so one person's show doesn't move another's along.

- **The main profile** is the account owner's (made from your account when you first open Watch). Only it can change settings, open the library manager, or add, edit and remove profiles. Cue checks this itself, so another profile can't get round it from the browser.
- **Add profiles** under your avatar (top right) > **Manage profiles**: a name, a picture (a fox, a unicorn, a game controller... or just the initial) and a color, up to 6.
- **Lock a profile with a PIN** (4 digits) in the same place. Put one on the main profile so nobody else can open settings. Changing a PIN signs every device out of that profile.
- **Kids' profiles: an age limit.** In **Manage profiles**, give a profile an age limit: little kids (G, TV-Y, TV-G), kids (up to PG and TV-PG), teens (up to PG-13 and TV-14) or adults (up to R and TV-MA). Titles above it don't show anywhere on that profile (Home, search, More like this) and won't open or play, on the web and the TV apps alike. Films go by their US rating, shows by their TV rating; a title with no rating shows only under the adults limit. The main profile can't have one; lock it with a PIN so a child can't just switch to it.
- **Switch profile** from the avatar menu. Each browser or TV remembers its own profile.
- A household with only one profile and no PIN skips the picker.

## What you can do

- **Browse.** Home has Continue Watching, My List, then trending, popular and genre rows of movies and shows. **Shows** and **Movies** at the top narrow it to one kind. Choosing a card, Continue Watching and new episodes included, opens its page, where **Resume** carries on and the episodes are listed; nothing starts playing by itself.
- **Search anything.** Type in the search box: every movie and show TMDB knows comes up, not only what's in your library.
- **Open a title.** Its page has the backdrop, description, IMDb and Rotten Tomatoes ratings (or TMDB's score), age rating, length, cast and genres, and **More like this**. A show has a season picker and its episodes, each with a thumbnail, description and length.
- **In theaters.** A film showing in theaters but not out at home still plays: it's tagged **In theaters** (its page says "In theaters now · streaming March 4th"), and what's found for it is usually a camera recording, which Cue then takes too (after anything better). **Remind me when it streams** tells you once a proper copy is out.
- **Not out yet.** A film not released anywhere yet has no Play: it's on **Coming soon** instead, with the day it streams. It goes by TMDB's release dates: a digital, disc or TV release (out at home), a theater date that's passed (in theaters), or neither.
- **Coming soon and Remind me.** Films not out yet aren't mixed in with what you can watch: they have their own section, **Coming soon** (in the top bar, and a tab on the TV), with the day each streams ("March 4th") when it's known, its picture and what it's about. **Remind me** there or on a title's page puts it first in Coming soon, and once it's out it shows at the top of Home under **Out now** (and on your phone, if alerts are on) until you play it.
- **Length check.** A version far from the title's length (more than a quarter, or ten minutes for a short one, by TMDB's runtime) is taken for a different video with the same name: Play goes on to the next version, and no preview clip is cut from it.
- **Wrong video?** If what plays isn't the title at all (a different video with the same name), **Versions > Wrong video** in the player (or **Wrong video** on the TV): Cue never uses that version for that title again, for anyone, throws away its preview clip, and plays the next version.
- **Report a problem.** **Versions > Report a problem** in the player (or **Report** on the TV): pick what's wrong (sound, subtitles, picture, wrong video, keeps stopping, something else) and add a word if you like. The owner gets an alert and finds it under **Reports** in the profile menu (the avatar shows how many are waiting). Each is answered with **Mark fixed**, **Can't fix**, or **Wrong video: drop this version** (as Wrong video above), with a reply if you like; whoever reported it gets an alert and a note at the top of Home.
- **Top 10 on each service.** Home has a row of what's most watched right now on each streaming service (Netflix, Prime Video, Apple TV+, Disney+, Hulu, Max, Peacock, Paramount+), with a tab for each, after what you're watching. It's TMDB's popularity among what each service includes with a subscription in the US; everything plays on Cue. On the Shows and Movies tabs it shows only shows or films.
- **Genres and filters.** Search with nothing typed shows genre tiles; each opens that genre's most popular films and shows. **All / Movies / Shows** at the top of Search and Coming soon narrow what's shown.
- **New episodes coming.** Coming soon starts with the next episodes of the shows you watch (watched in the last four months, on My List, or with Remind me) that air in the next two weeks, by day.
- **Home's greeting and quick actions.** In a browser, Home opens with a greeting and tiles for what's new (new episodes, what's coming, watch parties on now). Pointing at a poster with a mouse shows Play, My List, a thumb and More info on it.
- **Still watching?** After three episodes in a row play on by themselves with no key pressed, the player asks before the next one. Not in a watch party.
- **Cue notices problems.** When two people, or three plays, switch away from a title's first version in a week, Cue files a report about it itself (in Reports, marked "Noticed by Cue") and alerts the owner.
- **Previously…** A show you haven't watched in three weeks says on Continue Watching what happened in the last episode you saw.
- **Kids' Home.** A profile with an age limit of PG (or TV-PG) or lower gets its own Home: what it's watching and its list, then family films, animated films, kids' shows, family shows and cartoons. The general trending, popular and genre rows, the Top 10s and anything quiet (anime, horror) are left off.
- **Friday's week ahead.** With alerts on, Friday brings one alert listing the new episodes coming that week on your shows.
- **Ask Cue.** The sparkle in the top bar opens Ask Cue: ask for something to watch in your own words, or about a film, show or person, by typing or (where the browser can listen) speaking. It answers with posters to play, and "play …" starts the title. It only looks through Cue's own lists, so a profile's age limit always applies. It uses Claude, Anthropic's AI, with the owner's own API key, added in **Settings › Movie info › Ask Cue (Claude)** (or the `ANTHROPIC_API_KEY` environment variable); Ask Cue uses Claude Sonnet by default (about 2¢ a question; family use is a dollar or two a month); Haiku, the cheapest, and Opus, the smartest, can be chosen in the same place. It thinks of titles that fit from what it knows about film and TV, checks each one's running time, genres and rating, and keeps to everything asked for (length, decade, who's watching, a service, "like X"). Each question sends the conversation so far and what Cue found to Anthropic.
- **Cast and people.** A title's page shows its cast with photos; each opens their page with everything else they're in.
- **Top 10 for anything.** **More › Top 10** (a **Top 10** tab on the TV) (or **See all** on Home's Top 10) by service, country, genre and decade. The Movies and Shows tabs open with their own Top 10, then the services and decades.
- **More.** The last item in the top bar (the last tab on a phone) lists every section and tool by name.
- **Find a line.** **Versions › Find a line** in the player: type words someone says and jump there.
- **Volume boost.** Up to twice as loud: **Volume boost** in the TV player; in a browser, in Versions when Cue converts the video (a browser only lets a page boost video Cue serves itself).
- **Listen on phone.** In the TV player: scan the QR code and the sound plays on your phone, in step with the TV, while the TV goes quiet (a watch party underneath, the picture hidden on the phone).
- **Sports.** Its own section (**Sports** in the top bar, and a tab on the TV apps; no TV provider needed), and at the top of Live TV: the next big game and the games on now and coming up, with live scores, from ESPN's public scoreboards (no key; Cue asks once a minute at most). Each game's TV network is matched to a channel in your list, so **Watch** goes straight there. **Your teams** picks teams for the profile: their games come first, and with alerts on your phone hears before kickoff. If ESPN can't be reached, Cue finds games in the TV guide instead. On the TV, the **Sports** group.
- **Press Play.** Cue picks a version by the profile's [Streaming quality](#streaming-quality) and it starts. If one won't start, the next one is tried by itself. Once the picture has played, Cue never changes the version on its own: if the stream drops, it picks up where it was (twice at most), and then **Other version** in the player is yours to press.
- **Pick up where you stopped.** Where you are is saved every 15 seconds, per account. Play on a title you started says **Resume**; on a show it goes to the episode you're on, or the next one.
- **Next episode.** At the end of an episode a card offers the next one and plays it after 10 seconds.
- **Remove from Continue Watching.** On the title's page (**Hide from row** on a TV): it leaves the row, but where you were is kept and your year in Cue still counts it. Watching it again brings it back.
- **Thumbs.** 👍 on a title's page makes it count for **Because you watched**; 👎 (**Not for me**) keeps it off Home's rows for that profile (search still finds it). Press it again to take it back.
- **Film series.** A film that's part of a series (Harry Potter, The Matrix...) shows the whole series in order on its page, and when it ends the player offers **Next in the series**.
- **My List.** The **+** on a title's page saves it to My List, its own row on Home and its own page. This is separate from your library: adding to My List downloads nothing.

The library manager (downloads, quality, settings) stays one click away: **Manage** in the top bar.

## Streaming quality

Each profile chooses how Cue picks a version when it presses Play, as in apps like Nuvio: the avatar menu > **Streaming quality**. It applies on every device and app.

- **Picture**: 4K, 1080p or 720p to aim for. When nothing at it is found, the nearest below comes first; better is used only when nothing at it is found.
- **File size**: **Smart** (the default) prefers the bitrate streaming services use for that picture, about 12 to 32 Mbps for 4K (10 to 30 GB for a two-hour film), so it starts fast and doesn't stutter. Or a limit (up to 10, 20, 30 or 50 GB for a two-hour film, an episode in proportion), or **Any size** (the add-on's own order, often the biggest file first).
- **Dolby Vision**: prefer, allow or avoid (for a TV that shows it with odd colors).
- **Prefer**: HDR, skipping Remux (Blu-ray copies of 40 to 80 GB), HEVC and AV1 (the same picture in about half the size), and Dolby Digital Plus or Atmos over TrueHD and DTS-HD (much bigger, and most TVs can't send them to speakers).

Cue reads all of this from each version's name and size. The server-wide data saver in Settings > Streaming still applies on top, and the Internet Archive and YouTube stay last.

## Ready to play

Cue keeps titles ready the way streaming services do, so picking something plays it without a bad version or a wait:

- **Never a bad version.** Whatever found it (Cue's own search or an add-on such as Comet), Play never picks a camera recording or screener of a film that's out properly, a sample or trailer, an adult video with the same name, or a version someone marked as the wrong video. A film only in theaters still plays its camera recording, tagged **In theaters**.
- **Checked before it plays.** Before Play hands a version to the TV, Cue reads its first few megabytes (up to 3 seconds) to see that it's video and comes at least half as fast again as its own bitrate (8 Mbps at the least). One that doesn't gives way to the next version; if none does, the fastest plays. A link's result is kept for two hours. The speed is measured from your server, so it catches a link that's dead, slow on Premiumize's side or not video at all, but not a slow connection at home (the [file size](#streaming-quality) Cue aims for covers that).
- **Kept ready in the background.** Every hour, for each profile watched in the last two weeks, Cue checks what it's most likely to pick: Continue Watching and the next episodes first, then My List. Opening Home, Browse or a search queues what they show, the banner and first rows soonest. Each title is found, its best version opened and read a little, and noted as **ready**, **waiting** (Premiumize doesn't have it yet; up to 10 a day are sent to Premiumize to fetch, as [Get it ready](#what-you-can-do) does) or **nothing to play**. A ready title is checked again after 6 hours, a waiting one after an hour, one with nothing after 12. Pressing Play on a title checked ahead answers at once.
- **Only what plays.** Home's rows, a service's page in Browse and a collection leave out titles found waiting or with nothing to play, and the banner is never one of them. A title not checked yet still shows. Never left out: Continue Watching, the next episodes, My List, Out now and a film series' films; they, and search, mark such titles **Not ready yet**. A service's Top 10 stays as it is. Turn it off for a profile in **Streaming quality** › **Only show what's ready**; then everything shows, marked.

## Stream add-ons (Comet, Torrentio, MediaFusion)

Play can ask Stremio add-ons for streams before it searches your own indexers. An add-on like **Comet** (hosted for you on ElfHosted) has its own scrapers and, set up with your Premiumize key, answers with links that play straight away, sorted the way you chose on its page.

1. Open the add-on's configure page, for Comet [comet.elfhosted.com/configure](https://comet.elfhosted.com/configure).
2. Choose **Premiumize** as the debrid service and paste your Premiumize key. Pick your scrapers, resolutions, languages and sorting there.
3. Press its **Copy link** button: the link ends in `/manifest.json`.
4. In Cue, open **Settings > Downloading > Usenet and torrents**, and under **Cloud downloader** paste it into **Stream add-ons**, then press **Add**. Cue checks the add-on answers.

When you press Play:

- Every add-on is asked at once. Links come in the order of the list, then each add-on's own order, so the first add-on's best stream plays first. **Try another version** moves down the list.
- An add-on without a debrid service answers with torrents instead of links. Those are checked with Premiumize like Cue's own search results.
- If no add-on has a link, Cue searches your indexers as before. With add-ons, you don't even need indexers or a Premiumize key in Cue; the add-on uses its own.
- The player shows where a stream came from ("via Comet").

The add-on link holds your Premiumize key, so Cue stores it encrypted and only ever shows its address (like comet.elfhosted.com).

## Hard-to-find shows (Internet Archive and YouTube)

Old and little-known shows (Fraggle Rock, Johnny and the Sprites, It's a Big Big World) often aren't on the add-ons or torrent sites. When Play finds nothing there, it looks in two more places:

1. **The Internet Archive** (archive.org), always. It looks for uploads named after the show and picks the episode by its number (S01E05, 1x05, "Season 1" with "05 - ...") or its name from TMDB. These files play in Cue's own player, on the TV app too.
2. **YouTube**, with a free YouTube Data API key in **Settings > Streaming > Hard-to-find shows (YouTube)**. It takes full episodes and films only: the right length, the show's name and the episode's name or number in the title, no clips or trailers, and only videos YouTube lets play outside its site. They play in YouTube's own player, with Back, Next episode and Another version on top. Where you stopped isn't saved for these.

To get a key: open [YouTube Data API v3](https://console.cloud.google.com/apis/library/youtube.googleapis.com) in Google Cloud, sign in, make a project if asked and press **Enable**; then in **Credentials** press **Create credentials > API key**. A free key allows about 100 searches a day; what was found for a title is kept for 12 hours.

Nothing is downloaded from either. When Cue finds nothing at all, the player (and every title page) shows the free services that have it, like **Tubi**, **Pluto TV** or **The Roku Channel**, from TMDB's list, each opening a search for it there.

## Recording, follows and the TV channel list

- **Record**: pick a show in the guide (or one on now) and press **Record**. Cue records it on the server from a minute before it starts to two minutes after it ends, even with nothing open, and it appears in **Recordings** in the side menu, to play in the browser or the TV app. Recordings are kept 30 days, and none starts with less than 3 GB free. A recording uses one of your provider's connections while it runs.
- **The Planner** (Live TV's **Recordings** on the web, the **Planner** tile on Fire TV's Home, **Planner** after Live TV's lists on Apple TV): everything coming up in one place, recordings and reminders together, then what's recorded and your repeats.
  - **Padding**: each recording starts a minute early and runs two minutes late; change it per recording (up to 30 minutes early and 2 hours late, for a match that runs over).
  - **Repeats**: **Every episode** (on a show in the guide, or on a recording) records a show every time it airs, found by its name on any channel, so it isn't lost when the channel moves it (or only on its own channel). **Record a time slot** records a channel at the same time on the days you pick (every day, weekdays, weekends, or your own). Cue schedules from the next day and a half of guide. Taking one episode off skips just that one; **Stop** ends the repeat and takes off what it scheduled, and what's recorded stays.
  - **Clashes**: your provider plays only so many channels at once (one, unless it says more). Recordings that overlap more than that are marked, with which ones they clash with, as soon as you set them, so you can skip one or shorten its padding. Watching takes a connection too.
- **Follow**: search Live TV for a team or show and press **Follow**; every match in the guide over the next day and a half gets a reminder by itself. A reminder you take off stays off.
- **Multiview on the TV** (the player's **More** menu, or Home's **Multiview** tile to pick up the last one; on Apple TV, **Multiview** after Live TV's lists): up to nine channels at once in six layouts (two, four, one big with three small, six, one big with five small, nine). The sound follows the highlight, or **Keep the sound on** one channel while you move around. OK on a channel: watch it full screen (or press Play on the remote), change it, **Record what's on**, take it out, the layout, whole pictures or filling the screen, and **Scenes**: save the channels, layout and sound to open again in one press. Each channel is its own connection to your provider and its own decoder on the TV, so a plan or TV that allows fewer says so on the channel that won't start; Light mode keeps it to two.
- **Channel list on the TV**: in the TV app's live player, press OK (or left) for the channel list over the picture; up and down move, OK switches, Back closes it.

## Subtitles

Press **CC** in the player (or **Subtitles** in the TV app) and Cue finds English subtitles on OpenSubtitles for what's playing, the one made for that release first. The CC menu sets the text size and a dark band behind the lines, and **Out of time? Try another** swaps in the next one. Turned on, they show from the start of everything you play on that device. Each subtitle is downloaded once and kept on the server; OpenSubtitles allows a set number of downloads a day.

On the Fire TV and Android TV app, the **Subtitles** list in the player also has **Timing**, **Size** and **Background**. **Timing** moves subtitles that show too early or too late: Left makes them a quarter second earlier, Right a quarter second later, up to 10 seconds either way, while the video keeps playing; OK finishes. Timing is for the video playing, since each file is out by its own amount. **Size** (Small to Extra large) and **Background** (Dark band, Solid black or Shadow only) stay on that TV for everything after, in place of the ones chosen in Watch.

The Apple TV app has the same choices under **Subtitle style** in the player's **Audio & Subtitles** panel: **Earlier** and **Later** for timing (with **Back in sync**), and **Size** and **Background**, kept on that Apple TV. They apply with Cue's own player controls.

## Skip intro

Episodes show **Skip intro** (and **Skip recap**) for a few seconds as one starts, in the browser and in the TV app (where the remote's OK presses Skip while it shows); after that it steps aside and comes back with the controls (or when the mouse moves). Times over three minutes long are taken for bad data and ignored. When the credits start, the next episode is offered; it plays by itself only once the episode has ended. Cue learns the times from your household: jump over the intro once (with the remote's right button or the time bar), or press **Next episode** during the credits, and every other episode of that show gets the button too. Until then it uses [TheIntroDB](https://theintrodb.org), whose users submit times for each cut of an episode (picked by the video's length). If its times are off for your version, skip the intro yourself once: yours are used from then on.

## The tour

The first time Watch opens on a browser or TV, four short slides show the controls worth knowing: **Try another version** (in **Versions** on the web player's bar) or **Other version** (on the TV's bar) for a version that's blurry, in the wrong language, out of sync or keeps stopping; **Skip intro** and **Next episode**; subtitles; and searching from a phone. **How Cue works** in the profile menu (web) or on **Profile** (TV) shows it again.

## The artwork, alive

- **Living banner**: on a computer, and on Fire TV and Google TV, resting on Home's banner for a moment fades in a moving preview behind its logo. It stops when you move on.
- **Previews** (web): like the streaming services, Cue makes its own: a 12-second clip from early in the film or episode (720p with stereo sound, a few megabytes), cut once by your server from the version Play would use and kept in its cache (up to 400 clips or 1.5 GB, the least recently watched going first). It plays in a plain video player, so no YouTube buttons or titles ever show. Home's banner and the start of Continue Watching are made ahead of time, and the rest of what Home shows while nobody is using Cue (overnight, mostly); a wide card the mouse rests on (Continue Watching) plays one already made; posters stay still. A title's page plays it with sound, as Netflix does (the button in its corner mutes it); Home's banner and cards play it muted. On Fire TV and Google TV a title's page likewise plays a moment of the episode or film with its sound rising gently. Where a clip can't be made (no version found, or the server can't convert video), real frames from the title show instead. `GET /api/watch/preview/{kind}/{tmdbId}`, `GET /api/watch/preview-file/{name}`.
- **Colour from the picture**: the glow behind the page, the highlight's halo and the progress bars take the main colour of the artwork in view.
- **Cards with depth**: a card tilts toward the mouse (or sways gently on a TV), and Continue Watching cards float the title's logo in front of the picture.
- **Screensaver**: after three minutes untouched on a computer or TV, Cue shows your own titles full screen with a clock: new episodes, where you stopped, your list. Any button brings you back.
- **Kept quiet**: only family-rated titles (up to PG-13 or TV-14) ever play or show by themselves. Anything rated R, TV-MA or NC-17, anything with no rating, horror films, anime (Japanese animation) and adult titles (TMDB's adult flag, or tagged on TMDB as erotic or for nudity or sex scenes) never do. They're left off Home's banner and both screensavers, get no preview clip, and aren't cut overnight. You can still find, browse and play them like anything else; their rows on Home (such as Horror) stay.

## Your year in Cue

The profile menu's **Your year in Cue** (and Profile > **Your year in Cue** on the TV) tells the profile's year in slides: hours watched, titles and days, the show and movie of the year, the top five shows and the busiest day. It counts where each movie and episode got to (a rewatch counts once).

## Colors

Each profile has its own color theme: open the profile menu (the avatar at the top right) and choose **Colors**. Pick a color (or any color, on a phone or computer), how much it glows, and a background: **Midnight** (Cue's own), **Black** (best on OLED TVs), **Slate**, or **Tinted** with your color. Watch changes as you pick; **Save** keeps it for the profile on every device, the TV app's player included.

## IMDb ratings

TMDB doesn't have IMDb ratings, so Watch reads them from [OMDb](https://www.omdbapi.com). Get a free key at omdbapi.com/apikey.aspx, click the activation link in OMDb's email, and paste the key into **Settings > Info, lists and subtitles > IMDb ratings (OMDb)**. A free key allows 1,000 lookups a day; each title is looked up at most once a day.

Without a key, Watch shows TMDB's own score instead.

## Watch parties

Watch something at the same time as someone else in your household, as the old Netflix Party did. In the player, press **Watch party**: a party starts for what's playing, with a chat beside the picture.

- **Joining:** everyone signed in to this Cue sees the party at the top of Home ("Dad is watching Wildwood · Join") and joins with one press, on a TV too, starting at the same moment. On a phone or computer, **Invite** also copies a link to send.
- **In step:** anyone's play, pause or jump happens for everybody, and the chat says who did it ("Mom paused", "Dad jumped to 1:10"). At the end of an episode the party moves on to the next one together.
- **Within a fraction of a second:** a player a little behind or ahead plays a touch faster or slower (5%, which nobody notices) until it's level, instead of jumping, so even a phone whose video Cue converts lines up. Only a big difference is jumped.
- **Waiting for everyone:** while someone's player is loading (joining, buffering, after a jump), the party pauses for everyone with "Waiting for Mom…" and plays on together once they're ready. It waits half a minute at most for any one person.
- **The same version for everyone:** the party picks one version every device plays most easily (Premiumize's MP4 copy when there is one, else one a browser plays as it is), and everyone, the starter too, plays it, so the same moment is at the same second everywhere.
- **Chat and reactions:** type in the chat, or send a reaction that floats up everyone's picture. On a TV, **React** in the player's controls sends one with the remote, and the party panel shows a QR code that opens the chat on your phone.

Each person plays from their own stream; only the position is shared. Parties live on your own server and end when everyone has left (or Cue restarts).

## Live TV

Add your IPTV provider and Watch gets a **Live TV** tab: every channel with its logo, a TV guide of what's on now and for the next hours, and Favourites per profile.

Adult channels are hidden: a group or channel named like one (XXX, For Adults, Adults Only, 18+, porn or erotic channels, Playboy, Hustler, Brazzers, Penthouse, Dorcel, Redlight, Babestation) is left out of the channel list, the guide, Sports, Live TV search, recordings and playing, for every profile. Adult Swim stays. **Settings › Streaming › Family › Hide adult content** turns this off for the whole household; it also keeps adult releases out of release search.

![The Live TV guide](images/watch/watch-live-guide.png)

1. Find your provider's **Xtream Codes** login: a server address (usually with a port, like `http://line.example.com:8080`), a username and a password. Providers send it with the M3U link; if you only have an M3U link, the three are in it: `http://SERVER/get.php?username=USERNAME&password=PASSWORD&...`.
2. Main profile only: **Settings > Streaming > Live TV**, fill them in and press **Save**. Cue checks the login with the provider.
3. Open **Live TV** in Watch. The channels are there at once; the guide takes a minute or two the first time (providers' guides are large), and then reloads every few hours.

Using Live TV:

- **Groups** across the top are your provider's own (News, Sports...), plus **Favourites**: press the star next to a channel. Each profile has its own.
- **Search finds what's on.** The search box at the top looks through the TV guide too: type a team, a game or a show ("Lakers", "Chiefs vs Bills") and it lists where it's **on now** and when it's **coming up** in the next day and a half, with the channel, plus channels by name. Pick one to start the channel.
- **Watch while you browse.** Live TV is laid out like a TV box: the channel you're watching plays in a window at the top left, with what's on it now (and how far in), its description and what's next beside it; the groups and the guide are below. Pick a channel (or any show in its row) and the window switches to it, so you can flip through channels without leaving the guide. Pick the one playing again, or **Full screen**, to fill the screen; **Back** returns to the guide with it still playing. Full screen, up and down (or **Ch +** and **Ch −**) change channel within the group.
- **Recent** at the top of the groups has the channels you watched last on that device.
- **Catch-up.** Channels your provider keeps (catch-up or timeshift; many keep a few days) have their past shows marked ⟲ in the guide: pick one to watch it from its start. **Earlier** and **Later** above the guide move it back and on; a show on now has **From the start**. On the TV app it plays in the app's player, where you can skip through it.
- **Reminders.** Pick a show that hasn't started and its details show with **Remind me** (or use the clock button on a Coming up result in search). When it starts, a card pops up wherever Cue is open on that profile, with **Watch**. Reminders are per profile and follow you across devices.
- **On Fire TV, Google TV and Apple TV**, the lists run down the left of the guide (Favorites, **Recent**, your groups, Hidden; on Fire TV also For you, Tonight, your lists and the country), each with its colour and count; right goes into the guide, left comes back to the list you picked. On Fire TV, **Filters** over the guide holds the picture, language, guide-only and A to Z filters, and the full guide on the web. Hold OK (or Select on Apple TV) on a channel for its options.
- **On the TV app**, the channel plays in the app's own player, straight from your provider. Up and down on the remote, or its channel buttons, change channel.
- **In a browser or on a phone**, the channel plays through Cue, which lets a Cue on HTTPS play a provider's plain-http stream. It uses your server's bandwidth while you watch.

Things to know:

- A channel counts as one of your provider's connections while it plays, wherever you watch it. If two TVs watch at once on a one-connection plan, the second is refused ("too many devices").
- Channels the provider lists without a guide id show "No guide for this channel" and still play.
- Your login is stored encrypted, and stream addresses that hold the password never reach the browser.

## Send to TV

Pick something on your phone and play it on the TV. Any Fire TV or Google TV with Cue open shows up: a title's page then has **Play on Living room TV** (or **Play on TV** to choose, when there are several), and the TV starts it, from where that TV's profile stopped. Your phone becomes its remote: what's playing, play and pause, back 10 seconds, forward 30, a time bar to jump with, and stop. **TV remote** in the avatar menu opens it any time. A TV's name is its device name (Fire TV: Settings > My Fire TV > About).

The TVs are the household's: anyone signed in to this Cue sees them, as with watch parties.

## Alerts on your phone

**Settings > Alerts > Turn on** (in Watch, on the phone or computer you want them on): Cue tells that device when a new episode of a show your profile is watching comes out (within three days of it airing), and when something you pressed **Remind me** on is out to stream. Pressing an alert opens the title. **Send a test** checks they arrive.

- **iPhone and iPad**: alerts work in Cue added to the Home Screen (in Safari: Share > Add to Home Screen), opened from there; iOS 16.4 or later.
- **Private**: the push that wakes your phone goes through your phone's push service (Apple's, Google's or Mozilla's) but carries no text; the phone then asks your own Cue what to say. Cue only ever sends pushes to those services.
- Each thing is told once per profile, and Cue looks every hour.

## The apps

- **Fire TV, Google TV, Android TV**: a native app with its own player (every format the TV can decode, 4K HDR and Dolby Vision, Dolby and DTS to your speakers, the TV's refresh rate matched to the film). Install it with Downloader from your server's `/tv.apk`. See [the TV app](../android/README.md). Its Search shows a QR code: scan it with a phone to type or say a search for the TV (a Fire TV's remote microphone belongs to Alexa).
  Its **Settings** (at the bottom of the side menu, above the profile) has four sections, like Settings on the web: **Account and server** (switch or manage profiles, change server, the web version); **Playback** (the subtitles a film starts with, surround sound, Light mode), kept on that TV; **Problems**, the last crashes on that TV and whether Cue has them, with every TV's open crashes for an administrator and a QR code that opens [Problems](logs-and-errors.md#crashes-of-the-tv-app-and-the-website-problems) on a phone; and **About and updates**, the app's and the server's versions and **Check for an update**.
- **Apple TV**: a native app that plays in Apple's own player; files it can't open are converted as they play, keeping 4K, HDR and surround. It's installed from Xcode on a Mac. See [the Apple TV app](../appletv/README.md).
- **Phones and computers**: Watch in the browser. On an iPhone, Safari's **Share > Add to Home Screen** opens it full screen like an app; on Android, Chrome's **Install app**.

## For apps

Everything Watch shows comes from the API, so a TV app can show the same things. All need a signed-in account (an API key from Settings > Profile, sent as `X-API-Key`) with permission to play, and the profile's token in `X-Cue-Profile`: list them with `GET /api/profiles`, and `POST /api/profiles/{id}/select` with `{"pin": "1234"}` (if it has one) answers with the token.

| | |
|---|---|
| `GET /api/watch/home` | the banner and the rows |
| `GET /api/watch/search?q=` | movies and shows matching the words |
| `GET /api/watch/movie/{tmdbId}` | a movie's page |
| `GET /api/watch/tv/{tmdbId}` | a show's page, with its seasons and where to resume |
| `GET /api/watch/tv/{tmdbId}/season/{n}` | a season's episodes |
| `GET /api/watch/tv/{tmdbId}/next?season=&episode=` | the episode after that one |
| `GET /api/play/tmdb/movie/{tmdbId}` | what to play for a movie |
| `GET /api/play/tmdb/tv/{tmdbId}/{season}/{episode}` | what to play for an episode |
| `GET /api/watch/providers/{kind}/{tmdbId}?region=US` | the services it's free on (`free`) and on with a subscription (`subscription`), each `{"name","logo","url"}` |
| `GET /api/watch/progress/{kind}/{tmdbId}?season=&episode=` | where to resume |
| `PUT /api/watch/progress` | save where you are: `{"kind","tmdbId","season","episode","position","duration"}` in seconds |
| `DELETE /api/watch/progress/{kind}/{tmdbId}` | take a title off Continue Watching; with `?season=&episode=` on a show, forget only that episode (mark it not watched) |
| `GET /api/live/channels` | Live TV's groups and channels, with what's on now and next and the profile's favourites |
| `GET /api/live/search?q=` | shows on now and coming up whose title has every word, and channels by name |
| `GET /api/live/guide?ids=&from=&hours=` | the guide for those channels (up to 300), from a Unix time, up to 24 hours |
| `PUT` / `DELETE /api/live/favorites/{id}` | star or unstar a channel for the profile |
| `PUT /api/live/favorites-order` | the profile's Favorites in a new order (`{"ids": [...]}`); `favPos` on each channel gives its place |
| `PUT` / `DELETE /api/live/hidden/{id}` | hide a channel from the profile's lists, or show it again; hidden channels come back with `hidden: true` |
| `GET /api/live/catchup/{id}?start=&stop=` | where a past show plays from its start (Unix times) |
| `GET`, `PUT`, `DELETE /api/live/reminders` | the profile's reminders: `{"channelId","start","stop","title"}` |
| `GET /api/live/play/{id}` | where a channel plays: `url` through Cue, and `direct` (the provider's) for the TV app |
| `PUT` / `DELETE /api/watch/list/{kind}/{tmdbId}` | add to or remove from My List |
| `GET /api/watch/skips/{kind}/{tmdbId}?season=&episode=&duration=` | where the intro, recap and credits are, in seconds |
| `GET` / `PUT /api/profile/streaming` | the profile's [Streaming quality](#streaming-quality): `{"quality":"4k|1080p|720p","size":"smart|10|20|30|50|any","remux":"avoid|allow","hdr":"prefer|any","dolbyVision":"prefer|allow|avoid","efficient":true,"lightSound":true}` |
| `GET /api/play/convert?u=` | for a version a player can't open (`convert` in what to play, asked with `client=web`, plus `safari=1` from Safari, which plays HEVC; for a browser, versions it plays as it is come first): its length and where it plays converted, as an MP4 stream (`stream`) or HLS (`hls`; add `&apple=1` for the Apple TV, which keeps HEVC, HDR and Dolby sound, and `&t=` to start further in) |
| `PUT /api/profile/theme` | the profile's colors: `{"accent":"#e4e4e7","glow":"off|soft|strong","background":"midnight|black|slate|tinted"}` |

`kind` is `movie` or `tv`.

What to play can come back with `youtube` (a YouTube video's id) instead of a file: that plays in YouTube's embedded player (`https://www.youtube-nocookie.com/embed/{id}`).
