import { useEffect, useRef } from 'react'
import { View } from 'react-native'
import { sampleDay } from '../../mock/welcome'
import { stillFilm } from './film'
import { coverFit, filmGrade, filmGround } from './filmLayout'
import type { FilmStillProps } from './filmProps'

/**
 * How much of the still's height the ink takes over at its foot, when it fades into it: as
 * long on a short still as on a tall one, for its size, so a short one is not mostly shade.
 */
const fadeShare = 0.3

/**
 * A still of the sample's film on the web (the larger text sizes): one moment, held at the frame
 * of its record, cut to its box with the moment in the middle (the honey meeting the butter, the
 * tea spreading, the bowl coming down). Decoration: the record under it is what is read out.
 */
export function FilmStill({
  moment: index,
  width,
  height,
  fade,
  noFilm,
}: FilmStillProps) {
  const video = useRef<HTMLVideoElement>(null)
  const moment = sampleDay[index]
  const at = stillFilm(index)
  useEffect(() => {
    const v = video.current
    if (!v) return
    /** Holds the film at the still's frame. */
    function hold(): void {
      if (v && v.readyState >= 1 && Math.abs(v.currentTime - at) > 0.03)
        v.currentTime = at
    }
    hold()
    v.addEventListener('loadedmetadata', hold)
    return () => v.removeEventListener('loadedmetadata', hold)
  }, [at])
  if (!moment) return null
  const fit = coverFit(moment.focus, width, height)
  return (
    <View
      aria-hidden
      style={{
        width,
        height,
        overflow: 'hidden',
        backgroundColor: filmGround,
      }}
    >
      <video
        ref={video}
        muted
        playsInline
        disableRemotePlayback
        preload="metadata"
        poster={moment.poster}
        src={noFilm ? undefined : moment.video}
        style={{
          position: 'absolute',
          left: fit.x,
          top: fit.y,
          width: fit.w,
          height: fit.h,
          maxWidth: 'none',
          objectFit: 'fill',
          filter: filmGrade(moment),
        }}
      />
      {fade ? (
        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            height: Math.round(height * fadeShare),
            background:
              'linear-gradient(to bottom, rgba(22, 19, 15, 0), rgba(22, 19, 15, .55) 55%, rgba(22, 19, 15, 1))',
          }}
        />
      ) : null}
    </View>
  )
}
