CREATE TABLE pick_drafts (
  account_id TEXT PRIMARY KEY,
  revision INTEGER NOT NULL CHECK (revision > 0),
  updated_at INTEGER,
  payload BLOB,
  recovered_batches TEXT NOT NULL DEFAULT '[]' CHECK (json_type(recovered_batches) = 'array'),
  CHECK (payload IS NULL OR updated_at IS NOT NULL)
) STRICT;

CREATE TABLE unreadable_drafts (
  account_id TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK (revision > 0),
  updated_at INTEGER NOT NULL,
  payload BLOB NOT NULL,
  PRIMARY KEY (account_id, revision)
) STRICT;

CREATE TABLE photo_sources (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  install_id TEXT NOT NULL,
  local_id TEXT CHECK (local_id IS NULL OR length(local_id) > 0),
  original_sha256 TEXT CHECK (length(original_sha256) = 64 AND original_sha256 NOT GLOB '*[^0-9a-f]*'),
  original_type TEXT CHECK (original_type IS NULL OR length(original_type) > 0),
  PRIMARY KEY (account_id, photo_id),
  FOREIGN KEY (account_id, photo_id) REFERENCES photos (account_id, photo_id) ON DELETE CASCADE,
  CHECK ((original_sha256 IS NULL) = (original_type IS NULL))
) STRICT;
CREATE INDEX photo_sources_by_local_id ON photo_sources (account_id, install_id, local_id);
CREATE INDEX photo_sources_by_original_sha256 ON photo_sources (account_id, original_sha256);

CREATE TABLE photo_locations (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('fixed', 'unavailable')),
  lat REAL CHECK (lat BETWEEN -90 AND 90),
  lon REAL CHECK (lon BETWEEN -180 AND 180),
  accuracy_m REAL CHECK (accuracy_m BETWEEN 0 AND 1.7976931348623157e308),
  measured_at INTEGER,
  reduced INTEGER CHECK (reduced IN (0, 1)),
  dataset_year INTEGER,
  area_code TEXT,
  level TEXT,
  original_name TEXT,
  label TEXT,
  dictionary_version TEXT,
  resolved_at INTEGER,
  PRIMARY KEY (account_id, photo_id),
  FOREIGN KEY (account_id, photo_id) REFERENCES photos (account_id, photo_id) ON DELETE CASCADE,
  CHECK (CASE state WHEN 'fixed' THEN lat IS NOT NULL AND lon IS NOT NULL AND reduced IS NOT NULL
    ELSE lat IS NULL AND lon IS NULL AND accuracy_m IS NULL AND measured_at IS NULL
      AND reduced IS NULL AND dataset_year IS NULL AND area_code IS NULL AND level IS NULL
      AND original_name IS NULL AND label IS NULL AND dictionary_version IS NULL END)
) STRICT;

ALTER TABLE memberships ADD COLUMN counts_as_latest INTEGER NOT NULL DEFAULT 1
  CHECK (counts_as_latest IN (0, 1));
UPDATE memberships AS m SET counts_as_latest = 0 WHERE EXISTS (
  SELECT 1 FROM items i WHERE i.account_id = m.account_id AND i.item_id = m.item_id
    AND i.clock_source = 'meal'
);

ALTER TABLE outbox ADD COLUMN save_group TEXT;
ALTER TABLE local_photos ADD COLUMN save_group TEXT;
CREATE INDEX photos_by_sha256 ON photos (account_id, sha256);
CREATE INDEX roll_jobs_by_local_id ON roll_jobs (account_id, install_id, local_id);
CREATE INDEX outbox_by_save_group ON outbox (account_id, save_group);
CREATE INDEX local_photos_by_save_group ON local_photos (account_id, save_group);
