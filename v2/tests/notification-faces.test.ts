import test from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { DesktopAlerts } from '../electron/notifications'
import type { Notice } from '../src/shared/notifications'
import type { Bot } from '../src/shared/types'
import { notificationBot, notificationPNG } from '../src/shared/notificationFace'
import { notificationArtwork } from '../electron/notificationArtwork'
import { createRequire } from 'node:module'
const {PNG}=createRequire(import.meta.url)('pngjs')
const png=()=>{
  const image=new PNG({width:128,height:128})
  image.data.fill(180)
  return 'data:image/png;base64,'+PNG.sync.write(image).toString('base64')
}
const bot=(id:string,image?:string)=>({id,name:'Juniper',shape:'blob',color:'#13b8a5',image} as Bot)

class FakeNotification extends EventEmitter {
  static isSupported() { return true }
  shown = false
  closed = false
  constructor(public options: Record<string, unknown>) { super() }
  show() { this.shown = true }
  close() { this.closed = true; this.emit('close') }
}
const notice: Notice = {profile:'juniper',sid:'sample',title:'Juniper',detail:'New reply',category:'replies',eventId:'one'}
const tick = () => new Promise(resolve => setImmediate(resolve))
function fixture(image: (n: Notice) => Promise<unknown> = async () => undefined) {
  const items: FakeNotification[] = []
  class Notification extends FakeNotification {
    constructor(options: Record<string,unknown>) { super(options); items.push(this) }
  }
  const events: unknown[] = []
  // The fake creates no OS notification and never asks for permission.
  const alerts = new DesktopAlerts(() => {}, e => events.push(e), false, undefined,
    Notification as never, image as never, 15)
  return {alerts,events,items}
}
for (const kind of ['photo','drawn face']) test(`${kind} is attached without changing title, preview or click routing`, async () => {
  const icon = {kind}
  const f = fixture(async () => icon)
  f.alerts.send(notice)
  await tick()
  assert.equal(f.items.length,1)
  assert.equal(f.items[0].options.icon,icon)
  assert.equal(f.items[0].options.body,'New reply')
  f.items[0].emit('click')
  assert.deepEqual(f.events,[{kind:'navigate',action:'chat',profile:'juniper',sid:'sample',task:undefined}])
  f.alerts.dispose()
})
test('same Bot name in two owning gateway instances never shares a picture or duplicate memory', async () => {
  const a = fixture(async () => ({gateway:'studio'}))
  const b = fixture(async () => ({gateway:'garden'}))
  a.alerts.send(notice); b.alerts.send(notice)
  await tick()
  assert.equal((a.items[0].options.icon as {gateway:string}).gateway,'studio')
  assert.equal((b.items[0].options.icon as {gateway:string}).gateway,'garden')
  a.alerts.dispose(); b.alerts.dispose()
})
for (const kind of ['missing','broken','slow']) test(`${kind} picture sends exactly one plain alert within the bound`, async () => {
  let finish: (v: unknown) => void = () => {}
  const f = fixture(kind === 'missing' ? async () => undefined : kind === 'broken' ? async () => { throw Error('bad picture') } : () => new Promise(resolve => {finish=resolve}))
  f.alerts.send(notice); f.alerts.send(notice)
  await new Promise(resolve => setTimeout(resolve,35))
  assert.equal(f.items.length,1)
  assert.equal(f.items[0].shown,true)
  assert.equal(f.items[0].options.icon,undefined)
  finish({late:true}); await tick()
  assert.equal(f.items.length,1)
  f.alerts.dispose()
})
test('clear, expiry, replacement and dispose cancel pending pictures; late results cannot resurrect alerts', async () => {
  for (const action of ['clear','expiry','replace','dispose']) {
    let finish: (v:unknown) => void = () => {}
    const f=fixture(() => new Promise(resolve => {finish=resolve}))
    f.alerts.send({...notice,...(action==='expiry'?{expires:Date.now()+5}:{})})
    if(action==='clear')f.alerts.clear({profile:notice.profile})
    if(action==='dispose')f.alerts.dispose()
    if(action==='replace')f.alerts.send({...notice,detail:'Updated'})
    await new Promise(resolve=>setTimeout(resolve,25))
    finish({late:true}); await tick()
    assert.equal(f.items.length,action==='replace'?1:0,action)
    f.alerts.dispose()
  }
})
test('categories without a Bot and explicit test alerts do not request pictures', async () => {
  let calls=0
  const f=fixture(async()=>{calls++;return {face:true}})
  f.alerts.send({...notice,profile:'',category:'billing'})
  f.alerts.send({...notice,test:true,eventId:'test'})
  f.alerts.send({...notice,task:'deadline',category:'tasks'})
  await tick()
  assert.equal(calls,0)
  assert.equal(f.items.length,3)
  f.alerts.dispose()
})

test('credit transitions remain synchronous so picture preparation cannot swallow a withdrawn update',()=>{
  let calls=0
  const f=fixture(()=>{calls++;return new Promise(()=>{})})
  f.alerts.send({...notice,category:'billing',eventId:'credits.restored'})
  f.alerts.clear({profile:notice.profile,category:'billing',eventId:'credits.restored'})
  f.alerts.send({...notice,category:'billing',eventId:'credits.depleted'})
  assert.equal(calls,0)
  assert.equal(f.items.length,2)
  assert(f.items.every(item=>item.shown))
  f.alerts.dispose()
})

test('group artwork uses the exact local sender, not the room face or a display-name namesake',()=>{
  const sender=bot('juniper',png()),namesake=bot('other',png())
  const room={...bot('room:sample'),members:['juniper','linked:foreign'],memberIds:{juniper:'seat-one'}}
  assert.equal(notificationBot([room,sender,namesake],{profile:room.id,category:'groups',sender:'juniper'}),sender)
  for(const id of [undefined,'Juniper','linked:foreign','other'])
    assert.equal(notificationBot([room,sender,namesake],{profile:room.id,category:'groups',sender:id}),undefined)
  assert.equal(notificationBot([sender],{profile:'missing',category:'work'}),undefined)
})
test('preview hidden never enters an artwork request, and account/connection changes fence late pictures',async()=>{
  let identity:string|undefined='studio/account-one/connection-one'
  let finish:(value:unknown)=>void=()=>{}
  const requests:unknown[]=[]
  const source={identity:()=>identity,read:(request:unknown)=>{requests.push(request);return new Promise(resolve=>{finish=resolve})},decode:()=>({face:true})}
  const hidden={...notice,detail:'New reply'}
  const pending=notificationArtwork(hidden,source)
  assert.deepEqual(requests,[{profile:'juniper',category:'replies',sender:undefined,test:undefined}])
  identity='studio/account-two/connection-two'
  finish(png())
  assert.equal(await pending,undefined)
  const closed=notificationArtwork(hidden,source)
  identity=undefined
  finish(png())
  assert.equal(await closed,undefined)
})
test('PNG boundary rejects paths, URLs, oversized dimensions, oversized bytes and corrupt decoder results',async()=>{
  const valid=png()
  assert(notificationPNG(valid))
  for(const bad of ['', '/Users/me/picture.png','https://example.com/face.png','data:image/png;base64,AAAA','data:image/svg+xml;base64,AAAA',valid+'!'])
    assert.equal(notificationPNG(bad),undefined)
  const wrong=Buffer.from(valid.slice(22),'base64');wrong.writeUInt32BE(99999,16)
  assert.equal(notificationPNG('data:image/png;base64,'+wrong.toString('base64')),undefined)
  assert.equal(notificationPNG('data:image/png;base64,'+'A'.repeat(100000)),undefined)
  assert.equal(await notificationArtwork(notice,{identity:()=> 'owner',read:async()=>valid,decode:()=>{throw Error('corrupt')}}),undefined)
  assert.deepEqual(await notificationArtwork(notice,{identity:()=> 'owner',read:async()=>valid,decode:()=>({face:true})}),{face:true})
})
