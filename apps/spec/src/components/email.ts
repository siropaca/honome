/**
 * An address set to break first before its @ (between the name and the domain), and only in
 * the middle of a part when that part alone does not fit the line: a zero-width space before
 * the @ gives the line a place to break. Read out as written (give the plain address to
 * VoiceOver).
 * @param email - The address.
 * @returns The address with its break.
 */
export function breakableEmail(email: string): string {
  return email.replace('@', '​@')
}
