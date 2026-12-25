import assert from 'node:assert/strict'
import Module, { createRequire } from 'node:module'
import test from 'node:test'
import {
  approveWithPolkit,
  LinuxApprovalError,
  polkitPrograms,
  polkitScope,
  type PolkitRun,
  type PolkitRunOptions,
} from '../electron/linuxApproval'

const programs = { pkexec: '/usr/bin/pkexec', harmless: '/usr/bin/true' }

test('Linux polkit approval runs a fixed absolute harm-free binary without a shell or user text', async () => {
  const calls: { file: string; args: readonly string[]; options: PolkitRunOptions }[] = []
  let finish!: Parameters<PolkitRun>[3]
  const run: PolkitRun = (file, args, options, done) => {
    calls.push({ file, args, options })
    finish = done
  }
  const pending = approveWithPolkit('reveal', run, { programs, timeout: 5000 })
  assert.equal(calls.length, 1)
  assert.equal(calls[0].file, '/usr/bin/pkexec')
  assert.deepEqual(calls[0].args, ['--disable-internal-agent', '/usr/bin/true'])
  assert.equal(calls[0].options.timeout, 5000)
  assert.equal(calls[0].options.killSignal, 'SIGKILL')
  assert.deepEqual(calls[0].options.env, { PATH: '/usr/bin:/bin' })
  assert.ok(calls[0].args.every((arg) => arg.startsWith('--') || arg.startsWith('/')))
  assert.equal(calls[0].args.some((arg) => /reveal|vault|password/i.test(arg)), false)
  finish(null)
  await pending
})

test('Linux polkit approval denies cancel, refusal, missing agent, missing binary, signals and other exits', async () => {
  for (const scope of ['reveal', 'vault'] as const) {
    assert.equal(polkitScope(scope), true)
  }
  for (const scope of ['terminal', 'deviceAccess', 'phone', 'management', 'gatewayEdit']) {
    assert.equal(polkitScope(scope), false)
  }

  await assert.rejects(approveWithPolkit('reveal', (_file, _args, _options, done) => done({ code: 126 }), { programs }), (error: unknown) => {
    assert.ok(error instanceof LinuxApprovalError)
    assert.equal(error.outcome, 'cancelled')
    return true
  })

  for (const failure of [
    { code: 127 },
    { code: 'ENOENT' },
    { code: 'EACCES' },
    { code: 1 },
    { code: null, signal: 'SIGKILL', killed: true },
    { code: null, signal: null },
  ]) {
    await assert.rejects(
      approveWithPolkit('vault', (_file, _args, _options, done) => done(failure), { programs }),
      (error: unknown) => {
        assert.ok(error instanceof LinuxApprovalError)
        assert.equal(error.outcome, 'unavailable')
        return true
      },
    )
  }
})

test('Linux polkit approval denies when the runner throws or times out', async () => {
  await assert.rejects(
    approveWithPolkit('reveal', () => {
      throw Error('spawn failed')
    }, { programs }),
    (error: unknown) => error instanceof LinuxApprovalError && error.outcome === 'unavailable',
  )

  const starting = Date.now()
  await assert.rejects(
    approveWithPolkit('reveal', () => {}, { programs, timeout: 30 }),
    (error: unknown) => error instanceof LinuxApprovalError && error.outcome === 'unavailable',
  )
  assert.ok(Date.now() - starting >= 20, 'must wait for the timeout before refusing')
})

test('Linux polkit programs are absolute and fall back only to fixed paths', () => {
  assert.deepEqual(polkitPrograms(() => true), { pkexec: '/usr/bin/pkexec', harmless: '/usr/bin/true' })
  assert.deepEqual(polkitPrograms((path) => path === '/bin/pkexec' || path === '/usr/bin/true'), {
    pkexec: '/bin/pkexec',
    harmless: '/usr/bin/true',
  })
  assert.deepEqual(polkitPrograms(() => false), { pkexec: '/usr/bin/pkexec', harmless: '/usr/bin/true' })
  for (const value of Object.values(programs)) assert.match(value, /^\//)
})

test('Linux reveal and vault require the system prompt, never the one-click dialog', async () => {
  const previous = process.platform
  const loader = Module as unknown as {
    _load: (request: string, parent: unknown, isMain: boolean) => unknown
  }
  const original = loader._load
  let dialogs = 0
  let approved = 0
  let touchPrompts = 0
  const win = {
    isDestroyed: () => false,
    isVisible: () => true,
    isFocused: () => true,
    isMaximized: () => false,
  }
  loader._load = (request, parent, isMain) => {
    if (request === 'electron') {
      return {
        app: { isPackaged: false },
        BrowserWindow: { getFocusedWindow: () => win, getAllWindows: () => [win] },
        dialog: {
          showMessageBoxSync: () => {
            dialogs++
            return 1
          },
        },
        systemPreferences: {
          canPromptTouchID: () => true,
          promptTouchID: async () => {
            touchPrompts++
          },
        },
      }
    }
    return original(request, parent, isMain)
  }
  Object.defineProperty(process, 'platform', { value: 'linux', configurable: true })
  try {
    const req = createRequire(import.meta.url)
    const { approveDevice } = req('../electron/deviceApproval') as typeof import('../electron/deviceApproval')

    await approveDevice('reveal', (_file, _args, _options, done) => {
      approved++
      done(null)
    })
    await approveDevice('vault', (_file, _args, _options, done) => {
      approved++
      done(null)
    })
    assert.equal(approved, 2)
    assert.equal(dialogs, 0)
    assert.equal(touchPrompts, 0)

    await assert.rejects(
      approveDevice('reveal', (_file, _args, _options, done) => done({ code: 126 })),
      /Device approval cancelled/,
    )
    await assert.rejects(
      approveDevice('vault', (_file, _args, _options, done) => done({ code: 127 })),
      /Unlock isn/,
    )
    assert.equal(approved, 2)
    assert.equal(dialogs, 0)
    assert.equal(touchPrompts, 0)

    // Other scopes still use the explicit Linux confirmation dialog.
    await approveDevice('management')
    assert.equal(dialogs, 1)
  } finally {
    loader._load = original
    Object.defineProperty(process, 'platform', { value: previous, configurable: true })
  }
})
