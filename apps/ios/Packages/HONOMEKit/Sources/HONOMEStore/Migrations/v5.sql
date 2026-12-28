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
  name TEXT NOT NULL CHECK (
    length(name) BETWEEN 1 AND 32 AND name NOT GLOB '*[^A-Za-z]*' AND instr(name, char(0)) = 0
  ),
  occurred_at INTEGER NOT NULL,
  detail TEXT CHECK (detail IS NULL OR (
    length(detail) BETWEEN 1 AND 32 AND detail NOT GLOB '*[^A-Za-z]*' AND instr(detail, char(0)) = 0
  )),
  answer TEXT CHECK (answer IS NULL OR answer IN ('allowed', 'denied', 'restricted', 'reduced')),
  build INTEGER NOT NULL,
  queued_at INTEGER NOT NULL,
  CHECK (CASE WHEN name = 'permission' THEN
    answer IS NOT NULL AND detail IS NOT NULL AND detail IN ('camera', 'location', 'photoLibraryAdd')
    AND (answer <> 'reduced' OR detail = 'location')
  ELSE answer IS NULL END),
  PRIMARY KEY (account_id, event_id)
) STRICT;
INSERT INTO usage_events (rowid, account_id, event_id, name, occurred_at, detail, answer, build, queued_at)
SELECT rowid, account_id, event_id, name, occurred_at, detail, answer, build, queued_at
FROM usage_events_v4;
DROP TABLE usage_events_v4;
CREATE INDEX usage_events_by_age ON usage_events (account_id, queued_at);
ALTER TABLE inbox ADD COLUMN removal_meal_id TEXT;
CREATE INDEX inbox_meal_memos ON inbox (
  account_id,
  json_extract(CASE WHEN json_valid(CAST(raw AS TEXT)) THEN CAST(raw AS TEXT) END, '$.mealId')
) WHERE kind = 'mealMemo';
