import { useEffect } from 'react'
import {
  clearSignedInNotice,
  holdSignedInNotice,
} from '../../../../mock/session'
import { TabHomeScreen } from '../../../../screens/TabHomeScreen'

/**
 * 日々 just after signing in, the toast saying which account was signed in with, held still for
 * the pattern (signing in through ようこそ shows it for a beat).
 */
export default function DaysSignedInRoute() {
  useEffect(() => {
    holdSignedInNotice()
    return clearSignedInNotice
  }, [])
  return <TabHomeScreen tab="days" />
}
