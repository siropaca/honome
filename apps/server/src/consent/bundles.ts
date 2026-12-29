import { publishedLegalDocuments, publishedWelcomeBundles } from '@honome/copy'
import type { ConsentPurpose } from '@honome/domain'
import { sha256Hex } from '../auth/tokens.ts'
import type { Db, Sql } from '../deps.ts'

// Advance together with the app that shows the documents, and install it before this deploys.
export const welcomeStartBundleId = 'welcome-draft-3'

export interface ConsentBundle {
  id: string
  prompt_doc: 'welcome_consent'
  prompt_version: string
  terms_version: string
  privacy_version: string
  purposes: ConsentPurpose[]
}

interface LegalCatalog {
  documents: readonly (readonly [
    string,
    { version: string; ordinal: number; body: readonly string[] },
  ])[]
  bundles: readonly {
    id: string
    promptDoc: string
    promptVersion: string
    termsVersion: string
    privacyVersion: string
    purposes: readonly ConsentPurpose[]
  }[]
}

/** Returns the exact published bundle named by the client. */
export async function findBundle(
  sql: Sql,
  id: string,
): Promise<ConsentBundle | undefined> {
  const [bundle] = await sql.query<ConsentBundle>(
    `select id, prompt_doc, prompt_version, terms_version, privacy_version, purposes
     from consent_bundles where id = $1`,
    [id],
  )
  return bundle
}

/** Registers the immutable copy, checking persisted fields on every repeated deployment. */
export async function registerDocuments(
  db: Db,
  catalog: LegalCatalog = {
    documents: publishedLegalDocuments,
    bundles: publishedWelcomeBundles,
  },
): Promise<void> {
  const documents = await Promise.all(
    catalog.documents.map(async ([doc, value]) => ({
      doc,
      ...value,
      sha256: await sha256Hex(JSON.stringify(value.body)),
    })),
  )
  const bundles = await Promise.all(
    catalog.bundles.map(async (bundle) => ({
      ...bundle,
      hash: await sha256Hex(JSON.stringify(bundle)),
    })),
  )
  await db.transaction(async (sql) => {
    for (const { doc, version, ordinal, body, sha256 } of documents) {
      const data = [doc, version, ordinal, JSON.stringify(body), sha256]
      await sql.query(
        `insert into legal_documents (doc, version, ordinal, body, sha256)
         values ($1, $2, $3, $4, $5) on conflict (doc, version) do nothing`,
        data,
      )
      const [match] = await sql.query(
        `select 1 from legal_documents where doc = $1 and version = $2
         and ordinal = $3 and body = $4 and sha256 = $5`,
        data,
      )
      if (!match)
        throw new Error('Registered document differs from published copy')
    }
    for (const bundle of bundles) {
      const data = [
        bundle.id,
        bundle.promptDoc,
        bundle.promptVersion,
        bundle.termsVersion,
        bundle.privacyVersion,
        bundle.purposes,
        bundle.hash,
      ]
      await sql.query(
        `insert into consent_bundles
           (id, prompt_doc, prompt_version, terms_version, privacy_version, purposes, sha256)
         values ($1, $2, $3, $4, $5, $6, $7) on conflict (id) do nothing`,
        data,
      )
      const [match] = await sql.query(
        `select 1 from consent_bundles where id = $1 and prompt_doc = $2 and prompt_version = $3
         and terms_version = $4 and privacy_version = $5 and purposes = $6 and sha256 = $7`,
        data,
      )
      if (!match)
        throw new Error('Registered bundle differs from published copy')
    }
  })
}
