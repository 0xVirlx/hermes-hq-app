import type { HostInfo } from './types'

/** Stable read identity. Display labels and the containing window are not owners. */
export type ReadOwner = { account:string; profile:string; sid:string }
export function ownerReadKey(target:ReadOwner) {
  return JSON.stringify([target.account,target.profile,target.sid])
}

/** The legacy profile-keyed seen map is local to this owner's Electron storage
 * partition. Admit a cross-window receipt only with that owner's explicit key;
 * otherwise a same-named Bot/session could clear the host window's unread state.
 * Do not migrate its persisted format: native clients still use local Bot keys. */
export function ownsRead(host:Pick<HostInfo,'pluginAccountScope'>|undefined,target:ReadOwner,
  profile:string,sid:string|undefined) {
  return !!host?.pluginAccountScope && !!target?.account && !!target.profile && !!target.sid && !!sid &&
    ownerReadKey(target)===ownerReadKey({account:host.pluginAccountScope,profile,sid})
}
