import type { Bot } from './types'
import type { Notice } from './notifications'

// IDs only: a group sender is a local member profile, never a display-name match.
// A linked/foreign seat cannot borrow the face of a local namesake.
export function notificationBot(bots: readonly Bot[], notice: Pick<Notice, 'profile' | 'category' | 'sender' | 'test'>) {
  if (notice.test || !notice.profile || notice.category === 'tasks' || notice.category === 'billing') return
  const owner = bots.find(bot => bot.id === notice.profile)
  if (!owner) return
  if (owner.members || notice.category === 'groups') {
    if (!notice.sender || !owner.members?.includes(notice.sender) || notice.sender.startsWith('linked:')) return
    return bots.find(bot => bot.id === notice.sender && !bot.members)
  }
  return owner
}

export const notificationFaceSize = 128
export const notificationFaceLimit = 128 * 128 * 4 + 4096
// Only a bounded, renderer-rasterized 128px PNG reaches native decoding. No URLs
// or file paths cross this boundary, and corrupt data simply loses the picture.
export function notificationPNG(value: unknown): Uint8Array | undefined {
  if (typeof value !== 'string' || value.length > Math.ceil(notificationFaceLimit / 3) * 4 + 22 ||
      !/^data:image\/png;base64,[A-Za-z0-9+/]+={0,2}$/.test(value)) return
  try {
    const raw = atob(value.slice(22))
    if (raw.length < 33 || raw.length > notificationFaceLimit) return
    const data = Uint8Array.from(raw, c => c.charCodeAt(0))
    const header = [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]
    if (!header.every((n,i) => data[i] === n)) return
    const view = new DataView(data.buffer)
    if (view.getUint32(16) !== notificationFaceSize || view.getUint32(20) !== notificationFaceSize) return
    return data
  } catch { return }
}
