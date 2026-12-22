import assert from 'node:assert/strict'
import { test } from 'node:test'
import { botUnreadChats, gatewayUnreadCount, linkedActivity } from '../src/shared/ownerActivity'
import { emptyThread } from '../src/shared/messages'
import { readLinkedBots, type LinkedSource } from '../src/shared/linkedBots'
import type { GatewaySection } from '../src/shared/gateways'
const sections:GatewaySection[]=['A','B'].map(id=>({id,name:'Gateway '+id,state:'online',bots:[{profile:'jasper',name:'Jasper',unread:1,working:false}]}))
const saved:LinkedSource[]=[{id:'B',name:'Gateway B',all:false,bots:[{profile:'jasper',name:'Jasper',individual:true}]}]
test('linked badges come from B, never the duplicate-named A; projections add no Dock ownership',()=>{
  const linked=linkedActivity(saved,sections)
  assert.equal(linked[0].bots[0].activity?.unread,1)
  assert.equal(gatewayUnreadCount([...sections,...sections]),2)
  const read=sections.map(s=>s.id==='B'?{...s,bots:s.bots.map(b=>({...b,unread:0}))}:s)
  assert.equal(linkedActivity(saved,read)[0].bots[0].activity?.unread,0)
  assert.equal(read[0].bots[0].unread,1)
  assert.equal(gatewayUnreadCount(read),1)
  assert.deepEqual(readLinkedBots(linked),saved)
})
test('offline, removed and loading owners drop old linked badges without dropping saved links',()=>{
  const previous=linkedActivity(saved,sections)
  for(const state of ['offline','connecting','closed'] as const){
    const next=linkedActivity(previous,sections.map(s=>s.id==='B'?{...s,state}:s))
    assert.equal(next[0].bots[0].activity,undefined)
    assert.equal(gatewayUnreadCount(sections.map(s=>s.id==='B'?{...s,state}:s)),1)
  }
  assert.equal(linkedActivity(previous,[])[0].bots[0].activity,undefined)
})
test('owner counts main and distinct ordinary side chats once, never archived or scheduled runs',()=>{
  const side={...emptyThread('jasper'),sid:'side-runtime',storedId:'side-saved',requested:'side-saved',unread:true}
  assert.equal(botUnreadChats(true,'same-session',[
    side,{...side}, {...side,sid:'same-session',storedId:'same-session'},
    {...side,sid:'archived',storedId:'archived',archived:true},
    {...side,sid:'cron_run',storedId:'cron_run',source:'cron'},
    {...side,sid:'quiet',storedId:'quiet',unread:false},
  ]),2)
})
test('saved unread task chats join loaded side IDs once and never duplicate the main chat',()=>{
  const side={...emptyThread('jasper'),sid:'side-runtime',storedId:'side-saved',requested:'side-saved',unread:true}
  assert.equal(botUnreadChats(true,'main',[side],new Set(['main','side-saved','task-unopened'])),3)
  assert.equal(botUnreadChats(false,'main',[],new Set(['task-unopened'])),1)
})
