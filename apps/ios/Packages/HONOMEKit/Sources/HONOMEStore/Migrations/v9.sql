CREATE TABLE write_drafts (
  account_id TEXT PRIMARY KEY,
  revision INTEGER NOT NULL CHECK (revision > 0),
  updated_at INTEGER,
  payload BLOB,
  CHECK (payload IS NULL OR updated_at IS NOT NULL)
) STRICT;
