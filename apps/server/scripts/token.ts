import { email } from '@honome/api'
import { mintLocalToken } from './test-issuer.ts'

const [nonce, subject = 'local-account', address = 'local@example.com'] =
  process.argv.slice(2)
if (!nonce || !subject || !email.safeParse(address).success) {
  console.error('使い方  task server:token -- NONCE [SUBJECT] [EMAIL]')
  process.exitCode = 1
} else {
  try {
    console.log(await mintLocalToken(nonce, subject, address))
  } catch {
    console.error('手元の ID トークンを発行できませんでした。')
    process.exitCode = 1
  }
}
