alter table items
  drop constraint items_method_check,
  add constraint items_method_check check (method in ('camera', 'written', 'library'));

alter table photos alter column at drop not null;

alter table photo_objects
  drop constraint photo_objects_media_type_check,
  add constraint photo_objects_media_type_check check (media_type in ('image/heic', 'image/jpeg', 'image/png'));

alter table memberships add column counts_as_latest boolean;

create table photo_sources (
  account_id uuid not null,
  photo_id uuid not null,
  install_id uuid not null,
  local_id text check (local_id <> ''),
  original_sha256 text check (original_sha256 ~ '^[0-9a-f]{64}$'),
  original_type text check (original_type <> ''),
  check ((original_sha256 is null) = (original_type is null)),
  primary key (account_id, photo_id),
  foreign key (account_id, photo_id) references photos(account_id, photo_id) on delete cascade
);

create table photo_locations (
  account_id uuid not null,
  photo_id uuid not null,
  state text not null check (state in ('fixed', 'unavailable')),
  position record_position,
  region record_region,
  resolved_at timestamptz(3),
  check ((state = 'fixed' and position is distinct from null)
    or (state = 'unavailable' and position is not distinct from null and region is not distinct from null)),
  primary key (account_id, photo_id),
  foreign key (account_id, photo_id) references photos(account_id, photo_id) on delete cascade
);
