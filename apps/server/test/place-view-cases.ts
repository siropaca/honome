import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import type { TestContext } from 'node:test'
import type { RecordPlaceDecision } from '@honome/domain'
import type { Db } from '../src/deps.ts'
import { type Save, saveCapture } from '../src/records/record-data.ts'
import { capture } from './commit-cases.ts'

interface PlaceCase {
  name: string
  input: { mealId: string; decisions: RecordPlaceDecision[] }
  expected: string | null
  serverExpected?: string
}

/** Runs the shared place-selection cases against the actual migrated view. */
export async function placeViewCases(t: TestContext, db: Db) {
  const { cases } = JSON.parse(
    await readFile(
      new URL(
        '../../../packages/domain/cases/winningPlace.json',
        import.meta.url,
      ),
      'utf8',
    ),
  ) as { cases: PlaceCase[] }
  for (const { name, input, expected, serverExpected } of cases) {
    await t.test(name, async () => {
      const owner = crypto.randomUUID()
      const meals = new Map<string, string>()
      for (const mealId of [
        input.mealId,
        ...input.decisions.map((row) => row.mealId),
      ]) {
        if (!meals.has(mealId)) meals.set(mealId, crypto.randomUUID())
      }
      const labels = [
        ...new Set(
          input.decisions.flatMap(({ id, previousId }) =>
            previousId === null ? [id] : [id, previousId],
          ),
        ),
      ].sort()
      const ids = new Map(
        labels.map((label, index) => [
          label,
          `00000000-0000-4000-8000-${(index + 1).toString(16).padStart(12, '0')}`,
        ]),
      )
      const meal = meals.get(input.mealId)
      assert.ok(meal)
      const save = capture(owner) as Save
      await db.transaction(async (sql) => {
        await sql.query('insert into accounts(id) values ($1)', [owner])
        await saveCapture(sql, {
          ...save,
          membership: { ...save.membership, mealId: meal },
        })
        for (const [label, mealId] of meals)
          if (label !== input.mealId)
            await sql.query('insert into meals values ($1,$2)', [owner, mealId])
        for (const row of input.decisions) {
          await sql.query(
            `insert into place_decisions(account_id,decision_id,meal_id,kind,origin,surface,selected_at,previous_id,depth,seq)
             values($1,$2,$3,'none',$4,'sheet',now(),$5,$6,$7)`,
            [
              owner,
              ids.get(row.id),
              meals.get(row.mealId),
              row.origin,
              row.previousId === null ? null : ids.get(row.previousId),
              row.depth,
              row.seq,
            ],
          )
        }
      })
      const rows = await db.query<{ decision_id: string }>(
        'select decision_id from current_meal_places where account_id=$1 and meal_id=$2',
        [owner, meal],
      )
      const winner = serverExpected ?? expected
      assert.equal(rows.length, winner === null ? 0 : 1)
      assert.equal(
        labels.find((label) => ids.get(label) === rows[0]?.decision_id) ?? null,
        winner,
      )
    })
  }
}
