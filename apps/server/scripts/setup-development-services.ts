import * as z from 'zod'

export type RunTool = (
  tool: 'git' | 'gh' | 'wrangler',
  args: string[],
  input?: string,
) => string
export const wranglerProfile = 'honome-dev'
const resourceId = z.string().regex(/^[a-f0-9]{32}$/)
const account = z.object({ id: resourceId, name: z.string().min(1) })
const environment = 'development'
const branchPolicy = z.object({
  id: z.int().positive(),
  name: z.string(),
  type: z.enum(['branch', 'tag']),
})
const envPolicy = z.object({
  protected_branches: z.boolean(),
  custom_branch_policies: z.boolean(),
})

/** Checks that local origin and the authenticated GitHub repository agree. */
export function checkRepository(run: RunTool): string {
  const origin = run('git', ['remote', 'get-url', 'origin']).trim()
  const match =
    /^(?:https:\/\/github\.com\/|git@github\.com:|ssh:\/\/git@github\.com\/)([a-z0-9-]+\/honome)(?:\.git)?$/i.exec(
      origin,
    )
  if (!match) throw new Error('Unexpected origin')
  const repo = match[1]
  run('gh', ['auth', 'status', '--hostname', 'github.com'])
  const info = z
    .object({
      nameWithOwner: z.string(),
      viewerPermission: z.literal('ADMIN'),
      isFork: z.literal(false),
      defaultBranchRef: z.object({ name: z.literal('main') }),
    })
    .parse(
      JSON.parse(
        run('gh', [
          'repo',
          'view',
          repo,
          '--json',
          'nameWithOwner,viewerPermission,isFork,defaultBranchRef',
        ]),
      ),
    )
  if (info.nameWithOwner.toLowerCase() !== repo.toLowerCase())
    throw new Error('Repository does not match origin')
  return repo
}

/** Reads the account list using the profile selected in the child environment. */
export function wranglerAccounts(run: RunTool) {
  return z
    .object({
      loggedIn: z.literal(true),
      authType: z.literal('OAuth Token'),
      accounts: z.array(account),
    })
    .parse(JSON.parse(run('wrangler', ['whoami', '--json']))).accounts
}

/** Takes only the named profile's OAuth token via a captured pipe. */
export function wranglerToken(run: RunTool): string {
  return z
    .object({ type: z.literal('oauth'), token: z.string().min(1) })
    .parse(
      JSON.parse(
        run('wrangler', [
          'auth',
          'token',
          '--json',
          '--profile',
          wranglerProfile,
        ]),
      ),
    ).token
}

/** Calls the fixed Cloudflare API with credentials in the HTTPS request only. */
export function cloudflare(
  fetcher: typeof fetch,
  token: string,
  accountId: string,
) {
  return async (path: string, method = 'GET', body?: object) => {
    const response = await fetcher(
      `https://api.cloudflare.com/client/v4/accounts/${accountId}${path}`,
      {
        method,
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/json',
        },
        ...(body ? { body: JSON.stringify(body) } : {}),
        redirect: 'error',
        signal: AbortSignal.timeout(30_000),
      },
    )
    if (!response.ok) throw new Error('Cloudflare request failed')
    return z
      .object({
        success: z.literal(true),
        result: z.unknown(),
        result_info: z
          .object({ total_count: z.int().nonnegative().optional() })
          .optional(),
      })
      .parse(await response.json())
  }
}

const hyperdrive = z.object({
  id: resourceId,
  name: z.string(),
  integration: z.unknown().optional(),
})

/** Creates or updates one non-integrated Hyperdrive and checks the returned configuration. */
export async function configureHyperdrive(
  call: ReturnType<typeof cloudflare>,
  name: string,
  url: URL,
) {
  const path = '/hyperdrive/configs'
  const matches: z.infer<typeof hyperdrive>[] = []
  const perPage = 100
  for (let page = 1; ; page++) {
    const { result, result_info } = await call(
      `${path}?per_page=${perPage}&page=${page}`,
    )
    const entries = z.array(hyperdrive).parse(result)
    matches.push(...entries.filter((entry) => entry.name === name))
    if (
      entries.length < perPage ||
      (result_info?.total_count !== undefined &&
        page * perPage >= result_info.total_count)
    )
      break
    if (page >= 100) throw new Error('Hyperdrive list did not finish')
  }
  if (matches.length > 1 || matches[0]?.integration)
    throw new Error('Ambiguous Hyperdrive')
  const existing = matches[0]
  const origin = {
    database: 'postgres',
    scheme: 'postgres',
    host: url.hostname,
    port: 5432,
    user: decodeURIComponent(url.username),
    password: decodeURIComponent(url.password),
  }
  const { result } = await call(
    existing ? `${path}/${existing.id}` : path,
    existing ? 'PUT' : 'POST',
    {
      name,
      origin,
      caching: { disabled: true },
    },
  )
  const configured = hyperdrive
    .extend({
      caching: z.object({ disabled: z.literal(true) }),
      origin: z.object({
        host: z.string(),
        user: z.string(),
        database: z.string(),
        port: z.literal(5432),
      }),
    })
    .parse(result)
  if (
    configured.name !== name ||
    (existing && configured.id !== existing.id) ||
    configured.origin.host !== origin.host ||
    configured.origin.user !== origin.user ||
    configured.origin.database !== origin.database
  )
    throw new Error('Hyperdrive did not return the requested configuration')
  return configured.id
}

/** Restricts and re-reads the environment before passing it to the secret writer. */
export function restrictDevelopment(run: RunTool, repo: string): void {
  const parent = `repos/${repo}/environments`
  const path = `${parent}/${environment}`
  /** Reads a GitHub endpoint while keeping request bodies in stdin. */
  function api(
    endpoint: string,
    method = 'GET',
    body?: object,
    paginated = false,
  ) {
    return run(
      'gh',
      [
        'api',
        endpoint,
        '--method',
        method,
        '--hostname',
        'github.com',
        ...(body ? ['--input', '-'] : []),
        ...(paginated ? ['--paginate', '--slurp'] : []),
      ],
      body && JSON.stringify(body),
    )
  }
  const settings = z.object({
    deployment_branch_policy: envPolicy.nullable(),
    protection_rules: z
      .array(
        z.object({
          type: z.string(),
          wait_timer: z.int().optional(),
          prevent_self_review: z.boolean().optional(),
          reviewers: z
            .array(
              z.object({
                type: z.enum(['User', 'Team']),
                reviewer: z.object({ id: z.int() }),
              }),
            )
            .optional(),
        }),
      )
      .default([]),
  })
  /** Reads the active mode and any review protections on the environment. */
  const current = () => settings.parse(JSON.parse(api(path)))
  /** Reads all branch and tag rules, including later pages. */
  const rules = () =>
    z
      .array(
        z.object({
          branch_policies: z.array(branchPolicy),
        }),
      )
      .parse(
        JSON.parse(
          api(
            `${path}/deployment-branch-policies?per_page=100`,
            'GET',
            undefined,
            true,
          ),
        ),
      )
      .flatMap(({ branch_policies }) => branch_policies)
  const environments = z
    .array(
      z.object({
        environments: z.array(z.object({ name: z.string() })),
      }),
    )
    .parse(JSON.parse(api(`${parent}?per_page=100`, 'GET', undefined, true)))
  const existing = environments.some((page) =>
    page.environments.some(({ name }) => name.toLowerCase() === environment),
  )
    ? current()
    : undefined
  if (
    !existing?.deployment_branch_policy?.custom_branch_policies ||
    existing.deployment_branch_policy.protected_branches
  ) {
    const wait = existing?.protection_rules.find(
      ({ type }) => type === 'wait_timer',
    )
    const review = existing?.protection_rules.find(
      ({ type }) => type === 'required_reviewers',
    )
    api(path, 'PUT', {
      ...(wait ? { wait_timer: wait.wait_timer } : {}),
      ...(review
        ? {
            prevent_self_review: review.prevent_self_review,
            reviewers: review.reviewers?.map(({ type, reviewer }) => ({
              type,
              id: reviewer.id,
            })),
          }
        : {}),
      deployment_branch_policy: {
        protected_branches: false,
        custom_branch_policies: true,
      },
    })
  }
  const oldRules = rules()
  /** Matches the exact deployment branch, excluding tags named main. */
  const mainBranch = ({ name, type }: z.infer<typeof branchPolicy>) =>
    name === 'main' && type === 'branch'
  for (const rule of oldRules.filter((item) => !mainBranch(item))) {
    api(`${path}/deployment-branch-policies/${rule.id}`, 'DELETE')
  }
  if (!oldRules.some(mainBranch))
    api(`${path}/deployment-branch-policies`, 'POST', {
      name: 'main',
      type: 'branch',
    })
  const policy = current().deployment_branch_policy
  const verified = rules()
  if (
    !policy?.custom_branch_policies ||
    policy.protected_branches ||
    verified.length !== 1 ||
    !mainBranch(verified[0])
  )
    throw new Error('Development branch restriction was not verified')
}

/** Sends GitHub environment values through stdin, with no repository-level writes. */
export function writeDevelopment(
  run: RunTool,
  repo: string,
  secrets: Record<string, string>,
  variables: Record<string, string>,
) {
  for (const [name, value] of Object.entries(secrets))
    run(
      'gh',
      ['secret', 'set', name, '--env', environment, '--repo', repo],
      value,
    )
  for (const [name, value] of Object.entries(variables))
    run(
      'gh',
      ['variable', 'set', name, '--env', environment, '--repo', repo],
      value,
    )
}
