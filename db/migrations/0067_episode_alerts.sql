-- Episode alerts: "Notify me" on an episode that isn't out yet. The hourly
-- alert round looks for it once it has aired and, when it actually plays
-- on Cue (on a service the profile has, or a version found to stream), sets
-- ready_at: it's on Home's "Out now" row, with a phone alert where those
-- are on, until it's watched.
CREATE TABLE episode_alerts (
    profile_id    INTEGER NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    tmdb_id       INTEGER NOT NULL,
    season        INTEGER NOT NULL,
    episode       INTEGER NOT NULL,
    show_title    TEXT    NOT NULL DEFAULT '',
    episode_title TEXT    NOT NULL DEFAULT '',
    air_date      TEXT    NOT NULL DEFAULT '', -- TMDB's, "YYYY-MM-DD"; '' when not announced
    created_at    TEXT    NOT NULL,
    ready_at      TEXT    NOT NULL DEFAULT '',
    PRIMARY KEY (profile_id, tmdb_id, season, episode)
);
