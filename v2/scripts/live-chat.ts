/**
 * Sends three test messages to one disposable Bot through a built HQ app.
 * Replaces the ad-hoc output/live.mjs. Every identity is required, and the run
 * refuses to start without the owner's approval for that exact conversation.
 *
 * npm run test:live-chat -- --app /path/HQ.app --gateway '' --install ID \
 *   --profile ID --name NAME --session ID --owner-approved ID_OF_THAT_SESSION
 */
import { mkdtemp, realpath, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { basename, join, resolve } from 'node:path'
import { parseArgs } from 'node:util'
import { checkLiveChat, checkTarget, launchLive, LiveStop } from './live-guard'

const option = { type: 'string' } as const
const { values } = parseArgs({ options: {
  app: option, gateway: option, install: option, profile: option, name: option, session: option, 'owner-approved': option,
} })
try {
  const target = {
    gateway: values.gateway as string, install: values.install ?? '', profile: values.profile ?? '',
    name: values.name ?? '', session: values.session ?? '',
  }
  checkTarget(target)
  if (!values.app) throw new LiveStop('Name the app to test.')
  if (values['owner-approved'] !== target.session) throw new LiveStop('The owner has not approved a live run in this conversation.')
  const bundle = resolve(values.app)
  // Kept after the run, so a failure can be examined.
  const data = await realpath(await mkdtemp(join(tmpdir(), 'hq-live-')))
  await writeFile(join(data, 'migration-reviewed'), '')
  const env = { ...process.env } as Record<string, string>
  delete env.ELECTRON_RUN_AS_NODE
  delete env.HERMES_HOME
  const report = await checkLiveChat(() => launchLive({
    executablePath: join(bundle, 'Contents/MacOS', basename(bundle, '.app')),
    args: ['--use-mock-keychain', '--user-data-dir=' + data], env, timeout: 40000,
  }, target))
  console.log('Live chat check passed.', JSON.stringify(report), 'Kept:', data)
} catch (error) {
  console.error('STOPPED:', error instanceof Error ? error.message : error)
  process.exitCode = error instanceof LiveStop ? 3 : 1
}
