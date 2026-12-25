import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import {
  LINUX_DESKTOP_FILE,
  LINUX_DESKTOP_NAME,
  focusLinuxWindow,
  linkArgumentFromArgs,
  registerLinuxProtocolClient,
} from '../electron/linuxIntegration'
import { alertFailureDetail } from '../electron/alertCopy'

test('deep link arguments use the same strict hermes:// link parser', () => {
  const link = 'hermes://connect?url=' + encodeURIComponent('https://studio.example.test')
  assert.equal(linkArgumentFromArgs(['hq-bot', link]), link)
  assert.equal(linkArgumentFromArgs([link, '--new-chat']), link)
  assert.equal(linkArgumentFromArgs(['hq-bot', link, 'hermes://talk?bot=otto']), undefined)
  assert.equal(linkArgumentFromArgs(['hq-bot', 'https://studio.example.test']), undefined)
  assert.equal(linkArgumentFromArgs([]), undefined)
})

test('notification failure copy names Linux settings instead of System Settings', () => {
  assert.equal(
    alertFailureDetail('linux'),
    'Could not deliver an alert. Check notification settings and that a notification service is running.',
  )
  assert.equal(
    alertFailureDetail('darwin'),
    'Could not deliver an alert. Check notification permissions in System Settings.',
  )
})

test('Linux protocol registration claims only an unset handler with an installed desktop file', () => {
  const base = {
    protocol: 'hermes',
    desktopName: LINUX_DESKTOP_FILE,
    env: {},
    desktopExists: () => true,
    query: () => ({ known: true, handler: undefined }),
  }
  let calls = 0
  const register = () => {
    calls++
    return true
  }
  assert.equal(registerLinuxProtocolClient({ ...base, register }), true)
  assert.equal(calls, 1)

  // Another app already owns hermes:// (for example the Hermes agent app).
  assert.equal(
    registerLinuxProtocolClient({
      ...base,
      query: () => ({ known: true, handler: 'hermes-desktop.desktop' }),
      register,
    }),
    false,
  )
  assert.equal(calls, 1)

  // Already owned by HQ Bot: no need to rewrite the association.
  assert.equal(
    registerLinuxProtocolClient({
      ...base,
      query: () => ({ known: true, handler: 'com.hqbot.linux.desktop' }),
      register,
    }),
    false,
  )
  assert.equal(calls, 1)

  // Without xdg-mime we cannot tell whether another app owns the scheme.
  assert.equal(
    registerLinuxProtocolClient({
      ...base,
      query: () => ({ known: false }),
      register,
    }),
    false,
  )
  assert.equal(calls, 1)

  // An unpacked build without an installed desktop entry must not point the
  // system handler at a missing desktop file.
  assert.equal(
    registerLinuxProtocolClient({
      ...base,
      desktopExists: () => false,
      register,
    }),
    false,
  )
  assert.equal(calls, 1)
})


test('Linux protocol registration uses the installed desktop file name and focuses only the requested window', () => {
  assert.equal(LINUX_DESKTOP_NAME, 'com.hqbot.linux')
  assert.equal(LINUX_DESKTOP_FILE, 'com.hqbot.linux.desktop')
  const temp = mkdtempSync(join(tmpdir(), 'hq-linux-integration-'))
  try {
    const applications = join(temp, 'applications')
    mkdirSync(applications)
    writeFileSync(join(applications, LINUX_DESKTOP_FILE), '[Desktop Entry]\n')
    const env = { XDG_DATA_HOME: temp, XDG_DATA_DIRS: join(temp, 'empty') }
    // The installed filename is the handler identifier Electron needs for
    // setDesktopName and setAsDefaultProtocolClient; the identity without the
    // suffix stays the matching WM_CLASS/app_id and StartupWMClass.
    assert.equal(
      registerLinuxProtocolClient({
        env,
        query: () => ({ known: true, handler: undefined }),
        register: () => true,
      }),
      true,
    )
    assert.equal(
      registerLinuxProtocolClient({
        env,
        desktopName: LINUX_DESKTOP_NAME,
        query: () => ({ known: true, handler: undefined }),
        register: () => true,
      }),
      false,
    )
    const main = readFileSync(join(import.meta.dirname, '..', 'electron', 'main.ts'), 'utf8')
    assert.match(main, /setDesktopName\(LINUX_DESKTOP_FILE\)/)
    assert.doesNotMatch(main, /setDesktopName\(LINUX_DESKTOP_NAME\)/)
    assert.doesNotMatch(main, /app\.focus\(\)/)
    const pkg = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'package.json'), 'utf8'))
    const desktop = readFileSync(join(import.meta.dirname, '..', 'packaging', 'linux', 'hq-bot.desktop'), 'utf8')
    assert.equal(pkg.desktopName, LINUX_DESKTOP_NAME)
    assert.match(desktop, new RegExp(`^StartupWMClass=${LINUX_DESKTOP_NAME}$`, 'm'))
  } finally {
    rmSync(temp, { recursive: true, force: true })
  }

  const calls: string[] = []
  const first = { moveTop: () => calls.push('first:moveTop'), focus: () => calls.push('first:focus') }
  const second = { moveTop: () => calls.push('second:moveTop'), focus: () => calls.push('second:focus') }
  focusLinuxWindow(second)
  assert.deepEqual(calls, ['second:moveTop', 'second:focus'])
  assert.ok(first)
})
