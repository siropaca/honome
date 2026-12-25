create table restore_state (
  singleton boolean primary key default true check (singleton),
  epoch uuid not null
);
insert into restore_state (epoch) values (gen_random_uuid());

create table sync_heads (
  account_id uuid primary key references accounts(id),
  high bigint not null default 0 check (high between 0 and 9007199254740991)
);

create table record_changes (
  account_id uuid not null references sync_heads(account_id),
  seq bigint not null check (seq between 1 and 9007199254740991),
  op uuid not null,
  kind text not null,
  save_id uuid,
  item_id uuid,
  meal_id uuid,
  photo_id uuid,
  body bytea,
  digest text,
  committed_at timestamptz(3) not null default now(),
  primary key (account_id, seq),
  unique (account_id, op),
  check ((kind = 'purged' and body is null and digest is null)
    or (kind <> 'purged' and body is not null and octet_length(body) <= 65536
      and digest is not null and digest ~ '^[0-9a-f]{64}$'))
);
create index record_changes_item on record_changes(account_id, item_id);
create index record_changes_photo on record_changes(account_id, photo_id);
create index record_changes_meal on record_changes(account_id, meal_id);

create table photo_objects (
  account_id uuid not null references accounts(id),
  photo_id uuid not null,
  item_id uuid not null,
  save_id uuid,
  object_key text not null unique,
  sha256 text check (sha256 ~ '^[0-9a-f]{64}$'),
  byte_count bigint check (byte_count between 1 and 100000000),
  media_type text check (media_type in ('image/heic', 'image/jpeg')),
  state text not null check (state in ('reserved', 'live', 'missing', 'corrupt', 'retired', 'erasing', 'erased')),
  expires_at timestamptz(3),
  verified_at timestamptz(3),
  retired_at timestamptz(3),
  erased_at timestamptz(3),
  primary key (account_id, photo_id)
);
create index photo_objects_expiry on photo_objects(state, expires_at);
create index photo_objects_retired on photo_objects(state, retired_at);
create index photo_objects_head on photo_objects(account_id, photo_id) where state in ('missing', 'corrupt');
create index photo_objects_item on photo_objects(account_id, item_id);

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'app') then
    grant select on restore_state, sync_heads, record_changes, photo_objects to app;
    grant insert on sync_heads, record_changes, photo_objects to app;
    grant update (high) on sync_heads to app;
    grant update (kind, body, digest) on record_changes to app;
    grant update (save_id, state, expires_at, verified_at, retired_at) on photo_objects to app;
  end if;
  if exists (select 1 from pg_roles where rolname = 'photo_eraser') then
    grant select on photo_objects to photo_eraser;
    grant update (state, expires_at, erased_at) on photo_objects to photo_eraser;
  end if;
  if exists (select 1 from pg_roles where rolname = 'restore_operator') then
    grant select, update (epoch) on restore_state to restore_operator;
  end if;
  if exists (select 1 from pg_roles where rolname = 'backup_reader') then
    grant select on restore_state, sync_heads, record_changes, photo_objects to backup_reader;
  end if;
end $$;
