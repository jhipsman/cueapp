-- How smoothly the TV apps draw, as they report it: one row per screen per
-- report (a report every few minutes of use, and on leaving the app). Settings
-- > System > Problems shows the last week, per device and screen, to find
-- the screens that stutter on the household's own TVs.
CREATE TABLE IF NOT EXISTS tv_frames (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    app         TEXT    NOT NULL DEFAULT '',  -- "tv" or "home" (Cue TV, Cue Home)
    version     TEXT    NOT NULL DEFAULT '',  -- the app's version and build
    device      TEXT    NOT NULL DEFAULT '',  -- maker, model and Android version
    screen      TEXT    NOT NULL,             -- "home", "title", "live-tv"...
    frames      INTEGER NOT NULL,             -- frames drawn
    janky       INTEGER NOT NULL,             -- of them, late (Android's own judgement)
    p50_ms      INTEGER NOT NULL DEFAULT 0,   -- frame times: median, 90th and 99th percentile
    p90_ms      INTEGER NOT NULL DEFAULT 0,
    p99_ms      INTEGER NOT NULL DEFAULT 0,
    at          TEXT    NOT NULL              -- when the report came
);
CREATE INDEX IF NOT EXISTS tv_frames_at ON tv_frames (at);
