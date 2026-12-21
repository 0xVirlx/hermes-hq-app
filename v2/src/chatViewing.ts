import type { State } from './store'
import { viewingChats } from './shared/chatViewing'
import { windowHidden, onVisibilityChange, offVisibilityChange } from './windowVisibility'
import { narrowQuery, overlayQuery } from './shared/notifications'

export function startChatViewing(get: () => State, subscribe: (f: () => void) => () => void) {
  let signature = ''
  const report = (heartbeat = false) => {
    const chats = viewingChats(get(), !windowHidden() && document.hasFocus())
    const next = JSON.stringify(chats)
    if (!heartbeat && signature === next) return
    signature = next
    void window.hq.call('chatViewing', chats).catch(() => { signature = '' })
  }
  const change = () => report()
  const off = subscribe(change)
  const offEvents = window.hq.listen(event => { if (event.kind === 'awake') report(true) })
  const media = [matchMedia(narrowQuery), matchMedia(overlayQuery)]
  media.forEach(m => m.addEventListener('change', change))
  window.addEventListener('focus', change)
  window.addEventListener('blur', change)
  onVisibilityChange(change)
  const timer = setInterval(() => report(true), 15000)
  report()
  return () => {
    clearInterval(timer)
    off()
    offEvents()
    media.forEach(m => m.removeEventListener('change', change))
    window.removeEventListener('focus', change)
    window.removeEventListener('blur', change)
    offVisibilityChange(change)
    void window.hq.call('chatViewing', []).catch(() => {})
  }
}
