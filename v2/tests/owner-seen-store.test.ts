import assert from 'node:assert/strict'
import test from 'node:test'
import { emptyThread } from '../src/shared/messages'
import type { DesktopEvent } from '../src/shared/types'
import { ownerReadKey } from '../src/shared/ownerRead'
import { keyFor } from '../src/shared/identity'

// Real renderer store, no Electron or browser process. All identities are fictional.
const saved = new Map<string,string>()
const storage = {getItem:(key:string)=>saved.get(key)??null,setItem(key:string,value:string){saved.set(key,String(value))},removeItem(key:string){saved.delete(key)}}
const base = {addEventListener(){},removeEventListener(){}}
let call: (method:string,params:unknown)=>Promise<unknown> = async()=>undefined
const page = Object.assign(globalThis,base,{
  localStorage:storage as unknown as Storage,
  hq:{call:(method:string,params:unknown)=>call(method,params),rpc:async()=>({}),windowAction:async()=>undefined},
  innerWidth:1280,matchMedia:()=>({matches:false,addEventListener(){},removeEventListener(){}}),
  requestAnimationFrame:(f:()=>void)=>setTimeout(f,0),
  document:{...base,querySelector:()=>null,querySelectorAll:()=>[],getElementById:()=>null,activeElement:null,
    hasFocus:()=>true,hidden:false,visibilityState:'visible',documentElement:{dataset:{},style:{}}},
})
Object.assign(page,{window:page})
const {useHQ,receive,markSeen,readVisibleChats,refreshPreviews,flushPersistence}=await import('../src/store')
const reset=()=>{
  flushPersistence();saved.clear()
  useHQ.setState(s=>({status:'online',active:'jasper',key:keyFor('jasper'),modal:'linkedChat',linkedTarget:{id:'gateway-B',profile:'jasper'},workspace:undefined,
    noChat:false,reply:undefined,host:{engine:'hermes',pluginAccountScope:'owner-A',gatewayId:'gateway-A'} as never,
    bots:[{id:'jasper',name:'Jasper',session:'same-session',lastActive:200,preview:'A reply'}] as never,
    threads:{[keyFor('jasper')]:{...emptyThread('jasper'),sid:'same-session',storedId:'same-session',rows:[{id:'a',role:'assistant',text:'Fictional A reply',time:200}]}},
    prefs:{...s.prefs,synced:[],seen:{jasper:100},unread:['jasper'],readMarks:{}}}))
  call=async(method)=>method==='preview'?{session:'same-session',lastActive:200,preview:'A refreshed reply'}:
    method==='open'?{...emptyThread('jasper'),sid:'same-session',storedId:'same-session',rows:[{id:'a',role:'assistant',text:'Fictional A reply',time:200}]}:undefined
}

test('B read event cannot advance A seen even when Bot and session IDs are identical',()=>{
  reset()
  const before=useHQ.getState().prefs
  receive({kind:'ownerRead',account:'owner-B',profile:'jasper',sid:'same-session',through:300} as DesktopEvent)
  assert.deepEqual(useHQ.getState().prefs.seen,before.seen)
  assert.deepEqual(useHQ.getState().prefs.unread,before.unread)
  flushPersistence()
})

test('automatic Bot-keyed markSeen cannot read the host while linked owner B covers it',()=>{
  reset()
  const before=useHQ.getState().prefs,calls:string[]=[]
  call=async(method)=>{calls.push(method)}
  markSeen('jasper',300)
  assert.deepEqual(useHQ.getState().prefs,before)
  assert.deepEqual(calls,[])
  flushPersistence()
})

test('explicit local Mark as read and an uncovered local conversation still work',()=>{
  reset()
  markSeen('jasper',300,true)
  assert.deepEqual(useHQ.getState().prefs.seen,{jasper:300})
  assert.deepEqual(useHQ.getState().prefs.unread,[])
  reset();useHQ.setState({modal:undefined})
  markSeen('jasper',300)
  assert.deepEqual(useHQ.getState().prefs.seen,{jasper:300})
  assert.deepEqual(useHQ.getState().prefs.unread,[])
  flushPersistence()
})

test('host focus, wake and changed roster preview behind linked B do not mark A read',async()=>{
  reset()
  const before=useHQ.getState().prefs
  const writes:string[]=[]
  const stop=useHQ.subscribe((s,old)=>{if(s.prefs.seen!==old.prefs.seen)writes.push(new Error('seen write').stack||'')})
  try {
    readVisibleChats()
    receive({kind:'awake'})
    await refreshPreviews(['jasper'])
    await new Promise<void>(r=>setImmediate(r))
    flushPersistence()
    assert.deepEqual(useHQ.getState().prefs.seen,before.seen,writes.join('\n'))
    assert.deepEqual(useHQ.getState().prefs.unread,before.unread)
    assert.equal(useHQ.getState().modal,'linkedChat')
  } finally {stop()}
})

test('read keys include the owning account, Bot and saved session, never their labels',()=>{
  const a={account:'owner-A',profile:'jasper',sid:'same-session'}
  assert.notEqual(ownerReadKey(a),ownerReadKey({...a,account:'owner-B'}))
  assert.notEqual(ownerReadKey(a),ownerReadKey({...a,profile:'scout'}))
  assert.notEqual(ownerReadKey(a),ownerReadKey({...a,sid:'next-session'}))
})

test('missing owner, another account, another Bot and another main session cannot write seen or clear notices',()=>{
  for(const change of [{account:undefined},{account:'owner-B'},{profile:'scout'},{sid:'old-session'},{through:NaN},{through:-1}]) {
    reset()
    const before=useHQ.getState().prefs,calls:string[]=[]
    call=async(method)=>{calls.push(method)}
    receive({kind:'ownerRead',account:'owner-A',profile:'jasper',sid:'same-session',through:300,...change} as DesktopEvent)
    assert.deepEqual(useHQ.getState().prefs,before)
    assert.deepEqual(calls,[])
  }
})

test('a B read changes only B owner state; A stays unread with identical Bot and session IDs',()=>{
  reset()
  const a=useHQ.getState()
  useHQ.setState({host:{...a.host!,pluginAccountScope:'owner-B',gatewayId:'gateway-B'},prefs:{...a.prefs,seen:{jasper:10}}})
  const event:DesktopEvent={kind:'ownerRead',account:'owner-B',profile:'jasper',sid:'same-session',through:300}
  receive(event)
  assert.deepEqual(useHQ.getState().prefs.seen,{jasper:300})
  assert.deepEqual(useHQ.getState().prefs.unread,[])
  useHQ.setState(a,true)
  receive(event)
  assert.deepEqual(useHQ.getState().prefs.seen,{jasper:100})
  assert.deepEqual(useHQ.getState().prefs.unread,['jasper'])
  flushPersistence()
})

test('owner-qualified side reads retain the main-chat mark and newer side replies',()=>{
  reset()
  const side={...emptyThread('jasper','side-session'),sid:'side-runtime',storedId:'side-session',unread:true,
    rows:[{id:'side',role:'assistant' as const,text:'Fictional side reply',time:200}]}
  useHQ.setState(s=>({threads:{...s.threads,'jasper::side':side,'jasper::newer':{...side,requested:'newer',sid:'newer',storedId:'newer',rows:[{...side.rows[0],time:400}]}}}))
  const event:DesktopEvent={kind:'ownerRead',account:'owner-B',profile:'jasper',sid:'side-session',through:300}
  receive(event)
  assert.equal(useHQ.getState().threads['jasper::side'].unread,true)
  receive({...event,account:'owner-A'})
  assert.equal(useHQ.getState().threads['jasper::side'].unread,false)
  assert.deepEqual(useHQ.getState().prefs.seen,{jasper:100})
  assert.deepEqual(useHQ.getState().prefs.unread,['jasper'])
  receive({...event,account:'owner-A',sid:'newer'})
  assert.equal(useHQ.getState().threads['jasper::newer'].unread,true)
  flushPersistence()
})
