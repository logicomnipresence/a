CREATE TABLE IF NOT EXISTS identity_events (
  pubkey TEXT NOT NULL,
  kind INTEGER NOT NULL CHECK (kind IN (0, 10002, 10050)),
  event_id TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  event_json TEXT NOT NULL,
  profile_name TEXT,
  profile_about TEXT,
  profile_picture TEXT,
  stored_at INTEGER NOT NULL,
  PRIMARY KEY (pubkey, kind)
);

CREATE INDEX IF NOT EXISTS identity_events_stored_at
  ON identity_events(stored_at);
