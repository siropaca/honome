/** The preferred character count for an address in the two-line notice. */
const noticeEmailMax = 28

/**
 * Shortens the name in a long address for the notice. Keeps the domain whole even if it takes
 * the result over the preferred length. Use the original address for accessibility.
 * @param email - The full address.
 * @returns The address as shown in the notice.
 */
export function noticeEmail(email: string): string {
  const characters = Array.from(email)
  if (characters.length <= noticeEmailMax) return email

  const at = characters.indexOf('@')
  if (at < 0) return `${characters.slice(0, noticeEmailMax - 1).join('')}…`
  const domain = characters.slice(at)
  const keep = Math.min(
    Math.max(0, at - 1),
    Math.max(4, noticeEmailMax - domain.length - 1),
  )
  return `${characters.slice(0, keep).join('')}…${domain.join('')}`
}
