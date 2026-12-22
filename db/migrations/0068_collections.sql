-- A profile's own collections: named lists of films and shows it picks
-- ("Christmas films"), or a saved Library view (a genre, sorted, maybe
-- under 90 minutes) that fills itself. Each can be a row on Home, and a
-- pinned one sits at the top of Home.
CREATE TABLE collections (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id  INTEGER NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    name        TEXT    NOT NULL,
    view        TEXT    NOT NULL DEFAULT '', -- JSON {kind, genre, sort, short} for a saved view; '' for picked titles
    on_home     INTEGER NOT NULL DEFAULT 1,
    pinned      INTEGER NOT NULL DEFAULT 0,
    created_at  TEXT    NOT NULL
);
CREATE INDEX collections_profile ON collections (profile_id);

CREATE TABLE collection_titles (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    kind          TEXT    NOT NULL, -- "movie" or "tv"
    tmdb_id       INTEGER NOT NULL,
    title         TEXT    NOT NULL DEFAULT '',
    year          INTEGER NOT NULL DEFAULT 0,
    poster_path   TEXT    NOT NULL DEFAULT '',
    backdrop_path TEXT    NOT NULL DEFAULT '',
    added_at      TEXT    NOT NULL,
    PRIMARY KEY (collection_id, kind, tmdb_id)
);
