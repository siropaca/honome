import type { Ref } from 'react'
import { View, type ViewInstance, type ViewProps } from 'react-native'
import { useTheme } from '../theme/theme'

/**
 * A stand-in for the OS Liquid Glass (the tab bar, the strip): a blurred, slightly lifted
 * translucent layer over the paper. The real glass is drawn by iOS and has no tokens
 * (patterns.md "操作の層と紙面の層"); these values only bring the web close to it.
 */
export function Glass({
  style,
  ref,
  ...rest
}: ViewProps & { readonly ref?: Ref<ViewInstance> }) {
  const { appearance } = useTheme()
  const light = appearance === 'light'
  return (
    <View
      ref={ref}
      style={[
        {
          backgroundColor: light
            ? 'rgba(252, 250, 246, 0.72)'
            : 'rgba(44, 40, 35, 0.62)',
          borderColor: light
            ? 'rgba(255, 255, 255, 0.9)'
            : 'rgba(255, 255, 255, 0.12)',
          borderWidth: 0.5,
          boxShadow: light
            ? '0 6px 24px rgba(40, 30, 10, 0.10), 0 1px 2px rgba(40, 30, 10, 0.06), inset 0 1px 0 rgba(255,255,255,0.8)'
            : '0 6px 24px rgba(0, 0, 0, 0.35), inset 0 1px 0 rgba(255,255,255,0.10)',
          // react-native-web passes this through to CSS.
          backdropFilter: 'blur(18px) saturate(1.6)',
        } as ViewProps['style'],
        style,
      ]}
      {...rest}
    />
  )
}
