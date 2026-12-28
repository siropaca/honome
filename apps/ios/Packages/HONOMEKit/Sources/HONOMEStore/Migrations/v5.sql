CREATE TABLE meal_memos (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  value TEXT,
  changed_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, op)
) STRICT;
CREATE INDEX meal_memos_by_latest ON meal_memos (account_id, meal_id, changed_at DESC, op DESC);

CREATE TABLE meal_memo_drafts (
  account_id TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK (revision > 0),
  updated_at INTEGER,
  payload BLOB,
  CHECK (payload IS NULL OR updated_at IS NOT NULL),
  PRIMARY KEY (account_id, meal_id)
) STRICT;

DROP INDEX outbox_non_edits;
DROP INDEX outbox_edits_in_order;
CREATE INDEX outbox_non_edits ON outbox (account_id, receipt_epoch, next_at)
  WHERE kind NOT IN ('edit', 'mealMemo');
CREATE INDEX outbox_edits_in_order ON outbox (account_id, next_at, enqueued_at, op)
  WHERE kind IN ('edit', 'mealMemo') AND receipt_epoch IS NULL AND accepted_seq IS NULL;

ALTER TABLE usage_events RENAME TO usage_events_v4;
CREATE TABLE usage_events (
  account_id TEXT NOT NULL,
  event_id TEXT NOT NULL,
  name TEXT NOT NULL CHECK (name IN (
    'appOpen', 'cameraOpen', 'shutter', 'save', 'retake', 'placeChange', 'remove', 'download', 'permission',
    'nameSet', 'feelingSet', 'feelingCleared', 'mealReview', 'monthJump', 'mealMemoSet', 'mealMemoCleared'
  )),
  occurred_at INTEGER NOT NULL,
  detail TEXT CHECK (detail IS NULL OR detail IN ('shop', 'home', 'region', 'camera', 'location', 'photoLibraryAdd', 'card', 'underPhoto', 'reviewPhoto')),
  answer TEXT CHECK (answer IS NULL OR answer IN ('allowed', 'denied', 'restricted', 'reduced')),
  build INTEGER NOT NULL,
  queued_at INTEGER NOT NULL,
  CHECK (CASE WHEN name = 'permission' THEN
    answer IS NOT NULL AND detail IS NOT NULL AND detail IN ('camera', 'location', 'photoLibraryAdd')
    AND (answer <> 'reduced' OR detail = 'location')
  ELSE answer IS NULL AND (detail IS NULL OR (name = 'placeChange' AND detail IN ('shop', 'home', 'region'))
    OR (name IN ('feelingSet', 'feelingCleared') AND detail IN ('card', 'underPhoto', 'reviewPhoto'))) END),
  PRIMARY KEY (account_id, event_id)
) STRICT;
INSERT INTO usage_events (rowid, account_id, event_id, name, occurred_at, detail, answer, build, queued_at)
SELECT rowid, account_id, event_id, name, occurred_at, detail, answer, build, queued_at
FROM usage_events_v4;
DROP TABLE usage_events_v4;
CREATE INDEX usage_events_by_age ON usage_events (account_id, queued_at);
