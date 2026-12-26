import {
  type ConsentEvent,
  type EffectiveConsent,
  effectiveConsent,
} from '@honome/domain'
import type { Sql } from '../deps.ts'

// draft-1 is the first privacy document that describes usage collection.
const firstUsagePrivacyOrdinal = 1

/** Reads the effective privacy decision and highest confirmed ordinal for this account. */
export async function readPrivacyConsent(
  sql: Sql,
  owner: string,
): Promise<EffectiveConsent> {
  const events = await sql.query<ConsentEvent>(
    `select c.purpose, c.seq::float8 as seq, c.action, c.source, d.ordinal
      from consent_events c join legal_documents d on (d.doc, d.version) = (c.doc, c.version)
      where c.account_id=$1 and c.purpose='privacy' and c.doc='privacy'
        and ((c.source='welcome' and c.action='agree')
          or (c.source='settings' and c.action in ('resume', 'withdraw')))`,
    [owner],
  )
  return effectiveConsent('privacy', events)
}

/** Requires confirmation of the first privacy document that described usage. */
export function permitsUsage({
  allowed,
  confirmedOrdinal,
}: EffectiveConsent): boolean {
  return (
    allowed &&
    confirmedOrdinal !== null &&
    confirmedOrdinal >= firstUsagePrivacyOrdinal
  )
}
