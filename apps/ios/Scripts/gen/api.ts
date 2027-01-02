import { join } from 'node:path'
import { apiJsonSchema } from '@honome/api'
import { swiftHeader, writeOut } from './output.ts'

type Node = Record<string, unknown>

/** Reads a JSON object without assuming its schema. */
function object(value: unknown): Node {
  if (value && typeof value === 'object' && !Array.isArray(value))
    return value as Node
  throw new Error('Expected a JSON Schema object')
}

/** Reads a JSON array without assuming its element types. */
function list(value: unknown): unknown[] {
  if (Array.isArray(value)) return value
  throw new Error('Expected a JSON Schema array')
}

/** Converts an API name to a Swift type or case name, preserving wire keys separately. */
function name(key: string, upper: boolean): string {
  if (!/^[a-zA-Z][a-zA-Z0-9]*(?:[-_][a-zA-Z0-9]+)*$/.test(key))
    throw new Error(`Unsupported Swift identifier: ${key}`)
  const camel = key.replace(/[-_]([a-zA-Z0-9])/g, (_, c: string) =>
    c.toUpperCase(),
  )
  return upper ? camel[0]?.toUpperCase() + camel.slice(1) : camel
}

/** Quotes a contract string for Swift. */
export function swiftString(value: string): string {
  return JSON.stringify(value).replace(/\\u([0-9a-f]{4})/g, '\\u{$1}')
}

/** Rejects keywords the emitter does not understand. */
function keys(node: Node, allowed: string[]): void {
  for (const key of Object.keys(node))
    if (key !== '$schema' && !allowed.includes(key))
      throw new Error(`Unsupported JSON Schema keyword: ${key}`)
}

/** Emits a forward-compatible string enumeration. */
function enumeration(type: string, values: string[]): string {
  const cases = values.map(
    (value) =>
      [name(value.replaceAll('/', '-'), false), swiftString(value)] as const,
  )
  if (
    new Set(cases.map(([id]) => id)).size !== cases.length ||
    cases.some(([id]) => id === 'unknown' || id === 'rawValue')
  )
    throw new Error(`Conflicting enum cases in ${type}`)
  return `public enum ${type}: Codable, Equatable, Sendable {
${cases.map(([id]) => `  case \`${id}\``).join('\n')}
  case unknown(String)

  public init(rawValue: String) {
    self = switch rawValue {
${cases.map(([id, raw]) => `    case ${raw}: .${id}`).join('\n')}
    default: .unknown(rawValue)
    }
  }

  public var rawValue: String {
    switch self {
${cases.map(([id, raw]) => `    case .${id}: ${raw}`).join('\n')}
    case .unknown(let value): value
    }
  }

  public init(from decoder: any Decoder) throws {
    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}`
}

interface Field {
  key: string
  type: string
  optional: boolean
  nullable: boolean
  literal?: string | boolean
}

/** Writes an object with explicit coding where absent and null need different treatment. */
function structure(type: string, fields: Field[]): string {
  // The edit reader keeps otherwise valid edits when a rated answer carries the optional marker.
  const isDeclineMarker = (key: string) =>
    type === 'EditRecordBodyFeeling' && key === 'declined'
  const swiftType = (field: Field) =>
    field.type + (field.optional || field.nullable ? '?' : '')
  const parameters = fields.filter((field) => field.literal === undefined)
  const assignments = fields.map(({ key, literal }) =>
    isDeclineMarker(key)
      ? '    self.declined = value == nil && declined == true ? true : nil'
      : `    self.${key} = ${typeof literal === 'string' ? swiftString(literal) : (literal ?? key)}`,
  )
  const lines = [
    `public struct ${type}: Codable, Equatable, Sendable {`,
    ...fields.map(
      (field) => `  public let \`${field.key}\`: ${swiftType(field)}`,
    ),
    '',
    '  public init(',
    ...parameters.map(
      (field, index) =>
        `    \`${field.key}\`: ${swiftType(field)}${field.optional ? ' = nil' : ''}${index < parameters.length - 1 ? ',' : ''}`,
    ),
    '  ) {',
    ...assignments,
    '  }',
  ]
  if (
    fields.some(
      ({ optional, nullable, literal }) =>
        optional || nullable || literal !== undefined,
    )
  ) {
    lines.push(
      '',
      '  private enum CodingKeys: String, CodingKey {',
      ...fields.map(({ key }) => `    case \`${key}\``),
      '  }',
      '',
      '  public init(from decoder: any Decoder) throws {',
      '    let container = try decoder.container(keyedBy: CodingKeys.self)',
    )
    for (const {
      key,
      type: fieldType,
      optional,
      nullable,
      literal,
    } of fields) {
      // A future write can omit the name; the reader holds it like an explicit null.
      if (type === 'WriteRecordBody' && key === 'name') {
        lines.push(
          `    name = try container.decodeIfPresent(${fieldType}.self, forKey: .name)`,
        )
        continue
      }
      if (isDeclineMarker(key)) {
        lines.push(
          '    let marker = try? container.decode(Bool.self, forKey: .declined)',
          '    declined = value == nil && marker == true ? true : nil',
        )
        continue
      }
      if (optional || nullable) {
        lines.push(
          `    if ${optional ? 'container.contains' : 'try container.decodeNil'}(${nullable ? 'forKey: ' : ''}.${key}) {`,
          `      ${key} = ${optional ? `try container.decode(${fieldType}.self, forKey: .${key})` : 'nil'}`,
          '    } else {',
          `      ${key} = ${nullable ? `try container.decode(${fieldType}.self, forKey: .${key})` : 'nil'}`,
          '    }',
        )
      } else {
        lines.push(
          `    ${key} = try container.decode(${fieldType}.self, forKey: .${key})`,
        )
      }
      if (literal !== undefined)
        lines.push(
          `    guard ${key} == ${typeof literal === 'string' ? swiftString(literal) : literal} else {`,
          `      throw DecodingError.dataCorruptedError(forKey: .${key}, in: container, debugDescription: "Unexpected literal")`,
          '    }',
        )
    }
    lines.push(
      '  }',
      '',
      '  public func encode(to encoder: any Encoder) throws {',
      '    var container = encoder.container(keyedBy: CodingKeys.self)',
      ...fields.map(
        ({ key, optional }) =>
          `    try container.${optional ? 'encodeIfPresent' : 'encode'}(${key}, forKey: .${key})`,
      ),
      '  }',
    )
  }
  return [...lines, '}'].join('\n')
}

/** Accepts the contract's explicit null union and no other field unions. */
function nullable(node: Node): Node | undefined {
  if (Array.isArray(node.type)) {
    const types = list(node.type)
    const nonNull = types.filter((type) => type !== 'null')
    if (
      types.length !== 2 ||
      nonNull.length !== 1 ||
      typeof nonNull[0] !== 'string'
    )
      throw new Error('Unsupported nullable type array')
    return { ...node, type: nonNull[0] }
  }
  if (node.anyOf === undefined) return undefined
  keys(node, ['anyOf'])
  const members = list(node.anyOf).map(object)
  const nil = members.find((member) => member.type === 'null')
  if (!nil || members.length !== 2) throw new Error('Unsupported anyOf')
  keys(nil, ['type'])
  return members.find((member) => member !== nil)
}

/** Emits the supported transport shape. Scalar bounds and patterns are validated by the server. */
function emit(
  node: Node,
  type: string,
  declarations: Map<string, string>,
  strictEnums: boolean,
): string {
  const add = (source: string) => {
    const previous = declarations.get(type)
    if (previous !== undefined && previous !== source)
      throw new Error(`Conflicting types named ${type}`)
    declarations.set(type, source)
    return type
  }
  switch (node.type) {
    case 'object': {
      keys(node, ['type', 'properties', 'required', 'additionalProperties'])
      if (
        node.additionalProperties !== undefined &&
        node.additionalProperties !== false &&
        node.additionalProperties !== true &&
        Object.keys(object(node.additionalProperties)).length !== 0
      )
        throw new Error('Unsupported additionalProperties')
      const properties = object(node.properties)
      const required = new Set(list(node.required ?? []))
      for (const key of required) {
        if (typeof key !== 'string' || !Object.hasOwn(properties, key))
          throw new Error(`Unknown required property: ${String(key)}`)
      }
      const fields = Object.entries(properties).map(([key, value]): Field => {
        if (!/^[a-zA-Z][a-zA-Z0-9_]*$/.test(key))
          throw new Error(`Unsupported property: ${key}`)
        const field = object(value)
        const inner = nullable(field)
        const optional = !required.has(key)
        if (optional && inner)
          throw new Error(`Both optional and nullable: ${key}`)
        const literal = field.const
        if (
          literal !== undefined &&
          (optional ||
            (typeof literal !== 'string' && typeof literal !== 'boolean'))
        )
          throw new Error(`Unsupported literal property: ${key}`)
        return {
          key,
          type: emit(
            inner ?? field,
            type + name(key, true),
            declarations,
            strictEnums,
          ),
          optional,
          nullable: inner !== undefined,
          literal,
        }
      })
      return add(structure(type, fields))
    }
    case 'array': {
      keys(node, ['type', 'items', 'minItems', 'maxItems'])
      const item = object(node.items)
      const inner = nullable(item)
      return `[${emit(inner ?? item, `${type}Item`, declarations, strictEnums)}${inner ? '?' : ''}]`
    }
    case 'string':
      keys(node, [
        'type',
        'enum',
        'const',
        'format',
        'pattern',
        'minLength',
        'maxLength',
      ])
      if (node.enum !== undefined) {
        const values = list(node.enum)
        if (
          !values.every((value): value is string => typeof value === 'string')
        )
          throw new Error('Unsupported non-string enum')
        if (strictEnums)
          return add(`public enum ${type}: String, Codable, Equatable, Sendable {
${values.map((value) => `  case \`${name(value.replaceAll('/', '-'), false)}\` = ${swiftString(value)}`).join('\n')}
}`)
        return add(enumeration(type, values))
      }
      switch (node.format) {
        case 'uuid':
          return 'UUID'
        case 'date-time':
          return 'Date'
        case undefined:
        case 'date':
        case 'email':
        case 'uri':
          return 'String'
        default:
          throw new Error(`Unsupported format: ${String(node.format)}`)
      }
    case 'number':
      keys(node, ['type', 'minimum', 'maximum'])
      return 'Double'
    case 'integer':
      keys(node, ['type', 'minimum', 'maximum'])
      return 'Int'
    case 'boolean':
      keys(node, ['type', 'const'])
      return 'Bool'
    default:
      throw new Error(
        `Unsupported JSON Schema for ${type}: ${JSON.stringify(node)}`,
      )
  }
}

/** Emits a discriminated union whose variants each encode the entire object. */
function taggedUnion(
  type: string,
  key: string,
  variants: readonly [tag: string, variantType: string][],
  tagDescription: string,
): string {
  return `public enum ${type}: Codable, Equatable, Sendable {
${variants.map(([tag, variantType]) => `  case ${name(tag, false)}(${variantType})`).join('\n')}

  private enum CodingKeys: String, CodingKey { case ${key} }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(String.self, forKey: .${key}) {
${variants.map(([tag, variantType]) => `    case ${swiftString(tag)}: self = .${name(tag, false)}(try ${variantType}(from: decoder))`).join('\n')}
    default:
      throw DecodingError.dataCorruptedError(forKey: .${key}, in: container, debugDescription: ${swiftString(`Unknown ${tagDescription}`)})
    }
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
${variants.map(([tag]) => `    case .${name(tag, false)}(let request): try request.encode(to: encoder)`).join('\n')}
    }
  }
}`
}

/** Writes the v1 contract and route metadata consumed by the HTTP client. */
export function writeAPI(folder: string, contract = apiJsonSchema()): void {
  const declarations = new Map<string, string>()
  const add = (type: string, schema: unknown, strictEnums = false) => {
    const result = emit(object(schema), type, declarations, strictEnums)
    if (result !== type)
      declarations.set(type, `public typealias ${type} = ${result}`)
  }
  const attempt = object(contract.routes['auth-attempts']?.request)
  keys(attempt, ['oneOf'])
  const branches = list(attempt.oneOf)
  const variants = Object.entries(contract.attemptRequests)
  if (branches.length !== variants.length)
    throw new Error('Unexpected auth attempt union')
  for (const [intent, variant] of variants) {
    const expected = { ...object(variant) }
    delete expected.$schema
    if (
      object(object(expected.properties).intent).const !== intent ||
      !branches.some(
        (branch) => JSON.stringify(branch) === JSON.stringify(expected),
      )
    )
      throw new Error(`Unsupported auth attempt variant: ${intent}`)
    add(`${name(intent, true)}AttemptRequest`, variant)
  }
  declarations.set(
    'AttemptRequest',
    taggedUnion(
      'AttemptRequest',
      'intent',
      variants.map(([intent]) => [
        intent,
        `${name(intent, true)}AttemptRequest`,
      ]),
      'attempt intent',
    ),
  )
  for (const [route, definition] of Object.entries(contract.routes)) {
    if (route !== 'auth-attempts' && definition.request !== null)
      add(`${name(route, true)}Request`, definition.request)
    if (definition.response !== null)
      add(`${name(route, true)}Response`, definition.response)
  }
  for (const [kind, schema] of Object.entries(contract.recordBodies)) {
    const type = `${name(kind, true)}RecordBody`
    if (kind !== 'arrange') {
      add(type, schema, true)
      continue
    }
    const arrangement = object(schema)
    keys(arrangement, ['oneOf'])
    const actions = new Set<string>()
    const branches = list(arrangement.oneOf).map((member): [string, string] => {
      const branch = object(member)
      const fields = object(branch.properties)
      const action = object(fields.action).const
      if (object(fields.kind).const !== kind || typeof action !== 'string')
        throw new Error('Unsupported arrange action')
      const tag = name(action, false)
      if (actions.has(tag))
        throw new Error(`Duplicate arrange action: ${action}`)
      actions.add(tag)
      const variant = `${name(action, true)}${type}`
      add(variant, branch, true)
      return [action, variant]
    })
    if (!branches.length)
      throw new Error('Expected at least one arrange action')
    declarations.set(type, taggedUnion(type, 'action', branches, 'action'))
  }
  add('APIProblem', contract.error.body)
  add('RecordOperationProblem', contract.error.recordOperation, true)
  for (const [key, schema] of Object.entries(contract.remoteConfig))
    add(`${name(key.replace('.', '-'), true)}ConfigValue`, schema)
  for (const [code, schema] of Object.entries(contract.error.extensions))
    add(`${name(code, true)}Problem`, schema)
  const routes = Object.entries(contract.routes)
  const metadata = [
    'enum APIRoute {',
    ...routes.map(([key]) => `  case ${name(key, false)}`),
    '',
    '  var request: (method: String, path: String, timeout: TimeInterval, status: Int) {',
    '    switch self {',
    ...routes.map(
      ([key, route]) =>
        `    case .${name(key, false)}: ("${route.method}", "${route.path}", ${route.timeoutSeconds}, ${route.status})`,
    ),
    '    }',
    '  }',
    '}',
    '',
    'enum APIHeader {',
    ...Object.entries(contract.headers).map(
      ([key, header]) =>
        `  static let ${name(key, false)} = ${swiftString(header)}`,
    ),
    '}',
    '',
    'enum APIMediaType {',
    `  static let problem = ${swiftString(contract.error.mediaType)}`,
    '}',
    '',
    'public enum RecordLimits {',
    ...Object.entries(contract.recordLimits).map(
      ([key, value]) => `  public static let ${name(key, false)} = ${value}`,
    ),
    '}',
    '',
    'public enum RecordTransferContract {',
    ...Object.entries(contract.headers)
      .filter(([, value]) =>
        contract.binaryTransfer.headers.some((header) => header === value),
      )
      .map(
        ([key, value]) =>
          `  public static let ${name(key, false)}Header = ${swiftString(value)}`,
      ),
    `  public static let mediaTypes = [${contract.binaryTransfer.mediaTypes.map(swiftString).join(', ')}]`,
    `  public static let alreadyPresentStatus = ${contract.binaryTransfer.upload.alreadyPresentStatus}`,
    '}',
    '',
    'public enum DiagnosticLimits {',
    `  public static let reportsPerRequest = ${contract.diagnosticLimits.reportsPerRequest}`,
    `  public static let bytesPerRequest = ${contract.diagnosticLimits.bytesPerRequest}`,
    '}',
  ].join('\n')
  writeOut(
    join(folder, 'APIContracts.swift'),
    `// swift-format-ignore-file\n${swiftHeader}import Foundation\n\n${[...declarations.values(), metadata].join('\n\n')}\n`,
  )
}
