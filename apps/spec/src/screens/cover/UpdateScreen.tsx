import { copy } from '@honome/copy'
import { mockVersion } from '@honome/fixtures'
import { useLocalSearchParams, useRouter } from 'expo-router'
import { View } from 'react-native'
import { PrimaryButton } from '../../components/Buttons'
import { Text } from '../../components/Text'
import { resumeAfterUpdate } from '../../mock/sync'
import { CoverMessage, CoverPage, closeCover } from './CoverPage'

/** Each look of the update screen, named as its path (/update/<state>). */
export const updateStates = ['default', 'direct'] as const

/** One look of the update screen: a build from the App Store, or one installed directly. */
export type UpdateState = (typeof updateStates)[number]

/**
 * Whether a string names a look of the update screen.
 * @param value - A path segment.
 * @returns True when it is one of updateStates.
 */
export function isUpdateState(value: string): value is UpdateState {
  return (updateStates as readonly string[]).includes(value)
}

/** The build's version, for asking about it, in the words of the iPhone (バージョン). */
function Version() {
  return (
    <View style={{ gap: 2 }}>
      <Text variant="footnote" color="inkSecondary">
        {copy.update.current}
      </Text>
      <Text variant="body" style={{ fontVariant: ['tabular-nums'] }}>
        {mockVersion}
      </Text>
    </View>
  )
}

/**
 * アップデートしてください: shown in place of everything when the build is older than the least
 * one HONOME's server takes (tech/README.md "遠隔の切り替え"). It cannot be closed, and says
 * the records are still there. A build from the App Store gets 「App Store でアップデート」,
 * with its version by the button. A build installed directly from a Mac has no page to open, so
 * its body says the way to the new one, with the version at the foot; when builds go out by
 * TestFlight, a button opening TestFlight takes its place (spec, not built yet).
 */
export function UpdateScreen({ initial }: { readonly initial: UpdateState }) {
  const router = useRouter()
  const { sync } = useLocalSearchParams<{ sync?: string }>()
  const canClose = sync === '1'
  const onClose = canClose ? () => closeCover(router) : undefined

  /** Stands in for completing the update and returning to the records. */
  function update(): void {
    resumeAfterUpdate()
    closeCover(router)
  }

  if (initial === 'direct')
    return (
      <CoverPage
        message={
          <CoverMessage title={copy.update.title} body={copy.update.direct} />
        }
        near={<Version />}
      />
    )
  return (
    <CoverPage
      onClose={onClose}
      message={
        <CoverMessage title={copy.update.title} body={copy.update.body} />
      }
      near={<Version />}
      buttons={
        <PrimaryButton
          label={copy.update.appStore}
          onPress={canClose ? update : undefined}
        />
      }
    />
  )
}
