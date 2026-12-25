import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { linuxKeyringSwitch } from '../electron/linuxKeyring'
// @ts-expect-error Build scripts are plain JavaScript.
import { linuxArch } from '../scripts/package-linux.mjs'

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
  assert.equal(linuxArch([], 'x64'), 'x64')
  assert.equal(linuxArch([], 'arm64'), 'arm64')
  assert.equal(linuxArch(['--arch=arm64'], 'x64'), 'arm64')
  assert.equal(linuxArch(['--arch', 'x64'], 'arm64'), 'x64')
  assert.throws(() => linuxArch(['--arch=ia32'], 'x64'), /x64 or arm64/)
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

test('install.sh reruns from its installed copy through a symlink or trailing slash', () => {
  const root = join(import.meta.dirname, '..')
  const script = join(root, 'packaging/linux/install.sh')
  const temp = mkdtempSync(join(tmpdir(), 'hq-bot-install-rerun-'))
  try {
    const build = join(temp, 'build')
    mkdirSync(build)
    writeFileSync(join(build, 'hq-bot'), '#!/bin/sh\nexit 0\n')
    chmodSync(join(build, 'hq-bot'), 0o755)
    writeFileSync(join(build, 'hq-bot.desktop'), readFileSync(join(root, 'packaging/linux/hq-bot.desktop'), 'utf8'))
    copyFileSync(script, join(build, 'install.sh'))
    chmodSync(join(build, 'install.sh'), 0o755)
    const home = join(temp, 'home')
    const data = join(home, '.local', 'share')
    const env = {
      ...process.env,
      HOME: home,
      XDG_DATA_HOME: data,
      XDG_CONFIG_HOME: join(home, '.config'),
    }
    const installed = join(data, 'hq-bot')
    const installedScript = join(installed, 'install.sh')
    const link = join(temp, 'hq-bot-install-link')
    symlinkSync(installedScript, link)
    const marker = join(installed, 'keep-me')

    // Installing from a build path with a trailing slash resolves to the same tree.
    execFileSync('bash', [script, build + '/'], { env, encoding: 'utf8' })
    assert.equal(realpathSync(join(data, 'hq-bot')), realpathSync(installed))
    writeFileSync(marker, 'kept')

    // Running the installed script through a symlink must keep the installed copy.
    execFileSync('bash', [link], { env, encoding: 'utf8' })
    assert.equal(readFileSync(marker, 'utf8'), 'kept')
    assert.ok(existsSync(join(installed, 'hq-bot')))

    // Running the installed script with its own path and a trailing slash is a no-op.
    execFileSync('bash', [installedScript, installed + '/'], { env, encoding: 'utf8' })
    assert.equal(readFileSync(marker, 'utf8'), 'kept')
    assert.ok(existsSync(join(installed, 'hq-bot')))
  } finally {
    rmSync(temp, { recursive: true, force: true })
  }
})

test('install.sh restores the old app when an update fails midway', () => {
  const root = join(import.meta.dirname, '..')
  const script = join(root, 'packaging/linux/install.sh')
  const temp = mkdtempSync(join(tmpdir(), 'hq-bot-install-rollback-'))
  try {
    const oldBuild = join(temp, 'old-build')
    const newBuild = join(temp, 'new-build')
    for (const dir of [oldBuild, newBuild]) {
      mkdirSync(dir)
      writeFileSync(join(dir, 'hq-bot'), '#!/bin/sh\nexit 0\n')
      chmodSync(join(dir, 'hq-bot'), 0o755)
      writeFileSync(join(dir, 'hq-bot.desktop'), readFileSync(join(root, 'packaging/linux/hq-bot.desktop'), 'utf8'))
    }
    writeFileSync(join(oldBuild, 'version.txt'), 'old')
    writeFileSync(join(newBuild, 'version.txt'), 'new')
    const home = join(temp, 'home')
    const data = join(home, '.local', 'share')
    const env: NodeJS.ProcessEnv = {
      ...process.env,
      HOME: home,
      XDG_DATA_HOME: data,
      XDG_CONFIG_HOME: join(home, '.config'),
    }
    const installed = join(data, 'hq-bot')
    execFileSync('bash', [script, oldBuild], { env, encoding: 'utf8' })
    assert.equal(readFileSync(join(installed, 'version.txt'), 'utf8'), 'old')

    // Fail after the new tree has replaced the old one, while writing the desktop file.
    const fakeBin = join(temp, 'bin')
    mkdirSync(fakeBin)
    const fakeMktemp = join(fakeBin, 'mktemp')
    writeFileSync(
      fakeMktemp,
      '#!/bin/sh\ncase "$*" in\n  *com.hqbot.linux.desktop*) exit 1 ;;\nesac\nexec /usr/bin/mktemp "$@"\n',
    )
    chmodSync(fakeMktemp, 0o755)
    let failed = false
    try {
      execFileSync('bash', [script, newBuild], {
        env: { ...env, PATH: `${fakeBin}:${env.PATH ?? '/usr/bin:/bin'}` },
        encoding: 'utf8',
        stdio: 'pipe',
      })
    } catch {
      failed = true
    }
    assert.equal(failed, true, 'the simulated update must fail')
    assert.equal(existsSync(join(installed, 'version.txt')), true)
    assert.equal(readFileSync(join(installed, 'version.txt'), 'utf8'), 'old')
    assert.equal(readFileSync(join(installed, 'hq-bot'), 'utf8'), '#!/bin/sh\nexit 0\n')
    assert.equal(existsSync(join(home, '.local', 'bin', 'hq-bot')), true)

    // After the failure clears, the next update succeeds and replaces the old tree.
    execFileSync('bash', [script, newBuild], { env, encoding: 'utf8' })
    assert.equal(readFileSync(join(installed, 'version.txt'), 'utf8'), 'new')
  } finally {
    rmSync(temp, { recursive: true, force: true })
  }
})

