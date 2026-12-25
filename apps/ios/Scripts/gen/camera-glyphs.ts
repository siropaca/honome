import { join } from 'node:path'
import { iconStroke, icons } from '@honome/design'
import { writeOut } from './output.ts'
import { contentsJson } from './xcode-json.ts'

/**
 * Writes the camera's exact 24-grid drawings as template images, retaining their stroke widths.
 * @param assets - The generated asset catalog.
 */
export function writeCameraGlyphs(assets: string): void {
  for (const name of ['close', 'flash', 'flashOff'] as const) {
    const asset = `camera${name[0]?.toUpperCase()}${name.slice(1)}Glyph`
    const folder = join(assets, `${asset}.imageset`)
    const paths = icons[name].elements.map((element) => {
      if (element.el !== 'path') throw new Error(`Expected a path in ${name}`)
      return `  <path d="${element.d}" stroke-width="${element.w ?? iconStroke}"/>`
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
