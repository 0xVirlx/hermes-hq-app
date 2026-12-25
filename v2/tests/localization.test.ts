import { test } from 'node:test'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import assert from 'node:assert/strict'
import { forThisComputer, interfaceLanguage, uiText } from '../src/shared/localization'
import { gatewayMacCopy, linuxCopyOwn } from '../src/shared/linuxCopy'
import { dockCommands, menuState } from '../electron/desktopMenu'
import catalog from '../src/shared/chinese.json'
import { destinations } from '../src/workspace'

test('the preferred supported language and explicit Chinese script take precedence', () => {
  for (const tag of ['zh', 'zh-CN', 'zh_SG', 'zh-Hans-HK'])
    assert.equal(interfaceLanguage([tag]), 'zh-Hans')
  for (const tag of ['zh-TW', 'zh-HK', 'zh-MO', 'zh-Hant-CN'])
    assert.equal(interfaceLanguage([tag]), 'zh-Hant')
  assert.equal(interfaceLanguage(['fr', 'zh-TW', 'en']), 'zh-Hant')
  assert.equal(interfaceLanguage(['en-GB', 'zh-CN']), 'en')
  assert.equal(interfaceLanguage(['?', 'de']), 'en')
  assert.equal(interfaceLanguage([]), 'en')
})

test('each Chinese script covers the workspace and preserves placeholders and English fallback', () => {
  for (const [key, pair] of Object.entries(catalog)) {
    assert.equal(pair.length, 2)
    assert.equal(uiText(key, 'en'), process.platform === 'darwin' ? key : process.platform === 'linux' ? (gatewayMacCopy.has(key) ? key : linuxCopyOwn(key, forThisComputer(key))) : forThisComputer(key))
    for (const value of pair) {
      assert.ok(value.trim(), key)
      assert.deepEqual(value.match(/%@/g), key.match(/%@/g), key)
    }
  }
  for (const lang of ['zh-Hans', 'zh-Hant'] as const) {
    for (const { label } of Object.values(destinations)) assert.notEqual(uiText(label, lang), label)
    assert.equal(uiText('Unknown label', lang), 'Unknown label')
    assert.equal(uiText('constructor', lang), 'constructor')
  }
})

const projectRoot = fileURLToPath(new URL('..', import.meta.url))
function platformRun(platform: string, body: string) {
  const result = spawnSync(
    process.execPath,
    [
      '--import',
      'tsx',
      '--input-type=module',
      '-e',
      `Object.defineProperty(process, 'platform', { value: ${JSON.stringify(platform)} })\n${body}`,
    ],
    { cwd: projectRoot, encoding: 'utf8' },
  )
  assert.equal(result.status, 0, result.stderr || result.stdout)
  return result.stdout
}

test('Chinese labels keep their own translations on macOS, Windows and Linux', () => {
  const keys = ['Keyboard shortcuts', 'Follow system']
  const expected = keys.flatMap((key) => [catalog[key as keyof typeof catalog][0], catalog[key as keyof typeof catalog][1]])
  for (const platform of ['darwin', 'win32', 'linux']) {
    const out = platformRun(
      platform,
      `const { uiText } = await import('./src/shared/localization.ts')
const keys = ${JSON.stringify(keys)}
console.log(JSON.stringify(keys.flatMap((key) => ['zh-Hans', 'zh-Hant'].map((locale) => uiText(key, locale)))))`,
    )
    assert.deepEqual(JSON.parse(out), expected, platform)
  }
})

test('representative catalogue labels equal upstream on macOS and Windows', () => {
  const keys = ['Keyboard shortcuts', 'Follow system', 'Unlock Keychain', 'Mac shortcuts', 'Follow Mac', 'Dock icon']
  const locales = ['en', 'zh-Hans', 'zh-Hant'] as const
  for (const platform of ['darwin', 'win32']) {
    const out = platformRun(
      platform,
      `const { uiText } = await import('./src/shared/localization.ts')
const { errorWords } = await import('./src/shared/errorWords.ts')
const keys = ${JSON.stringify(keys)}
const locales = ${JSON.stringify(locales)}
console.log(JSON.stringify(keys.flatMap((key) => locales.flatMap((locale) => [uiText(key, locale), errorWords(key, locale, process.platform)]))))`,
    )
    const values = JSON.parse(out)
    let index = 0
    for (const key of keys) {
      for (const locale of locales) {
        const pair = (catalog as Record<string, string[]>)[key]
        const translated = locale === 'en' ? key : (pair?.[locale === 'zh-Hans' ? 0 : 1] ?? key)
        const expectedUi = platform === 'darwin' ? translated : forThisComputer(translated)
        const expectedError =
          locale === 'en' ? (key.includes('System Settings') && pair ? expectedUi : key) : expectedUi
        assert.equal(values[index++], expectedUi, `${platform} uiText ${key} ${locale}`)
        assert.equal(values[index++], expectedError, `${platform} errorWords ${key} ${locale}`)
      }
    }
  }
})

test('read-owner admission errors have both Chinese variants without changing English', () => {
  for (const key of ['Choose a visible conversation.', 'Choose one linked conversation.', 'Read sync is not enabled for this source.']) {
    assert.ok(Object.hasOwn(catalog, key), key)
    for (const lang of ['zh-Hans', 'zh-Hant'] as const) assert.notEqual(uiText(key, lang), key)
    assert.equal(uiText(key, 'en'), key)
  }
})

test('Dock commands keep names that look like labels or replacement patterns', () => {
  const menu = menuState({ ready: true, places: [], canMemo: true, recent: [{ id: 'sample', label: 'Settings $&' }] })
  const labels = dockCommands(menu, () => {}, key => uiText(key, 'zh-Hant')).map(item => item.label)
  assert.ok(labels.includes('開啟 Settings $&'))
  assert.ok(labels.includes('為 Settings $& 錄製語音備忘錄'))
})
