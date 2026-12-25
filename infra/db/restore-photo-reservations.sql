-- Run on the restored database as migrator while the API, transfer and eraser are stopped.
update photo_objects
set state = 'reserved', expires_at = null
where (state = 'reserved' and expires_at is not null)
   or (state = 'erasing' and retired_at is null);
