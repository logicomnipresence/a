ALTER TABLE reports ADD COLUMN resolved_by_report_id TEXT REFERENCES reports(id);

CREATE INDEX reports_equivalent_pending
ON reports(target_type, target_id, reason, status);

CREATE INDEX reports_resolution_case
ON reports(resolved_by_report_id);
