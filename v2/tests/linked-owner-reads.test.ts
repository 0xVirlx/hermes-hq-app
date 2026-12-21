import assert from 'node:assert/strict'
import test from 'node:test'
import { LinkedChats, type LinkedClient } from '../electron/linkedChat'
import { emptyThread } from '../src/shared/messages'
import type { Bot } from '../src/shared/types'
import type { LinkedRequest, LinkedSource } from '../src/shared/linkedBots'

function fixture(wait?: Promise<void>) {
  const calls: string[] = []
  let focused = true
  const saved: LinkedSource[] = ['A','B'].map(id => ({id,name:id,all:false,bots:[{profile:'jasper',name:'Jasper',individual:true}]}))
  const chats = new LinkedChats('host', {read:()=>saved,save(){}}, async()=>saved.map(s=>({id:s.id,name:s.name,state:'online' as const,bots:[{profile:'jasper',name:'Jasper',unread:1,working:false}]})), id => ({
    owner:{account:id,generation:'1'}, hermes:true,
    roster:async()=>[{id:'jasper',name:'Jasper'} as Bot], mainSession:async()=>'same-session',
    open:async()=>({...emptyThread('jasper'),sid:'same-session',storedId:'same-session',rows:[{id:'reply',role:'assistant' as const,text:'Fictional reply',time:1000}]}),
    send:async()=>({status:'terminal',sid:'same-session',run:'fixture'}),
    viewing:async (visible:boolean, current:()=>boolean) => {if (!visible || current()) calls.push(id+':'+(visible?'PUT':'DELETE'));if(visible)await wait},
    markRead:async (_profile:string,_sid:string,_through:number,current:()=>boolean) => {if(current())calls.push(id+':read')},
    close(){calls.push(id+':close')},
  } as LinkedClient),()=>false,()=>{},()=>focused)
  const open = async(id:string,directory=false) => {await chats.list({});return (await chats.request({action:'open',id,profile:'jasper',token:id,directory}))!}
  return {chats,calls,open,blur(){focused=false}}
}
test('visible linked Jasper B marks and reports only B; blur withdraws B',async()=>{
  const f=fixture(), v=await f.open('B')
  await f.chats.request({action:'viewing',visible:true,token:'B',owner:v.owner,scope:v.scope} as LinkedRequest)
  assert.deepEqual(f.calls,['B:PUT','B:read'])
  f.blur();await f.chats.clearViewing()
  assert.deepEqual(f.calls,['B:PUT','B:read','B:DELETE'])
  f.chats.close()
})
test('background, stale owner and directory-only linked panes never mark read',async()=>{
  const f=fixture(),v=await f.open('B')
  f.blur()
  await f.chats.request({action:'viewing',visible:true,token:'B',owner:v.owner,scope:v.scope} as LinkedRequest)
  assert.ok(!f.calls.some(c=>c.endsWith(':read')||c.endsWith(':PUT')))
  await assert.rejects(f.chats.request({action:'viewing',visible:true,token:'B',owner:{...v.owner!,generation:'old'}} as LinkedRequest))
  f.chats.close()
  const directory=fixture(), d=await directory.open('B',true)
  await directory.chats.request({action:'viewing',visible:true,token:'B',owner:d.owner,scope:d.scope} as LinkedRequest)
  assert.ok(!directory.calls.some(c=>c.endsWith(':read')||c.endsWith(':PUT')))
  directory.chats.close()
})
test('blur while B viewing is awaited fences the subsequent read mark',async()=>{
  let release!:()=>void
  const wait=new Promise<void>(r=>{release=r}),f=fixture(wait),v=await f.open('B')
  const report=f.chats.request({action:'viewing',visible:true,token:'B',owner:v.owner,scope:v.scope} as LinkedRequest)
  await new Promise<void>(r=>setImmediate(r))
  f.blur();await f.chats.clearViewing();release();await report
  assert.deepEqual(f.calls,['B:PUT','B:DELETE'])
  f.chats.close()
})
