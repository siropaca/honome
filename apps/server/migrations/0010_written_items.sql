alter table items
  drop constraint items_method_check,
  add constraint items_method_check check (method in ('camera', 'written'));
