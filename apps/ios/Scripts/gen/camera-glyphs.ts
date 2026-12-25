import { join } from 'node:path'
import { iconStroke, icons } from '@honome/design'
import { writeOut } from './output.ts'
import { contentsJson } from './xcode-json.ts'

/**
 * Writes the exact 24-grid drawings used in the camera and the meal sheet as template images, retaining their stroke widths.
 * @param assets - The generated asset catalog.
 */
export function writeCameraGlyphs(assets: string): void {
  for (const name of [
    'close',
    'flash',
    'flashOff',
    'camera',
    'zoom',
  ] as const) {
    const prefix = name === 'camera' || name === 'zoom' ? 'meal' : 'camera'
    const asset = `${prefix}${name[0]?.toUpperCase()}${name.slice(1)}Glyph`
    const folder = join(assets, `${asset}.imageset`)
    const paths = icons[name].elements.map((element) => {
      const stroke = `stroke-width="${element.w ?? iconStroke}"`
      switch (element.el) {
        case 'path':
          return `  <path d="${element.d}" ${stroke}/>`
        case 'circle':
          return `  <circle cx="${element.cx}" cy="${element.cy}" r="${element.r}" ${stroke}/>`
        default:
          throw new Error(`Unsupported element in ${name}`)
      }
    })
    const svg = [
      '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="black" stroke-linecap="round" stroke-linejoin="round">',
      ...paths,
      '</svg>',
      '',
    ].join('\n')
    writeOut(join(folder, 'glyph.svg'), svg)
    writeOut(
      join(folder, 'Contents.json'),
      contentsJson({
        images: [{ filename: 'glyph.svg', idiom: 'universal' }],
        properties: {
          'preserves-vector-representation': true,
          'template-rendering-intent': 'template',
        },
      }),
    )
  }
}
