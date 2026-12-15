-- Live TV, per profile: channels it hid from its lists (they wait in
-- Hidden, to be shown again), and the order of its Favorites.
CREATE TABLE live_hidden (
    profile_id  INTEGER NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    stream_id   TEXT NOT NULL,
    PRIMARY KEY (profile_id, stream_id)
);

ALTER TABLE live_favorites ADD COLUMN position INTEGER NOT NULL DEFAULT 0;
