create table usage_events (
  event_id uuid not null,
  account_id uuid not null references accounts(id) on delete cascade,
  name text not null,
  occurred_at timestamptz(3) not null,
  received_at timestamptz(3) not null,
  expires_at timestamptz(3) not null,
  detail text,
  answer text,
  build bigint not null check (build > 0),
  primary key (account_id, event_id)
);
create index usage_events_expiry on usage_events (expires_at, account_id, event_id);
