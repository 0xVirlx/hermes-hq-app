// Platform-aware presentation for the Linux desktop port. The wire contract,
// stored values and conversation content stay untouched; only app copy and
// keyboard hints are adapted before they are shown to the user.
import { thisComputer } from './computer'

function currentPlatform(): string | undefined {
  if (typeof process !== 'undefined' && typeof process.platform === 'string') return process.platform
  if (typeof navigator !== 'undefined' && typeof navigator.platform === 'string') {
    if (/linux/i.test(navigator.platform)) return 'linux'
    if (/mac/i.test(navigator.platform)) return 'darwin'
    return navigator.platform
  }
  return undefined
}

export function runningOnLinux(platform = currentPlatform()): boolean {
  return platform === 'linux'
}

const localLinux = thisComputer('linux')

const exactCopy: ReadonlyArray<readonly [string, string]> = [
  [
    'Open the guide and copy the macOS command under “Without Hermes Desktop”. Press ⌘ Space, open Terminal, paste the command and press Return.',
    'Open the Hermes installation guide and copy the Linux command under “Without Hermes Desktop”. Open a terminal, paste the command and press Enter.',
  ],
  ['macOS Keychain Access', 'your system certificate store'],
  ['macOS System Settings', 'system settings'],
  ['macOS command', 'Linux command'],
  ['Keychain Access', 'system certificate store'],
  ['Keychain', 'keyring'],
  ['Dock icons are only available on a Mac.', 'D\u0001ock icon customization is only available on \u0000.'],
  ['Use the Mac Share menu.', 'Sharing is only available on \u0000.'],
  ['Open a Mac gateway window first.', 'Open a gateway window first.'],
  ['Anyone who unlocks Terminal', 'Anyone who can open Terminal'],
  ['This Mac will forget your shell tabs.', 'HQ Bot will forget your shell tabs.'],
  ['Dock icon appearance', 'Taskbar icon appearance'],
  ['Dock icons', 'Taskbar icons'],
  ['Dock icon', 'Taskbar icon'],
  ['Recent chats in Dock', 'Recent chats in the launcher'],
  ['Follow Mac', 'Follow system'],
  ['Mac shortcuts', 'Keyboard shortcuts'],
  ['Mac voice', 'Gateway voice'],
  [
    'Only the Dock changes. Finder keeps the installed app icon.',
    'Only the taskbar icon changes. The installed app icon stays.',
  ],
  [
    'Requires macOS 26 or later and a supported language.',
    'Uses gateway transcription configured in Hermes.',
  ],
  [
    'Open Terminal on this Mac. Run Doctor above and address any setup issues it reports. If HQ needs a newer gateway, review and install the update, then restart Hermes.',
    'Open a terminal on this computer. Run Doctor above and address any setup issues it reports. If HQ needs a newer gateway, review and install the update, then restart Hermes.',
  ],
  [
    'Could not reach the OpenClaw gateway. On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.',
    'Could not reach the OpenClaw gateway. Check the address, firewall or VPN and try again.',
  ],
  [
    'On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.',
    'Check your firewall, network or VPN and allow HQ to reach this gateway.',
  ],
  ['Enter code on Mac…', 'Enter code on this computer…'],
  ['Enter login on Mac…', 'Enter login on this computer…'],
  ['Enter administrator password on Mac…', 'Enter administrator password…'],
  ['Enter securely on Mac…', 'Enter securely…'],
  [
    'Choose on-device recognition or enable gateway transcription to record.',
    'Enable gateway transcription to record.',
  ],
  ['When enabled, Return inserts a new line.', 'When enabled, Enter inserts a new line.'],
  ['Bring over local Mac drafts', 'Bring over local drafts'],
  [
    'Quit HQ 1. In Finder, choose Go → Go to Folder and try ~/Library/Containers/com.charlesmcdowell.dispatch/Data/Library/. Copy its Application Support folder to a private location. Look for folders such as lists, drafts or transcripts. If they’re missing, stop and check your HQ 1 backup.',
    'If you have a copy of the HQ 1 Application Support folder, keep it in a private location. Look for folders such as lists, drafts or transcripts. If it is missing, stop and check your HQ 1 backup.',
  ],
  ['Review the Mac or Linux guide below before running it.', 'Review the setup guide below before running it.'],
  ['HQ 2 Preview', 'HQ Bot'],
  ['saves selected Mac preferences only.', 'saves selected preferences on this computer only.'],
  ['Return normally sends. ⇧Return adds a line.', 'Enter sends. Shift+Enter adds a line.'],
  ['run this in Terminal.', 'run this in a terminal.'],
  ['Line breaks press Return.', 'Line breaks press Enter.'],
  ['Send with ⌘ Return', 'Send with Ctrl+Enter'],
  [
    'Use arrow keys to move. Press Return to track a cell or Shift+F10 for copy options.',
    'Use arrow keys to move. Press Enter to track a cell or Shift+F10 for copy options.',
  ],
  ['⌥ ⌘ Return', 'Ctrl+Alt+Enter'],
  ['⌘ Delete', 'Ctrl+Backspace'],
  ['⌘ Return', 'Ctrl+Enter'],
  ['⇧ Return', 'Shift+Enter'],
  ['⌘ Tab / ⌃ ⇧ Tab', 'Ctrl+Tab / Ctrl+Shift+Tab'],
  ['⌘ + / − / 0', 'Ctrl + / − / 0'],
  ['⌘ + / −', 'Ctrl + / −'],
  ['⌘ /', 'Ctrl /'],
  ['On this Mac', 'On this computer'],
  [thisComputer('darwin'), localLinux],
]

const keyReplacements: ReadonlyArray<readonly [RegExp, string]> = [
  [/⌥\s*⇧\s*⌘\s*/g, 'Ctrl+Alt+Shift+'],
  [/⌃\s*⌥\s*⌘\s*/g, 'Ctrl+Alt+'],
  [/⌃\s*⌘\s*/g, 'Ctrl+Alt+'],
  [/⌥\s*⌘\s*/g, 'Ctrl+Alt+'],
  [/⇧\s*⌘\s*/g, 'Ctrl+Shift+'],
  [/⌘\s*/g, 'Ctrl+'],
  [/⇧\s*/g, 'Shift+'],
  [/⌥\s*/g, 'Alt+'],
  [/⌃\s*/g, 'Ctrl+'],
  [/⌫/g, 'Backspace'],
  [/↩/g, 'Enter'],
]

export function linuxCopy(text: string, platform?: string): string {
  const linux = platform === undefined ? runningOnLinux() : platform === 'linux'
  if (!linux || !text) return text
  let next = text
  for (const [from, to] of exactCopy) {
    if (from === to || !next.includes(from)) continue
    next = next.replaceAll(from, to)
  }
  next = next
    .replace(
      /\bthis Mac(’s|'s)?\b/g,
      (_, suffix?: string) => localLinux.toLowerCase() + (suffix ?? ''),
    )
    .replace(/\bThis Mac(’s|'s)?\b/g, (_, suffix?: string) => localLinux + (suffix ?? ''))
    .replace(/\byour Mac\b/g, 'your computer')
    .replace(/\bYour Mac\b/g, 'Your computer')
    .replace(/\bthe Mac\b/g, 'the computer')
    .replace(/\bThe Mac\b/g, 'The computer')
    .replace(/\bmacOS\b/g, 'Linux')
  for (const [pattern, replacement] of keyReplacements) next = next.replace(pattern, replacement)
  return next.replaceAll('\u0000', 'macOS').replaceAll('\u0001', '')
}

export function platformDisplayName(platform?: string): string {
  if (platform === 'darwin') return 'macOS'
  if (platform === 'linux') return 'Linux'
  return platform || 'Unknown'
}
