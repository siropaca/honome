alter table record_changes add column recoverable_place_digest text
  check (recoverable_place_digest is null or
    (kind = 'purged' and recoverable_place_digest ~ '^[0-9a-f]{64}$'));
