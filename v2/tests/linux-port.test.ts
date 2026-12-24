import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { linuxCopy, platformDisplayName, runningOnLinux } from '../src/shared/linuxCopy'
import { keycap } from '../src/shared/menuSearch'

test('Linux copy rewrites Mac wording, keyrings and key glyphs without touching stored values', () => {
  if (!runningOnLinux()) return
  assert.equal(
    linuxCopy('HQ found Hermes on this Mac. Start it to open your chats, or connect to a Bot elsewhere.'),
    'HQ found Hermes on this computer. Start it to open your chats, or connect to a Bot elsewhere.',
  )
  assert.equal(
    linuxCopy('Open Terminal on this Mac. Run Doctor above and address any setup issues it reports. If HQ needs a newer gateway, review and install the update, then restart Hermes.'),
    'Open a terminal on this computer. Run Doctor above and address any setup issues it reports. If HQ needs a newer gateway, review and install the update, then restart Hermes.',
  )
  assert.equal(linuxCopy('Check Keychain Access once'), 'Check system certificate store once')
  assert.equal(linuxCopy('Recent chats in Dock'), 'Recent chats in the launcher')
  assert.equal(linuxCopy('Press ⌃⌥⌘N in any app to start a chat on this Mac.'), 'Press Ctrl+Alt+N in any app to start a chat on this computer.')
  assert.equal(linuxCopy('Use ⌘ K'), 'Use Ctrl+K')
  assert.equal(linuxCopy('Mac or Linux'), 'Mac or Linux')
  assert.equal(platformDisplayName('linux'), 'Linux')
})

test('Linux keyboard keycaps show Ctrl, Alt and Shift instead of Mac symbols', () => {
  if (!runningOnLinux()) return
  assert.equal(keycap('CmdOrCtrl+K'), 'Ctrl+K')
  assert.equal(keycap('CmdOrCtrl+Shift+Alt+N'), 'Ctrl+Shift+Alt+N')
  assert.equal(keycap('Control+Command+E'), 'Ctrl+Alt+E')
  assert.equal(keycap('Command+Plus'), 'Ctrl +')
})

test('Linux packaging assets and desktop entry are present in the fork', () => {
  const root = join(import.meta.dirname, '..')
  assert.ok(existsSync(join(root, 'packaging/linux/hq-bot.desktop')))
  assert.ok(existsSync(join(root, 'packaging/linux/install.sh')))
  assert.ok(existsSync(join(root, 'packaging/linux/icons/hq-bot.png')))
  assert.ok(existsSync(join(root, 'scripts/package-linux.mjs')))
  const desktop = readFileSync(join(root, 'packaging/linux/hq-bot.desktop'), 'utf8')
  assert.match(desktop, /StartupWMClass=com\.hqbot\.linux/)
  assert.match(desktop, /Exec=hq-bot/)
})
