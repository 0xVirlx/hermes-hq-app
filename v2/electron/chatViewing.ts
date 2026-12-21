import { randomUUID } from 'node:crypto'
import type { ViewingChat } from '../src/shared/chatViewing'
import type { GatewayHttp } from './gatewayHttp'

const route = '/api/plugins/hermes-hq-push/viewing/'
const same = (a?: ViewingChat, b?: ViewingChat) => a?.profile === b?.profile && a?.session === b?.session

// Presence does not need an APNs token or notification opt-in. Each pane has a
// private, ephemeral device ID, so it cannot withdraw a sibling window's report.
export class ChatViewing {
  private slots = [this.slot(), this.slot()]
  private revision = 0
  private pending: Promise<void> = Promise.resolve()
  private retired = false
  constructor(
    private http: GatewayHttp,
    private visible: () => boolean,
    private owner: (chat: ViewingChat) => string | undefined,
  ) {}
  private scope(chat: ViewingChat) {
    try { return this.owner(chat) } catch { return undefined }
  }
  private slot() {
    return { device: randomUUID(), desired: undefined as ViewingChat | undefined,
      reported: undefined as { chat: ViewingChat; owner: string } | undefined }
  }
  update(chats: ViewingChat[]) {
    if (this.retired) return this.pending
    if (!Array.isArray(chats) || chats.length > 2 || chats.some(c =>
      !c || !/^[A-Za-z0-9_.-]{1,64}$/.test(c.profile) || !/^[A-Za-z0-9_.:@-]{1,200}$/.test(c.session)))
      throw Error('Choose a saved Bot conversation.')
    const revision = ++this.revision
    this.slots.forEach((s, i) => { s.desired = chats[i] && { ...chats[i] } })
    this.pending = this.pending.catch(() => {}).then(async () => {
      for (const slot of this.slots) {
        const chat = slot.desired
        const owner = chat && this.scope(chat)
        const current = () => !this.retired && revision === this.revision && this.visible() &&
          !!chat && !!owner && same(chat, slot.desired) && owner === this.scope(chat)
        // DELETE is serialized behind any already-started PUT, even if its
        // response was lost. Re-sample after it: A → B → A must never PUT B.
        if (slot.reported && (!current() || !same(slot.reported.chat, chat) || slot.reported.owner !== owner))
          await this.withdraw(slot)
        if (!current()) continue
        slot.reported = { chat: chat!, owner: owner! }
        try {
          await this.http({ profile: 'default', path: route + slot.device, method: 'PUT', timeout: 5000,
            current, body: { session: chat!.session, profile: chat!.profile, ttl: 45 } })
        } catch { /* Optional add-on; a failed report must never block the chat. */ }
        if (!current()) await this.withdraw(slot)
      }
    })
    return this.pending
  }
  private async withdraw(slot: (typeof this.slots)[number]) {
    const old = slot.reported
    slot.reported = undefined
    if (!old) return
    // Never use replacement credentials to withdraw an old owner's report.
    const current = () => this.scope(old.chat) === old.owner
    if (!current()) return
    try {
      await this.http({ profile: 'default', path: route + slot.device, method: 'DELETE', timeout: 5000, current })
    } catch { /* The lease also expires after 45 seconds. */ }
  }
  clear() { return this.update([]) }
  retire() {
    this.retired = true
    ++this.revision
    this.slots.forEach(s => { s.desired = undefined })
    this.pending = this.pending.catch(() => {}).then(async () => {
      for (const slot of this.slots) await this.withdraw(slot)
    })
    return this.pending
  }
}
