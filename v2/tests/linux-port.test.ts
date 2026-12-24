import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { linuxKeyringSwitch } from '../electron/linuxKeyring'

test('Linux keyring selection avoids basic_text on unrecognised desktops and honours explicit switches', () => {
  assert.equal(linuxKeyringSwitch({ platform: 'darwin', env: {} }), undefined)
  assert.equal(linuxKeyringSwitch({ platform: 'linux', env: {} }), 'gnome-libsecret')
  assert.equal(
    linuxKeyringSwitch({ platform: 'linux', env: { XDG_CURRENT_DESKTOP: 'Hyprland' } }),
    'gnome-libsecret',
  )
  assert.equal(
    linuxKeyringSwitch({ platform: 'linux', env: { XDG_CURRENT_DESKTOP: 'sway' } }),
    'gnome-libsecret',
  )
  assert.equal(
    linuxKeyringSwitch({ platform: 'linux', env: { XDG_CURRENT_DESKTOP: 'KDE' } }),
    undefined,
  )
  assert.equal(
    linuxKeyringSwitch({ platform: 'linux', env: { XDG_CURRENT_DESKTOP: 'plasma' } }),
    undefined,
  )
  assert.equal(
    linuxKeyringSwitch({
      platform: 'linux',
      env: { XDG_CURRENT_DESKTOP: 'Hyprland' },
      hasPasswordStoreSwitch: true,
    }),
    undefined,
  )
  assert.equal(
    linuxKeyringSwitch({
      platform: 'linux',
      env: { HQ_BOT_TEST_KEYRING: 'gnome-libsecret' },
      hasPasswordStoreSwitch: true,
    }),
    'gnome-libsecret',
  )
})

test('Linux packaging assets and desktop entry are present', () => {
  const root = join(import.meta.dirname, '..')
  assert.ok(existsSync(join(root, 'packaging/linux/hq-bot.desktop')))
  assert.ok(existsSync(join(root, 'packaging/linux/install.sh')))
  assert.ok(existsSync(join(root, 'packaging/linux/icons/hq-bot.png')))
  assert.ok(existsSync(join(root, 'scripts/package-linux.mjs')))
  const desktop = readFileSync(join(root, 'packaging/linux/hq-bot.desktop'), 'utf8')
  assert.match(desktop, /StartupWMClass=com\.hqbot\.linux/)
  assert.match(desktop, /Exec=hq-bot/)
})

test('install.sh --uninstall keeps HQ Bot data unless --purge is explicit', () => {
  const root = join(import.meta.dirname, '..')
  const script = join(root, 'packaging/linux/install.sh')
  const temp = mkdtempSync(join(tmpdir(), 'hq-bot-install-test-'))
  try {
    const build = join(temp, 'build')
    mkdirSync(build)
    writeFileSync(join(build, 'hq-bot'), '#!/bin/sh\nexit 0\n')
    chmodSync(join(build, 'hq-bot'), 0o755)
    writeFileSync(
      join(build, 'hq-bot.desktop'),
      readFileSync(join(root, 'packaging/linux/hq-bot.desktop'), 'utf8'),
    )
    const home = join(temp, 'home')
    const data = join(home, '.local', 'share')
    const config = join(home, '.config', 'HQ Bot')
    mkdirSync(config, { recursive: true })
    const sentinel = join(config, 'gateways.bin')
    writeFileSync(sentinel, 'keep me')
    const env = {
      ...process.env,
      HOME: home,
      XDG_DATA_HOME: data,
      XDG_CONFIG_HOME: join(home, '.config'),
    }
    const run = (...args: string[]) => execFileSync('bash', [script, ...args], { env, encoding: 'utf8' })
    const assertRemoved = () => {
      assert.equal(existsSync(join(data, 'hq-bot')), false)
      assert.equal(existsSync(join(home, '.local', 'bin', 'hq-bot')), false)
      assert.equal(existsSync(join(data, 'applications', 'com.hqbot.linux.desktop')), false)
      assert.equal(existsSync(join(data, 'icons', 'hicolor', '512x512', 'apps', 'hq-bot.png')), false)
    }

    run(build)
    assert.ok(existsSync(join(data, 'hq-bot', 'hq-bot')))
    assert.ok(existsSync(join(home, '.local', 'bin', 'hq-bot')))
    assert.ok(existsSync(join(data, 'applications', 'com.hqbot.linux.desktop')))
    assert.ok(existsSync(join(data, 'icons', 'hicolor', '512x512', 'apps', 'hq-bot.png')))
    const desktop = readFileSync(join(data, 'applications', 'com.hqbot.linux.desktop'), 'utf8')
    assert.match(desktop, new RegExp(`^Exec=${join(home, '.local', 'bin', 'hq-bot')} %U$`, 'm'))
    assert.doesNotMatch(desktop, /sed -i/)

    copyFileSync(script, join(data, 'hq-bot', 'install.sh'))
    chmodSync(join(data, 'hq-bot', 'install.sh'), 0o755)
    writeFileSync(join(data, 'hq-bot', 'keep-me'), 'installed')
    execFileSync('bash', [join(data, 'hq-bot', 'install.sh')], { env, encoding: 'utf8' })
    assert.equal(readFileSync(join(data, 'hq-bot', 'hq-bot'), 'utf8'), '#!/bin/sh\nexit 0\n')
    assert.equal(readFileSync(join(data, 'hq-bot', 'keep-me'), 'utf8'), 'installed')

    const kept = run('--uninstall')
    assertRemoved()
    assert.ok(existsSync(sentinel), 'default uninstall must keep ~/.config/HQ Bot')
    assert.match(kept, /--purge/)

    run(build)
    const purged = run('--uninstall', '--purge')
    assertRemoved()
    assert.equal(existsSync(config), false, 'explicit purge must remove ~/.config/HQ Bot')
    assert.match(purged, /deleted/)
  } finally {
    rmSync(temp, { recursive: true, force: true })
  }
})
