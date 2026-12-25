import { _electron as electron } from 'playwright'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { expect, test } from './support/fixture'

test.skip(process.platform !== 'linux', 'Linux hermes:// protocol registration')

test('real Electron 44 registers the installed desktop file and keeps com.hqbot.linux as WM_CLASS', async () => {
  const temp = mkdtempSync(join(tmpdir(), 'hq-linux-protocol-'))
  const appDir = join(temp, 'app')
  const home = join(temp, 'home')
  const config = join(home, '.config')
  const data = join(home, '.local', 'share')
  const cache = join(home, '.cache')
  const runtime = join(temp, 'runtime')
  for (const dir of [appDir, config, data, cache, runtime]) mkdirSync(dir, { recursive: true })
  mkdirSync(join(data, 'applications'))
  writeFileSync(
    join(data, 'applications', 'com.hqbot.linux.desktop'),
    '[Desktop Entry]\nType=Application\nName=HQ Bot\nExec=hq-bot %U\nMimeType=x-scheme-handler/hermes;\n',
  )
  const resultFile = join(temp, 'result.json')
  writeFileSync(join(appDir, 'package.json'), JSON.stringify({ name: 'linux-protocol-probe', main: 'main.js' }))
  writeFileSync(
    join(appDir, 'main.js'),
    `const { app, BrowserWindow } = require('electron')
const { writeFileSync } = require('node:fs')
app.setDesktopName('com.hqbot.linux.desktop')
app.whenReady().then(() => {
  const registered = app.setAsDefaultProtocolClient('hermes')
  const win = new BrowserWindow({ width: 360, height: 240, show: true })
  win.loadURL('data:text/html,<title>HQ protocol probe</title>ready')
  win.webContents.once('did-finish-load', () => {
    const handle = win.getNativeWindowHandle()
    const xid = handle.length >= 8 ? Number(handle.readBigUInt64LE(0)) : handle.readUInt32LE(0)
    writeFileSync(process.env.HQ_PROTOCOL_RESULT, JSON.stringify({ registered, xid }))
  })
})
`,
  )
  const env = {
    ...process.env,
    HOME: home,
    XDG_CONFIG_HOME: config,
    XDG_DATA_HOME: data,
    XDG_CACHE_HOME: cache,
    XDG_RUNTIME_DIR: runtime,
    HQ_PROTOCOL_RESULT: resultFile,
  }
  const app = await electron.launch({ args: [appDir], env: env as Record<string, string>, timeout: 30000 })
  try {
    await expect.poll(() => {
      try {
        return JSON.parse(readFileSync(resultFile, 'utf8')).registered
      } catch {
        return undefined
      }
    }).toBe(true)
    const { xid } = JSON.parse(readFileSync(resultFile, 'utf8')) as { xid: number }
    const selected = execFileSync('xdg-mime', ['query', 'default', 'x-scheme-handler/hermes'], {
      env,
      encoding: 'utf8',
    }).trim()
    expect(selected).toBe('com.hqbot.linux.desktop')
    const mimeapps = readFileSync(join(config, 'mimeapps.list'), 'utf8')
    expect(mimeapps).toContain('x-scheme-handler/hermes=com.hqbot.linux.desktop')
    if (process.env.DISPLAY) {
      const wmClass = execFileSync('xprop', ['-id', '0x' + xid.toString(16), 'WM_CLASS'], {
        env,
        encoding: 'utf8',
      })
      expect(wmClass).toContain('com.hqbot.linux')
      expect(wmClass).not.toContain('com.hqbot.linux.desktop')
    }
  } finally {
    await app.close()
    rmSync(temp, { recursive: true, force: true })
  }
})
