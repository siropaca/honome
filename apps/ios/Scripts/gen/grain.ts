/**
 * The paper's grain (紙の肌理) as PNG tiles, computed in Node so every Mac writes the same
 * bytes without a drawing tool. feTurbulence follows the reference code of the SVG 1.1
 * specification (15.15 Filter primitive 'feTurbulence'), with stitched tiles; then
 * feColorMatrix saturate 0 and the linear feComponentTransfer that stretches the gray around
 * its middle, all in sRGB. Pixel sampling matches Chromium's SVG filter at 2x and 3x.
 */

import { join } from 'node:path'
import { paperGrain } from '@honome/design'
import { writeOut } from './output.ts'
import { grayPng } from './png.ts'
import { contentsJson } from './xcode-json.ts'

const BSize = 0x100
const BM = 0xff
const PerlinN = 0x1000
const RandM = 2147483647
const RandA = 16807
const RandQ = 127773
const RandR = 2836

/**
 * Clamps the seed into the range of the generator (setup_seed).
 * @param seed - The seed attribute.
 * @returns The first state of the generator.
 */
function setupSeed(seed: number): number {
  let s = Math.trunc(seed)
  if (s <= 0) s = -(s % (RandM - 1)) + 1
  if (s > RandM - 1) s = RandM - 1
  return s
}

/**
 * The next state of the generator (random): Park and Miller's minimal standard.
 * @param seed - The state.
 * @returns The next state.
 */
function random(seed: number): number {
  let r = RandA * (seed % RandQ) - RandR * Math.trunc(seed / RandQ)
  if (r <= 0) r += RandM
  return r
}

/** The lattice and gradients of the noise (init). */
interface Lattice {
  readonly selector: Int32Array
  /** Per color channel, x and y of each gradient, one after the other. */
  readonly gradient: readonly Float64Array[]
}

/**
 * Builds the lattice and gradients from the seed (init).
 * @param seed - The seed attribute.
 * @returns The lattice.
 */
function init(seed: number): Lattice {
  let s = setupSeed(seed)
  const size = BSize + BSize + 2
  const selector = new Int32Array(size)
  const gradient = [0, 1, 2, 3].map(() => new Float64Array(size * 2))
  let i = 0
  for (let k = 0; k < 4; k++) {
    const g = gradient[k] as Float64Array
    for (i = 0; i < BSize; i++) {
      selector[i] = i
      for (let j = 0; j < 2; j++) {
        s = random(s)
        g[i * 2 + j] = ((s % (BSize + BSize)) - BSize) / BSize
      }
      const gx = g[i * 2] as number
      const gy = g[i * 2 + 1] as number
      const len = Math.sqrt(gx * gx + gy * gy)
      g[i * 2] = gx / len
      g[i * 2 + 1] = gy / len
    }
  }
  while (--i) {
    const k = selector[i] as number
    s = random(s)
    const j = s % BSize
    selector[i] = selector[j] as number
    selector[j] = k
  }
  for (i = 0; i < BSize + 2; i++) {
    selector[BSize + i] = selector[i] as number
    for (const g of gradient) {
      g[(BSize + i) * 2] = g[i * 2] as number
      g[(BSize + i) * 2 + 1] = g[i * 2 + 1] as number
    }
  }
  return { selector, gradient }
}

/** Where the stitched lattice wraps (StitchInfo). */
interface Stitch {
  width: number
  height: number
  wrapX: number
  wrapY: number
}

/**
 * The smooth step of the noise (s_curve).
 * @param t - From 0 to 1.
 * @returns The eased value.
 */
function sCurve(t: number): number {
  return t * t * (3 - 2 * t)
}

/**
 * Interpolates between two values (lerp).
 * @param t - From 0 to 1.
 * @param a - At 0.
 * @param b - At 1.
 * @returns The value between.
 */
function lerp(t: number, a: number, b: number): number {
  return a + t * (b - a)
}

/**
 * Gradient noise at one point, for one channel (noise2).
 * @param lattice - The lattice.
 * @param channel - The color channel, 0 to 3.
 * @param vx - x, scaled by the frequency.
 * @param vy - y, scaled by the frequency.
 * @param stitch - Where to wrap, when stitching.
 * @returns The noise.
 */
function noise2(
  lattice: Lattice,
  channel: number,
  vx: number,
  vy: number,
  stitch: Stitch,
): number {
  const sel = lattice.selector
  const g = lattice.gradient[channel] as Float64Array
  let t = vx + PerlinN
  let bx0 = Math.trunc(t) & BM
  let bx1 = (bx0 + 1) & BM
  const rx0 = t - Math.trunc(t)
  const rx1 = rx0 - 1
  t = vy + PerlinN
  let by0 = Math.trunc(t) & BM
  let by1 = (by0 + 1) & BM
  const ry0 = t - Math.trunc(t)
  const ry1 = ry0 - 1
  if (bx0 >= stitch.wrapX) bx0 -= stitch.width
  if (bx1 >= stitch.wrapX) bx1 -= stitch.width
  if (by0 >= stitch.wrapY) by0 -= stitch.height
  if (by1 >= stitch.wrapY) by1 -= stitch.height
  bx0 &= BM
  bx1 &= BM
  by0 &= BM
  by1 &= BM
  const i = sel[bx0] as number
  const j = sel[bx1] as number
  const b00 = sel[i + by0] as number
  const b10 = sel[j + by0] as number
  const b01 = sel[i + by1] as number
  const b11 = sel[j + by1] as number
  const sx = sCurve(rx0)
  const sy = sCurve(ry0)
  const dot = (b: number, rx: number, ry: number) =>
    rx * (g[b * 2] as number) + ry * (g[b * 2 + 1] as number)
  const a = lerp(sx, dot(b00, rx0, ry0), dot(b10, rx1, ry0))
  const b = lerp(sx, dot(b01, rx0, ry1), dot(b11, rx1, ry1))
  return lerp(sy, a, b)
}

/**
 * Fractal noise summed over the octaves at one point, stitched to a tile at the origin
 * (turbulence, with bFractalSum and bDoStitching).
 * @param lattice - The lattice.
 * @param channel - The color channel, 0 to 3.
 * @param x - x in user space.
 * @param y - y in user space.
 * @param tile - The side of the tile.
 * @returns The sum, about -1 to 1.
 */
function fractalNoise(
  lattice: Lattice,
  channel: number,
  x: number,
  y: number,
  tile: number,
): number {
  let freqX: number = paperGrain.baseFrequency
  let freqY: number = paperGrain.baseFrequency
  // Frequencies are moved so a whole number of lattice cells fits the tile.
  const fit = (freq: number) => {
    if (freq === 0) return freq
    const lo = Math.floor(tile * freq) / tile
    const hi = Math.ceil(tile * freq) / tile
    return freq / lo < hi / freq ? lo : hi
  }
  freqX = fit(freqX)
  freqY = fit(freqY)
  const stitch: Stitch = {
    width: Math.trunc(tile * freqX + 0.5),
    height: Math.trunc(tile * freqY + 0.5),
    wrapX: 0,
    wrapY: 0,
  }
  stitch.wrapX = Math.trunc(0 * freqX + PerlinN + stitch.width)
  stitch.wrapY = Math.trunc(0 * freqY + PerlinN + stitch.height)
  let sum = 0
  let vx = x * freqX
  let vy = y * freqY
  let ratio = 1
  for (let octave = 0; octave < paperGrain.numOctaves; octave++) {
    sum += noise2(lattice, channel, vx, vy, stitch) / ratio
    vx *= 2
    vy *= 2
    ratio *= 2
    stitch.width *= 2
    stitch.wrapX = 2 * stitch.wrapX - PerlinN
    stitch.height *= 2
    stitch.wrapY = 2 * stitch.wrapY - PerlinN
  }
  return sum
}

/**
 * Clamps to 0..1, as each filter primitive does with its result.
 * @param v - The value.
 * @returns The clamped value.
 */
function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v))
}

/**
 * Computes one tile of the grain at a pixel density.
 * @param scale - Pixels per point (2 or 3).
 * @returns The gray pixels and the side in pixels.
 */
export function grainTile(scale: number): { side: number; pixels: Uint8Array } {
  const tile = paperGrain.tileSize
  const side = tile * scale
  const lattice = init(paperGrain.seed)
  const slope = paperGrain.contrast
  const intercept = (1 - slope) / 2
  const pixels = new Uint8Array(side * side)
  for (let py = 0; py < side; py++) {
    for (let px = 0; px < side; px++) {
      // The noise is taken where the browser takes it for the mock: at the centre of each
      // pixel, moved by half a point (Skia's turbulence keeps WebKit's origin of 1). The tile
      // then matches the mock's at the same density, to within a few levels of gray.
      const x = (px + 0.5) / scale + 0.5
      const y = (py + 0.5) / scale + 0.5
      const [r, g, b] = [0, 1, 2].map((ch) =>
        clamp01((fractalNoise(lattice, ch, x, y, tile) + 1) / 2),
      ) as [number, number, number]
      // feColorMatrix saturate 0: every channel becomes the same gray.
      const gray = clamp01(0.213 * r + 0.715 * g + 0.072 * b)
      // feComponentTransfer: stretched around the middle gray.
      const out = clamp01(slope * gray + intercept)
      pixels[py * side + px] = Math.round(out * 255)
    }
  }
  return { side, pixels }
}

/** The asset name of the grain tile. Xcode names it `.paperGrain` in Swift. */
export const grainAsset = 'paperGrain'

/**
 * Writes the grain tile at @2x and @3x into an asset catalog.
 * @param catalog - The asset catalog folder.
 */
export function writeGrain(catalog: string): void {
  const folder = join(catalog, `${grainAsset}.imageset`)
  const images: Array<{ filename?: string; idiom: string; scale: string }> = [
    { idiom: 'universal', scale: '1x' },
  ]
  for (const scale of [2, 3]) {
    const { side, pixels } = grainTile(scale)
    const filename = `${grainAsset}@${scale}x.png`
    writeOut(join(folder, filename), grayPng(side, side, pixels))
    images.push({ filename, idiom: 'universal', scale: `${scale}x` })
  }
  writeOut(join(folder, 'Contents.json'), contentsJson({ images }))
}
