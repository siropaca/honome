import { readRecordBody } from '@honome/api'
import { sha256Hex } from '../../src/auth/tokens.ts'
import type { Db, Sql } from '../../src/deps.ts'
import { commitCommands } from '../../src/records/commit.ts'
import {
  assignedMeals,
  readMealArrangements,
  readMealMembership,
} from '../../src/records/meal-membership.ts'
import {
  hiddenMemoAfterVoid,
  type MealMemoTarget,
  purgeMealMemos,
  readStoredMealMemo,
  type StoredMealMemo,
} from '../../src/records/meal-memos.ts'
import { photoKey } from '../../src/records/photo-store.ts'
import { pruneMealReferences } from '../../src/records/remove.ts'
import { lockHead } from '../../src/records/stream.ts'

const archive = [
  'legal_documents',
  'consent_bundles',
  'accounts',
  'account_identities',
  'consent_events',
  'removed_items',
  'record_changes',
] as const

interface ArchivedChange {
  account_id: string
  op: string
  item_id: string
  kind: string
  body: string
  digest: string
  committed_at: Date
  accepted_at: Date | null
  removed_at: Date | null
  photo_id: string | null
}

export interface VoidRemoval {
  accountId: string
  itemId: string
  op: string
}

/** Copies only the recovery inputs from a consistent, read-only snapshot. */
async function stageArchive(target: Sql, source: Db) {
  let unreadableMealMemosSkipped = 0
  await target.query(
    `create temporary table restore_absent_meals (
       account_id uuid not null, meal_id uuid not null, primary key (account_id,meal_id)
     ) on commit drop`,
  )
  const arrangedOwners = await source.transaction(async (sql) => {
    await sql.query('set transaction isolation level repeatable read read only')
    const owners = await sql.query<{ account_id: string }>(
      "select distinct account_id from public.record_changes where kind='arrange'",
    )
    const arrangedOwners = new Set(owners.map(({ account_id }) => account_id))
    for (const table of archive) {
      await target.query(
        `create temporary table restore_${table} on commit drop as table public.${table} with no data`,
      )
      const changes = table === 'record_changes'
      const arrangedChanges = changes && arrangedOwners.size > 0
      const columns = changes
        ? ',t.account_id,t.meal_id,t.op,t.kind,t.body'
        : ''
      const mealAbsence = arrangedChanges
        ? `,t.kind in ('remove','purged') and t.meal_id is not null and not exists (
            select 1 from public.meals m where (m.account_id,m.meal_id)=(t.account_id,t.meal_id)
          ) as meal_absent`
        : ''
      const filter = changes
        ? "where kind in ('remove','voidRemove','mealMemo')"
        : ''
      const purged = arrangedChanges
        ? `or (kind='purged' and item_id is null and meal_id is not null
            and exists(select 1 from public.record_changes a where a.account_id=t.account_id and a.kind='arrange'))`
        : ''
      await sql.query(
        `declare restore_rows no scroll cursor for select row_to_json(t)::text as row${columns}${mealAbsence}
         from public.${table} t ${filter} ${purged}`,
      )
      while (true) {
        const rows = await sql.query<
          { row: string; meal_absent?: boolean } & StoredMealMemo
        >(
          changes
            ? 'fetch 64 from restore_rows'
            : 'fetch 250 from restore_rows',
        )
        if (!rows.length) break
        const selected = rows.filter((row) => {
          if (!changes || row.kind !== 'mealMemo') return true
          const memo = readStoredMealMemo(row)
          if (!memo) unreadableMealMemosSkipped++
          return memo?.value.memo.value === null
        })
        if (!selected.length) continue
        await target.query(
          `insert into restore_${table} select * from json_populate_recordset(null::public.${table},$1)`,
          [`[${selected.map(({ row }) => row).join(',')}]`],
        )
        const absent = selected
          .filter(
            ({ account_id, meal_absent }) =>
              meal_absent && arrangedOwners.has(account_id),
          )
          .map(({ account_id, meal_id }) => ({ account_id, meal_id }))
        if (absent.length)
          await target.query(
            `insert into restore_absent_meals
             select * from json_populate_recordset(null::restore_absent_meals,$1)
             on conflict do nothing`,
            [JSON.stringify(absent)],
          )
      }
      await sql.query('close restore_rows')
    }
    return arrangedOwners
  })
  if (arrangedOwners.size)
    await target.query(
      'create index on restore_record_changes(account_id,kind,seq)',
    )
  return { unreadableMealMemosSkipped, arrangedOwners }
}

/** Rejects a mismatch without including database contents in its error. */
async function requireEmpty(sql: Sql, query: string): Promise<void> {
  if ((await sql.query(query)).length) throw new Error('Restore data conflict')
}

/** Preserves canonical identities and appends only exact or previously absent consent rows. */
async function mergeAccounts(sql: Sql) {
  await requireEmpty(
    sql,
    `select 1 from restore_accounts s join accounts t using(id)
    where s.created_at <> t.created_at limit 1`,
  )
  await requireEmpty(
    sql,
    `select 1 from restore_account_identities s
    join account_identities t on s.id=t.id or s.account_id=t.account_id
      or (s.provider,s.subject)=(t.provider,t.subject)
    where (s.id,s.account_id,s.provider,s.subject,s.created_at)
         <>(t.id,t.account_id,t.provider,t.subject,t.created_at)
       or (s.updated_at=t.updated_at and (s.email,s.email_verified) is distinct from (t.email,t.email_verified))
    limit 1`,
  )
  await requireEmpty(
    sql,
    `select 1 from restore_accounts s left join restore_account_identities i on i.account_id=s.id
    group by s.id having count(i.id) <> 1 limit 1`,
  )
  await requireEmpty(
    sql,
    `select 1 from restore_accounts a left join (
    select account_id, count(*) n, min(seq) lo, max(seq) hi from restore_consent_events group by account_id
  ) c on c.account_id=a.id
    where a.consent_seq < 1 or c.n is distinct from a.consent_seq or c.lo<>1 or c.hi<>a.consent_seq limit 1`,
  )
  await requireEmpty(
    sql,
    `select 1 from restore_consent_events s join consent_events t using(id)
    where row(s.*) is distinct from row(t.*) limit 1`,
  )
  await requireEmpty(
    sql,
    `select 1 from restore_legal_documents s join legal_documents t using(doc,version)
    where (s.ordinal,s.sha256,s.body)<>(t.ordinal,t.sha256,t.body) limit 1`,
  )
  await requireEmpty(
    sql,
    `select 1 from restore_consent_bundles s join consent_bundles t using(id)
    where (s.prompt_doc,s.prompt_version,s.terms_version,s.privacy_version,s.purposes,s.sha256)
       <>(t.prompt_doc,t.prompt_version,t.terms_version,t.privacy_version,t.purposes,t.sha256) limit 1`,
  )
  await sql.query(
    `insert into legal_documents select * from restore_legal_documents on conflict(doc,version) do nothing`,
  )
  await sql.query(
    `insert into consent_bundles select * from restore_consent_bundles on conflict(id) do nothing`,
  )
  const accounts = await sql.query(
    `insert into accounts select * from restore_accounts on conflict(id) do nothing returning 1`,
  )
  await sql.query(`insert into account_identities select * from restore_account_identities on conflict(id)
    do update set (email,email_verified,updated_at)=(excluded.email,excluded.email_verified,excluded.updated_at)
    where account_identities.updated_at < excluded.updated_at`)
  const consent = await sql.query(
    `insert into consent_events select * from restore_consent_events on conflict(id) do nothing returning 1`,
  )
  await sql.query(`update accounts a set consent_seq=greatest(a.consent_seq,s.consent_seq)
    from restore_accounts s where s.id=a.id and s.consent_seq>a.consent_seq`)
  return { accountsRestored: accounts.length, consentsRestored: consent.length }
}

/** Carries a server-authored cancellation in the target stream with a fresh sequence. */
async function appendVoid(
  sql: Sql,
  entry: ArchivedChange,
  body: string,
  digest: string,
  epoch: string,
) {
  const state = await lockHead(sql, entry.account_id, epoch)
  await sql.query(
    `insert into record_changes(account_id,seq,op,kind,item_id,body,digest,committed_at)
     values($1,$2,$3,'voidRemove',$4,convert_to($5,'UTF8'),$6,$7)`,
    [
      entry.account_id,
      state.high + 1,
      entry.op,
      entry.item_id,
      body,
      digest,
      entry.committed_at,
    ],
  )
  await sql.query('update sync_heads set high=$2 where account_id=$1', [
    entry.account_id,
    state.high + 1,
  ])
}

/** Replays valid removals to purge affected snapshot bodies, including item edits. */
async function mergeRemovals(
  sql: Sql,
  epoch: string,
  now: Date,
  voids: readonly VoidRemoval[],
  arrangedOwners: ReadonlySet<string>,
) {
  await requireEmpty(
    sql,
    `select 1 from restore_removed_items r left join restore_record_changes c
    on c.account_id=r.account_id and c.item_id=r.item_id and c.op=r.op and c.kind='remove'
    where c.op is null limit 1`,
  )
  const entries =
    await sql.query<ArchivedChange>(`select c.account_id,c.op,c.item_id,c.kind,
    convert_from(c.body,'UTF8') body,c.digest,c.committed_at,r.accepted_at,r.removed_at,r.photo_id
    from restore_record_changes c left join restore_removed_items r
    on r.account_id=c.account_id and r.item_id=c.item_id and r.op=c.op
    where c.kind in ('remove','voidRemove') order by c.account_id,c.seq`)
  let removalsRestored = 0
  let voidsRestored = 0
  let retirementTimeUnknown = 0
  const approved = new Set(voids)
  const voidedMeals = new Map<string, MealMemoTarget>()
  /** Tracks all meals affected by a void, including the meal of the displayed group. */
  async function rememberVoidedMeal(entry: ArchivedChange) {
    const [member] = await sql.query<{ meal_id: string }>(
      'select meal_id from memberships where account_id=$1 and item_id=$2',
      [entry.account_id, entry.item_id],
    )
    if (!member) return
    const owner = entry.account_id
    const meals = new Set([member.meal_id])
    if (arrangedOwners.has(owner)) {
      const arrangements = await readMealArrangements(sql, owner)
      const { dishes, mealTargets } = await readMealMembership(
        sql,
        owner,
        arrangements,
        [],
        [entry.item_id],
      )
      const display = dishes.find(({ members }) =>
        members.some(({ itemId }) => itemId === entry.item_id),
      )?.mealId
      if (display) meals.add(display)
      const roots = new Set([...meals].map((id) => mealTargets[id] ?? id))
      for (const [source, target] of Object.entries(mealTargets)) {
        if (target && roots.has(target)) meals.add(source)
      }
      for (const root of roots) meals.add(root)
    }
    for (const mealId of meals)
      voidedMeals.set(`${owner}:${mealId}`, { owner, mealId })
  }
  for (const entry of entries) {
    const decoded = readRecordBody(entry, entry.account_id)
    if (
      !decoded.ok ||
      !('itemId' in decoded.value) ||
      decoded.value.itemId !== entry.item_id ||
      (decoded.value.kind !== 'remove' &&
        decoded.value.kind !== 'voidRemove') ||
      (await sha256Hex(entry.body)) !== entry.digest ||
      (decoded.value.kind === 'remove' &&
        (!entry.removed_at ||
          Date.parse(decoded.value.removedAt) !== entry.removed_at.getTime()))
    )
      throw new Error('Invalid archived removal')
    if (entry.kind === 'voidRemove') await rememberVoidedMeal(entry)
    const [present] = await sql.query<{
      kind: string
      digest: string
      item_id: string
    }>(
      'select kind,digest,item_id from record_changes where account_id=$1 and op=$2',
      [entry.account_id, entry.op],
    )
    const [tombstone] = await sql.query<{
      op: string
      accepted_at: Date
      removed_at: Date
    }>(
      'select op,accepted_at,removed_at from removed_items where account_id=$1 and item_id=$2',
      [entry.account_id, entry.item_id],
    )
    const voided = [...approved].find(
      (value) =>
        value.accountId === entry.account_id &&
        value.itemId === entry.item_id &&
        value.op === entry.op,
    )
    if (voided) {
      if (entry.kind !== 'remove' || tombstone)
        throw new Error('Restore data conflict')
      approved.delete(voided)
      const [item] = await sql.query(
        'select 1 from items where account_id=$1 and item_id=$2',
        [entry.account_id, entry.item_id],
      )
      if (!item) throw new Error('Restore data conflict')
      await rememberVoidedMeal(entry)
      const body = JSON.stringify({
        owner: entry.account_id,
        op: entry.op,
        kind: 'voidRemove',
        itemId: entry.item_id,
        changedAt: entry.committed_at.toISOString(),
      })
      const digest = await sha256Hex(body)
      if (present?.kind === 'voidRemove' && present.digest === digest) continue
      if (present) throw new Error('Restore data conflict')
      await appendVoid(sql, entry, body, digest, epoch)
      voidsRestored++
      continue
    }
    if (present) {
      if (
        present.kind !== entry.kind ||
        present.digest !== entry.digest ||
        present.item_id !== entry.item_id ||
        (entry.kind === 'remove' &&
          (!tombstone ||
            tombstone.op !== entry.op ||
            tombstone.removed_at.getTime() !== entry.removed_at?.getTime() ||
            (entry.accepted_at &&
              tombstone.accepted_at.getTime() !== entry.accepted_at.getTime())))
      )
        throw new Error('Restore data conflict')
      continue
    }
    if (entry.kind === 'voidRemove') {
      if (tombstone?.op === entry.op) throw new Error('Restore data conflict')
      await appendVoid(sql, entry, entry.body, entry.digest, epoch)
      voidsRestored++
      continue
    }
    if (tombstone || decoded.value.kind !== 'remove')
      throw new Error('Restore data conflict')
    const state = await lockHead(sql, entry.account_id, epoch)
    const accepted = entry.accepted_at ?? now
    if (!entry.accepted_at) retirementTimeUnknown++
    const result = await commitCommands(
      sql,
      state,
      [
        {
          body: decoded.value,
          wire: {
            op: entry.op,
            kind: 'remove',
            body: entry.body,
            digest: entry.digest,
          },
        },
      ],
      {},
      accepted,
      {
        deferMealMemoPurge: true,
        deferMealCleanup: arrangedOwners.has(entry.account_id),
      },
    )
    if (result.results[0].result !== 'committed')
      throw new Error('Restore data conflict')
    await sql.query(
      'update record_changes set committed_at=$3 where account_id=$1 and op=$2',
      [entry.account_id, entry.op, entry.committed_at],
    )
    if (entry.photo_id) {
      // A receipt can retire an original even when the target snapshot has never seen the item.
      await sql.query(
        `insert into photo_objects(account_id,photo_id,item_id,object_key,state,retired_at)
        values($1,$2,$3,$4,'retired',$5) on conflict(account_id,photo_id) do update
        set state='retired', expires_at=null, retired_at=excluded.retired_at
        where photo_objects.state in ('reserved','live','missing','corrupt')
          and not exists(select 1 from item_photos l
            where l.account_id=excluded.account_id and l.photo_id=excluded.photo_id)`,
        [
          entry.account_id,
          entry.photo_id,
          entry.item_id,
          photoKey({ owner: entry.account_id, photoId: entry.photo_id }),
          accepted,
        ],
      )
    }
    removalsRestored++
  }
  if (approved.size) throw new Error('Restore data conflict')
  return { removalsRestored, voidsRestored, retirementTimeUnknown, voidedMeals }
}

/** Restores clear receipts only. Text stays limited to the restored snapshot. */
async function mergeMealMemoClears(sql: Sql, epoch: string) {
  const clears = await sql.query<
    StoredMealMemo & {
      item_id: string | null
      save_id: string | null
      photo_id: string | null
      digest: string
      committed_at: Date
    }
  >(`select account_id,op,kind,meal_id,item_id,save_id,photo_id,
      body,digest,committed_at
    from restore_record_changes where kind='mealMemo' order by account_id,seq`)
  let mealMemoClearsRestored = 0
  let invalidClearsSkipped = 0
  for (const row of clears) {
    const parsed = readStoredMealMemo(row)
    if (
      !parsed ||
      parsed.value.memo.value !== null ||
      row.item_id ||
      row.save_id ||
      row.photo_id ||
      (await sha256Hex(parsed.body)) !== row.digest
    ) {
      invalidClearsSkipped++
      continue
    }
    const state = await lockHead(sql, row.account_id, epoch)
    const previousHigh = state.high
    const committed = await commitCommands(
      sql,
      state,
      [
        {
          body: parsed.value,
          wire: {
            kind: 'mealMemo',
            op: row.op,
            body: parsed.body,
            digest: row.digest,
          },
        },
      ],
      {},
      row.committed_at,
      { deferMealMemoPurge: true },
    )
    if (committed.results[0].result !== 'committed')
      throw new Error('Restore data conflict')
    if (committed.high > previousHigh) mealMemoClearsRestored++
  }
  return { mealMemoClearsRestored, invalidClearsSkipped }
}

/** Applies deletion evidence to a stale snapshot before missing arrangements are replayed. */
async function mergePurgedMealContents(
  sql: Sql,
  epoch: string,
  arrangedOwners: ReadonlySet<string>,
  voidedMeals: ReadonlyMap<string, MealMemoTarget>,
) {
  if (!arrangedOwners.size) return
  const touched = await sql.query<{ account_id: string }>(
    "select distinct account_id from restore_record_changes where kind in ('remove','purged')",
  )
  for (const { account_id: owner } of touched) {
    if (!arrangedOwners.has(owner)) continue
    const protectedMeals = [...voidedMeals.values()]
      .filter((meal) => meal.owner === owner)
      .map(({ mealId }) => mealId)
    // A decision copied into a save has no place receipt until separately committed.
    const deleted = await sql.query<{ shop_id: string | null }>(
      `delete from place_decisions d
       where d.account_id=$1 and not (d.meal_id=any($2::uuid[]))
         and (exists (
           select 1 from restore_record_changes c where c.kind='purged'
             and (c.account_id,c.meal_id,c.op)=(d.account_id,d.meal_id,d.decision_id)
         ) or (d.seq is null and exists (
           select 1 from restore_absent_meals m where (m.account_id,m.meal_id)=(d.account_id,d.meal_id)
         )))
       returning d.shop_id`,
      [owner, protectedMeals],
    )
    await sql.query(
      `update record_changes t set kind='purged', body=null, digest=null
       from restore_record_changes c
       where t.account_id=$1 and (t.account_id,t.meal_id,t.op)=(c.account_id,c.meal_id,c.op)
         and c.kind='purged' and t.kind in ('place','mealMemo') and not (t.meal_id=any($2::uuid[]))`,
      [owner, protectedMeals],
    )
    await appendPurgedMealAnchors(sql, owner, epoch, protectedMeals)
    const candidates = await sql.query<{ meal_id: string }>(
      `select meal_id from restore_absent_meals
       where account_id=$1 and not (meal_id=any($2::uuid[]))`,
      [owner, protectedMeals],
    )
    const mealIds = candidates.map(({ meal_id }) => meal_id)
    const shopIds = deleted.flatMap(({ shop_id }) => (shop_id ? [shop_id] : []))
    if (!mealIds.length && !shopIds.length) continue
    const arrangements = mealIds.length
      ? await readMealArrangements(sql, owner)
      : []
    const membership = mealIds.length
      ? await readMealMembership(sql, owner, arrangements, mealIds)
      : undefined
    const occupied = new Set(membership?.meals.map(({ mealId }) => mealId))
    await pruneMealReferences(
      sql,
      owner,
      mealIds.filter((id) => !occupied.has(membership?.mealTargets[id] ?? id)),
      shopIds,
      membership ? assignedMeals(membership.saves, arrangements) : [],
    )
  }
}

/** Keeps receipts missing from the snapshot so devices cannot replay deleted content. */
async function appendPurgedMealAnchors(
  sql: Sql,
  owner: string,
  epoch: string,
  protectedMeals: readonly string[],
) {
  const missing = `c.account_id=$1 and c.kind='purged' and not (c.meal_id=any($2::uuid[]))
    and not exists (select 1 from record_changes t where (t.account_id,t.op)=(c.account_id,c.op))`
  const [hasMissing] = await sql.query(
    `select 1 from restore_record_changes c where ${missing} limit 1`,
    [owner, protectedMeals],
  )
  if (!hasMissing) return
  const { high } = await lockHead(sql, owner, epoch)
  const [{ count }] = await sql.query<{ count: number }>(
    `with added as (
       insert into record_changes(account_id,seq,op,kind,meal_id,committed_at)
       select c.account_id,$3::bigint+row_number() over (order by c.seq),
         c.op,'purged',c.meal_id,c.committed_at
       from restore_record_changes c where ${missing} returning 1
     ) select count(*)::int as count from added`,
    [owner, protectedMeals, high],
  )
  await sql.query('update sync_heads set high=$2 where account_id=$1', [
    owner,
    high + count,
  ])
}

/** Merges only account evidence and deletion receipts, or rolls back the entire target transaction. */
export async function mergeRestoreData(
  sql: Sql,
  source: Db,
  epoch: string,
  now: Date,
  voids: readonly VoidRemoval[],
) {
  const { unreadableMealMemosSkipped, arrangedOwners } = await stageArchive(
    sql,
    source,
  )
  const accounts = await mergeAccounts(sql)
  const { voidedMeals, ...removals } = await mergeRemovals(
    sql,
    epoch,
    now,
    voids,
    arrangedOwners,
  )
  const { mealMemoClearsRestored, invalidClearsSkipped } =
    await mergeMealMemoClears(sql, epoch)
  await mergePurgedMealContents(sql, epoch, arrangedOwners, voidedMeals)
  await purgeMealMemos(sql, undefined, {
    archivedArrangedOwners: arrangedOwners,
  })
  const voidedMealIdsWithHiddenMemo = await hiddenMemoAfterVoid(
    sql,
    voidedMeals.values(),
  )
  return {
    ...accounts,
    ...removals,
    mealMemoClearsRestored,
    unreadableMealMemosSkipped:
      unreadableMealMemosSkipped + invalidClearsSkipped,
    voidedMealsWithHiddenMemo: voidedMealIdsWithHiddenMemo.length,
    voidedMealIdsWithHiddenMemo,
    arrangedOwners,
  }
}
