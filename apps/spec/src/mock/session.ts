import { type MockAccount, mainAccount } from '@honome/fixtures'
import { useSyncExternalStore } from 'react'

/**
 * What the mock remembers while it is clicked through, in memory only (a reload starts over):
 * the account signed in with, so that the account chosen on Google's page is the one 設定 and
 * アカウント show, and the one ログインが切れました asks for again; and the words いまの食事の帯
 * shows for a beat (「… でログインしました。」).
 */
export interface Session {
  readonly account: MockAccount
  /** The address the strip says was signed in with, while it says so. */
  readonly signedInAs: string | null
  /** Whether that sign-in made a new HONOME account (the strip says so instead). */
  readonly created: boolean
}

let session: Session = {
  account: mainAccount,
  signedInAs: null,
  created: false,
}
/** Addresses that have a HONOME account in this run of the mock (none on first opening). */
const known = new Set<string>()
const listeners = new Set<() => void>()
let noticeTimer: ReturnType<typeof setTimeout> | undefined

/** How long the strip says which account was signed in with, when reached through the flow. */
const noticeMs = 5000

/**
 * Replaces the session and tells whoever listens.
 * @param next - The new session.
 */
function setSession(next: Session): void {
  session = next
  for (const listener of listeners) listener()
}

/**
 * Listens for changes of the session.
 * @param listener - Called on every change.
 * @returns Stops listening.
 */
function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => listeners.delete(listener)
}

/**
 * Reads the session.
 * @returns The session.
 */
function read(): Session {
  return session
}

/**
 * The session, kept up to date.
 * @returns The session.
 */
export function useSession(): Session {
  return useSyncExternalStore(subscribe, read, read)
}

/**
 * Signs in with an account: it becomes the account of 設定, and the strip says so for a beat.
 * @param account - The account chosen on Google's page.
 * @param existing - Whether it is known to have a HONOME account already (signing in again after
 * the sign-in ran out); otherwise it has one only if signed in with earlier in this run.
 */
export function signIn(account: MockAccount, existing = false): void {
  clearTimeout(noticeTimer)
  const created = !existing && !known.has(account.email)
  known.add(account.email)
  setSession({ account, signedInAs: account.email, created })
  noticeTimer = setTimeout(
    () => setSession({ ...session, signedInAs: null }),
    noticeMs,
  )
}

/**
 * Has the strip say which account was signed in with until told otherwise: for the pattern of
 * 日々 just after signing in for the first time (so with a new account), opened by its URL and
 * held still.
 */
export function holdSignedInNotice(): void {
  clearTimeout(noticeTimer)
  setSession({ ...session, signedInAs: session.account.email, created: true })
}

/** Stops the strip saying which account was signed in with. */
export function clearSignedInNotice(): void {
  clearTimeout(noticeTimer)
  if (session.signedInAs !== null) setSession({ ...session, signedInAs: null })
}

/** How long HONOME's server takes to sign in, in the mock (a little over a second). */
export const signInMs = 1600
