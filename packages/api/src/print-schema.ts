import { apiJsonSchema } from './jsonSchema.ts'

process.stdout.write(`${JSON.stringify(apiJsonSchema(), null, 2)}\n`)
