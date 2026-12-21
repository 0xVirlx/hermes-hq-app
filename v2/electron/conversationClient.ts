import { unconfirmedDelivery } from '../src/shared/linkedBots'
import type { LinkedClient } from './linkedChat'
import type { GatewaySourceBroker } from './gatewaySourceBroker'

/** All methods are bound to one main-owned transport. No renderer-provided
 * method/host/path is accepted here. Recheck before and after each adapter call. */
export function conversationClient(broker: GatewaySourceBroker, account: string, id: string,
  create: (id: string, check: () => void) => LinkedClient): LinkedClient {
  const lease = broker.conversation(id, create)
  return new Proxy(lease.client, {
    get(target, key) {
      if (key === 'owner') return { account, generation: lease.generation }
      if (key === 'check') return lease.check
      if (key === 'retire') return target.retire?.bind(target)
      if (key === 'close') return () => {
        // Synchronously fence desired reports, drain their withdrawals while the
        // original adapter is still alive, then release the broker lease.
        const done = () => { lease.close(); target.close() }
        if (target.retire) void target.retire().then(done, done)
        else done()
      }
      const method = Reflect.get(target, key)
      if (typeof method !== 'function') return method
      return async (...args: unknown[]) => {
        let returned = false
        try {
          return await lease.run(async client => {
            const result = await Reflect.apply(Reflect.get(client, key), client, args)
            returned = true
            return result
          })
        } catch (error) {
          if (key === 'send' && returned) throw Error(unconfirmedDelivery)
          throw error
        }
      }
    },
  })
}
