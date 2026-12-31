import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import type { TestContext } from 'node:test'
import { routes } from '@honome/api'
import type { Db } from '../src/deps.ts'
import { id, recordClient } from './record-cases.ts'
import { expectProblem, login, send } from './support.ts'

const path = '/v1/records/questions'

interface State {
  askedAtMs: number
  offsetMin: number
  end?: { endedAtMs: number; reason: string }
}

const { cases } = JSON.parse(
  readFileSync(
    new URL(
      '../../../packages/domain/cases/mergeMealQuestion.json',
      import.meta.url,
    ),
    'utf8',
  ),
) as {
  cases: {
    name: string
    input: { left: State | null; right: State | null }
    expected: State | null
  }[]
}

const instant = (ms: number) => new Date(ms).toISOString()

function wireState(state: State) {
  return {
    askedAt: instant(state.askedAtMs),
    offsetMin: state.offsetMin,
    endedAt: state.end ? instant(state.end.endedAtMs) : null,
    reason: state.end?.reason ?? null,
  }
}

const wire = (state: State | null) => state && wireState(state)

const started = wireState({ askedAtMs: 2000, offsetMin: 540 })
const opened = wireState({
  askedAtMs: 2500,
  offsetMin: -60,
  end: { endedAtMs: 4000, reason: 'opened' },
})

async function answer(response: Response) {
  assert.equal(response.status, 200, await response.clone().text())
  return response.json()
}

export async function questionCases(t: TestContext, db: Db) {
  const test = await recordClient(db)
  const { owner, post, head, b, a, app } = test
  const { epoch } = await head()
  const mealId = id()
  const envelope = { owner, epoch }
  const submit = (meals: unknown[]) => post(path, { ...envelope, meals })

  await t.test(
    'accepts 1–32 unique meals; reads missing rows in request order',
    async () => {
      const meals = Array.from({ length: 32 }, () => ({ mealId: id() }))
      assert.deepEqual(await answer(await submit(meals)), {
        ...envelope,
        meals: meals.map((meal) => ({ ...meal, state: null })),
      })
      const updates = meals.map((meal) => ({ ...meal, state: started }))
      assert.deepEqual(await answer(await submit(updates)), {
        ...envelope,
        meals: updates,
      })
      for (const invalid of [
        [],
        [...meals, { mealId: id() }],
        [meals[0], { ...meals[0], state: started }],
        [{ mealId, state: null }],
        [{ mealId, state: { ...started, reason: 'opened' } }],
        [{ mealId, state: { ...started, endedAt: instant(4000) } }],
        [{ mealId, state: { ...started, dirty: true } }],
      ]) {
        await expectProblem(await submit(invalid), 'invalid_request')
      }
    },
  )

  await t.test(
    'applies the shared merge in both arrival orders and after resends',
    async () => {
      for (const { name, input, expected } of cases) {
        const ids = [id(), id()]
        for (const [first, second, index] of [
          [input.left, input.right, 0],
          [input.right, input.left, 1],
        ] as const) {
          const mealId = ids[index]
          const request = (value: State | null) =>
            value === null ? { mealId } : { mealId, state: wire(value) }
          const initial = await answer(await submit([request(first)]))
          assert.deepEqual(
            initial.meals,
            [{ mealId, state: wire(first) }],
            name,
          )
          for (const next of [second, first, second, null]) {
            assert.deepEqual(
              (await answer(await submit([request(next)]))).meals,
              [{ mealId, state: wire(expected) }],
              name,
            )
          }
        }
      }
    },
  )

  await t.test('isolates owners and rejects a stale epoch', async () => {
    await answer(await submit([{ mealId, state: started }]))
    const meals = [{ mealId, state: opened }]
    await expectProblem(
      await post(path, { ...envelope, meals }, b),
      'owner_mismatch',
    )
    const reset = await expectProblem(
      await post(path, { ...envelope, epoch: crypto.randomUUID(), meals }),
      'sync_reset',
    )
    assert.equal(reset.epoch, epoch)
    const other = { owner: b.account.id, epoch }
    assert.deepEqual(
      (await answer(await post(path, { ...other, meals: [{ mealId }] }, b)))
        .meals,
      [{ mealId, state: null }],
    )
    await answer(await post(path, { ...other, meals }, b))
    assert.deepEqual((await answer(await submit([{ mealId }]))).meals, [
      { mealId, state: started },
    ])
    assert.deepEqual(
      (await answer(await post(path, { ...other, meals: [{ mealId }] }, b)))
        .meals,
      meals,
    )
  })

  await t.test(
    'deleting an account cascades to its question only',
    async () => {
      const deleting = crypto.randomUUID()
      await db.query('insert into accounts(id) values($1)', [deleting])
      await db.query(
        `insert into meal_questions(account_id,meal_id,asked_at,offset_min)
       values($1,$2,now(),0)`,
        [deleting, mealId],
      )
      await db.query('delete from accounts where id=$1', [deleting])
      assert.deepEqual(
        await db.query(
          'select account_id from meal_questions where meal_id=$1 order by account_id',
          [mealId],
        ),
        [owner, b.account.id].sort().map((account_id) => ({ account_id })),
      )
    },
  )

  await t.test('build 861 still sees an unchanged record stream', async () => {
    for (const [route, request, expected] of [
      [
        'records-head',
        { ...envelope, cursor: 0, anchor: null },
        {
          ...envelope,
          high: 0,
          needPhotoIds: [],
          pendingPhotoIds: [],
          more: false,
        },
      ],
      [
        'records-changes',
        { ...envelope, after: 0, through: 0, anchor: null },
        { ...envelope, high: 0, entries: [], more: false },
      ],
    ] as const) {
      const response = await send(app, 'POST', routes[route].path, {
        body: request,
        bearer: a.session.accessToken,
        build: 861,
      })
      assert.deepEqual(await answer(response), expected)
    }
  })
}

export async function concurrentQuestionWrites(t: TestContext, db: Db) {
  const reached = Promise.withResolvers<void>()
  let writers = 0
  const concurrent: Db = {
    query: db.query,
    transaction: (work) =>
      db.transaction((sql) =>
        work({
          query: async (statement, parameters) => {
            if (statement.includes('insert into meal_questions')) {
              if (++writers === 2) reached.resolve()
              await reached.promise
            }
            return sql.query(statement, parameters)
          },
        }),
      ),
  }
  t.signal.addEventListener('abort', () => reached.resolve(), { once: true })
  const test = await recordClient(concurrent)
  const { post, head } = test
  const secondSubject = id()
  const deviceTwo = await login(test, { sub: secondSubject })
  const secondSession = await login(
    test,
    { sub: secondSubject },
    deviceTwo.account.id,
  )
  const { epoch } = await head()
  const target = deviceTwo.account.id
  const mealIds = [id(), id()]
  const meals = (state: typeof opened) =>
    mealIds.map((mealId) => ({ mealId, state }))
  const request = (actor: typeof deviceTwo, entries: unknown[]) =>
    post(path, { owner: target, epoch, meals: entries }, actor)
  const responses = await Promise.all([
    request(deviceTwo, meals(started)),
    request(secondSession, meals(opened).reverse()),
  ])
  for (const response of responses) await answer(response)
  assert.equal(writers, 2)
  const read = await answer(
    await request(
      deviceTwo,
      mealIds.map((mealId) => ({ mealId })),
    ),
  )
  assert.deepEqual(
    read.meals,
    meals({
      ...opened,
      askedAt: started.askedAt,
      offsetMin: started.offsetMin,
    }),
  )
}
