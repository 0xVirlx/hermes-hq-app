import type { Thread } from './types'
import { chatOrigin, ordinaryChat } from './sessionVisibility'
import type { LinkedSource } from './linkedBots'
import { safePresence, type GatewaySection } from './gateways'

export function botUnreadChats(mainUnread:boolean, main:string | undefined, threads:Thread[], saved:ReadonlySet<string>=new Set()) {
  const side = new Set([...saved].filter(sid=>sid!==main))
  for(const thread of threads) {
    if(!thread.requested || !thread.unread || thread.archived || !ordinaryChat(chatOrigin(thread)) ||
      main && (thread.sid===main || thread.storedId===main))continue
    side.add(thread.storedId || thread.sid || thread.requested)
  }
  return Number(mainUnread)+side.size
}

/** A link is a projection, never another unread owner. Keep its saved identity
 * separate from activity so an offline source cannot resurrect old badges. */
export function linkedActivity(sources: LinkedSource[], sections: GatewaySection[]): LinkedSource[] {
  const owners = new Map(sections.map(s=>[s.id,safePresence(s)]))
  return sources.map(source=>({...source,bots:source.bots.map(bot=>{
    const activity=owners.get(source.id)?.bots.find(b=>b.profile===bot.profile)
    return {...bot,activity:activity && {unread:activity.unread,working:activity.working}}
  })}))
}

/** Window tabs, linked rows and Browse may all show the same chat. Only the
 * broker's unique owner summaries contribute to the Dock, once per source. */
export function gatewayUnreadCount(sections: GatewaySection[]) {
  return [...new Map(sections.map(s=>[s.id,safePresence(s)])).values()]
    .reduce((sum,s)=>sum+[...new Map(s.bots.map(b=>[b.profile,b.unread])).values()].reduce((a,b)=>a+b,0),0)
}
