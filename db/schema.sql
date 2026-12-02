
PRAGMA foreign_keys = ON;

-- Discogs releases
CREATE TABLE IF NOT EXISTS releases (
  id INTEGER PRIMARY KEY,
  discogs_release_id INTEGER NOT NULL UNIQUE,
  title TEXT NOT NULL,
  year INTEGER,
  label TEXT,
  catalog_number TEXT,
  format TEXT,
  country TEXT,
  genres TEXT,
  styles TEXT,
  created_at TEXT DEFAULT CURRENT_TIMESTAMP,
  updated_at TEXT DEFAULT CURRENT_TIMESTAMP
);

-- Individual artists and musicians
CREATE TABLE IF NOT EXISTS artists (
  id INTEGER PRIMARY KEY,
  discogs_artist_id INTEGER UNIQUE,
  name TEXT NOT NULL
);

-- Musical groups and bands
CREATE TABLE IF NOT EXISTS groups (
  id INTEGER PRIMARY KEY,
  discogs_artist_id INTEGER UNIQUE,
  name TEXT NOT NULL
);

-- -- Individual collection entries
CREATE TABLE IF NOT EXISTS collection_items (
  id INTEGER PRIMARY KEY,
  release_id INTEGER NOT NULL REFERENCES releases(id),
  discogs_instance_id INTEGER UNIQUE,
  source_key TEXT UNIQUE,
  collection_folder TEXT,
  date_added TEXT,
  rating INTEGER,
  media_condition TEXT,
  sleeve_condition TEXT,
  notes TEXT
);

-- Artists credited on releases
CREATE TABLE IF NOT EXISTS release_artists (
  release_id INTEGER NOT NULL REFERENCES releases(id),
  artist_id INTEGER NOT NULL REFERENCES artists(id),
  role TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (release_id, artist_id, role)
);

-- Groups credited on releases
CREATE TABLE IF NOT EXISTS release_groups (
  release_id INTEGER NOT NULL REFERENCES releases(id),
  group_id INTEGER NOT NULL REFERENCES groups(id),
  role TEXT NOT NULL DEFAULT '',
  PRIMARY KEY (release_id, group_id, role)
);

CREATE INDEX IF NOT EXISTS idx_release_group_group
ON release_groups(group_id);

-- Membership of musicians in groups
CREATE TABLE IF NOT EXISTS group_members (
  group_id INTEGER NOT NULL REFERENCES groups(id),
  artist_id INTEGER NOT NULL REFERENCES artists(id),
  membership_notes TEXT,
  PRIMARY KEY (group_id, artist_id)
);

-- Individual release credits
CREATE TABLE IF NOT EXISTS credits (
  id INTEGER PRIMARY KEY,
  release_id INTEGER NOT NULL REFERENCES releases(id),
  artist_id INTEGER REFERENCES artists(id),
  credited_name TEXT,
  role TEXT,
  description TEXT,
  track_position TEXT
);

-- Full-text search index
CREATE VIRTUAL TABLE IF NOT EXISTS release_search
USING fts5(
  title,
  artist_names,
  group_names,
  label,
  catalog_number,
  tokenize='unicode61'
);

CREATE TABLE IF NOT EXISTS discogs_artist_profiles (
  discogs_artist_id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  is_group INTEGER NOT NULL,
  members_json TEXT NOT NULL DEFAULT '[]',
  checked_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS discogs_release_profiles (
  discogs_release_id INTEGER PRIMARY KEY,
  artists_json TEXT NOT NULL,
  checked_at TEXT NOT NULL
);

-- Discogs release enrichment tracking
CREATE TABLE IF NOT EXISTS release_enrichment_status (
  release_id INTEGER PRIMARY KEY REFERENCES releases(id),
  status TEXT NOT NULL CHECK (status IN ('success', 'failed')),
  enriched_at TEXT,
  error_message TEXT,
  updated_at TEXT NOT NULL
);

-- Useful lookup indexes
CREATE INDEX IF NOT EXISTS idx_collection_release
ON collection_items(release_id);

CREATE INDEX IF NOT EXISTS idx_release_artist_artist
ON release_artists(artist_id);

CREATE INDEX IF NOT EXISTS idx_group_member_artist
ON group_members(artist_id);

CREATE INDEX IF NOT EXISTS idx_credits_artist
ON credits(artist_id);

CREATE INDEX IF NOT EXISTS idx_credits_release
ON credits(release_id);
