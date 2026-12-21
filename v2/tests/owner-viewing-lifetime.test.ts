import assert from 'node:assert/strict'
import { test } from 'node:test'
import { ChatViewing } from '../electron/chatViewing'
import type { GatewayHttp, HttpRequest } from '../electron/gatewayHttp'
const A={profile:'jasper',session:'same-session'}
const gate=()=>{let release!:()=>void;const promise=new Promise<void>(r=>{release=r});return {promise,release}}

test('legacy viewing fallback is cached for heartbeat and DELETE only after a successful owner report', async () => {
  const calls: HttpRequest[] = []
  const f = new ChatViewing(async q => {
    calls.push(q)
    if(q.path.includes('/hermes-hq-push/'))throw Object.assign(Error('missing'),{status:404})
    return {ok:true}
  },()=>true,()=> 'owner-B')
  await f.update([A]);await f.update([A]);await f.clear()
  assert.deepEqual(calls.map(q=>[q.method,q.path.includes('/dispatch-push/')]),[
    ['PUT',false],['PUT',true],['PUT',true],['DELETE',true],
  ])
})
test('delayed canonical 404 cannot fallback after blur or retirement', async () => {
  for(const retire of [false,true]) {
    const pending=gate(),started=gate(),calls:HttpRequest[]=[]
    let visible=true
    const f=new ChatViewing(async q=>{
      calls.push(q)
      if(q.method==='PUT'){started.release();await pending.promise;throw Object.assign(Error('missing'),{status:404})}
      return {ok:true}
    },()=>visible,()=> 'owner-B')
    const report=f.update([A]);await started.promise
    visible=false
    const end=retire?f.retire():f.clear()
    pending.release();await Promise.all([report,end])
    assert.equal(calls.some(q=>q.path.includes('/dispatch-push/')),false)
  }
})
test('two windows on the same owner use independent viewing leases; closing one never deletes the other',async()=>{
  const calls:HttpRequest[]=[]
  const http:GatewayHttp=async q=>{calls.push(q);return {ok:true}}
  const a=new ChatViewing(http,()=>true,()=> 'owner-B')
  const b=new ChatViewing(http,()=>true,()=> 'owner-B')
  await a.update([A]);await b.update([A]);await a.retire()
  assert.notEqual(calls[0].path,calls[1].path)
  assert.equal(calls[2].path,calls[0].path)
  await b.update([A]);assert.equal(calls[3].path,calls[1].path)
  await b.retire()
})
