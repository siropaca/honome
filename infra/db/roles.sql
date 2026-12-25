-- Run as the provisioner in the dedicated database, before migrating or granting table privileges.
-- Login roles and their passwords are provisioned separately for each environment.
begin;
do $$
declare
  role_name text;
begin
  foreach role_name in array array['app', 'app_development', 'migrator', 'config_writer', 'backup_reader', 'photo_eraser', 'usage_eraser', 'restore_operator'] loop
    if not exists (select 1 from pg_roles where rolname = role_name) then
      execute format('create role %I nologin', role_name);
    end if;
  end loop;
end $$;

grant app to app_development;
grant usage on schema public to app, migrator, config_writer, backup_reader, photo_eraser, usage_eraser, restore_operator;
grant create on schema public to migrator;

commit;
