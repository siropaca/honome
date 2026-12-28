import { space } from '@honome/design'
import { readRecords, updateRecords } from '../mock/records'

/** Changes the bars once scrolling has moved far enough in a single direction. */
export function moveDaysBars(y: number, pivot: { current: number }): void {
  const { daysCompact } = readRecords()
  if (y <= space.space1 || y < pivot.current - space.space6) {
    if (daysCompact) updateRecords({ daysCompact: false })
    pivot.current = y
  } else if (y > pivot.current + space.space6) {
    if (!daysCompact) updateRecords({ daysCompact: true })
    pivot.current = y
  }
}
