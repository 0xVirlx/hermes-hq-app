import type { State } from '../store'
import { isForeground } from './notifications'

export type ViewingChat = { profile: string; session: string }

export function viewingChats(state: State, focused: boolean): ViewingChat[] {
  if (!focused || state.status !== 'online' || !state.host || state.host.engine === 'openclaw' || state.host.readOnly || state.preview || state.viewer)
    return []
  const result: ViewingChat[] = []
  for (const key of [state.key, state.reply?.key]) {
    if (!key || !isForeground(key, state, focused)) continue
    const thread = state.threads[key]
    const bot = thread && state.bots.find(b => b.id === thread.profile)
    // Runtime subscription IDs are not necessarily stored session IDs. Never
    // report a loading/draft-only chat, a room, or a stale previous transcript.
    const session = thread?.storedId
    if (!thread?.sid || thread.error || thread.loading || thread.cachedAt || !session || !bot || bot.members || bot.hidden || thread.subscriptionOnly) continue
    if (!result.some(c => c.profile === thread.profile && c.session === session))
      result.push({ profile: thread.profile, session })
  }
  return result
}
