import { matchWords } from './agent'
import { searchText } from './searchText'
import { runningOnLinux } from './linuxCopy'

export type PaletteCommand = { action: string; label: string; accelerator?: string }

const symbols: Record<string, string> = {
  Control: '⌃', Alt: '⌥', Shift: '⇧', Command: '⌘', CmdOrCtrl: '⌘',
  Enter: '↩', Backspace: '⌫', Up: '↑', Down: '↓', Plus: '+',
}

export function keycap(accelerator?: string, linux = runningOnLinux()) {
  if (!accelerator) return ''
  const parts = accelerator.split('+')
  if (linux) {
    const names: Record<string, string> = { Up: '↑', Down: '↓', Plus: '+', Enter: 'Enter', Backspace: 'Backspace' }
    const key = parts.pop() ?? ''
    const bothCommand = parts.includes('Control') && parts.includes('Command')
    const modifiers: string[] = []
    for (const part of parts) {
      if (bothCommand && (part === 'Control' || part === 'Command')) {
        if (!modifiers.includes('Ctrl')) modifiers.push('Ctrl')
        if (!modifiers.includes('Alt')) modifiers.push('Alt')
      } else if (part === 'Control' || part === 'Command' || part === 'CmdOrCtrl') modifiers.push('Ctrl')
      else if (part === 'Alt') modifiers.push('Alt')
      else if (part === 'Shift') modifiers.push('Shift')
      else modifiers.push(part)
    }
    const shown = names[key] ?? key
    return modifiers.length ? (shown === '+' ? modifiers.join('+') + ' +' : [...modifiers, shown].join('+')) : shown
  }
  const mapped = parts.map(part => symbols[part] ?? part)
  const key = mapped.pop()
  return ['⌃', '⌥', '⇧', '⌘'].filter(mod => mapped.includes(mod)).join('') + key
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
