import type { Sql } from '../deps.ts'

/** Finds only text entries whose empty meal has a clear as its latest memo. */
function purgeCandidates(scoped: boolean) {
  return `with empty_memos as materialized (
    select c.account_id,c.meal_id,c.op,convert_from(c.body,'UTF8')::jsonb as memo
    from record_changes c where c.kind='mealMemo'
      ${scoped ? 'and c.account_id=$1 and c.meal_id=$2' : ''}
      and not exists(select 1 from memberships m
        where m.account_id=c.account_id and m.meal_id=c.meal_id)
  ), latest as (
    select distinct on (account_id,meal_id) account_id,meal_id,memo#>'{memo,value}' as value
    from empty_memos order by account_id,meal_id,(memo->>'changedAt') collate "C" desc,op desc
  )
  select m.account_id,m.op from empty_memos m join latest using(account_id,meal_id)
  where latest.value='null'::jsonb and jsonb_typeof(m.memo#>'{memo,value}')='string'`
}

/** Preserves sequence anchors and clear receipts, including old clears. */
export async function purgeMealMemos(
  sql: Sql,
  target?: { owner: string; mealId: string },
) {
  await sql.query(
    `update record_changes c set kind='purged',body=null,digest=null
     from (${purgeCandidates(target !== undefined)}) candidate
     where c.account_id=candidate.account_id and c.op=candidate.op`,
    target && [target.owner, target.mealId],
  )
}

/** Verifies restored snapshots against the same condition used by live commits. */
export async function countUnpurgedMealMemos(sql: Sql): Promise<number> {
  const [result] = await sql.query<{ count: number }>(
    `select count(*)::int from (${purgeCandidates(false)}) candidate`,
  )
  return result.count
}
