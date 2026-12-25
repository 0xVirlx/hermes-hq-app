import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { linuxCopy, runningOnLinux } from '../src/shared/linuxCopy'
import { macScreenNotes } from '../src/shared/macScreen'
import { desktopThemeFailure } from '../src/shared/desktopThemes'
import { copyScreenKeys } from '../src/shared/computer'
import guide from '../src/shared/hq2Guide.json'
import { keycap } from '../src/shared/menuSearch'
import { thisComputer } from '../src/shared/computer'
import { errorText } from '../src/shared/identity'
import { errorWords } from '../src/shared/errorWords'
import { uiText } from '../src/shared/localization'

// Every entry is the exact macOS wording from upstream. On macOS linuxCopy
// must return it byte-for-byte; on Linux it must show the adapted wording.
const wording: ReadonlyArray<readonly [string, string]> = [
  [
    'HQ couldn’t open your saved gateways. Unlock Keychain and reopen HQ.',
    'HQ couldn’t open your saved gateways. Unlock keyring and reopen HQ.',
  ],
  [
    'HQ couldn’t save your gateway securely. Unlock Keychain and try again.',
    'HQ couldn’t save your gateway securely. Unlock keyring and try again.',
  ],
  ['Couldn’t copy. Select the command and press ⌘ C.', 'Couldn’t copy. Select the command and press Ctrl+C.'],
  [
    'Couldn’t copy. Open Show the message, select the text and press ⌘ C.',
    'Couldn’t copy. Open Show the message, select the text and press Ctrl+C.',
  ],
  [
    'Could not verify the OpenClaw TLS certificate. Use Check certificate to pin it, or trust its CA in macOS Keychain Access.',
    'Could not verify the OpenClaw TLS certificate. Use Check certificate to pin it, or trust its CA in your system certificate store.',
  ],
  [
    'Could not reach the OpenClaw gateway. On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.',
    'Could not reach the OpenClaw gateway. Check the address, firewall or VPN and try again.',
  ],
  [
    'Couldn’t reach the HTTPS gateway. On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.',
    'Couldn’t reach the HTTPS gateway. Check your firewall, network or VPN and allow HQ to reach this gateway.',
  ],
  [
    'Keep the other computer awake. Check Local Network permission in macOS System Settings and that this Mac trusts the gateway’s HTTPS certificate.',
    'Keep the other computer awake. Check Local Network permission in system settings and that this computer trusts the gateway’s HTTPS certificate.',
  ],
  ['Open the guide and copy the macOS command under “Without Hermes Desktop”. Press ⌘ Space, open Terminal, paste the command and press Return.', 'Open the Hermes installation guide and copy the Linux command under “Without Hermes Desktop”. Open a terminal, paste the command and press Enter.'],
  ['Check input for eight seconds. Audio stays on this Mac and is never saved.', 'Check input for eight seconds. Audio stays on this computer and is never saved.'],
  ['Your Mac woke from sleep.', 'Your computer woke from sleep.'],
  ['Your Mac became inactive. Start again when ready.', 'Your computer became inactive. Start again when ready.'],
  ['Open Terminal on this Mac. Run Doctor above and address any setup issues it reports. If HQ needs a newer gateway, review and install the update, then restart Hermes.', 'Open a terminal on this computer. Run Doctor above and address any setup issues it reports. If HQ needs a newer gateway, review and install the update, then restart Hermes.'],
  ['This theme has no matching built-in look on this Mac.', 'This theme has no matching built-in look on this computer.'],
  ['Ready on this Mac · English', 'Ready on this computer · English'],
  ['Requires macOS 26 or later and a supported language.', 'Uses gateway transcription configured in Hermes.'],
  ['Choose on-device recognition or enable gateway transcription to record.', 'Enable gateway transcription to record.'],
  ['Recognize on this Mac as you speak. Voice memos still include audio when sent.', 'Recognize on this computer as you speak. Voice memos still include audio when sent.'],
  ['If this Mac hears no words, the gateway transcribes the recording. ', 'If this computer hears no words, the gateway transcribes the recording. '],
  ['Enter administrator password on Mac…', 'Enter administrator password…'],
  ['Enter securely on Mac…', 'Enter securely…'],
  ['Review the Mac or Linux guide below before running it.', 'Review the setup guide below before running it.'],
  ['Folder on this Mac', 'Folder on this computer'],
  ['Browsing on this Mac. Nothing is sent to your bot.', 'Browsing on this computer. Nothing is sent to your bot.'],
  ['Add this Mac’s public key to the SSH user’s authorized keys on the host, or use a password once to add it.', 'Add this computer’s public key to the SSH user’s authorized keys on the host, or use a password once to add it.'],
  ['Line breaks press Return.', 'Line breaks press Enter.'],
  ['Ready on this Mac', 'Ready on this computer'],
  ['Send with ⌘ Return', 'Send with Ctrl+Enter'],
  ['When enabled, Return inserts a new line.', 'When enabled, Enter inserts a new line.'],
  ['Send with Ctrl+Enter and ⌘ Return', 'Send with Ctrl+Enter and Ctrl+Enter'],
  ['Dock icon', 'Taskbar icon'],
  ['Dock icon appearance', 'Taskbar icon appearance'],
  ['Recent chats in Dock', 'Recent chats in the launcher'],
  ['Only the Dock changes. Finder keeps the installed app icon.', 'Only the taskbar icon changes. The installed app icon stays.'],
  ['Bring over local Mac drafts', 'Bring over local drafts'],
  ['This Mac will forget your shell tabs.', 'HQ Bot will forget your shell tabs.'],
  ['Anyone who unlocks Terminal can run commands.', 'Anyone who can open Terminal can run commands.'],
  ['Open a Mac gateway window first.', 'Open a gateway window first.'],
  ['Use the Mac Share menu.', 'Sharing is only available on macOS.'],
  ['Dock icons are only available on a Mac.', 'Dock icon customization is only available on macOS.'],
  ['Press ⌃⌥⌘N in any app to start a chat on this Mac.', 'Press Ctrl+Alt+N in any app to start a chat on this computer.'],
  ['Use ⌘ K', 'Use Ctrl+K'],
  ['Use ⌥ ⇧ ⌘ N', 'Use Ctrl+Alt+Shift+N'],
  ['Press ⌘ ,', 'Press Ctrl+,'],
  ['Press ⌘ /', 'Press Ctrl /'],
  ['⌘ Delete', 'Ctrl+Backspace'],
  ['⌘ Return', 'Ctrl+Enter'],
  ['⇧ Return', 'Shift+Enter'],
  ['⌘ Tab / ⌃ ⇧ Tab', 'Ctrl+Tab / Ctrl+Shift+Tab'],
  ['⌘ + / −', 'Ctrl + / −'],
  ['Mac or Linux', 'Mac or Linux'],
]

test('macOS wording is byte-identical to upstream and Linux gets adapted copy', () => {
  for (const [mac, linux] of wording) {
    assert.equal(linuxCopy(mac, 'darwin'), mac, `macOS drifted: ${mac}`)
    assert.equal(linuxCopy(mac, 'linux'), linux, `Linux copy drifted: ${mac}`)
    assert.equal(linuxCopy(mac, 'win32'), mac, `Windows changed: ${mac}`)
  }
  assert.equal(runningOnLinux('darwin'), false)
  assert.equal(runningOnLinux('linux'), true)
  if (process.platform === 'linux') {
    for (const [mac, linux] of wording) assert.equal(linuxCopy(mac), linux)
  } else {
    for (const [mac] of wording) assert.equal(linuxCopy(mac), mac)
  }
})

test('macOS keycaps stay symbolic and Linux keycaps use Ctrl, Alt and Shift', () => {
  assert.equal(keycap('Control+Command+E', false), '⌃⌘E')
  assert.equal(keycap('CmdOrCtrl+Shift+Alt+N', false), '⌥⇧⌘N')
  assert.equal(keycap('Command+Plus', false), '⌘+')
  assert.equal(keycap('Control+Command+E', true), 'Ctrl+Alt+E')
  assert.equal(keycap('CmdOrCtrl+Shift+Alt+N', true), 'Ctrl+Alt+Shift+N')
  assert.equal(keycap('Command+Plus', true), 'Ctrl++')
  assert.equal(keycap('CmdOrCtrl+K', true), 'Ctrl+K')
})

test('shared controls and errorText leave names and gateway errors unchanged', () => {
  const ui = readFileSync(join(import.meta.dirname, '../src/components/ui.tsx'), 'utf8')
  assert.equal(ui.includes('linuxCopy'), false)
  for (const name of ['Keychain cleanup', 'macOS release notes', 'Set up the Mac mini']) {
    assert.equal(errorText(Error(name)), name)
    assert.equal(linuxCopy(name, 'linux'), name)
    assert.equal(uiText(name, 'en'), name)
    assert.equal(uiText(name, 'zh-Hans'), name)
    assert.equal(errorWords(name, 'en'), name)
    assert.equal(errorWords(name, 'zh-Hans'), name)
    assert.ok(errorWords('Finish pending replies and requests in ' + name + ' first.', 'zh-Hans').includes(name))
    assert.ok(errorWords('Job created. Check the first run in Jobs. ' + name, 'zh-Hans').includes(name))
  }
  const gateway = 'Unlock Keychain on the Mac mini before retrying.'
  assert.equal(errorText(Error(gateway)), gateway)
  assert.equal(errorWords(gateway, 'en'), gateway)
  assert.equal(errorWords(gateway, 'zh-Hans'), gateway)
  assert.equal(errorWords('Choose Keychain.', 'en', 'linux'), 'Choose Keychain.')
  assert.equal(errorWords('Choose Keychain.', 'zh-Hans', 'linux'), '请选择“Keychain”。')
  assert.equal(errorWords('Choose Keychain.', 'zh-Hant', 'linux'), '請選擇「Keychain」。')
  assert.equal(
    uiText('Unlock Keychain', 'en'),
    process.platform === 'darwin' ? 'Unlock Keychain' : process.platform === 'linux' ? 'Unlock keyring' : 'Unlock Keychain',
  )
})

test('remote gateway Mac copy, guide copy and Linux errors follow the platform', () => {
  assert.equal(thisComputer('darwin'), 'This Mac')
  assert.equal(thisComputer('linux'), 'This computer')
  assert.equal(linuxCopy('This Mac', 'win32'), 'This Mac')
  const note = macScreenNotes({ control: true, inputReady: true, locked: false, secureInput: true })[0]
  assert.equal(note, 'A password field has focus on the Mac, so macOS blocks typed text.')
  assert.match(macScreenNotes({ control: true, inputReady: true, locked: false, secureInput: true })[0], /macOS/)
  const mobile = guide.find((topic) => topic.id === 'import')!
  assert.equal(linuxCopy(mobile.title, 'linux'), 'Bring over local drafts')
  assert.doesNotMatch(linuxCopy(mobile.steps[1].mac!, 'linux'), /Finder/)
  assert.match(linuxCopy(guide.find((topic) => topic.id === 'settings')!.steps[0].mac!, 'linux'), /this computer/)
  assert.equal(copyScreenKeys('linux'), 'Print Screen')
  assert.match(errorWords('OpenClaw did not return a valid grant for this Mac. Check its pairing.', 'en', 'linux'), /this computer/)
  if (process.platform === 'linux') {
    assert.match(desktopThemeFailure(401), /This computer/)
    const prompt = uiText('There is no image on the clipboard. Take a screenshot of the QR code with ⌃⇧⌘4 first.').replace(
      /⌃⇧⌘4|Print Screen/,
      copyScreenKeys('linux'),
    )
    assert.match(prompt, /Print Screen/)
    assert.doesNotMatch(prompt, /Ctrl\+Ctrl|⌃/)
  }
})
