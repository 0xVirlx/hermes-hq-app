// Platform-aware presentation for the Linux desktop port. The wire contract,
// stored values and conversation content stay untouched; only app copy and
// keyboard hints are adapted before they are shown to the user.
import catalog from './chinese.json' with { type: 'json' }
import guide from './hq2Guide.json' with { type: 'json' }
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
  ['This service did not return the agreed Mac callback.', 'This service did not return the agreed desktop callback.'],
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
  ['⌃⇧⌘4', 'Print Screen'],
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


// English copy written by HQ that is not in the translation catalog. Names,
// chat text and gateway answers are not in this list, so they pass through.
const englishOwnCopy = new Set<string>([
  " Keep the other computer awake. Check Local Network permission in macOS System Settings and that this Mac trusts the gateway’s HTTPS certificate. If you use Tailscale, check that both devices are connected to the same network.",
  " MB limit on this Mac. Change Largest attachment in Settings or choose a smaller file.",
  " days on this Mac.",
  " on this Mac",
  " on this Mac.",
  " on this Mac. Private windows may be visible. Leaving this view releases the connection.",
  " to the clipboard on this Mac.",
  " to use this Mac?",
  "A Bot asks to use this Mac.",
  "Add this Mac’s public key to the SSH user’s authorized keys on the host, or use a password once to add it.",
  "Alarms are unavailable on this Mac.",
  "Alarms set by this gateway could not be removed from this Mac.",
  "Already handled on this Mac. Check before repeating the request.",
  "Anyone who unlocks Terminal can run commands.",
  "Approve on this Mac to use the project key saved for",
  "Bring over local Mac drafts",
  "Browsing on this Mac. Nothing is sent to your bot.",
  "Call status is unavailable. Check the provider or use End call. This Mac won’t redial.",
  "Check input for eight seconds. Audio stays on this Mac and is never saved.",
  "Check permissions in System Settings on this Mac.",
  "Check the item on this Mac before trying again.",
  "Choose on-device recognition or enable gateway transcription to record.",
  "Confirm on this Mac to continue.",
  "Connect this Mac to the existing gateway project to manage apps.",
  "Copy the returned text to this Mac.",
  "Could not reach the OpenClaw gateway. On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.",
  "Could not reach the SSH service. On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.",
  "Could not save who may use this Mac.",
  "Could not sync. Check the connection, secure storage and gateway version. Changes are saved on this Mac.",
  "Could not verify the OpenClaw TLS certificate. Use Check certificate to pin it, or trust its CA in macOS Keychain Access.",
  "Couldn’t copy. Open Show the message, select the text and press ⌘ C.",
  "Couldn’t copy. Select the command and press ⌘ C.",
  "Couldn’t reach the HTTPS gateway. On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.",
  "Couldn’t verify the HTTPS gateway certificate because its hostname does not match this address. Check the address or certificate in macOS Keychain Access.",
  "Couldn’t verify the HTTPS gateway certificate. Trust its certificate or CA in macOS Keychain Access, then try again.",
  "Delete this saved prompt from this Mac?",
  "Description and face styling stay on this Mac.",
  "Dismissed on this Mac. Other devices may still show this request.",
  "Drafts, passwords and notification permissions stay on this Mac.",
  "Encrypted on this Mac for this gateway. The key goes only to samplehost.",
  "Enter administrator password on Mac…",
  "Enter securely on Mac…",
  "Folder on this Mac",
  "Follow the Nous and Tailscale sign-in prompts. Join the same Tailscale network on this Mac. Copy the HTTPS address below the QR code and return here.",
  "HQ 2 Preview",
  "HQ 2 Preview Desktop",
  "HQ Bot verifies the key with Composio and encrypts it on this Mac. Bot grants are separate.",
  "HQ couldn’t save the OpenClaw sign-in. Unlock Keychain and try again.",
  "HQ saves your Cloud sign-in in secure storage on this Mac. Each dashboard has its own sign-in.",
  "Help me set up live screen sharing on the Mac running Hermes. Verify the attached screen setup archive before opening it. Expected SHA-256 is ",
  "Hermes Desktop on this Mac.",
  "Hermes will run the bundled tools with Node.js on this Mac. This Bot can list, read, create and update its managed Tile files, including files you unpin. You choose what to pin.",
  "Hide these previews on this Mac",
  "If this Mac hears no words, the gateway transcribes the recording. ",
  "Install Tailscale on the host and this Mac. Sign in to the same network. Enable MagicDNS and HTTPS certificates in the Tailscale admin console.",
  "Keep the other computer awake. Check Local Network permission in macOS System Settings and that this Mac trusts the gateway’s HTTPS certificate.",
  "Keeps your Dock icon and pins.",
  "Line breaks press Return.",
  "Mac · macOS",
  "New Bots will automatically receive the project key when this Mac connects and the gateway includes them.",
  "On Mac, allow HQ in System Settings → Privacy & Security → Local Network, and check your network or VPN.",
  "On this Mac while HQ is open in the background.",
  "Only a gateway on another machine can ask for this Mac.",
  "Only local preferences on this Mac are included. Bots, chats, files, prompts, credentials and permissions stay as they are.",
  "Only the saved details are available on this Mac.",
  "Open HQ Bot on this Mac to share location.",
  "OpenClaw did not return a valid grant for this Mac. Check its pairing.",
  "Pin usage view on this Mac",
  "Precise Location is off on this Mac. Only an approximate area is available.",
  "Press ⌘ ,",
  "Press ⌘ /",
  "Project name on this Mac",
  "Ready on this Mac",
  "Ready on this Mac · ",
  "Ready on this Mac · English",
  "Recognize on this Mac as you speak. Voice memos still include audio when sent.",
  "Remember these previews on this Mac",
  "Remove the encrypted project key from this Mac? Connected accounts and Bot grants will stay in place.",
  "Replace this Mac’s operator token. OpenClaw may reconnect immediately.",
  "Requires approval on this Mac.",
  "Requires macOS 26 or later and a supported language.",
  "Review existing drafts on this Mac first.",
  "Review the Mac or Linux guide below before running it.",
  "Save a copy of this meeting on your Mac",
  "Save these display settings on this Mac",
  "Search only this view. The search text stays on this Mac.",
  "Send these keystrokes to the active window. Line breaks press Return.",
  "Send with Ctrl+Enter and ⌘ Return",
  "Sharing stopped on this Mac. The gateway could not confirm removal.",
  "Show this environment value privately on this Mac.",
  "The Mac could not complete this request.",
  "The Mac could not confirm the change. Check before repeating the request.",
  "The Mac could not return a list.",
  "The current key stays in place until the new key verifies this setup. Call history stays on this Mac.",
  "The gateway could not confirm removal of this Mac. Generic push alerts may continue.",
  "The gateway responded. Unlock local storage to remember this session on this Mac.",
  "The photo could not be prepared on this Mac.",
  "These settings apply to your OpenClaw account. Use Appearance to follow the gateway on this Mac.",
  "This Mac could not run the command.",
  "This Mac displays names and host rules. Values stay on the gateway.",
  "This Mac is not sharing that information.",
  "This Mac is read-only in HQ Bot.",
  "This Mac transcribes while you record. ",
  "This Mac will ask you to unlock Terminal when you open it.",
  "This Mac will forget your shell tabs.",
  "This is from me, through HQ Bot, the Mac app I’m chatting with you in; it connects to this Hermes’s web dashboard. ",
  "This theme has no matching built-in look on this Mac.",
  "Tile request saved on this Mac. Reopen Tiles to check sync.",
  "Too many alarms are waiting on this Mac. Cancel one first.",
  "Too many requests on this Mac.",
  "Unlock Keychain",
  "Use this Mac · port 18789",
  "Use ⌘ K",
  "Use ⌥ ⇧ ⌘ N",
  "When you press ⌘N on this Mac.",
  "With permission, macOS can deliver the next 60 reminders after you close the window or quit.",
  "app icon macOS artwork",
  "macOS",
  "macOS dark light automatic",
  "on this Mac will be removed. samplehost keeps its own records.",
  "on this Mac. Hermes masks recognized secrets. Review the text before sharing it.",
  "speaker: this Mac voice plays on the Mac’s own output",
  "the chosen microphone is not connected: the Mac’s microphone is used",
  "this Mac",
  "this Mac app HQ Bot preferences account",
  "what macOS reports",
  "↩",
  "⇧",
  "⇧ Return",
  "⇧ ⌘ ,",
  "⇧ ⌘ A",
  "⇧ ⌘ D (Default)",
  "⇧ ⌘ E",
  "⇧ ⌘ F",
  "⇧ ⌘ G",
  "⇧ ⌘ K",
  "⇧ ⌘ L",
  "⇧ ⌘ M",
  "⇧ ⌘ N",
  "⇧ ⌘ P",
  "⇧ ⌘ R",
  "⇧ ⌘ T",
  "⇧ ⌘ U",
  "⇧ ⌘ W",
  "⇧ ⌘ [ / ]",
  "⌃",
  "⌃ Return",
  "⌃ Tab / ⌃ ⇧ Tab",
  "⌃ ⌘ A",
  "⌃ ⌘ D",
  "⌃ ⌘ E",
  "⌃ ⌘ L",
  "⌃ ⌘ M",
  "⌃ ⌘ S",
  "⌃⇧⌘4",
  "⌘",
  "⌘ + / −",
  "⌘ + / − / 0",
  "⌘ ,",
  "⌘ /",
  "⌘ 0",
  "⌘ 1–9",
  "⌘ B",
  "⌘ D",
  "⌘ Delete",
  "⌘ F",
  "⌘ G",
  "⌘ Home",
  "⌘ I",
  "⌘ K",
  "⌘ L",
  "⌘ N",
  "⌘ O",
  "⌘ R",
  "⌘ Return",
  "⌘ T",
  "⌘ Tab / ⌃ ⇧ Tab",
  "⌘ W",
  "⌘ [",
  "⌘ ]",
  "⌘ ↑ / ↓",
  "⌘B",
  "⌘N",
  "⌥",
  "⌥ ⇧ ⌘ N",
  "⌥ ⌘ ",
  "⌥ ⌘ 1–9",
  "⌥ ⌘ B",
  "⌥ ⌘ F",
  "⌥ ⌘ G",
  "⌥ ⌘ N",
  "⌥ ⌘ Return",
  "⌥ ⌘ T",
  "⌫",
])

const catalogCopy = new Set<string>()
for (const [key, pair] of Object.entries(catalog)) {
  catalogCopy.add(key)
  for (const value of pair) catalogCopy.add(value)
}

const guideCopy = new Set<string>()
for (const topic of guide) {
  guideCopy.add(topic.title)
  for (const step of topic.steps) {
    for (const value of [step.label, 'mac' in step ? step.mac : '', 'text' in step ? step.text : ''])
      if (value) guideCopy.add(value)
  }
}

// Text about a gateway's own Mac. It reads as Mac on every desktop, in every language.
export const gatewayMacCopy = new Set<string>([
  'Control needs setup on this Mac before clicks and typing can work.',
  'The Mac is locked: clicks and typing are ignored until it is unlocked at the Mac.',
  'A password field has focus on the Mac, so macOS blocks typed text.',
  'The Mac screen setup files are missing or damaged. Reinstall HQ Bot and try again.',
  'The Mac screen plugin is not loaded in this gateway.',
  'Mac screen sharing needs a Mac gateway.',
  'Enable screen sharing on the gateway Mac.',
  'Check the screen sharing warning on the gateway Mac.',
  'Check this Bot’s screen access and finish loading the Mac screen setup.',
  'Open Hermes HQ Screen on the Mac and check its status.',
  'Allow Screen Recording for Hermes HQ Screen on the Mac.',
  'Unlock the Mac and resume sharing in Hermes HQ Screen.',
  'Allow Accessibility for Hermes HQ Screen on the Mac to use control.',
  'Secure input is active on the Mac. Finish typing there first.',
  'The Mac screen helper is ready. Start sharing on the Mac.',
  'Hermes installs a small helper',
  'on your Mac and reports its progress in your bot’s chat.',
  'Your Mac asks you to approve',
  'Screen Recording to view, and Accessibility to click and type.',
  'Your whole screen is shared,',
  'with pointer and keyboard control, with people who have Screen access on your gateway.',
  'Your Mac is blocking Hermes from reading Chrome’s profiles. On the Mac, open System Settings › Privacy & Security › Full Disk Access, click +, press Command-Shift-G and add %@, then quit and reopen Hermes.',
])

const exactSources = new Set(exactCopy.map(([from]) => from))

/** Whether HQ wrote these exact words rather than a person or a gateway. */
export const ownCopy = (text: string) =>
  catalogCopy.has(text) || englishOwnCopy.has(text) || exactSources.has(text) || guideCopy.has(text)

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

function rewriteLinux(text: string): string {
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

export function linuxCopy(text: string, platform?: string): string {
  const linux = platform === undefined ? runningOnLinux() : platform === 'linux'
  if (!linux || !text || !ownCopy(text) || gatewayMacCopy.has(text)) return text
  return rewriteLinux(text)
}

/** Rewrite text whose original key is already known to be HQ’s own copy. */
export function linuxCopyOwn(key: string, text: string, platform?: string): string {
  const linux = platform === undefined ? runningOnLinux() : platform === 'linux'
  if (!linux || !text || !ownCopy(key) || gatewayMacCopy.has(key)) return text
  return rewriteLinux(text)
}
