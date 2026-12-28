CREATE TABLE meal_questions (
  account_id TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  asked_at INTEGER NOT NULL,
  offset_min INTEGER NOT NULL CHECK (offset_min BETWEEN -840 AND 840),
  ended_at INTEGER,
  reason TEXT CHECK (reason IN ('opened', 'answered', 'dayChanged')),
  asked_here INTEGER NOT NULL CHECK (asked_here IN (0, 1)),
  dirty INTEGER NOT NULL CHECK (dirty IN (0, 1)),
  answered_here INTEGER NOT NULL DEFAULT 0 CHECK (answered_here IN (0, 1)),
  CHECK ((ended_at IS NULL) = (reason IS NULL)),
  PRIMARY KEY (account_id, meal_id)
) STRICT;
CREATE INDEX meal_questions_dirty ON meal_questions (account_id, meal_id) WHERE dirty = 1;
CREATE INDEX meal_questions_unended ON meal_questions (account_id, meal_id) WHERE ended_at IS NULL;

DROP INDEX item_edits_current;
ALTER TABLE item_edits RENAME TO item_edits_v5;
CREATE TABLE item_edits (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  field TEXT NOT NULL CHECK (field IN ('name', 'memo', 'feeling')),
  item_id TEXT NOT NULL,
  value TEXT,
  changed_at INTEGER NOT NULL,
  answered_at INTEGER,
  CHECK (CASE WHEN field = 'feeling' THEN answered_at IS NOT NULL
    AND (value IS NULL OR value IN ('love', 'like', 'okay', 'notForMe', 'declined'))
    ELSE answered_at IS NULL END),
  PRIMARY KEY (account_id, op, field),
  FOREIGN KEY (account_id, item_id) REFERENCES items (account_id, item_id) ON DELETE CASCADE
) STRICT;
CREATE INDEX item_edits_current ON item_edits (account_id, item_id, field, changed_at DESC, op DESC);

INSERT INTO item_edits (rowid, account_id, op, field, item_id, value, changed_at, answered_at)
SELECT rowid, account_id, op, field, item_id, value, changed_at, answered_at FROM item_edits_v5;
DROP TABLE item_edits_v5;

UPDATE item_edits AS e SET value = 'declined'
WHERE field = 'feeling' AND value IS NULL AND EXISTS (
  SELECT 1 FROM (
    SELECT CAST(raw AS TEXT) AS original FROM inbox
      WHERE account_id = e.account_id AND op = e.op AND kind = 'edit'
    UNION ALL
    SELECT CAST(raw AS TEXT) FROM retained_changes
      WHERE account_id = e.account_id AND op = e.op AND kind = 'edit'
    UNION ALL
    SELECT CAST(body AS TEXT) FROM outbox
      WHERE account_id = e.account_id AND op = e.op AND kind = 'edit'
  )
  WHERE CASE WHEN json_valid(original) THEN
    json_extract(original, '$.owner') = e.account_id
    AND json_extract(original, '$.op') = e.op
    AND json_extract(original, '$.itemId') = e.item_id
    AND json_type(original, '$.feeling.value') = 'null'
    AND json_type(original, '$.feeling.declined') = 'true'
  END
);
