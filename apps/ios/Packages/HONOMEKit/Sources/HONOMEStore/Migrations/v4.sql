ALTER TABLE usage_events RENAME TO usage_events_v3;
CREATE TABLE usage_events (
  account_id TEXT NOT NULL,
  event_id TEXT NOT NULL,
  name TEXT NOT NULL CHECK (name IN (
    'appOpen', 'cameraOpen', 'shutter', 'save', 'retake', 'placeChange', 'remove', 'download', 'permission',
    'nameSet', 'feelingSet', 'feelingCleared', 'mealReview', 'monthJump'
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
FROM usage_events_v3;
DROP TABLE usage_events_v3;
CREATE INDEX usage_events_by_age ON usage_events (account_id, queued_at);
