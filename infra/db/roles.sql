-- Run as the provisioner in the dedicated database, before and after the initial migration.
-- Login roles and their passwords are provisioned separately for each environment.
begin;
do $$
declare
  role_name text;
begin
  foreach role_name in array array['app', 'app_development', 'migrator', 'config_writer', 'backup_reader', 'photo_eraser', 'restore_operator'] loop
    if not exists (select 1 from pg_roles where rolname = role_name) then
      execute format('create role %I nologin', role_name);
    end if;
  end loop;
end $$;

grant app to app_development;
grant usage on schema public to app, migrator, config_writer, backup_reader, photo_eraser, restore_operator;
grant create on schema public to migrator;

do $$
begin
  if to_regclass('public.accounts') is null then
    return;
  end if;

  grant select on accounts, account_identities, consent_events,
    legal_documents, consent_bundles, remote_config to app;
  grant insert on accounts, account_identities, consent_events to app;
  -- Row locking and allocating consent sequence numbers require this single counter.
  grant update (consent_seq) on accounts to app;
  grant update (email, updated_at) on account_identities to app;
  grant select, insert, update, delete on auth_attempts, sessions, refresh_tokens, access_tokens to app;
  grant select, insert, delete on diagnostic_reports to app;

  grant select, insert, update, delete on remote_config to app_development;
  grant insert on remote_config_history to app_development;

  grant select, insert, update on remote_config to config_writer;
  grant insert on remote_config_history to config_writer;

  grant select on all tables in schema public to backup_reader;
end $$;
commit;
