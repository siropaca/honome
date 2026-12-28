create table meal_questions (
  account_id uuid not null references accounts(id) on delete cascade,
  meal_id uuid not null,
  asked_at timestamptz(3) not null,
  offset_min smallint not null check (offset_min between -840 and 840),
  ended_at timestamptz(3),
  reason text check (reason in ('opened', 'answered', 'dayChanged')),
  check ((ended_at is null) = (reason is null)),
  primary key (account_id, meal_id)
);
