create table items (
  account_id uuid not null references accounts(id),
  item_id uuid not null,
  save_id uuid not null,
  at timestamptz(3) not null,
  offset_min bigint check (offset_min between -840 and 840),
  zone text,
  clock_source text not null,
  wall_time text,
  saved_at timestamptz(3) not null,
  method text not null check (method = 'camera'),
  platform text not null check (platform = 'ios'),
  app_version text not null,
  build text not null,
  install_id uuid not null,
  primary key (account_id, item_id)
);
create index items_save on items(account_id, save_id);
create index items_at on items(account_id, at desc, item_id);

create table photos (
  account_id uuid not null references accounts(id),
  photo_id uuid not null,
  at timestamptz(3) not null,
  offset_min bigint check (offset_min between -840 and 840),
  zone text,
  clock_source text not null,
  wall_time text,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  byte_count bigint not null check (byte_count between 1 and 100000000),
  media_type text not null,
  pixel_w bigint not null check (pixel_w > 0),
  pixel_h bigint not null check (pixel_h > 0),
  orientation smallint not null check (orientation between 1 and 8),
  primary key (account_id, photo_id)
);

create table item_photos (
  account_id uuid not null,
  item_id uuid not null,
  photo_id uuid not null,
  ordinal bigint not null check (ordinal >= 0),
  save_id uuid not null,
  primary key (account_id, item_id, photo_id),
  unique (account_id, item_id, ordinal),
  foreign key (account_id, item_id) references items(account_id, item_id),
  foreign key (account_id, photo_id) references photos(account_id, photo_id)
);
create index item_photos_photo on item_photos(account_id, photo_id, item_id);

create table removed_items (
  account_id uuid not null references accounts(id),
  item_id uuid not null,
  op uuid not null,
  removed_at timestamptz(3) not null,
  accepted_at timestamptz(3),
  photo_id uuid,
  primary key (account_id, item_id)
);

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'app') then
    grant select, insert, delete on items, photos, item_photos to app;
    grant select, insert on removed_items to app;
  end if;
  if exists (select 1 from pg_roles where rolname = 'photo_eraser') then
    grant select on item_photos to photo_eraser;
  end if;
  if exists (select 1 from pg_roles where rolname = 'backup_reader') then
    grant select on items, photos, item_photos, removed_items to backup_reader;
  end if;
end $$;
