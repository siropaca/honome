import { readFileSync } from 'node:fs'
import * as z from 'zod'
import { type RouteName, routes } from './contract.ts'

const examples = z
  .array(
    z.strictObject({
      name: z.string().min(1),
      request: z.json(),
      response: z.json(),
      requestHeaders: z.record(z.string(), z.string()).optional(),
      responseHeaders: z.record(z.string(), z.string()).optional(),
    }),
  )
  .min(1)

export type ApiExample = z.infer<typeof examples>[number]
export const examplesDirectory = new URL('../examples/', import.meta.url)

/** Reads the JSON file of request/response pairs for a public route. */
export function readExamples(directory: URL, name: RouteName): ApiExample[] {
  const data: unknown = JSON.parse(
    readFileSync(new URL(`${name}.json`, directory), 'utf8'),
  )
  return examples.parse(data)
}

/** Lists the public routes covered by an example file. */
export function routeNames(): RouteName[] {
  return Object.keys(routes) as RouteName[]
}
