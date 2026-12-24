import { DefaultTheme, Stack, ThemeProvider } from 'expo-router'
import { OverlayHost } from '../../components/Overlay'
import { DeviceStage } from '../../frame/DeviceStage'
import { PermissionAlert } from '../../frame/PermissionAlert'
import { PrintFlight } from '../../shell/PrintFlight'

/**
 * The router's theme with clear grounds: the paper (and its grain) is the device screen's, so
 * the router's screens and cards must not paint their own gray over it.
 */
const clearGrounds = {
  ...DefaultTheme,
  colors: {
    ...DefaultTheme.colors,
    background: 'transparent',
    card: 'transparent',
  },
}

/**
 * The app, on a device's screen: the tabs and the screens that cover them (ようこそ, and later
 * the camera), the shot flying to the strip as it is kept, and over everything the layer for the
 * sheets and the OS's alerts.
 */
export default function AppLayout() {
  return (
    <DeviceStage>
      <ThemeProvider value={clearGrounds}>
        <Stack
          screenOptions={{
            headerShown: false,
            contentStyle: { backgroundColor: 'transparent' },
          }}
        />
        <PrintFlight />
        <PermissionAlert />
        <OverlayHost />
      </ThemeProvider>
    </DeviceStage>
  )
}
