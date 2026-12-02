CREATE TABLE reports (
  id TEXT PRIMARY KEY NOT NULL,
  target_type TEXT NOT NULL CHECK (target_type IN ('event', 'pubkey')),
  target_id TEXT NOT NULL CHECK (length(target_id) = 64),
  target_author_pubkey TEXT CHECK (
    target_author_pubkey IS NULL OR length(target_author_pubkey) = 64
  ),
  reason TEXT NOT NULL CHECK (
    reason IN (
      'spam',
      'nudity',
      'profanity',
      'illegal',
      'malware',
      'impersonation',
      'other'
    )
  ),
  user_context TEXT CHECK (
    user_context IS NULL OR length(user_context) <= 500
  ),
  status TEXT NOT NULL DEFAULT 'open' CHECK (
    status IN ('open', 'reviewing', 'resolved', 'rejected')
  ),
  resolution_code TEXT CHECK (
    resolution_code IS NULL OR resolution_code IN (
      'no_violation',
      'event_unavailable',
      'pubkey_unavailable',
      'escalated'
    )
  ),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  resolved_at INTEGER,
  delete_after INTEGER
) STRICT;

CREATE INDEX reports_review_queue
ON reports (status, created_at);

CREATE INDEX reports_retention_queue
ON reports (delete_after)
WHERE delete_after IS NOT NULL;
