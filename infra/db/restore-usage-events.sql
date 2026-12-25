-- Run as migrator on the isolated restored database before reopening the API.
delete from usage_events where expires_at <= transaction_timestamp();
