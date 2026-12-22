import { notificationPNG } from '../src/shared/notificationFace'
import type { Notice } from '../src/shared/notifications'

// The caller binds both reads and identity to one owning gateway window.
// This helper never chooses a window, account, endpoint or Bot by name.
export async function notificationArtwork<T>(notice: Notice, source: {
  identity: () => string | undefined
  read: (request: Pick<Notice, 'profile' | 'category' | 'sender' | 'test'>) => Promise<unknown>
  decode: (png: Uint8Array) => T | undefined
}): Promise<T | undefined> {
  if (!notice.profile || notice.test || notice.task || notice.category === 'tasks' || notice.category === 'billing') return
  const identity = source.identity()
  if (identity === undefined) return
  try {
    const value = await source.read({profile:notice.profile,category:notice.category,sender:notice.sender,test:notice.test})
    if (source.identity() !== identity) return
    const png = notificationPNG(value)
    if (!png) return
    return source.decode(png)
  } catch { return }
}
