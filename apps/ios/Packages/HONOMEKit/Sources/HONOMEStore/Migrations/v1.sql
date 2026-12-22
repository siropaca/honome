create table install (
  id integer primary key check (id = 1),
  install_id text not null,
  created_at text not null,
  first_build integer not null
);
create table auth_state (
  id integer primary key check (id = 1),
  generation integer not null
);
create table signed_in_account (
  id integer primary key check (id = 1),
  account_id text not null,
  session_id text not null,
  provider text not null,
  subject text not null,
  email text not null,
  signed_in_at text not null
);
create table sign_in_periods (
  id integer primary key autoincrement,
  account_id text not null,
  started_at text not null,
  ended_at text
);
create table app_status (
  id integer primary key check (id = 1),
  build integer not null,
  verdict text not null check (verdict in ('ok', 'too_old')),
  update_url text,
  checked_at text not null
);
