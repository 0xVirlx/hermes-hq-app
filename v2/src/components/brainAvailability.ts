import { useEffect } from 'react'
import { get, set, useHQ } from '../store'
import { GBrainStatusCache } from '../shared/gbrainAvailability'

const cache = new GBrainStatusCache()
const owner = (s: ReturnType<typeof get>) => JSON.stringify([s.host?.gatewayId, s.host?.favoriteAccountDigest, s.host?.engine])

// One gateway-wide reader, mounted with the rail. Chat never waits for More to open.
export function useGBrainDiscovery() {
  const scope = useHQ(owner)
  const online = useHQ(s => s.status === 'online' && !!s.host && s.host.engine !== 'openclaw')
  const profiles = useHQ(s => s.bots.filter(b => !b.hidden && !b.members).map(b => b.id).sort().join('\n'))
  useEffect(() => {
    let cancelled = false
    let generation = 0
    const publish = (profile: string, value: boolean | undefined) => {
      if (cancelled || owner(get()) !== scope || get().status !== 'online') return
      set(s => s.host ? { host: { ...s.host, gbrainInstalled: { ...s.host.gbrainInstalled, [profile]: value === true } } } : {})
    }
    const refresh = async (force = false) => {
      if (!online) return
      const request = ++generation
      if (force) {
        cache.clear()
        set(s => s.host ? { host: { ...s.host, gbrainInstalled: undefined } } : {})
      }
      const remaining = profiles.split('\n').filter(Boolean)
      // Bound probes to two concurrent profile-scoped authenticated reads.
      await Promise.all([0, 1].map(async () => {
        while (remaining.length && !cancelled && request === generation) {
          const profile = remaining.shift()!
          const value = await cache.read(scope, profile, () => window.hq.call('gbrain', { profile, action: 'status' }))
          if (request === generation) publish(profile, value)
        }
      }))
    }
    if (!online) {
      cache.clear()
      set(s => s.host?.gbrainInstalled ? { host: { ...s.host, gbrainInstalled: undefined } } : {})
    } else {
      set(s => s.host ? { host: { ...s.host, gbrainInstalled: undefined } } : {})
      void refresh()
    }
    const foreground = () => { void refresh() }
    const changed = () => { void refresh(true) }
    window.addEventListener('focus', foreground)
    window.addEventListener('hq-gbrain-changed', changed)
    return () => { cancelled = true; window.removeEventListener('focus', foreground); window.removeEventListener('hq-gbrain-changed', changed) }
  }, [scope, online, profiles])
}
