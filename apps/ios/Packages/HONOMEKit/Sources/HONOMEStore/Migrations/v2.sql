CREATE TABLE items (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  save_id TEXT NOT NULL,
  at INTEGER NOT NULL,
  offset_min INTEGER CHECK (offset_min BETWEEN -840 AND 840),
  zone TEXT,
  clock_source TEXT NOT NULL CHECK (clock_source IN ('capture', 'exif', 'file')),
  wall_time TEXT,
  saved_at INTEGER NOT NULL,
  method TEXT NOT NULL,
  platform TEXT NOT NULL,
  app_version TEXT NOT NULL,
  build INTEGER NOT NULL,
  install_id TEXT NOT NULL,
  PRIMARY KEY (account_id, item_id),
  UNIQUE (account_id, save_id)
) STRICT;
CREATE TABLE photos (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  at INTEGER NOT NULL,
  offset_min INTEGER CHECK (offset_min BETWEEN -840 AND 840),
  zone TEXT,
  clock_source TEXT NOT NULL CHECK (clock_source IN ('capture', 'exif', 'file')),
  wall_time TEXT,
  sha256 TEXT NOT NULL CHECK (length(sha256) = 64 AND sha256 NOT GLOB '*[^0-9a-f]*'),
  byte_count INTEGER NOT NULL CHECK (byte_count > 0),
  media_type TEXT NOT NULL,
  pixel_w INTEGER NOT NULL CHECK (pixel_w > 0),
  pixel_h INTEGER NOT NULL CHECK (pixel_h > 0),
  orientation INTEGER NOT NULL CHECK (orientation BETWEEN 1 AND 8),
  PRIMARY KEY (account_id, photo_id)
) STRICT;
CREATE TABLE item_photos (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  ordinal INTEGER NOT NULL CHECK (ordinal >= 0),
  save_id TEXT NOT NULL,
  PRIMARY KEY (account_id, item_id, photo_id),
  UNIQUE (account_id, item_id, ordinal),
  FOREIGN KEY (account_id, item_id) REFERENCES items (account_id, item_id),
  FOREIGN KEY (account_id, photo_id) REFERENCES photos (account_id, photo_id)
) STRICT;
CREATE TABLE meals (
  account_id TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  PRIMARY KEY (account_id, meal_id)
) STRICT;
CREATE TABLE memberships (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  op TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  save_id TEXT NOT NULL,
  action TEXT NOT NULL,
  basis TEXT NOT NULL,
  rule INTEGER NOT NULL CHECK (rule > 0),
  day_key TEXT,
  shown_decision_id TEXT,
  choice TEXT NOT NULL,
  decided_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, item_id, op),
  FOREIGN KEY (account_id, item_id) REFERENCES items (account_id, item_id),
  FOREIGN KEY (account_id, meal_id) REFERENCES meals (account_id, meal_id)
) STRICT;
CREATE TABLE item_locations (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  op TEXT NOT NULL,
  save_id TEXT NOT NULL,
  state TEXT NOT NULL,
  lat REAL CHECK (lat BETWEEN -90 AND 90),
  lon REAL CHECK (lon BETWEEN -180 AND 180),
  accuracy_m REAL CHECK (accuracy_m BETWEEN 0 AND 1.7976931348623157e308),
  measured_at INTEGER,
  source TEXT,
  reduced INTEGER CHECK (reduced IN (0, 1)),
  dataset_year INTEGER,
  area_code TEXT,
  level TEXT,
  original_name TEXT,
  label TEXT,
  dictionary_version TEXT,
  resolved_at INTEGER,
  PRIMARY KEY (account_id, item_id, op),
  FOREIGN KEY (account_id, item_id) REFERENCES items (account_id, item_id),
  CHECK (state <> 'fixed' OR lat IS NOT NULL),
  CHECK (
    (lat IS NULL AND lon IS NULL AND accuracy_m IS NULL AND measured_at IS NULL
      AND source IS NULL AND reduced IS NULL)
    OR (lat IS NOT NULL AND lon IS NOT NULL AND source IS NOT NULL AND reduced IS NOT NULL
      AND (source <> 'device' OR measured_at IS NOT NULL))
  ),
  CHECK (
    (area_code IS NULL AND dataset_year IS NULL AND level IS NULL AND original_name IS NULL
      AND label IS NULL AND dictionary_version IS NULL)
    OR (area_code IS NOT NULL AND dataset_year IS NOT NULL AND level IS NOT NULL
      AND original_name IS NOT NULL AND label IS NOT NULL AND dictionary_version IS NOT NULL)
  )
) STRICT;
CREATE TABLE shops (
  account_id TEXT NOT NULL,
  shop_id TEXT NOT NULL,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  created_op TEXT NOT NULL,
  save_id TEXT,
  lat REAL CHECK (lat BETWEEN -90 AND 90),
  lon REAL CHECK (lon BETWEEN -180 AND 180),
  accuracy_m REAL CHECK (accuracy_m BETWEEN 0 AND 1.7976931348623157e308),
  measured_at INTEGER,
  source TEXT,
  reduced INTEGER CHECK (reduced IN (0, 1)),
  PRIMARY KEY (account_id, shop_id),
  CHECK (
    (lat IS NULL AND lon IS NULL AND accuracy_m IS NULL AND measured_at IS NULL
      AND source IS NULL AND reduced IS NULL)
    OR (lat IS NOT NULL AND lon IS NOT NULL AND source IS NOT NULL AND reduced IS NOT NULL
      AND (source <> 'device' OR measured_at IS NOT NULL))
  )
) STRICT;
CREATE TABLE place_decisions (
  account_id TEXT NOT NULL,
  decision_id TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  save_id TEXT,
  kind TEXT NOT NULL,
  shop_id TEXT,
  dataset_year INTEGER,
  area_code TEXT,
  level TEXT,
  original_name TEXT,
  label TEXT,
  dictionary_version TEXT,
  origin TEXT NOT NULL,
  surface TEXT NOT NULL,
  selected_at INTEGER NOT NULL,
  previous_id TEXT,
  depth INTEGER NOT NULL CHECK (depth >= 0),
  seq INTEGER CHECK (seq > 0),
  local_order INTEGER CHECK (local_order > 0),
  PRIMARY KEY (account_id, decision_id),
  FOREIGN KEY (account_id, meal_id) REFERENCES meals (account_id, meal_id),
  FOREIGN KEY (account_id, shop_id) REFERENCES shops (account_id, shop_id),
  CHECK ((kind = 'shop') = (shop_id IS NOT NULL)),
  CHECK ((kind = 'region') = (area_code IS NOT NULL)),
  CHECK (
    (area_code IS NULL AND dataset_year IS NULL AND level IS NULL AND original_name IS NULL
      AND label IS NULL AND dictionary_version IS NULL)
    OR (area_code IS NOT NULL AND dataset_year IS NOT NULL AND level IS NOT NULL
      AND original_name IS NOT NULL AND label IS NOT NULL AND dictionary_version IS NOT NULL)
  )
) STRICT;
CREATE TABLE removed_items (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  op TEXT NOT NULL,
  removed_at INTEGER NOT NULL,
  accepted_at INTEGER,
  photo_id TEXT,
  PRIMARY KEY (account_id, item_id),
  UNIQUE (account_id, op)
) STRICT;
CREATE TABLE roll_results (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  install_id TEXT NOT NULL,
  op TEXT NOT NULL,
  save_id TEXT NOT NULL,
  state TEXT NOT NULL,
  local_id TEXT,
  cloud_id TEXT,
  finished_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, photo_id, install_id, op),
  FOREIGN KEY (account_id, photo_id) REFERENCES photos (account_id, photo_id)
) STRICT;
CREATE TABLE usage_events (
  account_id TEXT NOT NULL,
  event_id TEXT NOT NULL,
  name TEXT NOT NULL,
  occurred_at INTEGER NOT NULL,
  detail TEXT,
  answer TEXT,
  build INTEGER NOT NULL,
  PRIMARY KEY (account_id, event_id)
) STRICT;
CREATE TABLE drafts (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK (revision >= 0),
  metadata BLOB NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('editing', 'recovered', 'discarded')),
  PRIMARY KEY (account_id, item_id),
  UNIQUE (account_id, photo_id)
) STRICT;
CREATE UNIQUE INDEX drafts_editing ON drafts (account_id) WHERE status = 'editing';
CREATE TABLE pending_fixes (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  deadline_at INTEGER NOT NULL,
  remaining_ms INTEGER NOT NULL CHECK (remaining_ms >= 0),
  started_at INTEGER,
  candidate BLOB,
  PRIMARY KEY (account_id, item_id)
) STRICT;
CREATE TABLE local_photos (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  path TEXT,
  hash_checked_at INTEGER,
  needs_upload INTEGER NOT NULL CHECK (needs_upload IN (0, 1)),
  last_use INTEGER NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('protecting', 'awaiting', 'available', 'corrupt', 'cleanup')),
  PRIMARY KEY (account_id, photo_id)
) STRICT;
CREATE TABLE roll_jobs (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  install_id TEXT NOT NULL,
  intent TEXT NOT NULL CHECK (intent IN ('download', 'save')),
  state TEXT NOT NULL CHECK (state IN ('pending', 'written', 'denied', 'failed')),
  submitted INTEGER NOT NULL CHECK (submitted IN (0, 1)),
  uncertain INTEGER NOT NULL CHECK (uncertain IN (0, 1)),
  local_id TEXT,
  finished_at INTEGER,
  PRIMARY KEY (account_id, photo_id, install_id)
) STRICT;
CREATE TABLE outbox (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  kind TEXT NOT NULL,
  save_id TEXT,
  meal_id TEXT,
  body BLOB NOT NULL,
  enqueued_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL CHECK (attempts >= 0),
  next_at INTEGER NOT NULL,
  build INTEGER NOT NULL,
  last_code TEXT,
  accepted_seq INTEGER CHECK (accepted_seq > 0),
  replay_order INTEGER,
  PRIMARY KEY (account_id, op)
) STRICT;
CREATE TABLE outbox_items (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  item_id TEXT NOT NULL,
  PRIMARY KEY (account_id, op, item_id),
  FOREIGN KEY (account_id, op) REFERENCES outbox (account_id, op) ON DELETE CASCADE
) STRICT;
CREATE TABLE sync_state (
  account_id TEXT PRIMARY KEY,
  epoch TEXT,
  cursor INTEGER NOT NULL DEFAULT 0 CHECK (cursor >= 0),
  anchor TEXT,
  mode TEXT NOT NULL DEFAULT 'normal' CHECK (mode IN ('normal', 'compare', 'replay')),
  decoder_version INTEGER NOT NULL,
  initial_done INTEGER NOT NULL DEFAULT 0 CHECK (initial_done IN (0, 1)),
  CHECK ((cursor = 0) = (anchor IS NULL))
) STRICT;
CREATE TABLE inbox (
  account_id TEXT NOT NULL,
  seq INTEGER NOT NULL CHECK (seq > 0),
  op TEXT NOT NULL,
  kind TEXT NOT NULL,
  raw BLOB,
  reason TEXT,
  applied INTEGER NOT NULL CHECK (applied IN (0, 1)),
  PRIMARY KEY (account_id, seq),
  UNIQUE (account_id, op)
) STRICT;
CREATE TABLE transfers (
  account_id TEXT NOT NULL,
  photo_id TEXT NOT NULL,
  direction TEXT NOT NULL CHECK (direction IN ('upload', 'download')),
  work_id TEXT NOT NULL,
  generation INTEGER NOT NULL,
  started_at INTEGER NOT NULL,
  PRIMARY KEY (account_id, photo_id)
) STRICT;
CREATE TABLE superseded (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  item_id TEXT NOT NULL,
  body BLOB NOT NULL,
  adopted_save_id TEXT NOT NULL,
  PRIMARY KEY (account_id, op)
) STRICT;
CREATE INDEX memberships_by_meal ON memberships (account_id, meal_id, item_id);
CREATE INDEX items_by_capture ON items (account_id, at DESC, item_id);
CREATE INDEX item_photos_by_photo ON item_photos (account_id, photo_id, item_id);
CREATE INDEX place_decisions_by_meal ON place_decisions (account_id, meal_id, origin, depth, seq);
CREATE INDEX place_decisions_by_shop ON place_decisions (account_id, shop_id);
