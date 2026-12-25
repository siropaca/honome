import assert from 'node:assert/strict'
import { readdir, readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const app = fileURLToPath(new URL('../HONOME/', import.meta.url))
const sources = fileURLToPath(
  new URL('../Packages/HONOMEKit/Sources/', import.meta.url),
)
const logCall =
  /\b(?:(?:\w*[lL]og(?:ger)?|Logger\([^\n]*?\))\.(?:debug|info|notice|warning|error|fault|log)|NSLog|print|debugPrint|dump)\s*\(/gu
const numericTimingFields = [
  'openedAt',
  'readyAt',
  'pressedAt',
  'committedAt',
  'flight.pressedAt',
  'landedAt',
]

const cameraDiagnostics = [
  'self.milliseconds(since: openedAt)',
  'self.milliseconds(since: pressedAt)',
  'shot.rotationAngle',
  'shot.dimensions.width',
  'shot.dimensions.height',
  'shot.bytes.count',
  'shot.format.rawValue, privacy: .public',
  'shot.exifOrientation ?? 0',
  'self.flash',
  'configuration.diagnostic, privacy: .public',
  'String(describing: layout.posture), privacy: .public',
  'size.width',
  'size.height',
  'String(describing: layout.frame), privacy: .public',
  'self.previewAngle',
]

/** Finds dynamic log data outside approved uptime, camera format and layout measurements. */
function privateLogArguments(source: string, isCameraModel = false): string[] {
  return Array.from(source.matchAll(logCall)).flatMap((match) => {
    const argument = source.slice(match.index + match[0].length).trimStart()
    const literal = /^"([^"\n]*)"/u.exec(argument)
    if (!literal?.[1]) return [match[0]]
    let text = literal[1]
    if (isCameraModel) {
      for (const field of cameraDiagnostics) {
        text = text.replaceAll(`\\(${field})`, '')
      }
    }
    if (!text.includes('\\(')) return []
    if (!/^record_(?:camera_open|save_pressed)_at=/u.test(text))
      return [match[0]]
    const withoutTiming = text
      .replace(
        /\\\(\(([.\w]+) - ([.\w]+)\) \* 1000\)/gu,
        (part, first: string, last: string) =>
          numericTimingFields.includes(first) &&
          numericTimingFields.includes(last)
            ? ''
            : part,
      )
      .replace(/\\\(([.\w]+)\)/gu, (part, field: string) =>
        numericTimingFields.includes(field) ? '' : part,
      )
    return withoutTiming.includes('\\(') ? [match[0]] : []
  })
}

/** Reads all Swift source files below a recording boundary. */
async function swiftFiles(root: string): Promise<string[]> {
  const entries = await readdir(root, { withFileTypes: true, recursive: true })
  return entries
    .filter((entry) => entry.isFile() && entry.name.endsWith('.swift'))
    .map((entry) => join(entry.parentPath, entry.name))
}

test('camera and synchronization logs limit dynamic fields to measurements', async () => {
  const trees = [
    join(app, 'Records'),
    join(app, 'Camera'),
    join(app, 'Shell'),
    join(sources, 'HONOMECamera'),
    join(sources, 'HONOMEAccount'),
    join(sources, 'HONOMEStore'),
    join(sources, 'HONOMEAPI'),
  ]
  for (const root of trees) {
    for (const file of await swiftFiles(root)) {
      const source = await readFile(file, 'utf8')
      assert.deepEqual(
        privateLogArguments(
          source,
          file === join(app, 'Camera', 'CameraModel.swift'),
        ),
        [],
        file,
      )
    }
  }
  const cameraSession = await readFile(
    join(app, 'Camera', 'CameraSession.swift'),
    'utf8',
  )
  assert.match(
    cameraSession,
    /lenses\.map \{ "\\\(\$0\.deviceType\.rawValue\)=\\\(\$0\.minimumFocusDistance\)" \}/u,
  )
  const projection = /let diagnostic =\s*"([^"\n]+)"\s*\+\s*"([^"\n]+)"/u.exec(
    cameraSession,
  )
  assert.deepEqual(
    [projection?.[1], projection?.[2]],
    [
      'lens=\\(lens) base=\\(self.baseZoom) fieldOfView=\\(field) ',
      'focusMM=\\(focus) quality=\\(self.quality.rawValue)',
    ],
  )
  for (const field of [
    'photo',
    'url',
    'coordinate',
    'shopName',
    'region',
    'itemID',
    'error',
  ]) {
    assert.equal(
      privateLogArguments(`logger.error("failed \\(${field})")`).length,
      1,
    )
    assert.equal(privateLogArguments(`print(${field})`).length, 1)
  }
})
