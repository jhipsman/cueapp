-- The recordings Planner: each recording's own padding (how early it starts
-- and how late it ends, in seconds), the repeat it came from, and repeats
-- themselves: a show every time it airs, or a channel's time slot on the
-- days picked.
ALTER TABLE live_recordings ADD COLUMN pad_before INTEGER NOT NULL DEFAULT 60;
ALTER TABLE live_recordings ADD COLUMN pad_after  INTEGER NOT NULL DEFAULT 120;
ALTER TABLE live_recordings ADD COLUMN rule_id    INTEGER NOT NULL DEFAULT 0;

CREATE TABLE live_recording_rules (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id  INTEGER NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    kind        TEXT    NOT NULL,             -- show (by its name) or slot (a channel at a time)
    title       TEXT    NOT NULL DEFAULT '',  -- show: its name, matched whole (any case); slot: a name for it
    stream_id   TEXT    NOT NULL DEFAULT '',  -- show: the channel it's on (preferred); slot: the channel
    any_channel INTEGER NOT NULL DEFAULT 1,   -- show: found on any channel, so a move doesn't lose it
    days        INTEGER NOT NULL DEFAULT 127, -- slot: bit 0 Sunday ... bit 6 Saturday
    at_time     TEXT    NOT NULL DEFAULT '',  -- slot: HH:MM in tz
    minutes     INTEGER NOT NULL DEFAULT 0,   -- slot: how long
    tz          TEXT    NOT NULL DEFAULT '',  -- slot: the time zone it was set in ('' = the server's)
    pad_before  INTEGER NOT NULL DEFAULT 60,
    pad_after   INTEGER NOT NULL DEFAULT 120,
    created_at  TEXT    NOT NULL
);
