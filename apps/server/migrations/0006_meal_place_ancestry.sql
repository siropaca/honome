create index place_decisions_parent on place_decisions(account_id, meal_id, previous_id);

-- Walk only invalid descendants. A cycle cannot decrease in depth at every edge,
-- so at least one of its edges seeds the walk. UNION visits each decision once.
create or replace view current_meal_places with (security_invoker = true) as
select meal.account_id, winner.decision_id, meal.meal_id, winner.save_id,
  winner.kind, winner.shop_id, winner.region, winner.origin, winner.surface,
  winner.selected_at, winner.previous_id, winner.depth, winner.seq
from meals meal
cross join lateral (
  with recursive invalid(decision_id) as (
    select child.decision_id
    from place_decisions child
    left join place_decisions parent
      on parent.account_id = child.account_id and parent.decision_id = child.previous_id
    where child.account_id = meal.account_id and child.meal_id = meal.meal_id
      and case
        when child.previous_id is null then child.depth <> case when child.origin = 'user' then 1 else 0 end
        when parent.decision_id is null then child.depth = 0
        else parent.meal_id <> child.meal_id or parent.depth <> child.depth - 1
      end
    union
    select child.decision_id
    from invalid parent
    cross join lateral (
      select child.decision_id
      from place_decisions child
      where child.account_id = meal.account_id and child.meal_id = meal.meal_id
        and child.previous_id = parent.decision_id
      -- Keep the lookup parameterized so deep chains do not rescan the meal at each step.
      offset 0
    ) child
  )
  select child.*
  from place_decisions child
  where child.account_id = meal.account_id and child.meal_id = meal.meal_id
    and not exists (select 1 from invalid where invalid.decision_id = child.decision_id)
  order by (child.origin = 'user') desc, child.depth desc, child.seq asc nulls last, child.decision_id
  limit 1
) winner
where exists (select 1 from memberships m where m.account_id = meal.account_id and m.meal_id = meal.meal_id);
