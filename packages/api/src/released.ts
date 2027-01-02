import { readdirSync, readFileSync } from 'node:fs'
import { isDeepStrictEqual } from 'node:util'
import * as z from 'zod'
import {
  binaryTransfer,
  headers,
  photoTransferHeaders,
  type RouteName,
  routes,
} from './contract.ts'
import { buildNumber } from './errors.ts'
import {
  type ApiExample,
  examplesDirectory,
  readExamples,
  routeNames,
} from './examples.ts'
import { apiJsonSchema } from './jsonSchema.ts'
import {
  matchesCommitResults,
  readRecordBody,
  readRecordsCommitRequest,
  recordBodies,
  recordEntry,
  recordLimits,
  recordsCommitResponse,
} from './records.ts'

const schemaObject = z.record(z.string(), z.json())
type SchemaObject = z.infer<typeof schemaObject>
const routeContract = z.object({
  method: z.string(),
  path: z.string(),
  auth: z.string(),
  status: z.int(),
  request: schemaObject.nullable(),
  response: schemaObject.nullable(),
})
const snapshot = z.object({
  version: z.literal('v1'),
  headers: z.record(z.string(), z.string()).optional(),
  binaryTransfer: schemaObject.optional(),
  photoTransferHeaders: schemaObject.optional(),
  recordLimits: schemaObject.optional(),
  recordBodies: z.record(z.string(), schemaObject).optional(),
  routes: z.record(z.string(), routeContract),
  error: z.object({
    body: schemaObject,
    extensions: z.record(z.string(), schemaObject),
  }),
})

interface ReleasedRoute {
  readonly examples: readonly ApiExample[]
  readonly response: z.ZodType
}
export interface ReleasedBuild {
  readonly build: number
  readonly routes: ReadonlyMap<RouteName, ReleasedRoute>
  readonly recordBodies: ReadonlyMap<string, z.ZodType>
  readonly problem: z.ZodType
  readonly problemExtensions: ReadonlyMap<string, z.ZodType>
}

export const releasedDirectory = new URL('../released/', import.meta.url)

/**
 * Widens string choice lists in responses. Older clients ignore unknown object keys and read
 * added enum values as .unknown(String). Literal fields and object structure stay checked.
 */
function responseSchema(value: z.core.util.JSONType): z.core.util.JSONType {
  if (Array.isArray(value)) return value.map(responseSchema)
  if (value === null || typeof value !== 'object') return value
  const result = Object.fromEntries(
    Object.entries(value).map(([key, child]) => [key, responseSchema(child)]),
  )
  if (
    value.type === 'string' &&
    Array.isArray(value.enum) &&
    value.enum.every((choice) => typeof choice === 'string')
  ) {
    delete result.enum
  }
  if (value.type === 'object') delete result.additionalProperties
  return result
}

/** Builds a Zod reader for a snapshot body. A null schema represents an absent HTTP body. */
function snapshotReader(
  value: SchemaObject | null,
  response = false,
): z.ZodType {
  if (value === null) return z.null()
  const schema = response ? responseSchema(value) : value
  return z.fromJSONSchema(schema as z.core.JSONSchema.JSONSchema)
}

const commitEntries = z.object({
  owner: z.string(),
  results: z.array(z.object({ entry: recordEntry.nullable() })),
})
const changeEntries = z.object({
  owner: z.string(),
  entries: z.array(recordEntry),
})

/** Collects record entries independently of forward-compatible result codes. */
function responseEntries(route: RouteName, response: unknown) {
  if (route === 'records-commit') {
    const page = commitEntries.parse(response)
    return {
      owner: page.owner,
      entries: page.results.flatMap((result) => result.entry ?? []),
    }
  }
  if (route === 'records-changes') return changeEntries.parse(response)
  return null
}

/** Checks known payloads without widening enum values within the raw body. */
function assertRecordBodies(
  readers: ReadonlyMap<string, z.ZodType>,
  route: RouteName,
  response: unknown,
  savedExample = false,
): void {
  const page = responseEntries(route, response)
  if (!page) return
  for (const entry of page.entries) {
    const saved = readers.get(entry.kind)
    if (!saved && !savedExample) continue
    const decoded = readRecordBody(entry, page.owner)
    if (savedExample && !saved && decoded.ok)
      throw new Error(`Missing released body schema for ${entry.kind}`)
    if (!saved) continue
    if (!decoded.ok || entry.body === null)
      throw new Error(`Invalid record body for ${entry.kind}`)
    saved.parse(JSON.parse(entry.body))
  }
}

/** Checks the wire metadata that is outside JSON request and response bodies. */
function compatiblePhotoTransfer(saved: z.infer<typeof snapshot>) {
  const archived = saved.binaryTransfer
  const archivedHeaders = saved.photoTransferHeaders
  const mediaTypes = z
    .array(photoTransferHeaders.shape['Content-Type'])
    .min(1)
    .safeParse(archived?.mediaTypes)
  const properties = schemaObject.safeParse(archivedHeaders?.properties)
  const contentType = schemaObject.safeParse(properties.data?.['Content-Type'])
  if (!mediaTypes.success || !properties.success || !contentType.success)
    return false
  return (
    isDeepStrictEqual(mediaTypes.data, contentType.data.enum) &&
    isDeepStrictEqual(
      { ...archived, mediaTypes: binaryTransfer.mediaTypes },
      binaryTransfer,
    ) &&
    isDeepStrictEqual(
      {
        ...archivedHeaders,
        properties: {
          ...properties.data,
          'Content-Type': {
            ...contentType.data,
            enum: binaryTransfer.mediaTypes,
          },
        },
      },
      apiJsonSchema().photoTransferHeaders,
    )
  )
}

/** Checks released record transport and builds the archived body readers. */
function recordReaders(saved: z.infer<typeof snapshot>, build: number) {
  const hasRecords = [
    'records-head',
    'records-changes',
    'records-commit',
    'photos-prepare',
    'photos-content',
    'photos-read',
    'usage-events',
  ].some((route) => Object.hasOwn(saved.routes, route))
  if (
    hasRecords &&
    (!compatiblePhotoTransfer(saved) ||
      !isDeepStrictEqual(saved.recordLimits, recordLimits) ||
      !saved.recordBodies ||
      ['owner', 'epoch', 'photoId', 'saveId'].some(
        (key) => !Object.hasOwn(saved.headers ?? {}, key),
      ))
  )
    throw new Error(`Build ${build}: incompatible record transport`)
  for (const [key, value] of Object.entries(saved.headers ?? {})) {
    if (
      !Object.hasOwn(headers, key) ||
      headers[key as keyof typeof headers] !== value
    )
      throw new Error(`Build ${build}: incompatible header ${key}`)
  }
  for (const kind of Object.keys(saved.recordBodies ?? {})) {
    if (!Object.hasOwn(recordBodies, kind))
      throw new Error(`Build ${build}: unknown released body ${kind}`)
  }
  return new Map(
    Object.entries(saved.recordBodies ?? {}).map(([kind, shape]) => [
      kind,
      snapshotReader(shape),
    ]),
  )
}

/** Checks the request and response headers carried by each binary example. */
export function assertPhotoExampleHeaders(
  route: RouteName,
  example: ApiExample,
): void {
  if (route === binaryTransfer.upload.route)
    photoTransferHeaders.parse(example.requestHeaders)
  if (route === binaryTransfer.download.route) {
    const transfer = photoTransferHeaders.parse(example.responseHeaders)
    const size = routes[route].request.parse(example.request).size
    const marker = example.responseHeaders?.[headers.preview]
    if (
      size === undefined
        ? marker !== undefined
        : marker !== String(size) ||
          transfer['Content-Type'] !== 'image/jpeg' ||
          example.responseHeaders?.['Cache-Control'] !== 'no-store'
    )
      throw new Error('Invalid photo representation in example')
  }
}

/** Verifies archived outgoing commands against both the archived body shapes and today's API. */
function assertReleasedCommands(
  example: ApiExample,
  readers: ReadonlyMap<string, z.ZodType>,
) {
  const request = readRecordsCommitRequest(example.request)
  if (!request.ok)
    throw new Error(`Invalid released commit request: ${request.code}`)
  for (const command of request.value.operations) {
    const reader = readers.get(command.kind)
    if (!reader)
      throw new Error(`Missing released body schema for ${command.kind}`)
    reader.parse(JSON.parse(command.body))
  }
  if (
    !matchesCommitResults(
      request.value,
      recordsCommitResponse.parse(example.response),
    )
  )
    throw new Error('Released commit results do not match the request')
}

/**
 * Loads active snapshots and checks their saved examples and routes. Also validates each
 * released request against the current contract. Supply the configured minimum build to
 * exclude clients that are stopped by app status.
 */
export function checkReleasedContracts(
  minBuild: number,
  directory = releasedDirectory,
): ReleasedBuild[] {
  const active: ReleasedBuild[] = []
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    if (entry.name === '.gitkeep' && entry.isFile()) continue
    const build = Number(entry.name)
    if (
      !entry.isDirectory() ||
      !buildNumber.safeParse(build).success ||
      entry.name !== String(build)
    ) {
      throw new Error(`Invalid released contract entry: ${entry.name}`)
    }
    if (build < minBuild) continue
    const folder = new URL(`${entry.name}/`, directory)
    const contract: unknown = JSON.parse(
      readFileSync(new URL('contract.json', folder), 'utf8'),
    )
    const saved = snapshot.parse(contract)
    const bodyReaders = recordReaders(saved, build)
    const readers = new Map<RouteName, ReleasedRoute>()

    for (const [name, route] of Object.entries(saved.routes)) {
      const routeName = routeNames().find((key) => key === name)
      const current = routeName && routes[routeName]
      if (
        !routeName ||
        !current ||
        route.method !== current.method ||
        route.path !== current.path ||
        route.auth !== current.auth ||
        route.status !== current.status ||
        (route.request === null) !== (current.request === null) ||
        (route.response === null) !== (current.response === null)
      ) {
        throw new Error(`Build ${build}: incompatible route ${name}`)
      }
      const currentRequest = current.request ?? z.null()
      const savedRequest = snapshotReader(route.request)
      const savedResponse = snapshotReader(route.response)
      const compatibleResponse = snapshotReader(route.response, true)
      const examples = readExamples(new URL('examples/', folder), routeName)
      for (const example of examples) {
        savedRequest.parse(example.request)
        savedResponse.parse(example.response)
        currentRequest.parse(example.request)
        assertPhotoExampleHeaders(routeName, example)
        assertRecordBodies(bodyReaders, routeName, example.response, true)
        if (routeName === 'records-commit')
          assertReleasedCommands(example, bodyReaders)
      }
      if (routeName === 'records-changes' || routeName === 'records-commit') {
        for (const currentExample of readExamples(
          examplesDirectory,
          routeName,
        )) {
          compatibleResponse.parse(currentExample.response)
          assertRecordBodies(bodyReaders, routeName, currentExample.response)
        }
      }
      readers.set(routeName, { examples, response: compatibleResponse })
    }
    if (readers.size === 0) throw new Error(`Build ${build}: no public routes`)
    active.push({
      build,
      routes: readers,
      recordBodies: bodyReaders,
      problem: snapshotReader(saved.error.body, true),
      problemExtensions: new Map(
        Object.entries(saved.error.extensions).map(([code, value]) => [
          code,
          snapshotReader(value, true),
        ]),
      ),
    })
  }
  return active.sort((a, b) => a.build - b.build)
}

/** Checks one current server response against every active client that knows its route. */
export function assertReleasedResponse(
  releases: readonly ReleasedBuild[],
  route: RouteName,
  response: unknown,
): void {
  for (const release of releases) {
    const reader = release.routes.get(route)?.response
    if (!reader) continue
    const result = reader.safeParse(response)
    if (!result.success) {
      throw new Error(
        `Build ${release.build} cannot read the response for ${route}`,
        { cause: result.error },
      )
    }
    assertRecordBodies(release.recordBodies, route, response)
  }
}

/** Checks a server problem, including the fields old clients rely on for known codes. */
export function assertReleasedProblem<
  Problem extends { readonly code: string },
>(releases: readonly ReleasedBuild[], response: Problem): void {
  for (const release of releases) {
    const envelope = release.problem.safeParse(response)
    const extension = release.problemExtensions
      .get(response.code)
      ?.safeParse(response)
    if (!envelope.success || extension?.success === false) {
      throw new Error(
        `Build ${release.build} cannot read the problem ${response.code}`,
        {
          cause: envelope.error ?? extension?.error,
        },
      )
    }
  }
}
