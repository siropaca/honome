/** Marks the words that end where the clock, or the row of buttons, begins. */
export const underClockWords = { dataSet: { underClock: 'words' } } as object

/** How softly the words end there. */
const clockFade = 12

/**
 * Ends the marked words of a page where the clock, or the row of buttons, begins: words under words
 * cannot be read.
 * @param page - The page.
 * @param clock - Where that is, from the page's top, or 0 for nowhere.
 */
export function fadeWords(page: HTMLElement | null, clock: number): void {
  if (!page) return
  const top = page.getBoundingClientRect().top + clock
  for (const words of page.querySelectorAll<HTMLElement>(
    '[data-under-clock]',
  )) {
    const end = top - words.getBoundingClientRect().top
    words.style.maskImage =
      clock > 0 && end > 0
        ? `linear-gradient(to bottom, transparent ${end - clockFade}px, black ${end}px)`
        : ''
  }
}
