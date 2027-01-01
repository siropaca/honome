import { join } from 'node:path'
import {
  customSymbolPrefix,
  type IconName,
  iconStroke,
  icons,
} from '@honome/design'
import { swiftHeader, writeOut } from './output.ts'
import { contentsJson } from './xcode-json.ts'

/** Drawings that iOS uses at their original stroke widths. */
const templateAssets: Partial<Record<IconName, string>> = {
  close: 'cameraCloseGlyph',
  check: 'checkGlyph',
  home: 'homeGlyph',
  shop: 'shopGlyph',
  flash: 'cameraFlashGlyph',
  flashOff: 'cameraFlashOffGlyph',
  camera: 'mealCameraGlyph',
  zoom: 'mealZoomGlyph',
  more: 'moreGlyph',
}

/**
 * Writes the exact 24-grid drawings used in the camera and the meal sheet as template images, retaining their stroke widths.
 * @param assets - The generated asset catalog.
 */
export function writeCameraGlyphs(assets: string): void {
  for (const name of Object.keys(templateAssets) as IconName[]) {
    const asset = templateAssets[name]
    if (!asset) continue
    const folder = join(assets, `${asset}.imageset`)
    const paths = icons[name].elements.map((element) => {
      const stroke = `stroke-width="${element.w ?? iconStroke}"`
      switch (element.el) {
        case 'path':
          return `  <path d="${element.d}" ${stroke}/>`
        case 'circle':
          return `  <circle cx="${element.cx}" cy="${element.cy}" r="${element.r}" ${element.fill ? 'fill="black" stroke="none"' : stroke}/>`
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

/** Writes the shared icon names and the artwork available for each name on iOS. */
export function writeIconNames(folder: string): void {
  const names = Object.keys(icons) as IconName[]
  const entries = names.map((name) => {
    const template = templateAssets[name]
    const { sf } = icons[name]
    if (template)
      return `    case .${name}: .template(.${template}, system: ${JSON.stringify(sf)})`
    const kind = sf.startsWith(customSymbolPrefix)
      ? 'customSymbol'
      : 'systemSymbol'
    return `    case .${name}: .${kind}(${JSON.stringify(sf)})`
  })
  writeOut(
    join(folder, 'IconNames.swift'),
    [
      swiftHeader,
      'import SwiftUI',
      '',
      '/// Icon names and iOS artwork from packages/design (icons.ts).',
      'enum HonomeIconName: String, CaseIterable, Sendable {',
      ...names.map((name) => `  case ${name}`),
      '',
      '  enum Artwork {',
      '    case template(ImageResource, system: String)',
      '    case customSymbol(String)',
      '    case systemSymbol(String)',
      '  }',
      '',
      '  var artwork: Artwork {',
      '    switch self {',
      ...entries,
      '    }',
      '  }',
      '}',
      '',
    ].join('\n'),
  )
}
