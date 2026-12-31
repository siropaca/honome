CREATE TABLE arrangements (
  account_id TEXT NOT NULL,
  op TEXT NOT NULL,
  changed_at INTEGER NOT NULL,
  body BLOB NOT NULL,
  made_here INTEGER NOT NULL CHECK (made_here IN (0, 1)),
  PRIMARY KEY (account_id, op)
) STRICT;

CREATE TABLE arranged_items (
  account_id TEXT NOT NULL,
  item_id TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  lead_id TEXT NOT NULL,
  pair_op TEXT,
  PRIMARY KEY (account_id, item_id),
  FOREIGN KEY (account_id, item_id) REFERENCES items (account_id, item_id) ON DELETE CASCADE
) STRICT;
CREATE INDEX arranged_items_by_meal ON arranged_items (account_id, meal_id, lead_id);
CREATE INDEX arranged_items_by_lead ON arranged_items (account_id, lead_id);

CREATE VIEW record_memberships AS
  SELECT m.account_id, m.item_id, coalesce(a.meal_id, m.meal_id) AS meal_id,
    coalesce(a.lead_id, m.item_id) AS lead_id
  FROM memberships m
  LEFT JOIN arranged_items a USING (account_id, item_id);

-- Keep lookups by meal indexable in both the overlay and the saved membership.
CREATE VIEW record_meal_items AS
  SELECT a.account_id, a.item_id, a.meal_id, a.lead_id, a.pair_op
  FROM arranged_items a
  WHERE a.lead_id = a.item_id AND EXISTS (
    SELECT 1 FROM memberships m WHERE m.account_id = a.account_id AND m.item_id = a.item_id
  )
  UNION ALL
  SELECT m.account_id, m.item_id, m.meal_id, m.item_id AS lead_id, NULL AS pair_op
  FROM memberships m
  WHERE NOT EXISTS (
    SELECT 1 FROM arranged_items a WHERE a.account_id = m.account_id AND a.item_id = m.item_id
  );

ALTER TABLE item_edits ADD COLUMN pair_op TEXT;
