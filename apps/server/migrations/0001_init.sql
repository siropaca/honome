create table accounts (
  id uuid primary key,                       -- v4, made by the server once
  created_at timestamptz not null default now(),
  consent_seq bigint not null default 0      -- the last consent_events.seq of this account
);

create table account_identities (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  provider text not null check (provider in ('google')),   -- 'apple' is added in stage 22
  subject text not null,                     -- Google's sub
  email text not null,                       -- the latest from Google; shown, and used to answer the user's inquiries; never used to tell apart
  email_verified boolean not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (provider, subject)
);
create index on account_identities (account_id);

create table legal_documents (               -- written by the deploy (migrator), never by the app
  doc text not null check (doc in ('terms', 'privacy', 'welcome_consent')),
  version text not null,
  ordinal integer not null,                  -- the order of the versions of one doc
  sha256 text not null,
  body jsonb not null,                       -- the words as packages/copy has them
  registered_at timestamptz not null default now(),
  primary key (doc, version),
  unique (doc, ordinal)
);

create table consent_bundles (               -- one welcome consent as shown: the sentence and the documents it points to
  id text primary key,                       -- 'welcome-draft-1'
  prompt_doc text not null check (prompt_doc = 'welcome_consent'),
  prompt_version text not null,
  terms_version text not null,
  privacy_version text not null,
  purposes text[] not null,                  -- {terms, privacy, photo_ai, improve}
  sha256 text not null,
  registered_at timestamptz not null default now(),
  foreign key (prompt_doc, prompt_version) references legal_documents
);

create table auth_attempts (
  id uuid primary key,                       -- v7, made on the phone
  secret_hash bytea not null,                -- SHA-256 of the secret only the phone keeps
  nonce text not null,                       -- given to Google; single use
  intent text not null check (intent in ('welcome', 'reauth')),
  expected_account_id uuid,                 -- reauth input may refer to an account lost on restore
  consent_bundle text references consent_bundles,        -- welcome only
  agreed_at timestamptz,                     -- when the button was pressed, by the phone's clock
  platform text not null check (platform in ('ios')),
  app_build integer not null,
  state text not null default 'open' check (state in ('open', 'completed', 'other_account', 'account_not_found')),
  subject text,                              -- the Google sub, once the token came
  session_id uuid,                           -- the latest session it made (a resend makes a new one)
  created_account boolean,                   -- this attempt made the account; createdNow for every resend
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,           -- created_at + 15 minutes; resends are taken until then
  check ((intent = 'welcome') = (consent_bundle is not null and agreed_at is not null)),
  check ((intent = 'reauth') = (expected_account_id is not null))
);

create table sessions (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  identity_id uuid not null references account_identities,  -- how this session signed in
  intent text not null check (intent in ('welcome', 'reauth')),
  platform text not null check (platform in ('ios')),
  app_build integer not null,
  oauth_client_id text not null,
  created_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  idle_expires_at timestamptz not null,      -- last refresh + 365 days
  revoked_at timestamptz,
  revoke_reason text check (revoke_reason in ('signout', 'reuse', 'superseded', 'operator', 'restore'))
);
create index on sessions (account_id);
create index on sessions (idle_expires_at);
create index on sessions (revoked_at) where revoked_at is not null;
alter table auth_attempts add foreign key (session_id) references sessions;
create index on auth_attempts (session_id);
create index on auth_attempts (created_at);

create table refresh_tokens (
  token_hash bytea primary key,              -- SHA-256 of the token
  session_id uuid not null references sessions,
  parent_hash bytea references refresh_tokens on delete set null,  -- the token it was exchanged from
  issued_at timestamptz not null default now(),
  used_at timestamptz,                       -- set when it is exchanged for the next one
  revoked_at timestamptz
);
create index on refresh_tokens (parent_hash);
create index on refresh_tokens (session_id);
create index on refresh_tokens (revoked_at) where revoked_at is not null;
create unique index refresh_tokens_active_child on refresh_tokens (parent_hash)
  where parent_hash is not null and used_at is null and revoked_at is null;

create table access_tokens (
  token_hash bytea primary key,
  session_id uuid not null references sessions,
  expires_at timestamptz not null
);

create index on access_tokens (session_id);
create index on access_tokens (expires_at);

create table consent_events (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  seq bigint not null,                       -- per account; the order of its consent changes
  purpose text not null check (purpose in ('terms', 'privacy', 'photo_ai', 'improve')),
  action text not null check (action in ('agree', 'withdraw', 'resume')),
  source text not null check (source in ('welcome', 'settings')),
  bundle_id text references consent_bundles,  -- welcome only
  doc text not null,
  version text not null,
  request_id uuid not null,                  -- the attempt (welcome) or the phone's operation (settings)
  device_time timestamptz not null,          -- when the button was pressed, by the phone's clock
  server_time timestamptz not null default clock_timestamp(),
  foreign key (doc, version) references legal_documents,
  unique (account_id, seq),
  unique (request_id, purpose),
  check ((source = 'welcome') = (bundle_id is not null))
);

create table remote_config (
  key text primary key,
  value jsonb not null,
  expires_at timestamptz,                    -- development overrides go back by themselves
  updated_at timestamptz not null,
  updated_by text not null
);
create table remote_config_history (
  id uuid primary key,
  key text not null,
  value jsonb not null,
  changed_at timestamptz not null,
  changed_by text not null
);

create table diagnostic_reports (
  id uuid primary key,                       -- v7
  account_id uuid not null references accounts,
  report_hash text not null,                 -- recomputed by the server
  kind text not null check (kind in ('crash')),
  app_version text not null,
  app_build integer not null,
  os_version text not null,
  device_model text not null,
  occurred_at timestamptz not null,
  payload jsonb not null,
  received_at timestamptz not null default now(),
  unique (account_id, report_hash)
);

create index on diagnostic_reports (received_at);
