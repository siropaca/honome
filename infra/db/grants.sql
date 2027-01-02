-- Apply as the owner of the migrated tables, after every migration or restore.
do $$
declare
  relation record;
begin
  if to_regclass('public.accounts') is null then
    return;
  end if;

  -- Reset grants on migrated relations, including obsolete column privileges.
  for relation in
    select relname from pg_class
    where relnamespace = 'public'::regnamespace
      and relowner = current_user::regrole
      and relkind in ('r', 'p', 'v', 'm', 'f')
  loop
    execute format('revoke all privileges on table public.%I from
      app, app_development, config_writer, backup_reader, photo_eraser, restore_operator',
      relation.relname);
  end loop;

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

  if to_regclass('public.sync_heads') is not null then
    grant select on restore_state, sync_heads, record_changes, photo_objects to app;
    grant insert on sync_heads, record_changes, photo_objects to app;
    grant update (high) on sync_heads to app;
    grant update (kind, body, digest) on record_changes to app;
    -- Added by 0009. These grants also apply to a database that has not reached it.
    if exists (select 1 from pg_attribute where attrelid = 'public.record_changes'::regclass
      and attname = 'recoverable_place_digest' and not attisdropped) then
      grant update (recoverable_place_digest) on record_changes to app;
    end if;
    grant update (save_id, state, expires_at, verified_at, retired_at) on photo_objects to app;
    grant select on restore_state, sync_heads, record_changes, photo_objects to backup_reader;
    grant select on photo_objects to photo_eraser;
    grant update (state, expires_at, erased_at, verified_at) on photo_objects to photo_eraser;
    grant select, update (epoch) on restore_state to restore_operator;
  end if;

  if to_regclass('public.items') is not null then
    grant select, insert, delete on items, photos, item_photos to app;
    grant select, insert on removed_items to app;
    grant select on items, photos, item_photos, removed_items to backup_reader;
    grant select on item_photos to photo_eraser;
  end if;

  if to_regclass('public.photo_sources') is not null then
    grant select, insert, delete on photo_sources, photo_locations to app;
    grant select on photo_sources, photo_locations to backup_reader;
  end if;

  if to_regclass('public.place_decisions') is not null then
    grant select, insert, delete on meals, memberships, item_locations, shops, place_decisions, roll_results to app;
    grant select on meals, memberships, item_locations, shops, place_decisions, roll_results to backup_reader;
    -- The invoker reads ancestry with the same base-table permissions.
    grant select on current_meal_places to app, backup_reader;
    grant update (seq) on place_decisions to app;
  end if;

  if to_regclass('public.usage_events') is not null then
    grant insert, delete on usage_events to app;
    grant select (account_id, event_id, expires_at) on usage_events to app;
    grant select on usage_events to backup_reader;
  end if;

  if to_regclass('public.meal_questions') is not null then
    grant select, insert, update on meal_questions to app;
    grant select on meal_questions to backup_reader;
  end if;

  grant select on schema_migrations, accounts, account_identities, legal_documents, consent_bundles,
    auth_attempts, sessions, refresh_tokens, access_tokens, consent_events,
    remote_config, remote_config_history, diagnostic_reports to backup_reader;
end $$;
