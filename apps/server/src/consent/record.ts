import { timeId } from '../auth/tokens.ts'
import type { Random, Sql } from '../deps.ts'
import type { ConsentBundle } from './bundles.ts'

/** Appends a complete welcome agreement with the account row already locked. */
export async function recordWelcome(
  sql: Sql,
  random: Random,
  accountId: string,
  attemptId: string,
  bundle: ConsentBundle,
  now: number,
): Promise<void> {
  const [{ first }] = await sql.query<{ first: string }>(
    `update accounts set consent_seq = consent_seq + $2
     where id = $1 returning consent_seq - $2 + 1 as first`,
    [accountId, bundle.purposes.length],
  )
  const versions = {
    terms: ['terms', bundle.terms_version],
    privacy: ['privacy', bundle.privacy_version],
    photo_ai: [bundle.prompt_doc, bundle.prompt_version],
    improve: [bundle.prompt_doc, bundle.prompt_version],
  }
  for (const [index, purpose] of bundle.purposes.entries()) {
    await sql.query(
      `insert into consent_events
         (id, account_id, seq, purpose, action, source, bundle_id, doc, version, request_id, device_time)
       select $1, $2, $3, $4, 'agree', 'welcome', $5, $6, $7, id, agreed_at
       from auth_attempts where id = $8`,
      [
        timeId(now, random),
        accountId,
        BigInt(first) + BigInt(index),
        purpose,
        bundle.id,
        ...versions[purpose],
        attemptId,
      ],
    )
  }
}
