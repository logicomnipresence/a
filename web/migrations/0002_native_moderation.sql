ALTER TABLE reports ADD COLUMN reporter_pubkey TEXT;
ALTER TABLE reports ADD COLUMN signed_report_json TEXT;
ALTER TABLE reports ADD COLUMN relay_hints_json TEXT NOT NULL DEFAULT '[]';
ALTER TABLE reports ADD COLUMN evidence_json TEXT;
ALTER TABLE reports ADD COLUMN assigned_pubkey TEXT;
CREATE UNIQUE INDEX reports_signed_event ON reports (signed_report_json) WHERE signed_report_json IS NOT NULL;

CREATE TABLE moderation_roles (
  pubkey TEXT PRIMARY KEY CHECK (length(pubkey) = 64),
  role TEXT NOT NULL CHECK (role IN ('admin', 'moderator')),
  granted_by TEXT NOT NULL,
  updated_at INTEGER NOT NULL
) STRICT;

CREATE TABLE moderation_auth_uses (
  event_id TEXT PRIMARY KEY,
  expires_at INTEGER NOT NULL
) STRICT;

CREATE TABLE moderation_decisions (
  target_type TEXT NOT NULL CHECK (target_type IN ('event', 'pubkey')),
  target_id TEXT NOT NULL CHECK (length(target_id) = 64),
  report_id TEXT NOT NULL REFERENCES reports(id),
  action TEXT NOT NULL CHECK (action IN ('block', 'allow')),
  reason TEXT NOT NULL,
  actor_pubkey TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (target_type, target_id)
) STRICT;

CREATE TABLE moderation_appeals (
  id TEXT PRIMARY KEY,
  report_id TEXT NOT NULL REFERENCES reports(id),
  appellant_pubkey TEXT NOT NULL,
  context TEXT NOT NULL CHECK (length(context) BETWEEN 1 AND 500),
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'upheld', 'lifted')),
  created_at INTEGER NOT NULL,
  resolved_at INTEGER
) STRICT;
CREATE UNIQUE INDEX moderation_open_appeal ON moderation_appeals(report_id, appellant_pubkey) WHERE status = 'open';

CREATE TABLE moderation_audit (
  id TEXT PRIMARY KEY,
  actor_pubkey TEXT NOT NULL,
  action TEXT NOT NULL,
  target_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  auth_event_json TEXT NOT NULL,
  created_at INTEGER NOT NULL
) STRICT;

CREATE TABLE moderation_policy_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  revision INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
) STRICT;
INSERT INTO moderation_policy_state VALUES (1, 0, 0);
CREATE INDEX moderation_appeal_queue ON moderation_appeals(status, created_at);
