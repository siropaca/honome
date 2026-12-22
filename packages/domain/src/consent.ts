export type ConsentPurpose = 'terms' | 'privacy' | 'photo_ai' | 'improve'

/** One recorded decision about a purpose, with its document version's ordinal. */
export type ConsentEvent = {
  readonly purpose: ConsentPurpose
  readonly seq: number
  readonly ordinal: number
} & (
  | { readonly source: 'welcome'; readonly action: 'agree' }
  | { readonly source: 'settings'; readonly action: 'withdraw' | 'resume' }
)

export interface EffectiveConsent {
  readonly allowed: boolean
  readonly confirmedOrdinal: number | null
}

/**
 * Finds whether the account allows a purpose and the latest document it confirmed. Events may
 * arrive in any order. A welcome agreement never undoes the last choice made in settings.
 * @param purpose - The use of the account's data.
 * @param events - Consent events for one account.
 * @returns Permission and the highest confirmed document ordinal.
 */
export function effectiveConsent(
  purpose: ConsentPurpose,
  events: readonly ConsentEvent[],
): EffectiveConsent {
  let settings: Extract<ConsentEvent, { source: 'settings' }> | undefined
  let agreed = false
  let confirmedOrdinal: number | null = null

  for (const event of events) {
    if (event.purpose !== purpose) continue
    if (
      event.source === 'settings' &&
      (!settings || event.seq > settings.seq)
    ) {
      settings = event
    }
    if (event.action === 'agree') agreed = true
    if (
      event.action !== 'withdraw' &&
      (confirmedOrdinal === null || event.ordinal > confirmedOrdinal)
    ) {
      confirmedOrdinal = event.ordinal
    }
  }

  return {
    allowed: settings ? settings.action === 'resume' : agreed,
    confirmedOrdinal,
  }
}
