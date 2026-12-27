CREATE TABLE item_edits (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  field TEXT NOT NULL CHECK (field IN ('name', 'memo', 'feeling')),
  item_id TEXT NOT NULL,
  value TEXT,
  changed_at INTEGER NOT NULL,
  answered_at INTEGER,
  CHECK (CASE WHEN field = 'feeling' THEN answered_at IS NOT NULL
    AND (value IS NULL OR value IN ('love', 'like', 'okay', 'notForMe'))
    ELSE answered_at IS NULL END),
  PRIMARY KEY (account_id, op, field),
  FOREIGN KEY (account_id, item_id) REFERENCES items (account_id, item_id) ON DELETE CASCADE
) STRICT;
CREATE INDEX item_edits_current ON item_edits (account_id, item_id, field, changed_at DESC, op DESC);

CREATE TABLE edit_drafts (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  meal_id TEXT,
  updated_at INTEGER,
  payload BLOB,
  revision INTEGER NOT NULL CHECK (revision > 0),
  CHECK ((payload IS NULL AND meal_id IS NULL)
    OR (payload IS NOT NULL AND meal_id IS NOT NULL AND updated_at IS NOT NULL)),
  PRIMARY KEY (account_id, item_id)
) STRICT;
CREATE INDEX edit_drafts_by_update ON edit_drafts (account_id, updated_at DESC, item_id);

ALTER TABLE usage_clock ADD COLUMN clock_recorder TEXT;
ALTER TABLE usage_clock ADD COLUMN uptime_ms INTEGER;

ALTER TABLE usage_events RENAME TO usage_events_v2;
CREATE TABLE usage_events (
  account_id TEXT NOT NULL,
  event_id TEXT NOT NULL,
  name TEXT NOT NULL CHECK (name IN (
    'appOpen', 'cameraOpen', 'shutter', 'save', 'retake', 'placeChange', 'remove', 'download', 'permission',
    'nameSet', 'feelingSet', 'feelingCleared'
  )),
  occurred_at INTEGER NOT NULL,
  detail TEXT CHECK (detail IS NULL OR detail IN ('shop', 'home', 'region', 'camera', 'location', 'photoLibraryAdd')),
  answer TEXT CHECK (answer IS NULL OR answer IN ('allowed', 'denied', 'restricted', 'reduced')),
  build INTEGER NOT NULL,
  queued_at INTEGER NOT NULL,
  CHECK (CASE WHEN name = 'permission' THEN
    answer IS NOT NULL AND detail IS NOT NULL AND detail IN ('camera', 'location', 'photoLibraryAdd')
    AND (answer <> 'reduced' OR detail = 'location')
  ELSE answer IS NULL AND (detail IS NULL OR (name = 'placeChange' AND detail IN ('shop', 'home', 'region'))) END),
  PRIMARY KEY (account_id, event_id)
) STRICT;
INSERT INTO usage_events (rowid, account_id, event_id, name, occurred_at, detail, answer, build, queued_at)
SELECT rowid, account_id, event_id, name, occurred_at, detail, answer, build, queued_at
FROM usage_events_v2;
DROP TABLE usage_events_v2;
CREATE INDEX usage_events_by_age ON usage_events (account_id, queued_at);

-- A prior decoder may have retained an edit for an item already removed.
UPDATE inbox SET suppressed_item_id = coalesce(suppressed_item_id, item_id),
  raw = NULL, applied = 1, reason = NULL, restore_requested = 0
WHERE kind = 'edit' AND EXISTS (
  SELECT 1 FROM removed_items r WHERE r.account_id = inbox.account_id
    AND r.item_id = coalesce(inbox.suppressed_item_id, inbox.item_id)
);
DELETE FROM retained_changes
WHERE kind = 'edit' AND reason IN ('dependency', 'unknown_kind')
  AND CASE WHEN json_valid(CAST(raw AS TEXT)) THEN
    json_extract(CAST(raw AS TEXT), '$.owner') = account_id
    AND json_extract(CAST(raw AS TEXT), '$.op') = op
    AND EXISTS (
      SELECT 1 FROM removed_items r WHERE r.account_id = retained_changes.account_id
        AND r.item_id = json_extract(CAST(retained_changes.raw AS TEXT), '$.itemId')
    )
  END;
