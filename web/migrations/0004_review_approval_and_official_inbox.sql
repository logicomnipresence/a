ALTER TABLE reports ADD COLUMN moderation_version INTEGER NOT NULL DEFAULT 0;

CREATE TABLE moderation_reviews (
  id TEXT PRIMARY KEY,
  report_id TEXT NOT NULL REFERENCES reports(id),
  reviewer_pubkey TEXT NOT NULL,
  action TEXT NOT NULL CHECK (action IN ('block', 'allow', 'dismiss')),
  scope TEXT NOT NULL CHECK (scope IN ('target', 'targetAndAuthor')),
  reason TEXT NOT NULL CHECK (length(reason) BETWEEN 1 AND 500),
  report_version INTEGER NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'returned', 'superseded')),
  created_at INTEGER NOT NULL,
  resolved_at INTEGER,
  approver_pubkey TEXT,
  response TEXT,
  auth_event_json TEXT NOT NULL
) STRICT;
CREATE UNIQUE INDEX moderation_pending_review ON moderation_reviews(report_id) WHERE status = 'pending';
CREATE INDEX moderation_review_queue ON moderation_reviews(status, created_at);

CREATE TABLE moderation_commits (
  id TEXT PRIMARY KEY,
  report_id TEXT NOT NULL REFERENCES reports(id),
  review_id TEXT REFERENCES moderation_reviews(id),
  actor_pubkey TEXT NOT NULL,
  action TEXT NOT NULL,
  scope TEXT NOT NULL,
  reason TEXT NOT NULL,
  created_at INTEGER NOT NULL
) STRICT;

CREATE TABLE moderation_notifications (
  id TEXT PRIMARY KEY,
  commit_id TEXT NOT NULL REFERENCES moderation_commits(id),
  recipient_pubkey TEXT NOT NULL,
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  delivered_at INTEGER,
  UNIQUE(commit_id, recipient_pubkey)
) STRICT;
CREATE INDEX moderation_notification_queue ON moderation_notifications(delivered_at, created_at);

CREATE TABLE moderation_inbox (
  sequence INTEGER PRIMARY KEY AUTOINCREMENT,
  notification_id TEXT NOT NULL REFERENCES moderation_notifications(id),
  recipient_pubkey TEXT NOT NULL,
  event_id TEXT NOT NULL UNIQUE,
  event_json TEXT NOT NULL,
  UNIQUE(notification_id, recipient_pubkey)
) STRICT;
CREATE INDEX moderation_inbox_recipient ON moderation_inbox(recipient_pubkey, sequence);
