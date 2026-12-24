/**
 * Words the OS and Google show over the app (the sign-in alert, Google's page), for the mock's
 * stand-ins only. They are not the app's words (@honome/copy): iOS and Google write them, in
 * their own way (iOS says サインイン where the app says ログイン). Written as iOS 27 and Google's
 * account chooser show them in Japanese.
 */
export const osWords = {
  /** The alert iOS raises before an app opens a sign-in page (ASWebAuthenticationSession). */
  signInAlert: {
    title: '“HONOME”がサインインのために“google.com”を使用しようとしています',
    message:
      'これにより、App と Web サイトがあなたに関する情報を共有することを許可します。',
    cancel: 'キャンセル',
    continue: '続ける',
  },
  /** The questions iOS asks before the camera, the position and カメラロール are first used. */
  permission: {
    camera: '“HONOME”がカメラへのアクセスを求めています',
    location: '“HONOME”に位置情報の使用を許可しますか？',
    photos: '“HONOME”が写真への追加を求めています',
    allow: '許可',
    deny: '許可しない',
    once: '1度だけ許可',
    whileUsing: 'アプリの使用中は許可',
  },
  /** The browser sheet the sign-in page opens in. */
  browser: {
    cancel: 'キャンセル',
    host: 'accounts.google.com',
  },
  /**
   * The words of iOS's Sign in with Apple button (SignInWithAppleButton, the "continue" title),
   * written by the OS in the device's language. Japanese as Apple's own button shows it
   * (appleid.cdn-apple.com/appleauth/static/jsapi/appleid/1/ja_JP/appleid.auth.js, "continue").
   */
  appleButton: {
    continue: 'Appleで続ける',
  },
  /** Google's account chooser. */
  google: {
    brand: 'Google でログイン',
    title: 'アカウントの選択',
    to: '「HONOME」に移動',
    other: '別のアカウントを使用',
    share:
      '続行するには、Google があなたのメールアドレスを HONOME と共有します。',
    help: 'ヘルプ',
    privacy: 'プライバシー',
    terms: '規約',
  },
} as const
