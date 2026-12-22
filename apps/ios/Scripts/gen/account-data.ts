import { join } from 'node:path'
import { legalVersions, welcomeConsentBundle } from '@honome/copy'
import { welcomeFilm } from '@honome/design'
import {
  longAccount,
  mainAccount,
  mockVersion,
  otherAccount,
} from '@honome/fixtures'
import { swiftString } from './api.ts'
import { type Outputs, swiftHeader, writeOut } from './output.ts'

/** Converts the film's plain data to Swift constants and labeled tuples. */
function swiftValue(value: unknown): string {
  if (typeof value === 'string') return swiftString(value)
  if (typeof value === 'number' && Number.isFinite(value)) return String(value)
  if (Array.isArray(value) && value.length)
    return `[${value.map(swiftValue).join(', ')}]`
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    const entries = Object.entries(value)
    if (
      entries.length >= 2 &&
      entries.every(([key]) => /^[a-zA-Z][a-zA-Z0-9]*$/.test(key))
    )
      return `(${entries.map(([key, item]) => `${key}: ${swiftValue(item)}`).join(', ')})`
  }
  throw new Error(`Unsupported film value: ${JSON.stringify(value)}`)
}

/** Writes the shared timing values, consent versions and account fixtures. */
export function writeAccountData(out: Outputs): void {
  writeOut(
    join(out.packageGenerated, 'WelcomeFilm.swift'),
    `// swift-format-ignore-file\n${swiftHeader}\npublic enum WelcomeFilm {\n${Object.entries(
      welcomeFilm,
    )
      .map(
        ([key, value]) => `  public static let ${key} = ${swiftValue(value)}`,
      )
      .join('\n')}\n}\n`,
  )
  writeOut(
    join(out.accountGenerated, 'WelcomeConsent.swift'),
    `${swiftHeader}\npublic enum WelcomeConsent {\n  public static let bundle = ${swiftString(welcomeConsentBundle.id)}\n  public static let terms = ${swiftString(legalVersions.terms)}\n  public static let privacy = ${swiftString(legalVersions.privacy)}\n  public static let prompt = ${swiftString(legalVersions.welcome_consent)}\n}\n`,
  )
  writeOut(
    join(out.internalGenerated, 'PatternFixtures.swift'),
    `${swiftHeader}\npublic enum PatternFixtures {\n  public static let mainEmail = ${swiftString(mainAccount.email)}\n  public static let otherEmail = ${swiftString(otherAccount.email)}\n  public static let longEmail = ${swiftString(longAccount.email)}\n  public static let version = ${swiftString(mockVersion)}\n}\n`,
  )
}
