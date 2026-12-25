import { matchWords } from './agent'
import { searchText } from './searchText'
import { runningOnLinux } from './linuxCopy'
import { keysHere } from './computer'

export type PaletteCommand = { action: string; label: string; accelerator?: string }

const symbols: Record<string, string> = {
  Control: '⌃', Alt: '⌥', Shift: '⇧', Command: '⌘', CmdOrCtrl: '⌘',
  Enter: '↩', Backspace: '⌫', Up: '↑', Down: '↓', Plus: '+',
}

export function keycap(accelerator?: string, linux = runningOnLinux()) {
  if (!accelerator) return ''
  const parts = accelerator.split('+').map(part => symbols[part] ?? part)
  const key = parts.pop()
  const mac = ['⌃', '⌥', '⇧', '⌘'].filter(mod => parts.includes(mod)).join('') + key
  return linux ? keysHere(mac, 'linux') : mac
}

export function menuMatches(commands: PaletteCommand[], query: string, context: {
  chat: boolean; readOnly: boolean; side: boolean
}) {
  const queryText = searchText(query)
  return commands.filter(({ action, label, accelerator }) => {
    if (action === 'search') return false
    if (!context.chat && ['desk.focus', 'desk.expand', 'desk.actions', 'desk.nextChat', 'desk.previousChat',
      'desk.dictate', 'attach', 'export', 'info', 'browser'].includes(action)) return false
    if ((!context.chat || !context.side) && ['desk.delete', 'desk.archive'].includes(action)) return false
    if (context.readOnly && ['new', 'desk.new', 'desk.here', 'desk.with', 'desk.delete', 'desk.archive',
      'desk.dictate', 'attach'].includes(action)) return false
    return matchWords('menu commands ' + label, queryText) ||
      (!!accelerator && searchText(keycap(accelerator)) === queryText)
  })
}
