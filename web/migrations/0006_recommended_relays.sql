CREATE TABLE identity_events_v2 (
  pubkey TEXT NOT NULL,
  kind INTEGER NOT NULL CHECK (kind IN (0, 10002, 10050, 30078)),
  identifier TEXT NOT NULL DEFAULT '',
  event_id TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  event_json TEXT NOT NULL,
  profile_name TEXT,
  profile_about TEXT,
  profile_picture TEXT,
  stored_at INTEGER NOT NULL,
  PRIMARY KEY (pubkey, kind, identifier)
);

INSERT INTO identity_events_v2
  (pubkey, kind, identifier, event_id, created_at, event_json, profile_name, profile_about, profile_picture, stored_at)
SELECT
  pubkey, kind, '', event_id, created_at, event_json, profile_name, profile_about, profile_picture, stored_at
FROM identity_events;

DROP TABLE identity_events;
ALTER TABLE identity_events_v2 RENAME TO identity_events;

CREATE INDEX identity_events_stored_at
  ON identity_events(stored_at);
