ALTER TABLE sync_state ADD COLUMN wait_since INTEGER;
ALTER TABLE sync_state ADD COLUMN expired_at INTEGER;
ALTER TABLE local_photos ADD COLUMN first_upload TEXT CHECK (first_upload IN ('pending', 'quiet'));
ALTER TABLE drafts ADD COLUMN notified_at INTEGER;
