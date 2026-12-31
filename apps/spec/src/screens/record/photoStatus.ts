import { photo as photoRatio } from '@honome/design'
import type { SamplePhoto } from '@honome/fixtures'
import { useEffect, useState } from 'react'
import { photoAddress } from '../../components/Print'

/** Converts an sRGB channel to relative light. */
function light(channel: number): number {
  const s = channel / 255
  return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
}

/** Measures the brightness of the actual upper crop, near the clock and battery. */
function topIsLight(
  image: HTMLImageElement,
  width: number,
  height: number,
  statusHeight: number,
): boolean {
  const canvas = document.createElement('canvas')
  canvas.width = 24
  canvas.height = 4
  const ctx = canvas.getContext('2d')
  if (!ctx) return false
  const fill = Math.max(
    width / image.naturalWidth,
    height / image.naturalHeight,
  )
  const w = width / fill
  const h = height / fill
  const x = (image.naturalWidth - w) / 2
  const y = (image.naturalHeight - h) / 2
  ctx.drawImage(
    image,
    x,
    y,
    w,
    Math.min(h, statusHeight / fill),
    0,
    0,
    canvas.width,
    canvas.height,
  )
  const { data } = ctx.getImageData(0, 0, canvas.width, canvas.height)
  let count = 0
  let luminance = 0
  for (let i = 0; i < data.length; i += 4) {
    const column = (i / 4) % canvas.width
    if (column > 6 && column < 17) continue
    luminance +=
      0.2126 * light(data[i] ?? 0) +
      0.7152 * light(data[i + 1] ?? 0) +
      0.0722 * light(data[i + 2] ?? 0)
    count++
  }
  // At this crossover black has at least as much contrast as white.
  return luminance / count >= 0.18
}

/** Chooses the status ink from the crop drawn on the card. */
export function usePhotoStatus(
  sample: SamplePhoto | undefined,
  width: number,
  height: number,
  statusHeight: number,
  ratio = photoRatio.photoCapture,
): 'darkContent' | 'lightContent' {
  const uri = sample && photoAddress(sample, 'whole', ratio)
  const [loaded, setLoaded] = useState<HTMLImageElement | null>(null)
  useEffect(() => {
    if (!uri || typeof document === 'undefined') return
    const image = new window.Image()
    image.crossOrigin = 'anonymous'
    image.onload = () => setLoaded(image)
    image.src = uri
    return () => {
      image.onload = null
    }
  }, [uri])
  if (!loaded || loaded.src !== uri || width <= 0 || height <= 0) {
    return sample?.key === 'toast' ? 'darkContent' : 'lightContent'
  }
  try {
    return topIsLight(loaded, width, height, statusHeight)
      ? 'darkContent'
      : 'lightContent'
  } catch {
    return sample?.key === 'toast' ? 'darkContent' : 'lightContent'
  }
}
