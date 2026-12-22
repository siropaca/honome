import { readdirSync, readFileSync } from 'node:fs'
import * as z from 'zod'
import { type RouteName, routes } from './contract.ts'
import { buildNumber } from './errors.ts'
import { type ApiExample, readExamples, routeNames } from './examples.ts'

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
      }
      readers.set(routeName, { examples, response: compatibleResponse })
    }
    if (readers.size === 0) throw new Error(`Build ${build}: no public routes`)
    active.push({
      build,
      routes: readers,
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
