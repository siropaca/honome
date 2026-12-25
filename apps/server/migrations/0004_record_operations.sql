alter table items alter column build type bigint using build::bigint;
create index record_changes_save on record_changes(account_id, save_id);
create index removed_items_photo on removed_items(account_id, photo_id);

create type record_position as (
  lat double precision, lon double precision, accuracy_m double precision,
  measured_at timestamptz(3), source text, reduced boolean
);
create type record_region as (
  dataset_year bigint, area_code text, level text, original_name text,
  label text, dictionary_version text
);

create table meals (
  account_id uuid not null references accounts(id),
  meal_id uuid not null,
  primary key (account_id, meal_id)
);

create table memberships (
  account_id uuid not null,
  item_id uuid not null,
  op uuid not null,
  meal_id uuid not null,
  save_id uuid not null,
  action text not null,
  basis text not null,
  rule bigint not null,
  day_key date,
  shown_decision_id uuid,
  choice text not null,
  decided_at timestamptz(3) not null,
  primary key (account_id, item_id, op),
  unique (account_id, item_id),
  foreign key (account_id, item_id) references items(account_id, item_id),
  foreign key (account_id, meal_id) references meals(account_id, meal_id)
);
create index memberships_meal on memberships(account_id, meal_id, item_id);

create table item_locations (
  account_id uuid not null,
  item_id uuid not null,
  op uuid not null,
  save_id uuid not null,
  state text not null,
  position record_position,
  region record_region,
  resolved_at timestamptz(3),
  primary key (account_id, item_id, op),
  foreign key (account_id, item_id) references items(account_id, item_id)
);

create table shops (
  account_id uuid not null references accounts(id),
  shop_id uuid not null,
  name text not null,
  created_at timestamptz(3) not null,
  created_op uuid not null,
  save_id uuid,
  position record_position,
  primary key (account_id, shop_id)
);

create table place_decisions (
  account_id uuid not null,
  decision_id uuid not null,
  meal_id uuid not null,
  save_id uuid,
  kind text not null,
  shop_id uuid,
  region record_region,
  origin text not null,
  surface text not null,
  selected_at timestamptz(3) not null,
  previous_id uuid,
  depth bigint not null check (depth >= 0),
  seq bigint,
  primary key (account_id, decision_id),
  foreign key (account_id, meal_id) references meals(account_id, meal_id),
  foreign key (account_id, shop_id) references shops(account_id, shop_id) deferrable initially deferred
);
create index place_decisions_meal on place_decisions(account_id, meal_id, origin, depth, seq);
create index place_decisions_shop on place_decisions(account_id, shop_id);

-- Hold only the invalid relation, keeping the original decision available to the sync stream.
create view current_meal_places with (security_invoker = true) as
select distinct on (child.account_id, child.meal_id) child.*
from place_decisions child
left join place_decisions parent
  on parent.account_id = child.account_id and parent.decision_id = child.previous_id
where (parent.decision_id is null or
    (parent.meal_id = child.meal_id and parent.depth = child.depth - 1))
  and exists (select 1 from memberships m where m.account_id = child.account_id and m.meal_id = child.meal_id)
order by child.account_id, child.meal_id, (child.origin = 'user') desc,
  child.depth desc, child.seq asc nulls last, child.decision_id;

create table roll_results (
  account_id uuid not null,
  photo_id uuid not null,
  install_id uuid not null,
  op uuid not null,
  save_id uuid not null,
  state text not null,
  local_id text,
  cloud_id text,
  finished_at timestamptz(3) not null,
  primary key (account_id, photo_id, install_id, op),
  foreign key (account_id, photo_id) references photos(account_id, photo_id)
);
create index roll_results_save on roll_results(account_id, save_id);

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'app') then
    grant select, insert, delete on meals, memberships, item_locations, shops, place_decisions, roll_results to app;
    grant select on current_meal_places to app;
    grant update (seq) on place_decisions to app;
  end if;
  if exists (select 1 from pg_roles where rolname = 'backup_reader') then
    grant select on meals, memberships, item_locations, shops, place_decisions, roll_results to backup_reader;
  end if;
end $$;
