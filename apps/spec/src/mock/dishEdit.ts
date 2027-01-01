import { copy } from '@honome/copy'
import type { SamplePhoto } from '@honome/fixtures'
import type { Dish } from './records.ts'

/**
 * Every photo of a dish, the first one first.
 * @param dish - The dish.
 * @returns None for a dish recorded by its name alone.
 */
export function dishPhotos(dish: Dish): readonly SamplePhoto[] {
  return dish.photo ? [dish.photo, ...(dish.morePhotos ?? [])] : []
}

/**
 * The name to record of what was typed: without the blanks around it, and nothing for the words
 * that stand where there is no name (名前なし).
 * @param typed - What was typed.
 * @returns The name, or an empty string.
 */
export function nameToKeep(typed: string | undefined): string {
  const name = typed?.trim() ?? ''
  return name === copy.dish.unnamed ? '' : name
}
