create index record_changes_arrange on record_changes(account_id, seq)
  where kind = 'arrange';
